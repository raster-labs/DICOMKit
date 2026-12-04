import Foundation
import DICOMCore
import DICOMDictionary
// NEMA-verified: 2026a, checked 2026-09-28 — C-ECHO fields per PS3.7 2026a Table 9.3-12/9.3-13; Verification SOP Class and the two transfer syntax UIDs registered in PS3.6 2026a Table A-1 (Scripts/diff_network.py)

// MARK: - SOP Class UIDs

/// Verification SOP Class UID
///
/// Used for C-ECHO to test DICOM connectivity.
///
/// Reference: PS3.4 Annex A - Verification Service Class
public let verificationSOPClassUID = "1.2.840.10008.1.1"

// MARK: - Common Transfer Syntax UIDs

/// Implicit VR Little Endian Transfer Syntax UID
///
/// Default transfer syntax that must be supported by all DICOM implementations.
public let implicitVRLittleEndianTransferSyntaxUID = "1.2.840.10008.1.2"

/// Explicit VR Little Endian Transfer Syntax UID
///
/// Commonly supported transfer syntax.
public let explicitVRLittleEndianTransferSyntaxUID = "1.2.840.10008.1.2.1"

// MARK: - Presentation Context Probing

/// Errors thrown while resolving or validating a ``PresentationContextProbe``.
public enum PresentationContextProbeError: Error, LocalizedError, Sendable, Equatable {
    /// `--transfer-syntax` was specified without `--sop-class`.
    case transferSyntaxRequiresSOPClass
    /// `--sop-class` contained multiple values (only a single SOP Class is allowed).
    case multipleSOPClassesNotAllowed(String)
    /// `--sop-class` could not be resolved as a PS3.6 SOP Class Keyword or valid DICOM UID.
    case invalidSOPClass(String)
    /// A token in `--transfer-syntax` was not recognized by ``TransferSyntax/parse(_:)``.
    case unknownTransferSyntax(String)
    /// More than 127 Transfer Syntaxes were requested (PS3.8 §9.3.2.2 allows 128 PCs total, with PC 1 reserved for Verification).
    case tooManyTransferSyntaxes(count: Int, max: Int)

    public var errorDescription: String? {
        switch self {
        case .transferSyntaxRequiresSOPClass:
            return "--transfer-syntax cannot be used without --sop-class"
        case .multipleSOPClassesNotAllowed(let value):
            return "--sop-class accepts only a single SOP Class UID or PS3.6 Keyword (got '\(value)')"
        case .invalidSOPClass(let value):
            return "Invalid or unrecognized SOP Class '\(value)'. Provide a DICOM SOP Class UID (e.g. 1.2.840.10008.5.1.4.1.1.2) or PS3.6 Keyword (e.g. CTImageStorage)."
        case .unknownTransferSyntax(let value):
            let available = TransferSyntax.negotiableImageTokens.joined(separator: ", ")
            return "Unknown transfer syntax '\(value)'. Use 'all', a DICOM UID, or one of: \(available)"
        case .tooManyTransferSyntaxes(let count, let max):
            return "Too many transfer syntaxes (\(count)); DICOM PS3.8 allows at most \(max) probed transfer syntaxes per association alongside Verification."
        }
    }
}

/// Request to probe a single SOP Class against one or more Transfer Syntaxes
/// during C-ECHO association negotiation.
///
/// Each Transfer Syntax is proposed in its own Presentation Context (PS3.8 §9.3.2.2)
/// so the remote SCP reports an explicit acceptance or rejection reason (PS3.8 Table 9-18)
/// for every individual Transfer Syntax.
public struct PresentationContextProbe: Sendable, Hashable {
    /// Maximum number of Transfer Syntaxes that fit in one C-ECHO association
    /// (PS3.8 §9.3.2.2 allows 128 odd PC IDs `1, 3, ..., 255`; PC `1` is reserved for Verification).
    public static let maxTransferSyntaxesPerAssociation = 127

    /// Default Transfer Syntaxes probed when `--transfer-syntax` is omitted or `"all"`.
    public static var defaultTransferSyntaxes: [TransferSyntax] {
        TransferSyntax.negotiableImageSyntaxTokens.map(\.syntax)
    }

