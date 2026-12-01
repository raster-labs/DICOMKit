import XCTest
import DICOMCore
@testable import DICOMNetwork

final class VerificationServiceTests: XCTestCase {
    
    // MARK: - SOP Class UID Tests
    
    func testVerificationSOPClassUID() {
        XCTAssertEqual(verificationSOPClassUID, "1.2.840.10008.1.1")
    }
    
    func testTransferSyntaxUIDs() {
        XCTAssertEqual(implicitVRLittleEndianTransferSyntaxUID, "1.2.840.10008.1.2")
        XCTAssertEqual(explicitVRLittleEndianTransferSyntaxUID, "1.2.840.10008.1.2.1")
    }
    
    // MARK: - VerificationResult Tests
    
    func testVerificationResultSuccess() {
        let result = VerificationResult(
            success: true,
            status: .success,
            roundTripTime: 0.125,
            remoteAETitle: "PACS"
        )
        
        XCTAssertTrue(result.success)
        XCTAssertTrue(result.status.isSuccess)
        XCTAssertEqual(result.roundTripTime, 0.125, accuracy: 0.001)
        XCTAssertEqual(result.remoteAETitle, "PACS")
    }
    
    func testVerificationResultFailure() {
        let status = DIMSEStatus.refusedOutOfResources
        let result = VerificationResult(
            success: false,
            status: status,
            roundTripTime: 0.050,
            remoteAETitle: "TEST_SCP"
        )
        
        XCTAssertFalse(result.success)
        XCTAssertTrue(result.status.isFailure)
        XCTAssertEqual(result.remoteAETitle, "TEST_SCP")
    }
    
    func testVerificationResultHashable() {
        let result1 = VerificationResult(
            success: true,
            status: .success,
            roundTripTime: 0.100,
            remoteAETitle: "PACS"
        )
        let result2 = VerificationResult(
            success: true,
            status: .success,
            roundTripTime: 0.100,
            remoteAETitle: "PACS"
        )
        let result3 = VerificationResult(
            success: false,
            status: .success,
            roundTripTime: 0.100,
            remoteAETitle: "PACS"
        )
        
        XCTAssertEqual(result1, result2)
        XCTAssertNotEqual(result1, result3)
    }
    
    func testVerificationResultDescription() {
        let result = VerificationResult(
            success: true,
            status: .success,
            roundTripTime: 0.125,
            remoteAETitle: "PACS"
        )
        
        let description = result.description
        XCTAssertTrue(description.contains("SUCCESS"))
        XCTAssertTrue(description.contains("PACS"))
    }
    
    // MARK: - VerificationConfiguration Tests
    
    func testVerificationConfigurationDefaults() throws {
        let callingAE = try AETitle("CALLING")
        let calledAE = try AETitle("CALLED")
        
        let config = VerificationConfiguration(
            callingAETitle: callingAE,
            calledAETitle: calledAE
        )
        
        XCTAssertEqual(config.callingAETitle.value, "CALLING")
        XCTAssertEqual(config.calledAETitle.value, "CALLED")
        XCTAssertEqual(config.timeout, 30)
        XCTAssertEqual(config.maxPDUSize, defaultMaxPDUSize)
        XCTAssertEqual(config.implementationClassUID, VerificationConfiguration.defaultImplementationClassUID)
        XCTAssertEqual(config.implementationVersionName, VerificationConfiguration.defaultImplementationVersionName)
    }
    
    func testVerificationConfigurationCustomValues() throws {
        let callingAE = try AETitle("MY_SCU")
        let calledAE = try AETitle("PACS")
        
        let config = VerificationConfiguration(
            callingAETitle: callingAE,
            calledAETitle: calledAE,
            timeout: 10,
            maxPDUSize: 32768,
            implementationClassUID: "1.2.3.4.5",
            implementationVersionName: "TEST_V1"
        )
        
        XCTAssertEqual(config.callingAETitle.value, "MY_SCU")
        XCTAssertEqual(config.calledAETitle.value, "PACS")
        XCTAssertEqual(config.timeout, 10)
        XCTAssertEqual(config.maxPDUSize, 32768)
        XCTAssertEqual(config.implementationClassUID, "1.2.3.4.5")
        XCTAssertEqual(config.implementationVersionName, "TEST_V1")
    }
    
