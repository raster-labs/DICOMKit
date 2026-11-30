import XCTest
import ArgumentParser
import DICOMCore
import DICOMNetwork
@testable import dicom_echo

final class DICOMEchoTests: XCTestCase {

    // MARK: - Host / Port Resolution Tests

    func testResolveHostWithEmbeddedPort() throws {
        let echo = try DICOMEcho.parse(["server.example.com:11112", "--aet", "TEST_SCU"])
        let result = echo.resolveHostPort()
        XCTAssertEqual(result.host, "server.example.com")
        XCTAssertEqual(result.port, 11112)
    }

    func testResolveHostWithoutPortUsesDefault11112() throws {
        let echo = try DICOMEcho.parse(["server.example.com", "--aet", "TEST_SCU"])
        let result = echo.resolveHostPort()
        XCTAssertEqual(result.host, "server.example.com")
        XCTAssertEqual(result.port, 11112)
    }

    func testResolveHostWithExplicitPortOption() throws {
        let echo = try DICOMEcho.parse(["192.168.1.100", "--port", "5104", "--aet", "TEST_SCU"])
        let result = echo.resolveHostPort()
        XCTAssertEqual(result.host, "192.168.1.100")
        XCTAssertEqual(result.port, 5104)
    }

    func testExplicitPortOverridesEmbeddedPort() throws {
        let echo = try DICOMEcho.parse(["server.example.com:4242", "--port", "104", "--aet", "TEST_SCU"])
        let result = echo.resolveHostPort()
        XCTAssertEqual(result.host, "server.example.com")
        XCTAssertEqual(result.port, 104)
    }

    func testResolveLegacyPACSPrefixWithPort() throws {
        let echo = try DICOMEcho.parse(["pacs://server.example.com:4242", "--aet", "TEST_SCU"])
        let result = echo.resolveHostPort()
        XCTAssertEqual(result.host, "server.example.com")
        XCTAssertEqual(result.port, 4242)
    }

    func testResolveLegacyPACSPrefixWithoutPort() throws {
        let echo = try DICOMEcho.parse(["pacs://server.example.com", "--aet", "TEST_SCU"])
        let result = echo.resolveHostPort()
        XCTAssertEqual(result.host, "server.example.com")
        XCTAssertEqual(result.port, 11112)
    }

    func testResolveIPAddressWithPort() throws {
        let echo = try DICOMEcho.parse(["10.0.0.1:104", "--aet", "TEST_SCU"])
        let result = echo.resolveHostPort()
        XCTAssertEqual(result.host, "10.0.0.1")
        XCTAssertEqual(result.port, 104)
    }

    func testResolveBracketedIPv6WithPort() throws {
        let echo = try DICOMEcho.parse(["[::1]:11112", "--aet", "TEST_SCU"])
        let result = echo.resolveHostPort()
        XCTAssertEqual(result.host, "[::1]")
        XCTAssertEqual(result.port, 11112)
    }

    func testResolveHostWithNonNumericColonSuffixKeepsDefaultPort() throws {
        let echo = try DICOMEcho.parse(["server:notaport", "--aet", "TEST_SCU"])
        let result = echo.resolveHostPort()
        XCTAssertEqual(result.host, "server:notaport")
        XCTAssertEqual(result.port, 11112)
    }

    // MARK: - Default Value Tests

    func testDefaultValues() throws {
        let echo = try DICOMEcho.parse(["server:104", "--aet", "TEST_SCU"])
        XCTAssertEqual(echo.host, "server:104")
        XCTAssertNil(echo.port)
        XCTAssertEqual(echo.aet, "TEST_SCU")
        XCTAssertEqual(echo.calledAet, "ANY-SCP")
        XCTAssertEqual(echo.count, 1)
        XCTAssertEqual(echo.timeout, 30)
        XCTAssertFalse(echo.stats)
        XCTAssertFalse(echo.diagnose)
        XCTAssertFalse(echo.verbose)
    }

    // MARK: - Command Configuration Tests

    func testCommandName() {
        XCTAssertEqual(DICOMEcho.configuration.commandName, "dicom-echo")
    }

    func testCommandVersion() {
        XCTAssertEqual(DICOMEcho.configuration.version, "1.0.0")
    }

    func testCommandAbstract() {
        XCTAssertTrue(DICOMEcho.configuration.abstract.contains("C-ECHO"))
        XCTAssertTrue(DICOMEcho.configuration.abstract.contains("verification"))
    }

    func testCommandDiscussion() {
        let discussion = DICOMEcho.configuration.discussion
        XCTAssertTrue(discussion.contains("Examples:"))
        XCTAssertTrue(discussion.contains("11112"))
    }