    /// Standard Storage SOP Classes available in DICOMKit (derived from PS3.4 Table B.5-1
    /// via ``StorageSOPClass/allUIDs`` and ``UIDDictionary``), in negotiation priority order.
    public static var availableStorageSOPClasses: [(uid: String, keyword: String, name: String)] {
        StorageSOPClass.allUIDs.map { uid in
            if let entry = UIDDictionary.lookup(uid: uid) {
                let keyword = entry.keyword.isEmpty ? uid : entry.keyword
                return (uid: uid, keyword: keyword, name: entry.name)
            }
            return (uid: uid, keyword: uid, name: uid)
        }
    }

    /// PS3.6 Keywords for all DICOMKit Storage SOP Classes in negotiation priority order.
    public static var storageSOPClassKeywords: [String] {
        availableStorageSOPClasses.map(\.keyword)
    }

    /// The resolved SOP Class UID (Abstract Syntax) to probe.
    public let sopClassUID: String

    /// Human-readable SOP Class name from PS3.6 ``UIDDictionary``, if known.
    public let sopClassName: String?

    /// Ordered, deduplicated Transfer Syntaxes to propose (one Presentation Context each).
    public let transferSyntaxes: [TransferSyntax]

    /// Creates a presentation context probe directly.
    public init(
        sopClassUID: String,
        sopClassName: String? = nil,
        transferSyntaxes: [TransferSyntax] = PresentationContextProbe.defaultTransferSyntaxes
    ) throws {
        guard !sopClassUID.isEmpty else {
            throw PresentationContextProbeError.invalidSOPClass(sopClassUID)
        }
        guard transferSyntaxes.count <= Self.maxTransferSyntaxesPerAssociation else {
            throw PresentationContextProbeError.tooManyTransferSyntaxes(
                count: transferSyntaxes.count,
                max: Self.maxTransferSyntaxesPerAssociation
            )
        }
        self.sopClassUID = sopClassUID
        self.sopClassName = sopClassName
        self.transferSyntaxes = transferSyntaxes
    }

    /// Shared resolver/validator used by both the `dicom-echo` CLI and DICOMStudio.
    ///
    /// - Parameters:
    ///   - sopClass: Optional single SOP Class UID or PS3.6 Keyword (e.g. `CTImageStorage`).
    ///   - transferSyntax: Optional single token/UID, comma-separated list, or `"all"`.
    ///     Must be `nil`/empty when `sopClass` is `nil`/empty. Defaults to `"all"` (all 20
    ///     ``TransferSyntax/negotiableImageSyntaxTokens``) when `sopClass` is provided.
    /// - Returns: A validated ``PresentationContextProbe``, or `nil` when neither option was provided.
    public static func resolve(
        sopClass: String?,
        transferSyntax: String?
    ) throws -> PresentationContextProbe? {
        let trimmedSOP = sopClass?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedTS = transferSyntax?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if trimmedSOP.isEmpty {
            if !trimmedTS.isEmpty {
                throw PresentationContextProbeError.transferSyntaxRequiresSOPClass
            }
            return nil
        }

        // Enforce single value for --sop-class
        if trimmedSOP.contains(",") || trimmedSOP.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            throw PresentationContextProbeError.multipleSOPClassesNotAllowed(trimmedSOP)
        }

        // Resolve SOP Class via UIDDictionary (UID or PS3.6 Keyword) or valid custom DICOM UID
        let resolvedSOPUID: String
        let resolvedSOPName: String?

        if let entry = UIDDictionary.lookup(uid: trimmedSOP) {
            guard entry.type == .sopClass || entry.type == .metaSOPClass else {
                throw PresentationContextProbeError.invalidSOPClass(trimmedSOP)
            }
            resolvedSOPUID = entry.uid
            resolvedSOPName = entry.name
        } else if let entry = UIDDictionary.lookup(keyword: trimmedSOP)
            ?? UIDDictionary.sopClasses.first(where: { $0.keyword.caseInsensitiveCompare(trimmedSOP) == .orderedSame }) {
            guard entry.type == .sopClass || entry.type == .metaSOPClass else {
                throw PresentationContextProbeError.invalidSOPClass(trimmedSOP)
            }
            resolvedSOPUID = entry.uid
            resolvedSOPName = entry.name
        } else if let parsedUID = DICOMUniqueIdentifier.parse(trimmedSOP), parsedUID.value.contains(".") {
            resolvedSOPUID = parsedUID.value
            resolvedSOPName = nil
        } else {
            throw PresentationContextProbeError.invalidSOPClass(trimmedSOP)
        }