    func testVerificationConfigurationHashable() throws {
        let callingAE = try AETitle("SCU")
        let calledAE = try AETitle("SCP")
        
        let config1 = VerificationConfiguration(
            callingAETitle: callingAE,
            calledAETitle: calledAE,
            timeout: 30
        )
        let config2 = VerificationConfiguration(
            callingAETitle: callingAE,
            calledAETitle: calledAE,
            timeout: 30
        )
        let config3 = VerificationConfiguration(
            callingAETitle: callingAE,
            calledAETitle: calledAE,
            timeout: 60
        )
        
        XCTAssertEqual(config1, config2)
        XCTAssertNotEqual(config1, config3)
    }
    
    // MARK: - Default Implementation Constants Tests
    
    func testDefaultImplementationClassUID() {
        let uid = VerificationConfiguration.defaultImplementationClassUID
        XCTAssertFalse(uid.isEmpty)
        XCTAssertTrue(uid.hasPrefix("1.2."))
    }
    
    func testDefaultImplementationVersionName() {
        let name = VerificationConfiguration.defaultImplementationVersionName
        XCTAssertNotNil(name)
        XCTAssertFalse(name.isEmpty)
        XCTAssertTrue(name.contains("DICOMKIT"))
    }
    
    // MARK: - C-ECHO Message Integration Tests
    
    func testCEchoRequestWithVerificationSOP() {
        let request = CEchoRequest(
            messageID: 1,
            affectedSOPClassUID: verificationSOPClassUID,
            presentationContextID: 1
        )
        
        XCTAssertEqual(request.messageID, 1)
        XCTAssertEqual(request.affectedSOPClassUID, verificationSOPClassUID)
        XCTAssertFalse(request.hasDataSet)
        XCTAssertEqual(request.commandSet.command, .cEchoRequest)
    }
    
    func testCEchoResponseFromVerification() {
        let response = CEchoResponse(
            messageIDBeingRespondedTo: 1,
            affectedSOPClassUID: verificationSOPClassUID,
            status: .success,
            presentationContextID: 1
        )
        
        XCTAssertEqual(response.messageIDBeingRespondedTo, 1)
        XCTAssertEqual(response.affectedSOPClassUID, verificationSOPClassUID)
        XCTAssertTrue(response.status.isSuccess)
        XCTAssertFalse(response.hasDataSet)
    }
    
    // MARK: - Presentation Context Tests
    
    func testVerificationPresentationContext() throws {
        let context = try PresentationContext(
            id: 1,
            abstractSyntax: verificationSOPClassUID,
            transferSyntaxes: [
                explicitVRLittleEndianTransferSyntaxUID,
                implicitVRLittleEndianTransferSyntaxUID
            ]
        )
        
        XCTAssertEqual(context.id, 1)
        XCTAssertEqual(context.abstractSyntax, verificationSOPClassUID)
        XCTAssertEqual(context.transferSyntaxes.count, 2)
        XCTAssertTrue(context.transferSyntaxes.contains(explicitVRLittleEndianTransferSyntaxUID))
        XCTAssertTrue(context.transferSyntaxes.contains(implicitVRLittleEndianTransferSyntaxUID))
    }
    
    // MARK: - Command Set Encoding Tests
    
    func testCEchoRequestCommandSetEncoding() {
        let request = CEchoRequest(
            messageID: 42,
            affectedSOPClassUID: verificationSOPClassUID,
            presentationContextID: 1
        )
        
        let encodedData = request.commandSet.encode()
        
        // Verify the command set can be encoded
        XCTAssertGreaterThan(encodedData.count, 0)
        
        // Verify round-trip decode
        do {
            let decodedCommandSet = try CommandSet.decode(from: encodedData)
            XCTAssertEqual(decodedCommandSet.command, .cEchoRequest)
            XCTAssertEqual(decodedCommandSet.messageID, 42)
            XCTAssertEqual(decodedCommandSet.affectedSOPClassUID, verificationSOPClassUID)
            XCTAssertFalse(decodedCommandSet.hasDataSet)
        } catch {
            XCTFail("Failed to decode command set: \(error)")
        }
    }
    
