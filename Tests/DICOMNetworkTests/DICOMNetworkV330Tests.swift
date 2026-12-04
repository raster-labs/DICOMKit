import XCTest
@testable import DICOMNetwork
import DICOMCore

final class DICOMNetworkV330Tests: XCTestCase {

    // MARK: - CommandSet Hardening

    func testCommandSetRejectsDuplicateTagAndTrailingGarbage() throws {
        var cmd = CommandSet()
        cmd.setCommand(.cEchoRequest)
        cmd.setAffectedSOPClassUID(verificationSOPClassUID)
        cmd.setMessageID(1)
        cmd.setHasDataSet(false)
        let validBytes = cmd.encode()

        // Duplicate (0000,0110) Message ID appended
        var dup = validBytes
        dup.append(contentsOf: [0x00, 0x00, 0x10, 0x01, 0x02, 0x00, 0x00, 0x00, 0x02, 0x00])
        XCTAssertThrowsError(try CommandSet.decode(from: dup))

        // Trailing 3 truncated bytes
        var truncated = validBytes
        truncated.append(contentsOf: [0x00, 0x00, 0x10])
        XCTAssertThrowsError(try CommandSet.decode(from: truncated))
    }

    // MARK: - MessageAssembler Bounds & Multi-Message Coalescing