        // Resolve Transfer Syntaxes (default: all 20 negotiable image syntaxes)
        let resolvedSyntaxes: [TransferSyntax]
        if trimmedTS.isEmpty || trimmedTS.caseInsensitiveCompare("all") == .orderedSame {
            resolvedSyntaxes = defaultTransferSyntaxes
        } else {
            var seenUIDs = Set<String>()
            var ordered: [TransferSyntax] = []
            let rawTokens = trimmedTS.split(separator: ",", omittingEmptySubsequences: false)
            for rawToken in rawTokens {
                let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !token.isEmpty else {
                    throw PresentationContextProbeError.unknownTransferSyntax(trimmedTS)
                }
                if token.caseInsensitiveCompare("all") == .orderedSame {
                    for syntax in defaultTransferSyntaxes where seenUIDs.insert(syntax.uid).inserted {
                        ordered.append(syntax)
                    }
                } else if let syntax = TransferSyntax.parse(token) {
                    if seenUIDs.insert(syntax.uid).inserted {
                        ordered.append(syntax)
                    }
                } else {
                    throw PresentationContextProbeError.unknownTransferSyntax(token)
                }
            }
            resolvedSyntaxes = ordered
        }

        return try PresentationContextProbe(
            sopClassUID: resolvedSOPUID,
            sopClassName: resolvedSOPName,
            transferSyntaxes: resolvedSyntaxes
        )
    }

    /// Builds one ``PresentationContext`` per Transfer Syntax starting at odd PC ID `3`.
    /// (PC ID `1` is reserved for Verification SOP Class `1.2.840.10008.1.1`.)
    func buildPresentationContexts() throws -> [(context: PresentationContext, transferSyntax: TransferSyntax)] {
        guard transferSyntaxes.count <= Self.maxTransferSyntaxesPerAssociation else {
            throw PresentationContextProbeError.tooManyTransferSyntaxes(
                count: transferSyntaxes.count,
                max: Self.maxTransferSyntaxesPerAssociation
            )
        }
        var pairs: [(PresentationContext, TransferSyntax)] = []
        pairs.reserveCapacity(transferSyntaxes.count)
        for (index, syntax) in transferSyntaxes.enumerated() {
            let pcID = UInt8(3 + index * 2)
            let context = try PresentationContext(
                id: pcID,
                abstractSyntax: sopClassUID,
                transferSyntaxes: [syntax.uid]
            )
            pairs.append((context, syntax))
        }
        return pairs
    }

    /// Evaluates the remote SCP's `A-ASSOCIATE-AC` presentation context responses into
    /// separate Accepted and Rejected Transfer Syntax lists.
    func evaluate(
        proposedPairs: [(context: PresentationContext, transferSyntax: TransferSyntax)],
        acceptedContexts: [AcceptedPresentationContext]
    ) -> PresentationContextProbeResult {
        let responseByID = Dictionary(uniqueKeysWithValues: acceptedContexts.map { ($0.id, $0) })
        var accepted: [TransferSyntaxProbeEntry] = []
        var rejected: [TransferSyntaxProbeEntry] = []

        for pair in proposedPairs {
            let pcID = pair.context.id
            let response = responseByID[pcID]
            if let response, response.isAccepted {
                accepted.append(TransferSyntaxProbeEntry(
                    transferSyntax: pair.transferSyntax,
                    presentationContextID: pcID,
                    result: .acceptance
                ))
            } else {
                rejected.append(TransferSyntaxProbeEntry(
                    transferSyntax: pair.transferSyntax,
                    presentationContextID: pcID,
                    result: response?.result ?? .noReasonProviderRejection
                ))
            }
        }

        return PresentationContextProbeResult(
            sopClassUID: sopClassUID,
            sopClassName: sopClassName,
            accepted: accepted,
            rejected: rejected
        )
    }
}