    func testCEchoResponseCommandSetEncoding() {
        let response = CEchoResponse(
            messageIDBeingRespondedTo: 42,
            affectedSOPClassUID: verificationSOPClassUID,
            status: .success,
            presentationContextID: 1
        )
        
        let encodedData = response.commandSet.encode()
        
        // Verify round-trip decode
        do {
            let decodedCommandSet = try CommandSet.decode(from: encodedData)
            XCTAssertEqual(decodedCommandSet.command, .cEchoResponse)
            XCTAssertEqual(decodedCommandSet.messageIDBeingRespondedTo, 42)
            XCTAssertEqual(decodedCommandSet.affectedSOPClassUID, verificationSOPClassUID)
            XCTAssertTrue(decodedCommandSet.status?.isSuccess ?? false)
            XCTAssertFalse(decodedCommandSet.hasDataSet)
        } catch {
            XCTFail("Failed to decode command set: \(error)")
        }
    }
    
    // MARK: - Message Fragmentation Tests
    
    func testCEchoRequestFragmentation() {
        let request = CEchoRequest(
            messageID: 1,
            affectedSOPClassUID: verificationSOPClassUID,
            presentationContextID: 1
        )
        
        let fragmenter = MessageFragmenter(maxPDUSize: 16384)
        let pdus = fragmenter.fragmentMessage(
            commandSet: request.commandSet,
            dataSet: nil,
            presentationContextID: 1
        )
        
        // C-ECHO has no data set, should be a single PDU
        XCTAssertEqual(pdus.count, 1)
        
        // Verify PDV properties
        let pdu = pdus[0]
        XCTAssertEqual(pdu.presentationDataValues.count, 1)
        
        let pdv = pdu.presentationDataValues[0]
        XCTAssertEqual(pdv.presentationContextID, 1)
        XCTAssertTrue(pdv.isCommand)
        XCTAssertTrue(pdv.isLastFragment)
    }
    
    // MARK: - Message Assembly Tests
    
    func testCEchoResponseAssembly() throws {
        // Create a C-ECHO response
        let response = CEchoResponse(
            messageIDBeingRespondedTo: 1,
            affectedSOPClassUID: verificationSOPClassUID,
            status: .success,
            presentationContextID: 1
        )
        
        // Fragment it
        let fragmenter = MessageFragmenter(maxPDUSize: 16384)
        let pdus = fragmenter.fragmentMessage(
            commandSet: response.commandSet,
            dataSet: nil,
            presentationContextID: 1
        )
        
        // Assemble it back
        let assembler = MessageAssembler()
        var assembledMessage: AssembledMessage?
        
        for pdu in pdus {
            assembledMessage = try assembler.addPDVs(from: pdu)
        }
        
        XCTAssertNotNil(assembledMessage)
        
        let echoResponse = assembledMessage?.asCEchoResponse()
        XCTAssertNotNil(echoResponse)
        XCTAssertEqual(echoResponse?.messageIDBeingRespondedTo, 1)
        XCTAssertTrue(echoResponse?.status.isSuccess ?? false)
    }

    // MARK: - PresentationContextProbe Resolution Tests

    func testProbeResolveReturnsNilWhenBothOmitted() throws {
        XCTAssertNil(try PresentationContextProbe.resolve(sopClass: nil, transferSyntax: nil))
        XCTAssertNil(try PresentationContextProbe.resolve(sopClass: "  ", transferSyntax: ""))
    }

    func testProbeResolveRejectsTransferSyntaxWithoutSOPClass() {
        XCTAssertThrowsError(
            try PresentationContextProbe.resolve(sopClass: nil, transferSyntax: "htj2k-lossless")
        ) { error in
            XCTAssertEqual(error as? PresentationContextProbeError, .transferSyntaxRequiresSOPClass)
        }
    }

    func testProbeResolveSOPClassByKeywordDefaultsToAll20Syntaxes() throws {
        let probe = try XCTUnwrap(
            try PresentationContextProbe.resolve(sopClass: "CTImageStorage", transferSyntax: nil)
        )
        XCTAssertEqual(probe.sopClassUID, "1.2.840.10008.5.1.4.1.1.2")
        XCTAssertEqual(probe.sopClassName, "CT Image Storage")
        XCTAssertEqual(probe.transferSyntaxes.count, TransferSyntax.negotiableImageSyntaxTokens.count)
        XCTAssertEqual(probe.transferSyntaxes, PresentationContextProbe.defaultTransferSyntaxes)
    }

    func testProbeResolveSOPClassKeywordCaseInsensitiveAndExplicitAll() throws {
        let probe = try XCTUnwrap(
            try PresentationContextProbe.resolve(sopClass: "mrImageStorage", transferSyntax: "ALL")
        )
        XCTAssertEqual(probe.sopClassUID, "1.2.840.10008.5.1.4.1.1.4")
        XCTAssertEqual(probe.sopClassName, "MR Image Storage")
        XCTAssertEqual(probe.transferSyntaxes.count, 20)
    }