    // MARK: - Argument Parsing & Validation Tests

    func testMissingAETThrowsParseError() {
        XCTAssertThrowsError(try DICOMEcho.parse(["server:11112"]))
    }

    func testMissingHostThrowsParseError() {
        XCTAssertThrowsError(try DICOMEcho.parse(["--aet", "TEST_SCU"]))
    }

    func testParseShortFlags() throws {
        let echo = try DICOMEcho.parse(["localhost", "--aet", "TEST_SCU", "-c", "5", "-v"])
        XCTAssertEqual(echo.count, 5)
        XCTAssertTrue(echo.verbose)
    }

    func testParseAllOptions() throws {
        let echo = try DICOMEcho.parse([
            "pacs.example.com:5104",
            "--port", "4242",
            "--aet", "MY_SCU",
            "--called-aet", "PACS_SCP",
            "--count", "10",
            "--timeout", "45",
            "--stats",
            "--verbose"
        ])
        let resolved = echo.resolveHostPort()
        XCTAssertEqual(resolved.host, "pacs.example.com")
        XCTAssertEqual(resolved.port, 4242)
        XCTAssertEqual(echo.aet, "MY_SCU")
        XCTAssertEqual(echo.calledAet, "PACS_SCP")
        XCTAssertEqual(echo.count, 10)
        XCTAssertEqual(echo.timeout, 45)
        XCTAssertTrue(echo.stats)
        XCTAssertFalse(echo.diagnose)
        XCTAssertTrue(echo.verbose)
    }

    func testParseDiagnoseFlag() throws {
        let echo = try DICOMEcho.parse(["diag.example.com:11112", "--aet", "DIAG_SCU", "--diagnose"])
        let resolved = echo.resolveHostPort()
        XCTAssertEqual(resolved.host, "diag.example.com")
        XCTAssertEqual(resolved.port, 11112)
        XCTAssertTrue(echo.diagnose)
    }

    func testZeroCountThrowsValidationErrorOnRun() async throws {
        var echo = try DICOMEcho.parse(["localhost:11112", "--aet", "TEST_SCU", "--count", "0"])
        do {
            try await echo.run()
            XCTFail("Expected ValidationError for count == 0")
        } catch is ValidationError {
            // Expected
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testNegativeCountThrowsValidationErrorOnRun() async throws {
        var echo = try DICOMEcho.parse(["localhost:11112", "--aet", "TEST_SCU", "--count=-1"])
        do {
            try await echo.run()
            XCTFail("Expected ValidationError for count < 0")
        } catch is ValidationError {
            // Expected
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    // MARK: - Presentation Context Probe Option Tests

    func testParseSOPClassWithoutTransferSyntax() throws {
        let echo = try DICOMEcho.parse([
            "localhost:11112", "--aet", "TEST_SCU",
            "--sop-class", "CTImageStorage"
        ])
        XCTAssertEqual(echo.sopClass, "CTImageStorage")
        XCTAssertNil(echo.transferSyntax)
    }

    func testParseSOPClassWithCommaSeparatedTransferSyntaxes() throws {
        let echo = try DICOMEcho.parse([
            "localhost:11112", "--aet", "TEST_SCU",
            "--sop-class", "1.2.840.10008.5.1.4.1.1.2",
            "--transfer-syntax", "htj2k-lossless,htj2k"
        ])
        XCTAssertEqual(echo.sopClass, "1.2.840.10008.5.1.4.1.1.2")
        XCTAssertEqual(echo.transferSyntax, "htj2k-lossless,htj2k")
    }

    func testTransferSyntaxWithoutSOPClassThrowsValidationErrorOnRun() async throws {
        var echo = try DICOMEcho.parse([
            "localhost:11112", "--aet", "TEST_SCU",
            "--transfer-syntax", "htj2k-lossless"
        ])
        do {
            try await echo.run()
            XCTFail("Expected ValidationError when --transfer-syntax is passed without --sop-class")
        } catch is ValidationError {
            // Expected
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testMultipleSOPClassesThrowsValidationErrorOnRun() async throws {
        var echo = try DICOMEcho.parse([
            "localhost:11112", "--aet", "TEST_SCU",
            "--sop-class", "CTImageStorage,MRImageStorage"
        ])
        do {
            try await echo.run()
            XCTFail("Expected ValidationError for multiple SOP classes")
        } catch is ValidationError {
            // Expected
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testHelpListsAllNegotiableTransferSyntaxes() {
        let help = DICOMEcho.helpMessage()
        for token in TransferSyntax.negotiableImageTokens {
            XCTAssertTrue(help.contains(token), "Expected --help output to list transfer syntax token '\(token)'")
        }
    }
}