/// Negotiation outcome for a single proposed Transfer Syntax in a ``PresentationContextProbe``.
public struct TransferSyntaxProbeEntry: Sendable, Hashable {
    /// The Transfer Syntax that was proposed.
    public let transferSyntax: TransferSyntax

    /// Odd Presentation Context ID used in `A-ASSOCIATE-RQ` / `A-ASSOCIATE-AC`.
    public let presentationContextID: UInt8

    /// PS3.8 Table 9-18 result/reason reported by the remote SCP.
    public let result: PresentationContextResult

    public init(
        transferSyntax: TransferSyntax,
        presentationContextID: UInt8,
        result: PresentationContextResult
    ) {
        self.transferSyntax = transferSyntax
        self.presentationContextID = presentationContextID
        self.result = result
    }
}

/// Categorized Accepted vs. Rejected Transfer Syntaxes for a probed SOP Class.
public struct PresentationContextProbeResult: Sendable, Hashable {
    /// The probed SOP Class UID.
    public let sopClassUID: String

    /// Human-readable SOP Class name from PS3.6, if known.
    public let sopClassName: String?

    /// Transfer Syntaxes accepted by the remote SCP (`result == .acceptance`).
    public let accepted: [TransferSyntaxProbeEntry]

    /// Transfer Syntaxes rejected by the remote SCP, with PS3.8 Table 9-18 rejection reason.
    public let rejected: [TransferSyntaxProbeEntry]

    /// Total number of Transfer Syntaxes probed.
    public var totalProbed: Int { accepted.count + rejected.count }

    public init(
        sopClassUID: String,
        sopClassName: String? = nil,
        accepted: [TransferSyntaxProbeEntry],
        rejected: [TransferSyntaxProbeEntry]
    ) {
        self.sopClassUID = sopClassUID
        self.sopClassName = sopClassName
        self.accepted = accepted
        self.rejected = rejected
    }
}

// MARK: - Verification Result

/// Result of a DICOM verification operation (C-ECHO)
public struct VerificationResult: Sendable, Hashable {
    /// Whether the verification was successful
    public let success: Bool
    
    /// The DIMSE status from the response
    public let status: DIMSEStatus
    
    /// Round-trip time in seconds
    public let roundTripTime: TimeInterval
    
    /// The remote Application Entity title
    public let remoteAETitle: String

    /// Optional Presentation Context probe result when a SOP Class probe was requested
    public let probeResult: PresentationContextProbeResult?
    
    /// Creates a verification result
    public init(
        success: Bool,
        status: DIMSEStatus,
        roundTripTime: TimeInterval,
        remoteAETitle: String,
        probeResult: PresentationContextProbeResult? = nil
    ) {
        self.success = success
        self.status = status
        self.roundTripTime = roundTripTime
        self.remoteAETitle = remoteAETitle
        self.probeResult = probeResult
    }
}

extension VerificationResult: CustomStringConvertible {
    public var description: String {
        let statusStr = success ? "SUCCESS" : "FAILED"
        return "VerificationResult(\(statusStr), status=\(status), rtt=\(String(format: "%.3f", roundTripTime))s, ae=\(remoteAETitle))"
    }
}

// MARK: - Association Diagnostic Result

/// Result of an association-only diagnostic.
///
/// A successful value proves that the transport, TLS handshake (when configured),
/// A-ASSOCIATE negotiation, AE titles, presentation context, and optional user
/// identity negotiation succeeded. It does **not** claim that C-ECHO or any other
/// DIMSE operation succeeded.
public struct AssociationDiagnosticResult: Sendable, Hashable {
    /// Time from starting the operation until A-ASSOCIATE-AC was received
    public let associationRoundTripTime: TimeInterval

    /// The configured remote Application Entity title
    public let remoteAETitle: String

    /// Presentation contexts returned by the remote AE
    public let acceptedPresentationContexts: [AcceptedPresentationContext]

    /// Negotiated maximum PDU size
    public let maxPDUSize: UInt32

    /// Remote implementation Class UID
    public let remoteImplementationClassUID: String

    /// Remote implementation version name, when provided
    public let remoteImplementationVersionName: String?

    /// Optional response to User Identity Negotiation
    public let userIdentityServerResponse: UserIdentityServerResponse?

    /// Whether the association transport used TLS
    public let usedTLS: Bool