    func testMessageAssemblerEnforcesByteLimitsAndCoalescesMessages() throws {
        let req1 = CEchoRequest(messageID: 1, affectedSOPClassUID: verificationSOPClassUID, presentationContextID: 1)
        let req2 = CEchoRequest(messageID: 2, affectedSOPClassUID: verificationSOPClassUID, presentationContextID: 1)
        let bytes1 = req1.commandSet.encode()
        let bytes2 = req2.commandSet.encode()

        // Enforce maxCommandBytes
        let tightAssembler = MessageAssembler(maxCommandBytes: 8)
        let pdv1 = PresentationDataValue(presentationContextID: 1, isCommand: true, isLastFragment: true, data: bytes1)
        XCTAssertThrowsError(try tightAssembler.addPDV(pdv1))

        // Coalesced PDU carrying two complete C-ECHO messages
        let assembler = MessageAssembler()
        let pdv2 = PresentationDataValue(presentationContextID: 1, isCommand: true, isLastFragment: true, data: bytes2)
        let coalescedPDU = DataTransferPDU(presentationDataValues: [pdv1, pdv2])
        let messages = try assembler.addAllPDVs(from: coalescedPDU)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].commandSet.messageID, 1)
        XCTAssertEqual(messages[1].commandSet.messageID, 2)
    }

    // MARK: - DICOMStorageServer Loopback, Ephemeral Port, Pause/Drain/Resume

    #if canImport(Network)
    func testStorageServerLoopbackEphemeralPortAndPauseDrain() async throws {
        final class RecordingDelegate: StorageDelegate, @unchecked Sendable {
            func shouldAcceptAssociation(from info: AssociationInfo) async -> Bool { true }
            func willReceive(sopClassUID: String, sopInstanceUID: String) async -> Bool { true }
            func didReceive(file: ReceivedFile) async throws {}
            func didFail(error: Error, for sopInstanceUID: String?) async {}
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dicomkit-v330-scp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let config = StorageSCPConfiguration(
            aeTitle: AETitle("V330_SCP"),
            port: 0,
            bindHost: "127.0.0.1",
            maxCommandBytes: 64 * 1024,
            maxDataSetBytes: 64 * 1024 * 1024
        )
        let server = DICOMStorageServer(configuration: config, delegate: RecordingDelegate())
        try await server.start()
        defer { Task { await server.stop() } }

        let port = await server.boundPort
        XCTAssertGreaterThan(port, 0)

        // C-ECHO succeeds while active
        let echoOK = try await DICOMVerificationService.verify(
            host: "127.0.0.1",
            port: port,
            callingAE: "V330_SCU",
            calledAE: "V330_SCP",
            timeout: 5
        )
        XCTAssertTrue(echoOK)

        // Pause & drain -> new associations rejected
        let drained = await server.pauseAndDrain(timeout: 2.0)
        XCTAssertTrue(drained.drainedCleanly)
        XCTAssertEqual(drained.abortedCount, 0)
        do {
            _ = try await DICOMVerificationService.verify(
                host: "127.0.0.1",
                port: port,
                callingAE: "V330_SCU",
                calledAE: "V330_SCP",
                timeout: 3
            )
            XCTFail("Expected association rejection while paused")
        } catch {
            // Expected rejection/abort while paused
        }

        // Resume -> C-ECHO succeeds again
        await server.resume()
        let echoAfterResume = try await DICOMVerificationService.verify(
            host: "127.0.0.1",
            port: port,
            callingAE: "V330_SCU",
            calledAE: "V330_SCP",
            timeout: 5
        )
        XCTAssertTrue(echoAfterResume)
    }

    // MARK: - Service Configuration TLS Surface

    func testServiceConfigurationsAcceptTLSConfiguration() throws {
        let ae1 = AETitle("SCU")
        let ae2 = AETitle("SCP")
        let tls = TLSConfiguration.default

        let mwl = ModalityWorklistConfiguration(callingAETitle: ae1, calledAETitle: ae2, tlsConfiguration: tls)
        XCTAssertEqual(mwl.tlsConfiguration, tls)

        let mpps = MPPSConfiguration(callingAETitle: ae1, calledAETitle: ae2, tlsConfiguration: tls)
        XCTAssertEqual(mpps.tlsConfiguration, tls)

        let sc = StorageCommitmentConfiguration(callingAETitle: ae1, calledAETitle: ae2, tlsConfiguration: tls)
        XCTAssertEqual(sc.tlsConfiguration, tls)

        let scp = StorageCommitmentSCPConfiguration(aeTitle: ae2, tlsConfiguration: tls)
        XCTAssertEqual(scp.tlsConfiguration, tls)

        let printCfg = PrintConfiguration(
            host: "127.0.0.1",
            port: 104,
            callingAETitle: "SCU",
            calledAETitle: "PRINT",
            tlsConfiguration: tls,
            maxCommandBytes: 32 * 1024,
            maxDataSetBytes: 8 * 1024 * 1024
        )
        XCTAssertEqual(printCfg.tlsConfiguration, tls)
        XCTAssertEqual(printCfg.maxCommandBytes, 32 * 1024)
    }
    #endif

    func testPrintResultCarriesMultiPageUIDsAndPrinterStatus() {
        let status = PrinterStatus(status: "NORMAL", statusInfo: "READY", printerName: "DryView")
        let result = PrintResult(
            success: true,
            status: .success,
            filmSessionUID: "1.2.3.1",
            filmBoxUIDs: ["1.2.3.2", "1.2.3.3"],
            printJobUIDs: ["1.2.3.4", "1.2.3.5"],
            updatedImageBoxSOPInstanceUIDs: ["1.2.3.10", "1.2.3.11"],
            printerStatus: status
        )
        XCTAssertEqual(result.filmSessionSOPInstanceUID, "1.2.3.1")
        XCTAssertEqual(result.filmBoxSOPInstanceUIDs, ["1.2.3.2", "1.2.3.3"])
        XCTAssertEqual(result.printJobSOPInstanceUIDs, ["1.2.3.4", "1.2.3.5"])
        XCTAssertEqual(result.updatedImageBoxSOPInstanceUIDs, ["1.2.3.10", "1.2.3.11"])
        XCTAssertEqual(result.printerStatus, status)
    }

    #if canImport(Network)
    func testStorageServerCustomStatusErrorRejectionReasonAndStoreStream() async throws {
        final class PolicyDelegate: StorageDelegate, @unchecked Sendable {
            private let lock = NSLock()
            private var receivedUIDs: [String] = []
            func received() -> [String] { lock.withLock { receivedUIDs } }
            func shouldAcceptAssociation(from info: AssociationInfo) async -> Bool {
                info.callingAETitle == "ALLOWED_SCU"
            }
            func associationRejectionReason(for info: AssociationInfo) async -> UInt8? {
                info.callingAETitle == "ALLOWED_SCU" ? nil : 3
            }
            func willReceive(sopClassUID: String, sopInstanceUID: String) async -> Bool { true }
            func didReceive(file: ReceivedFile) async throws {
                if file.sopInstanceUID.hasSuffix(".999") {
                    throw StorageSCPStatusError(status: .unknown(0xC001), message: "Simulated conflict")
                }
                lock.withLock { receivedUIDs.append(file.sopInstanceUID) }
            }
            func didFail(error: Error, for sopInstanceUID: String?) async {}
        }

        let delegate = PolicyDelegate()
        let config = StorageSCPConfiguration(
            aeTitle: AETitle("STREAM_SCP"),
            port: 0,
            bindHost: "127.0.0.1",
            maxCommandBytes: 64 * 1024,
            maxDataSetBytes: 16 * 1024 * 1024,
            idleTimeout: 10,
            acceptAllStorageSOPClassesByPrefix: true
        )
        let server = DICOMStorageServer(configuration: config, delegate: delegate)
        try await server.start()
        defer { Task { await server.stop() } }
        let port = await server.boundPort

        // Unauthorized calling AE rejected with reason 3
        do {
            _ = try await DICOMVerificationService.verify(
                host: "127.0.0.1",
                port: port,
                callingAE: "DENIED_SCU",
                calledAE: "STREAM_SCP",
                timeout: 5
            )
            XCTFail("Expected association rejection for unauthorized calling AE")
        } catch let err as DICOMNetworkError {
            if case .associationRejected(_, _, let reason) = err {
                XCTAssertEqual(reason, 3)
            }
        }

        // Lazy streaming C-STORE with one success and one 0xC001 status error
        let ctSOP = "1.2.840.10008.5.1.4.1.1.2"
        let uidOK = "1.2.826.0.1.3680043.8.498.330.1"
        let uidConflict = "1.2.826.0.1.3680043.8.498.330.999"
        let dummyDataSet = Data([0x08, 0x00, 0x16, 0x00, 0x55, 0x49, 0x1A, 0x00]) + Data((ctSOP + "\0").utf8)

        let items = [
            DICOMStorageService.StorageBatchItem(
                sopClassUID: ctSOP,
                sopInstanceUID: uidOK,
                transferSyntaxUID: explicitVRLittleEndianTransferSyntaxUID,
                loadDataSet: { dummyDataSet }
            ),
            DICOMStorageService.StorageBatchItem(
                sopClassUID: ctSOP,
                sopInstanceUID: uidConflict,
                transferSyntaxUID: explicitVRLittleEndianTransferSyntaxUID,
                loadDataSet: { dummyDataSet }
            )
        ]

        let storeConfig = StorageConfiguration(
            callingAETitle: AETitle("ALLOWED_SCU"),
            calledAETitle: AETitle("STREAM_SCP"),
            timeout: 10,
            maxPDUSize: 65_536
        )
        final class OutcomesBox: @unchecked Sendable {
            private let lock = NSLock()
            private var statuses: [UInt16] = []
            func append(_ code: UInt16) { lock.withLock { statuses.append(code) } }
            func all() -> [UInt16] { lock.withLock { statuses } }
        }
        let outcomes = OutcomesBox()
        _ = try await DICOMStorageService.storeStream(
            items: items,
            to: "127.0.0.1",
            port: port,
            configuration: storeConfig,
            maxContextsPerAssociation: 32,
            perMessageTimeout: 10
        ) { _, result in
            if case .success(let storeRes) = result {
                outcomes.append(storeRes.status.rawValue)
            }
        }

        XCTAssertEqual(delegate.received(), [uidOK])
        XCTAssertEqual(outcomes.all(), [0x0000, 0xC001])
    }
    #endif
}