    func testProbeResolveSOPClassByRawUIDWithMultipleSyntaxesAndDedup() throws {
        let probe = try XCTUnwrap(
            try PresentationContextProbe.resolve(
                sopClass: "1.2.840.10008.5.1.4.1.1.2",
                transferSyntax: "htj2k-lossless, htj2k, htj2k-lossless, 1.2.840.10008.1.2.1"
            )
        )
        XCTAssertEqual(probe.sopClassUID, "1.2.840.10008.5.1.4.1.1.2")
        XCTAssertEqual(probe.sopClassName, "CT Image Storage")
        XCTAssertEqual(
            probe.transferSyntaxes.map(\.uid),
            [
                TransferSyntax.htj2kLossless.uid,
                TransferSyntax.htj2kLossy.uid,
                TransferSyntax.explicitVRLittleEndian.uid
            ]
        )
    }

    func testProbeResolveAllowsPrivateValidSOPClassUID() throws {
        let probe = try XCTUnwrap(
            try PresentationContextProbe.resolve(
                sopClass: "1.2.826.0.1.3680043.9.9999.1",
                transferSyntax: "explicit-vr-le"
            )
        )
        XCTAssertEqual(probe.sopClassUID, "1.2.826.0.1.3680043.9.9999.1")
        XCTAssertNil(probe.sopClassName)
        XCTAssertEqual(probe.transferSyntaxes, [.explicitVRLittleEndian])
    }

    func testProbeResolveRejectsMultipleSOPClasses() {
        XCTAssertThrowsError(
            try PresentationContextProbe.resolve(sopClass: "CTImageStorage,MRImageStorage", transferSyntax: nil)
        ) { error in
            XCTAssertEqual(
                error as? PresentationContextProbeError,
                .multipleSOPClassesNotAllowed("CTImageStorage,MRImageStorage")
            )
        }
        XCTAssertThrowsError(
            try PresentationContextProbe.resolve(sopClass: "CTImageStorage MRImageStorage", transferSyntax: nil)
        ) { error in
            XCTAssertEqual(
                error as? PresentationContextProbeError,
                .multipleSOPClassesNotAllowed("CTImageStorage MRImageStorage")
            )
        }
    }

    func testProbeResolveRejectsInvalidSOPClassAndTransferSyntaxUIDAsSOPClass() {
        XCTAssertThrowsError(
            try PresentationContextProbe.resolve(sopClass: "NotAValidSOP", transferSyntax: nil)
        ) { error in
            XCTAssertEqual(error as? PresentationContextProbeError, .invalidSOPClass("NotAValidSOP"))
        }
        // Transfer Syntax UID should not be accepted as a SOP Class
        XCTAssertThrowsError(
            try PresentationContextProbe.resolve(sopClass: "1.2.840.10008.1.2.1", transferSyntax: nil)
        ) { error in
            XCTAssertEqual(error as? PresentationContextProbeError, .invalidSOPClass("1.2.840.10008.1.2.1"))
        }
    }

    func testProbeResolveRejectsUnknownOrEmptyTransferSyntaxToken() {
        XCTAssertThrowsError(
            try PresentationContextProbe.resolve(sopClass: "CTImageStorage", transferSyntax: "not-a-ts")
        ) { error in
            XCTAssertEqual(error as? PresentationContextProbeError, .unknownTransferSyntax("not-a-ts"))
        }
        XCTAssertThrowsError(
            try PresentationContextProbe.resolve(sopClass: "CTImageStorage", transferSyntax: "htj2k,")
        ) { error in
            XCTAssertEqual(error as? PresentationContextProbeError, .unknownTransferSyntax("htj2k,"))
        }
    }

    func testProbeBuildPresentationContextsUsesOddIDsStartingAt3() throws {
        let probe = try XCTUnwrap(
            try PresentationContextProbe.resolve(
                sopClass: "CTImageStorage",
                transferSyntax: "explicit-vr-le,htj2k-lossless,htj2k"
            )
        )
        let pairs = try probe.buildPresentationContexts()
        XCTAssertEqual(pairs.map(\.context.id), [3, 5, 7])
        XCTAssertEqual(pairs.map(\.context.abstractSyntax), Array(repeating: "1.2.840.10008.5.1.4.1.1.2", count: 3))
        XCTAssertEqual(pairs.map(\.context.transferSyntaxes), [
            [TransferSyntax.explicitVRLittleEndian.uid],
            [TransferSyntax.htj2kLossless.uid],
            [TransferSyntax.htj2kLossy.uid]
        ])
    }