    public init(
        associationRoundTripTime: TimeInterval,
        remoteAETitle: String,
        acceptedPresentationContexts: [AcceptedPresentationContext],
        maxPDUSize: UInt32,
        remoteImplementationClassUID: String,
        remoteImplementationVersionName: String?,
        userIdentityServerResponse: UserIdentityServerResponse?,
        usedTLS: Bool
    ) {
        self.associationRoundTripTime = associationRoundTripTime
        self.remoteAETitle = remoteAETitle
        self.acceptedPresentationContexts = acceptedPresentationContexts
        self.maxPDUSize = maxPDUSize
        self.remoteImplementationClassUID = remoteImplementationClassUID
        self.remoteImplementationVersionName = remoteImplementationVersionName
        self.userIdentityServerResponse = userIdentityServerResponse
        self.usedTLS = usedTLS
    }
}

// MARK: - Verification Configuration

/// Configuration for the DICOM Verification Service
public struct VerificationConfiguration: Sendable, Hashable {
    /// The local Application Entity title (calling AE)
    public let callingAETitle: AETitle
    
    /// The remote Application Entity title (called AE)
    public let calledAETitle: AETitle
    
    /// Connection timeout in seconds
    public let timeout: TimeInterval
    
    /// Maximum PDU size to propose
    public let maxPDUSize: UInt32
    
    /// Implementation Class UID for this DICOM implementation
    public let implementationClassUID: String
    
    /// Implementation Version Name (optional)
    public let implementationVersionName: String?

#if canImport(Network)
    /// Complete TLS transport policy, or `nil` for plain TCP
    public let tlsConfiguration: TLSConfiguration?
#endif
    
    /// User identity for authentication (optional)
    ///
    /// Reference: PS3.7 Section D.3.3.7 - User Identity Negotiation
    public let userIdentity: UserIdentity?
    
    /// Default Implementation Class UID for DICOMKit
    public static let defaultImplementationClassUID = DICOMNetworkImplementation.classUID
    
    /// Default Implementation Version Name for DICOMKit
    public static let defaultImplementationVersionName = "DICOMKIT_001"
    
    /// Creates a verification configuration
    ///
    /// - Parameters:
    ///   - callingAETitle: The local AE title
    ///   - calledAETitle: The remote AE title
    ///   - timeout: Connection timeout in seconds (default: 30)
    ///   - maxPDUSize: Maximum PDU size (default: 64 KB (`defaultMaxPDUSize`))
    ///   - implementationClassUID: Implementation Class UID
    ///   - implementationVersionName: Implementation Version Name
    ///   - userIdentity: User identity for authentication (optional)
    public init(
        callingAETitle: AETitle,
        calledAETitle: AETitle,
        timeout: TimeInterval = 30,
        maxPDUSize: UInt32 = defaultMaxPDUSize,
        implementationClassUID: String = defaultImplementationClassUID,
        implementationVersionName: String? = defaultImplementationVersionName,
        userIdentity: UserIdentity? = nil
    ) {
        self.callingAETitle = callingAETitle
        self.calledAETitle = calledAETitle
        self.timeout = timeout
        self.maxPDUSize = maxPDUSize
        self.implementationClassUID = implementationClassUID
        self.implementationVersionName = implementationVersionName
#if canImport(Network)
        self.tlsConfiguration = nil
#endif
        self.userIdentity = userIdentity
    }

#if canImport(Network)
    /// Creates a verification configuration with an exact TLS transport policy.
    public init(
        callingAETitle: AETitle,
        calledAETitle: AETitle,
        timeout: TimeInterval = 30,
        maxPDUSize: UInt32 = defaultMaxPDUSize,
        implementationClassUID: String = defaultImplementationClassUID,
        implementationVersionName: String? = defaultImplementationVersionName,
        tlsConfiguration: TLSConfiguration?,
        userIdentity: UserIdentity? = nil
    ) {
        self.callingAETitle = callingAETitle
        self.calledAETitle = calledAETitle
        self.timeout = timeout
        self.maxPDUSize = maxPDUSize
        self.implementationClassUID = implementationClassUID
        self.implementationVersionName = implementationVersionName
        self.tlsConfiguration = tlsConfiguration
        self.userIdentity = userIdentity
    }

