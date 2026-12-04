import XCTest
@testable import DICOMWeb
#if canImport(Network)
import Network
#endif

final class DICOMWebV330Tests: XCTestCase {

    func testDICOMwebConfigurationV330SecurityOptions() throws {
        let url = try XCTUnwrap(URL(string: "https://pacs.example.org/dicom-web"))
        let cfg = DICOMwebConfiguration(
            baseURL: url,
            followRedirects: false,
            tlsTrustPolicy: .customAnchors([Data([0x30, 0x82])], allowNetworkFetch: false),
            maxResponseBytes: 1024 * 1024,
            ephemeralSession: true
        )
        XCTAssertFalse(cfg.followRedirects)
        XCTAssertEqual(cfg.maxResponseBytes, 1024 * 1024)
        XCTAssertTrue(cfg.ephemeralSession)
        if case .customAnchors(let certs, let fetch) = cfg.tlsTrustPolicy {
            XCTAssertEqual(certs.count, 1)
            XCTAssertFalse(fetch)
        } else {
            XCTFail("Expected .customAnchors")
        }
    }

    #if canImport(Network)
    func testHTTPClientBlocksRedirectsAndEnforcesMaxResponseBytes() async throws {
        // Spin up a minimal loopback HTTP server using NWListener on 127.0.0.1:0
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: params)

        final class ResumeOnce: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func tryResume() -> Bool {
                lock.withLock {
                    guard !done else { return false }
                    done = true
                    return true
                }
            }
        }
        let once = ResumeOnce()
        let readyPort: UInt16 = try await withCheckedThrowingContinuation { cont in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let p = listener.port?.rawValue ?? 0
                    if once.tryResume() {
                        cont.resume(returning: p)
                    }
                case .failed(let err):
                    if once.tryResume() {
                        cont.resume(throwing: err)
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { conn in
                conn.start(queue: .global())
                conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                    let reqText = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    let response: String
                    if reqText.contains("GET /redirect ") {
                        response = "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1/other\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    } else {
                        let body = String(repeating: "A", count: 512)
                        response = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                    }
                    conn.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                        conn.cancel()
                    })
                }
            }
            listener.start(queue: .global())
        }
        defer { listener.cancel() }

        let baseURL = try XCTUnwrap(URL(string: "http://127.0.0.1:\(readyPort)"))

        // 1. followRedirects == false must NOT follow 302 (returns HTTP error 302 instead of following)
        let noRedirectConfig = DICOMwebConfiguration(
            baseURL: baseURL,
            followRedirects: false,
            ephemeralSession: true
        )
        let noRedirectClient = HTTPClient(configuration: noRedirectConfig)
        do {
            _ = try await noRedirectClient.get(baseURL.appendingPathComponent("redirect"))
            XCTFail("Expected non-2xx HTTP 302 error when followRedirects == false")
        } catch let err as DICOMwebError {
            if case .httpError(let code, _) = err {
                XCTAssertEqual(code, 302)
            } else {
                XCTFail("Expected .httpError(302), got \(err)")
            }
        }

        // 2. maxResponseBytes == 64 must reject 512-byte body with .payloadTooLarge(limit: 64)
        let boundedConfig = DICOMwebConfiguration(
            baseURL: baseURL,
            followRedirects: false,
            maxResponseBytes: 64,
            ephemeralSession: true
        )
        let boundedClient = HTTPClient(configuration: boundedConfig)
        do {
            _ = try await boundedClient.get(baseURL.appendingPathComponent("large"))
            XCTFail("Expected .payloadTooLarge(limit: 64)")
        } catch let err as DICOMwebError {
            if case .payloadTooLarge(let limit) = err {
                XCTAssertEqual(limit, 64)
            } else {
                XCTFail("Expected .payloadTooLarge(limit: 64), got \(err)")
            }
        }
    }
    #endif

    func testMultipartExtractSinglePartStrictValidation() throws {
        let payload = Data("DICM_SAMPLE_BYTES".utf8)

        // Direct application/dicom
        let direct = try MultipartMIME.extractSinglePart(
            data: payload,
            contentType: "application/dicom",
            expectedMediaType: "application/dicom",
            maximumBytes: 1024
        )
        XCTAssertEqual(direct, payload)

        // Valid single-part multipart/related
        let singleMultipart = MultipartMIME.Builder()
            .withBoundary("v330-boundary-1")
            .withRootType(.dicom)
            .addDICOM(payload)
            .build()
        let extracted = try MultipartMIME.extractSinglePart(
            data: singleMultipart.encode(),
            contentType: singleMultipart.contentType.description,
            expectedMediaType: "application/dicom",
            maximumBytes: 1024
        )
        XCTAssertEqual(extracted, payload)

        // Multi-part response MUST be rejected by extractSinglePart
        let multiMultipart = MultipartMIME.Builder()
            .withBoundary("v330-boundary-2")
            .withRootType(.dicom)
            .addDICOM(payload)
            .addDICOM(payload)
            .build()
        XCTAssertThrowsError(try MultipartMIME.extractSinglePart(
            data: multiMultipart.encode(),
            contentType: multiMultipart.contentType.description,
            expectedMediaType: "application/dicom",
            maximumBytes: 4096
        ))
    }
}