    func testProbeEvaluateSeparatesAcceptedAndRejected() throws {
        let probe = try XCTUnwrap(
            try PresentationContextProbe.resolve(
                sopClass: "CTImageStorage",
                transferSyntax: "explicit-vr-le,htj2k-lossless,htj2k"
            )
        )
        let pairs = try probe.buildPresentationContexts()
        let acceptedContexts = [
            AcceptedPresentationContext(id: 1, result: .acceptance, transferSyntax: explicitVRLittleEndianTransferSyntaxUID),
            AcceptedPresentationContext(id: 3, result: .acceptance, transferSyntax: TransferSyntax.explicitVRLittleEndian.uid),
            AcceptedPresentationContext(id: 5, result: .transferSyntaxesNotSupported, transferSyntax: nil),
            AcceptedPresentationContext(id: 7, result: .abstractSyntaxNotSupported, transferSyntax: nil)
        ]

        let result = probe.evaluate(proposedPairs: pairs, acceptedContexts: acceptedContexts)
        XCTAssertEqual(result.sopClassUID, "1.2.840.10008.5.1.4.1.1.2")
        XCTAssertEqual(result.sopClassName, "CT Image Storage")
        XCTAssertEqual(result.totalProbed, 3)
        XCTAssertEqual(result.accepted.map(\.transferSyntax), [.explicitVRLittleEndian])
        XCTAssertEqual(result.rejected.map(\.transferSyntax), [.htj2kLossless, .htj2kLossy])
        XCTAssertEqual(result.rejected.map(\.result), [.transferSyntaxesNotSupported, .abstractSyntaxNotSupported])
    }

    // MARK: - NetworkConsole Probe Formatting Tests

    func testNetworkConsoleEchoProbeResultMixedAcceptedAndRejected() {
        let probeResult = PresentationContextProbeResult(
            sopClassUID: "1.2.840.10008.5.1.4.1.1.2",
            sopClassName: "CT Image Storage",
            accepted: [
                TransferSyntaxProbeEntry(
                    transferSyntax: .explicitVRLittleEndian,
                    presentationContextID: 3,
                    result: .acceptance
                )
            ],
            rejected: [
                TransferSyntaxProbeEntry(
                    transferSyntax: .htj2kLossless,
                    presentationContextID: 5,
                    result: .transferSyntaxesNotSupported
                )
            ]
        )

        let formatted = NetworkConsole.echoProbeResult(probeResult)
        XCTAssertTrue(formatted.contains("SOP Class: CT Image Storage (1.2.840.10008.5.1.4.1.1.2)"))
        XCTAssertTrue(formatted.contains("Accepted Transfer Syntaxes (1/2):"))
        XCTAssertTrue(formatted.contains("Explicit VR Little Endian (1.2.840.10008.1.2.1)"))
        XCTAssertTrue(formatted.contains("Rejected Transfer Syntaxes (1/2):"))
        XCTAssertTrue(formatted.contains("1.2.840.10008.1.2.4.201"))
        XCTAssertTrue(formatted.contains("Transfer Syntaxes Not Supported"))
    }

    func testNetworkConsoleEchoProbeResultEmptyBucketsShowNone() {
        let allAccepted = PresentationContextProbeResult(
            sopClassUID: "1.2.840.10008.5.1.4.1.1.2",
            sopClassName: "CT Image Storage",
            accepted: [
                TransferSyntaxProbeEntry(transferSyntax: .explicitVRLittleEndian, presentationContextID: 3, result: .acceptance)
            ],
            rejected: []
        )
        let formattedAccepted = NetworkConsole.echoProbeResult(allAccepted)
        XCTAssertTrue(formattedAccepted.contains("Rejected Transfer Syntaxes (0/1):\n    (none)\n"))

        let allRejected = PresentationContextProbeResult(
            sopClassUID: "1.2.840.10008.5.1.4.1.1.2",
            sopClassName: nil,
            accepted: [],
            rejected: [
                TransferSyntaxProbeEntry(transferSyntax: .htj2kLossless, presentationContextID: 3, result: .abstractSyntaxNotSupported)
            ]
        )
        let formattedRejected = NetworkConsole.echoProbeResult(allRejected)
        XCTAssertTrue(formattedRejected.contains("Accepted Transfer Syntaxes (0/1):\n    (none)\n"))
        XCTAssertTrue(formattedRejected.contains("SOP Class: 1.2.840.10008.5.1.4.1.1.2\n"))
    }