    /// Builds the exact association configuration used by verification operations.
    func associationConfiguration(host: String, port: UInt16) -> AssociationConfiguration {
        AssociationConfiguration(
            callingAETitle: callingAETitle,
            calledAETitle: calledAETitle,
            host: host,
            port: port,
            maxPDUSize: maxPDUSize,
            implementationClassUID: implementationClassUID,
            implementationVersionName: implementationVersionName,
            timeout: timeout,
            tlsConfiguration: tlsConfiguration,
            userIdentity: userIdentity
        )
    }
#endif
}

#if canImport(Network)

// MARK: - DICOM Verification Service

/// DICOM Verification Service (C-ECHO SCU)
///
/// Implements the DICOM Verification Service Class as a Service Class User (SCU).
/// This is the simplest DICOM network operation and is used to test connectivity
/// with a remote DICOM Service Class Provider (SCP).
///
/// Reference: PS3.4 Annex A - Verification Service Class
/// Reference: PS3.7 Section 9.1.5 - C-ECHO Service
///
/// ## Usage
///
/// ```swift
/// // Simple verification
/// let success = try await DICOMVerificationService.verify(
///     host: "pacs.hospital.com",
///     port: 11112,
///     callingAE: "MY_SCU",
///     calledAE: "PACS"
/// )
///
/// // Verification with detailed result
/// let result = try await DICOMVerificationService.echo(
///     host: "pacs.hospital.com",
///     port: 11112,
///     callingAE: "MY_SCU",
///     calledAE: "PACS",
///     timeout: 10
/// )
/// print("Round-trip time: \(result.roundTripTime)s")
/// ```
public enum DICOMVerificationService {

    /// Performs transport and A-ASSOCIATE negotiation without sending C-ECHO.
    ///
    /// DICOM association negotiation requires at least one presentation context,
    /// so this diagnostic proposes the Verification SOP Class. Once the association
    /// is accepted it is immediately released; no DIMSE command is transmitted.
    public static func diagnoseAssociation(
        host: String,
        port: UInt16 = dicomDefaultPort,
        callingAE: String,
        calledAE: String,
        timeout: TimeInterval = 30,
        tlsConfiguration: TLSConfiguration? = nil,
        userIdentity: UserIdentity? = nil
    ) async throws -> AssociationDiagnosticResult {
        try await diagnoseAssociation(
            host: host,
            port: port,
            configuration: VerificationConfiguration(
                callingAETitle: try AETitle(callingAE),
                calledAETitle: try AETitle(calledAE),
                timeout: timeout,
                tlsConfiguration: tlsConfiguration,
                userIdentity: userIdentity
            )
        )
    }

    /// Performs association-only negotiation with full configuration control.
    ///
    /// This method never sends a C-ECHO request. A thrown error represents a
    /// transport, TLS, association, identity, or presentation-context failure.
    public static func diagnoseAssociation(
        host: String,
        port: UInt16 = dicomDefaultPort,
        configuration: VerificationConfiguration
    ) async throws -> AssociationDiagnosticResult {
        let startTime = Date()
        let association = Association(
            configuration: configuration.associationConfiguration(host: host, port: port)
        )
        let presentationContext = try PresentationContext(
            id: 1,
            abstractSyntax: verificationSOPClassUID,
            transferSyntaxes: [
                explicitVRLittleEndianTransferSyntaxUID,
                implicitVRLittleEndianTransferSyntaxUID
            ]
        )

        do {
            let negotiated = try await association.request(presentationContexts: [presentationContext])
            let roundTripTime = Date().timeIntervalSince(startTime)
            try await association.release()

            return AssociationDiagnosticResult(
                associationRoundTripTime: roundTripTime,
                remoteAETitle: configuration.calledAETitle.value,
                acceptedPresentationContexts: negotiated.acceptedPresentationContexts,
                maxPDUSize: negotiated.maxPDUSize,
                remoteImplementationClassUID: negotiated.remoteImplementationClassUID,
                remoteImplementationVersionName: negotiated.remoteImplementationVersionName,
                userIdentityServerResponse: negotiated.userIdentityServerResponse,
                usedTLS: configuration.tlsConfiguration != nil
            )
        } catch {
            try? await association.abort()
            throw error
        }
    }
    
    /// Verifies connectivity with a remote DICOM SCP using C-ECHO
    ///
    /// This is a convenience method that returns a simple boolean result.
    ///
    /// - Parameters:
    ///   - host: The remote host address (IP or hostname)
    ///   - port: The remote port number (default: 104)
    ///   - callingAE: The local Application Entity title
    ///   - calledAE: The remote Application Entity title
    ///   - timeout: Connection timeout in seconds (default: 30)
    /// - Returns: `true` if verification succeeded, `false` otherwise
    /// - Throws: `DICOMNetworkError` for connection or protocol errors
    public static func verify(
        host: String,
        port: UInt16 = dicomDefaultPort,
        callingAE: String,
        calledAE: String,
        timeout: TimeInterval = 30
    ) async throws -> Bool {
        let callingAETitle = try AETitle(callingAE)
        let calledAETitle = try AETitle(calledAE)
        
        let result = try await echo(
            host: host,
            port: port,
            configuration: VerificationConfiguration(
                callingAETitle: callingAETitle,
                calledAETitle: calledAETitle,
                timeout: timeout
            )
        )
        
        return result.success
    }
    
    /// Performs a C-ECHO operation and returns detailed results
    ///
    /// - Parameters:
    ///   - host: The remote host address (IP or hostname)
    ///   - port: The remote port number (default: 104)
    ///   - callingAE: The local Application Entity title
    ///   - calledAE: The remote Application Entity title
    ///   - timeout: Connection timeout in seconds (default: 30)
    /// - Returns: A `VerificationResult` with detailed information
    /// - Throws: `DICOMNetworkError` for connection or protocol errors
    public static func echo(
        host: String,
        port: UInt16 = dicomDefaultPort,
        callingAE: String,
        calledAE: String,
        timeout: TimeInterval = 30
    ) async throws -> VerificationResult {
        try await echo(
            host: host,
            port: port,
            callingAE: callingAE,
            calledAE: calledAE,
            timeout: timeout,
            probe: nil
        )
    }

    /// Performs a C-ECHO operation with an optional SOP Class / Transfer Syntax
    /// presentation context probe and returns detailed results.
    ///
    /// - Parameters:
    ///   - host: The remote host address (IP or hostname)
    ///   - port: The remote port number (default: 104)
    ///   - callingAE: The local Application Entity title
    ///   - calledAE: The remote Application Entity title
    ///   - timeout: Connection timeout in seconds (default: 30)
    ///   - probe: Optional SOP Class / Transfer Syntax presentation context probe
    /// - Returns: A `VerificationResult` with detailed information and optional `probeResult`
    /// - Throws: `DICOMNetworkError` for connection or protocol errors
    public static func echo(
        host: String,
        port: UInt16 = dicomDefaultPort,
        callingAE: String,
        calledAE: String,
        timeout: TimeInterval = 30,
        probe: PresentationContextProbe?
    ) async throws -> VerificationResult {
        let callingAETitle = try AETitle(callingAE)
        let calledAETitle = try AETitle(calledAE)
        
        return try await echo(
            host: host,
            port: port,
            configuration: VerificationConfiguration(
                callingAETitle: callingAETitle,
                calledAETitle: calledAETitle,
                timeout: timeout
            ),
            probe: probe
        )
    }
    
    /// Performs a C-ECHO operation with full configuration
    ///
    /// - Parameters:
    ///   - host: The remote host address (IP or hostname)
    ///   - port: The remote port number (default: 104)
    ///   - configuration: The verification configuration
    /// - Returns: A `VerificationResult` with detailed information
    /// - Throws: `DICOMNetworkError` for connection or protocol errors
    public static func echo(
        host: String,
        port: UInt16 = dicomDefaultPort,
        configuration: VerificationConfiguration
    ) async throws -> VerificationResult {
        try await echo(
            host: host,
            port: port,
            configuration: configuration,
            probe: nil
        )
    }