    func testNetworkConsoleEchoHeaderIncludesProbeSummary() throws {
        let probe = try XCTUnwrap(
            try PresentationContextProbe.resolve(sopClass: "CTImageStorage", transferSyntax: "htj2k-lossless,htj2k")
        )
        let header = NetworkConsole.echoHeader(
            host: "pacs.local", port: 11112,
            callingAE: "TEST_SCU", calledAE: "PACS_SCP",
            timeout: 30, count: 1,
            probe: probe
        )
        XCTAssertTrue(header.contains("CT Image Storage (1.2.840.10008.5.1.4.1.1.2)"))
        XCTAssertTrue(header.contains("2 proposed"))
    }

    // MARK: - Live Loopback Presentation Context Probe Tests

    #if canImport(Network)
    func testLoopbackCEchoProbesAcceptedAndRejectedTransferSyntaxes() async throws {
        let port: UInt16 = 19211
        let config = StorageSCPConfiguration(
            aeTitle: AETitle("PROBE_SCP"),
            port: port,
            acceptedSOPClasses: [
                verificationSOPClassUID,
                "1.2.840.10008.5.1.4.1.1.2" // CT Image Storage only
            ],
            acceptedTransferSyntaxes: [
                explicitVRLittleEndianTransferSyntaxUID,
                implicitVRLittleEndianTransferSyntaxUID
            ]
        )
        let server = DICOMStorageServer(
            configuration: config,
            delegate: DefaultStorageHandler(storageDirectory: FileManager.default.temporaryDirectory)
        )
        try await server.start()
        defer { Task { await server.stop() } }
        try await Task.sleep(for: .milliseconds(200))

        // 1. Supported SOP Class (CTImageStorage) with default "all" (20 syntaxes)
        let ctProbe = try XCTUnwrap(
            try PresentationContextProbe.resolve(sopClass: "CTImageStorage", transferSyntax: nil)
        )
        let ctResult = try await DICOMVerificationService.echo(
            host: "127.0.0.1",
            port: port,
            callingAE: "PROBE_SCU",
            calledAE: "PROBE_SCP",
            timeout: 10,
            probe: ctProbe
        )
        XCTAssertTrue(ctResult.success)
        let ctProbeResult = try XCTUnwrap(ctResult.probeResult)
        XCTAssertEqual(ctProbeResult.totalProbed, 20)
        XCTAssertEqual(
            Set(ctProbeResult.accepted.map(\.transferSyntax.uid)),
            Set([explicitVRLittleEndianTransferSyntaxUID, implicitVRLittleEndianTransferSyntaxUID])
        )
        XCTAssertEqual(ctProbeResult.rejected.count, 18)
        XCTAssertTrue(ctProbeResult.rejected.contains { $0.transferSyntax == .htj2kLossless })
        XCTAssertTrue(ctProbeResult.rejected.allSatisfy { $0.result == .transferSyntaxesNotSupported })

        // 2. Unsupported SOP Class (MRImageStorage) — C-ECHO still succeeds; TS rejected as abstractSyntaxNotSupported
        let mrProbe = try XCTUnwrap(
            try PresentationContextProbe.resolve(sopClass: "MRImageStorage", transferSyntax: "explicit-vr-le,htj2k-lossless")
        )
        let mrResult = try await DICOMVerificationService.echo(
            host: "127.0.0.1",
            port: port,
            callingAE: "PROBE_SCU",
            calledAE: "PROBE_SCP",
            timeout: 10,
            probe: mrProbe
        )
        XCTAssertTrue(mrResult.success)
        let mrProbeResult = try XCTUnwrap(mrResult.probeResult)
        XCTAssertTrue(mrProbeResult.accepted.isEmpty)
        XCTAssertEqual(mrProbeResult.rejected.count, 2)
        XCTAssertTrue(mrProbeResult.rejected.allSatisfy { $0.result == .abstractSyntaxNotSupported })

        await server.stop()
    }
    #endif
}