    /// Performs a C-ECHO operation with full configuration and an optional
    /// SOP Class / Transfer Syntax presentation context probe.
    ///
    /// - Parameters:
    ///   - host: The remote host address (IP or hostname)
    ///   - port: The remote port number (default: 104)
    ///   - configuration: The verification configuration
    ///   - probe: Optional SOP Class / Transfer Syntax presentation context probe
    /// - Returns: A `VerificationResult` with detailed information and optional `probeResult`
    /// - Throws: `DICOMNetworkError` for connection or protocol errors
    public static func echo(
        host: String,
        port: UInt16 = dicomDefaultPort,
        configuration: VerificationConfiguration,
        probe: PresentationContextProbe?
    ) async throws -> VerificationResult {
        let startTime = Date()
        
        // Create association configuration
        let associationConfig = configuration.associationConfiguration(host: host, port: port)
        
        // Create association
        let association = Association(configuration: associationConfig)
        
        // Create presentation context for Verification SOP Class (always PC ID 1)
        let verificationContext = try PresentationContext(
            id: 1,
            abstractSyntax: verificationSOPClassUID,
            transferSyntaxes: [
                explicitVRLittleEndianTransferSyntaxUID,
                implicitVRLittleEndianTransferSyntaxUID
            ]
        )

        var proposedContexts: [PresentationContext] = [verificationContext]
        let probePairs = try probe?.buildPresentationContexts() ?? []
        proposedContexts.append(contentsOf: probePairs.map(\.context))
        
        do {
            // Establish association
            let negotiated = try await association.request(presentationContexts: proposedContexts)
            
            // Verify that the Verification SOP Class was accepted
            guard negotiated.isContextAccepted(1) else {
                try await association.abort()
                throw DICOMNetworkError.sopClassNotSupported(verificationSOPClassUID)
            }

            let probeResult = probe?.evaluate(
                proposedPairs: probePairs,
                acceptedContexts: negotiated.acceptedPresentationContexts
            )
            
            // Send C-ECHO request
            let response = try await performCEcho(
                association: association,
                presentationContextID: 1,
                maxPDUSize: negotiated.maxPDUSize,
                timeout: configuration.timeout
            )
            
            // Release association gracefully
            try await association.release()
            
            let endTime = Date()
            let roundTripTime = endTime.timeIntervalSince(startTime)
            
            return VerificationResult(
                success: response.status.isSuccess,
                status: response.status,
                roundTripTime: roundTripTime,
                remoteAETitle: configuration.calledAETitle.value,
                probeResult: probeResult
            )
            
        } catch {
            // Attempt to abort the association on error
            try? await association.abort()
            throw error
        }
    }
    
    /// Performs the C-ECHO request/response exchange
    ///
    /// - Parameters:
    ///   - association: The established association
    ///   - presentationContextID: The accepted presentation context ID
    ///   - maxPDUSize: The negotiated maximum PDU size
    /// - Returns: The C-ECHO response
    /// - Throws: `DICOMNetworkError` for protocol errors
    private static func performCEcho(
        association: Association,
        presentationContextID: UInt8,
        maxPDUSize: UInt32,
        timeout: TimeInterval
    ) async throws -> CEchoResponse {
        // Create C-ECHO request
        let request = CEchoRequest(
            messageID: 1,
            affectedSOPClassUID: verificationSOPClassUID,
            presentationContextID: presentationContextID
        )
        
        // Fragment and send the command
        let fragmenter = MessageFragmenter(maxPDUSize: maxPDUSize)
        let pdus = fragmenter.fragmentMessage(
            commandSet: request.commandSet,
            dataSet: nil,
            presentationContextID: presentationContextID
        )
        
        // Send all PDUs
        for pdu in pdus {
            for pdv in pdu.presentationDataValues {
                try await association.send(pdv: pdv)
            }
        }
        
        // Receive response
        let assembler = MessageAssembler(
            maxCommandBytes: association.configuration.maxCommandBytes,
            maxDataSetBytes: association.configuration.maxDataSetBytes
        )
        
        while true {
            let responsePDU = try await association.receive(timeout: timeout)
            
            if let message = try assembler.addPDVs(from: responsePDU) {
                guard let echoResponse = message.asCEchoResponse() else {
                    throw DICOMNetworkError.decodingFailed(
                        "Expected C-ECHO-RSP, got \(message.command?.description ?? "unknown")"
                    )
                }
                return echoResponse
            }
        }
    }
}

#endif
