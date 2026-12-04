import Foundation
import DICOMCore
import DICOMDictionary

// MARK: - Storage SCP Configuration

/// Configuration for the DICOM Storage SCP (Service Class Provider)
///
/// Defines the settings for a Storage SCP that can receive DICOM files from remote sources.
///
/// Reference: PS3.4 Annex B - Storage Service Class
public struct StorageSCPConfiguration: Sendable, Hashable {
    /// The local Application Entity title
    public let aeTitle: AETitle
    
    /// The port to listen on
    public let port: UInt16
    
    /// Maximum PDU size to accept
    public let maxPDUSize: UInt32
    
    /// Implementation Class UID for this DICOM implementation
    public let implementationClassUID: String
    
    /// Implementation Version Name (optional)
    public let implementationVersionName: String?
    
    /// Maximum number of concurrent associations
    public let maxConcurrentAssociations: Int
    
    /// Accepted SOP Classes for storage
    /// If nil, all common storage SOP Classes are accepted
    public let acceptedSOPClasses: Set<String>?
    
    /// Accepted Transfer Syntaxes
    /// If nil, common transfer syntaxes are accepted
    public let acceptedTransferSyntaxes: Set<String>?
    
    /// Calling AE Title whitelist
    /// If nil, all calling AE titles are accepted
    public let callingAEWhitelist: Set<String>?
    
    /// Calling AE Title blacklist
    /// Takes precedence over whitelist
    public let callingAEBlacklist: Set<String>?

    /// Optional local host / IP address to bind the listener to (e.g. `"127.0.0.1"` for loopback-only).
    /// When `nil`, binds on all interfaces.
    public let bindHost: String?

    #if canImport(Network)
    /// Optional TLS configuration for DICOM over TLS on the Storage SCP listener.
    public let tlsConfiguration: TLSConfiguration?
    #endif

    /// Cumulative byte ceiling for incoming DIMSE command sets (default: 64 KiB).
    public let maxCommandBytes: Int

    /// Cumulative byte ceiling for incoming DIMSE data sets (default: 512 MiB).
    public let maxDataSetBytes: Int

    /// Whether this SCP also accepts Storage Commitment Push Model (`1.2.840.10008.1.20.1`)
    /// `N-EVENT-REPORT-RQ` notifications on the same listener port (PS3.4 J.3.3).
    public let acceptStorageCommitmentEvents: Bool

    /// Optional per-PDU idle timeout in seconds for established associations (`nil` = no idle timeout).
    public let idleTimeout: TimeInterval?

    /// Optional total association lifetime ceiling in seconds (`nil` = unbounded lifetime).
    public let maxAssociationLifetime: TimeInterval?

    /// When `true` and `acceptedSOPClasses` is `nil`, accepts any standard Storage SOP Class
    /// matching prefix `1.2.840.10008.5.1.4.1.1.` in addition to ``commonStorageSOPClasses``.
    public let acceptAllStorageSOPClassesByPrefix: Bool
    
    /// Default Implementation Class UID for DICOMKit SCP
    public static let defaultImplementationClassUID = DICOMNetworkImplementation.classUID
    
    /// Default Implementation Version Name for DICOMKit SCP
    public static let defaultImplementationVersionName = "DICOMKIT_SCP"
    
    /// Common Storage SOP Classes accepted by default.
    ///
    /// Sourced from the package-wide canonical registry
    /// (`StorageSOPClass.allUIDs` in `DICOMDictionary`) so the set of objects
    /// this SCP will receive over C-STORE / C-MOVE always matches what the
    /// C-GET SCU proposes — see ``StorageSOPClass``. The Verification SOP Class
    /// is added so the same endpoint also answers C-ECHO.
    public static let commonStorageSOPClasses: Set<String> =
        StorageSOPClass.allUIDSet.union([verificationSOPClassUID])
    
    /// Common Transfer Syntaxes accepted by default
    public static let commonTransferSyntaxes: Set<String> = [
        // Implicit VR Little Endian
        "1.2.840.10008.1.2",
        // Explicit VR Little Endian
        "1.2.840.10008.1.2.1",
        // Explicit VR Big Endian (Retired)
        "1.2.840.10008.1.2.2",
        // Deflated Explicit VR Little Endian
        "1.2.840.10008.1.2.1.99",
        // JPEG Baseline (Process 1)
        "1.2.840.10008.1.2.4.50",
        // JPEG Extended (Process 2 & 4)
        "1.2.840.10008.1.2.4.51",
        // JPEG Lossless (Process 14)
        "1.2.840.10008.1.2.4.57",
        // JPEG Lossless SV1 (Process 14, Selection Value 1)
        "1.2.840.10008.1.2.4.70",
        // JPEG 2000 Lossless
        "1.2.840.10008.1.2.4.90",
        // JPEG 2000 Lossy
        "1.2.840.10008.1.2.4.91",
        // JPEG 2000 Part 2 Lossless
        "1.2.840.10008.1.2.4.92",
        // JPEG 2000 Part 2 Lossy
        "1.2.840.10008.1.2.4.93",
        // HTJ2K Lossless
        "1.2.840.10008.1.2.4.201",
        // HTJ2K RPCL Lossless
        "1.2.840.10008.1.2.4.202",
        // HTJ2K Lossy
        "1.2.840.10008.1.2.4.203",
        // RLE Lossless
        "1.2.840.10008.1.2.5"
    ]
    
    /// Creates a Storage SCP configuration
    ///
    /// - Parameters:
    ///   - aeTitle: The local AE title
    ///   - port: The port to listen on (default: 11112)
    ///   - maxPDUSize: Maximum PDU size (default: 64 KB (`defaultMaxPDUSize`))
    ///   - implementationClassUID: Implementation Class UID
    ///   - implementationVersionName: Implementation Version Name
    ///   - maxConcurrentAssociations: Maximum concurrent associations (default: 10)
    ///   - acceptedSOPClasses: Accepted SOP Classes (nil for common classes)
    ///   - acceptedTransferSyntaxes: Accepted Transfer Syntaxes (nil for common syntaxes)
    ///   - callingAEWhitelist: Whitelist of calling AE titles
    ///   - callingAEBlacklist: Blacklist of calling AE titles
    public init(
        aeTitle: AETitle,
        port: UInt16 = dicomAlternativePort,
        maxPDUSize: UInt32 = defaultMaxPDUSize,
        implementationClassUID: String = defaultImplementationClassUID,
        implementationVersionName: String? = defaultImplementationVersionName,
        maxConcurrentAssociations: Int = 10,
        acceptedSOPClasses: Set<String>? = nil,
        acceptedTransferSyntaxes: Set<String>? = nil,
        callingAEWhitelist: Set<String>? = nil,
        callingAEBlacklist: Set<String>? = nil,
        bindHost: String? = nil,
        maxCommandBytes: Int = 64 * 1024,
        maxDataSetBytes: Int = 512 * 1024 * 1024,
        acceptStorageCommitmentEvents: Bool = false,
        idleTimeout: TimeInterval? = nil,
        maxAssociationLifetime: TimeInterval? = nil,
        acceptAllStorageSOPClassesByPrefix: Bool = false
    ) {
        self.aeTitle = aeTitle
        self.port = port
        self.maxPDUSize = maxPDUSize
        self.implementationClassUID = implementationClassUID
        self.implementationVersionName = implementationVersionName
        self.maxConcurrentAssociations = max(1, maxConcurrentAssociations)
        self.acceptedSOPClasses = acceptedSOPClasses
        self.acceptedTransferSyntaxes = acceptedTransferSyntaxes
        self.callingAEWhitelist = callingAEWhitelist
        self.callingAEBlacklist = callingAEBlacklist
        self.bindHost = bindHost
        #if canImport(Network)
        self.tlsConfiguration = nil
        #endif
        self.maxCommandBytes = max(1024, maxCommandBytes)
        self.maxDataSetBytes = max(1024, maxDataSetBytes)
        self.acceptStorageCommitmentEvents = acceptStorageCommitmentEvents
        self.idleTimeout = idleTimeout
        self.maxAssociationLifetime = maxAssociationLifetime
        self.acceptAllStorageSOPClassesByPrefix = acceptAllStorageSOPClassesByPrefix
    }

    #if canImport(Network)
    public init(
        aeTitle: AETitle,
        port: UInt16 = dicomAlternativePort,
        maxPDUSize: UInt32 = defaultMaxPDUSize,
        implementationClassUID: String = defaultImplementationClassUID,
        implementationVersionName: String? = defaultImplementationVersionName,
        maxConcurrentAssociations: Int = 10,
        acceptedSOPClasses: Set<String>? = nil,
        acceptedTransferSyntaxes: Set<String>? = nil,
        callingAEWhitelist: Set<String>? = nil,
        callingAEBlacklist: Set<String>? = nil,
        bindHost: String? = nil,
        tlsConfiguration: TLSConfiguration?,
        maxCommandBytes: Int = 64 * 1024,
        maxDataSetBytes: Int = 512 * 1024 * 1024,
        acceptStorageCommitmentEvents: Bool = false,
        idleTimeout: TimeInterval? = nil,
        maxAssociationLifetime: TimeInterval? = nil,
        acceptAllStorageSOPClassesByPrefix: Bool = false
    ) {
        self.aeTitle = aeTitle
        self.port = port
        self.maxPDUSize = maxPDUSize
        self.implementationClassUID = implementationClassUID
        self.implementationVersionName = implementationVersionName
        self.maxConcurrentAssociations = max(1, maxConcurrentAssociations)
        self.acceptedSOPClasses = acceptedSOPClasses
        self.acceptedTransferSyntaxes = acceptedTransferSyntaxes
        self.callingAEWhitelist = callingAEWhitelist
        self.callingAEBlacklist = callingAEBlacklist
        self.bindHost = bindHost
        self.tlsConfiguration = tlsConfiguration
        self.maxCommandBytes = max(1024, maxCommandBytes)
        self.maxDataSetBytes = max(1024, maxDataSetBytes)
        self.acceptStorageCommitmentEvents = acceptStorageCommitmentEvents
        self.idleTimeout = idleTimeout
        self.maxAssociationLifetime = maxAssociationLifetime
        self.acceptAllStorageSOPClassesByPrefix = acceptAllStorageSOPClassesByPrefix
    }
    #endif
    
    /// Gets the effective set of accepted SOP Classes
    public var effectiveSOPClasses: Set<String> {
        var classes = acceptedSOPClasses ?? Self.commonStorageSOPClasses
        if acceptStorageCommitmentEvents {
            classes.insert(storageCommitmentPushModelSOPClassUID)
        }
        return classes
    }
    
    /// Gets the effective set of accepted Transfer Syntaxes
    public var effectiveTransferSyntaxes: Set<String> {
        acceptedTransferSyntaxes ?? Self.commonTransferSyntaxes
    }
    
    /// Checks if a calling AE title is allowed
    ///
    /// - Parameter callingAE: The calling AE title to check
    /// - Returns: True if the calling AE is allowed
    public func isCallingAEAllowed(_ callingAE: String) -> Bool {
        // Blacklist takes precedence
        if let blacklist = callingAEBlacklist, blacklist.contains(callingAE) {
            return false
        }
        
        // If whitelist exists, calling AE must be in it
        if let whitelist = callingAEWhitelist {
            return whitelist.contains(callingAE)
        }
        
        // No whitelist means all are allowed
        return true
    }
}

// MARK: - Received File

/// Information about a received DICOM file
///
/// Contains details about a DICOM instance received via C-STORE.
public struct ReceivedFile: Sendable {
    /// The SOP Class UID of the received instance
    public let sopClassUID: String
    
    /// The SOP Instance UID of the received instance
    public let sopInstanceUID: String
    
    /// The raw data set bytes
    public let dataSetData: Data
    
    /// The transfer syntax used for encoding
    public let transferSyntaxUID: String
    
    /// The calling AE title that sent the file
    public let callingAETitle: String
    
    /// The timestamp when the file was received
    public let timestamp: Date
    
    /// The file path if stored to disk (nil if not stored)
    public var filePath: URL?

    /// Optional Move Originator Application Entity Title `(0000,1030)` from C-STORE-RQ
    public let moveOriginatorAETitle: String?

    /// Optional Move Originator Message ID `(0000,1031)` from C-STORE-RQ
    public let moveOriginatorMessageID: UInt16?

    /// Remote peer endpoint description (host/address)
    public let remotePeer: String
    
    /// Creates a received file record
    public init(
        sopClassUID: String,
        sopInstanceUID: String,
        dataSetData: Data,
        transferSyntaxUID: String,
        callingAETitle: String,
        timestamp: Date = Date(),
        filePath: URL? = nil,
        moveOriginatorAETitle: String? = nil,
        moveOriginatorMessageID: UInt16? = nil,
        remotePeer: String = ""
    ) {
        self.sopClassUID = sopClassUID
        self.sopInstanceUID = sopInstanceUID
        self.dataSetData = dataSetData
        self.transferSyntaxUID = transferSyntaxUID
        self.callingAETitle = callingAETitle
        self.timestamp = timestamp
        self.filePath = filePath
        self.moveOriginatorAETitle = moveOriginatorAETitle
        self.moveOriginatorMessageID = moveOriginatorMessageID
        self.remotePeer = remotePeer
    }
    
    /// The size of the received data in bytes
    public var dataSize: Int {
        dataSetData.count
    }
}

extension ReceivedFile: CustomStringConvertible {
    public var description: String {
        let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(dataSize), countStyle: .file)
        return "ReceivedFile(sop=\(sopInstanceUID), class=\(sopClassUID), size=\(sizeStr), from=\(callingAETitle))"
    }
}

/// Error thrown by ``StorageDelegate`` handlers to return a specific PS3.7/PS3.4 DIMSE status code
/// in the `C-STORE-RSP` or `N-EVENT-REPORT-RSP` instead of the generic `0xC000`/`0x0110` failure status.
public struct StorageSCPStatusError: Error, LocalizedError, Sendable, Hashable {
    public let status: DIMSEStatus
    public let message: String

    public init(status: DIMSEStatus, message: String = "") {
        self.status = status
        self.message = message
    }

    public var errorDescription: String? {
        message.isEmpty ? "Storage SCP failed with status \(status)" : message
    }
}

// MARK: - Storage Delegate Protocol

/// Protocol for handling received DICOM files
///
/// Implement this protocol to customize how received files are processed.
public protocol StorageDelegate: Sendable {
    /// Called when an association request is received
    ///
    /// - Parameter info: Information about the requesting association
    /// - Returns: True to accept the association, false to reject
    func shouldAcceptAssociation(from info: AssociationInfo) async -> Bool

    /// Optional PS3.8 Table 9-21 service-user rejection reason (`nil` = accept, `1` = no reason,
    /// `3` = calling-AE-title-not-recognized, `7` = called-AE-title-not-recognized).
    /// Defaults to delegating to ``shouldAcceptAssociation(from:)``.
    func associationRejectionReason(for info: AssociationInfo) async -> UInt8?
    
    /// Called before receiving a DICOM instance
    ///
    /// - Parameters:
    ///   - sopClassUID: The SOP Class UID of the incoming instance
    ///   - sopInstanceUID: The SOP Instance UID of the incoming instance
    /// - Returns: True to accept the instance, false to reject
    func willReceive(sopClassUID: String, sopInstanceUID: String) async -> Bool
    
    /// Called when a DICOM instance has been received
    ///
    /// - Parameter file: The received file information
    /// - Throws: Error if processing fails
    func didReceive(file: ReceivedFile) async throws
    
    /// Called when receiving a file fails
    ///
    /// - Parameters:
    ///   - error: The error that occurred
    ///   - sopInstanceUID: The SOP Instance UID (if known)
    func didFail(error: Error, for sopInstanceUID: String?) async

    /// Called when a Storage Commitment Push Model `N-EVENT-REPORT-RQ` arrives on this SCP
    /// (requires `StorageSCPConfiguration.acceptStorageCommitmentEvents == true`).
    func didReceiveStorageCommitmentEvent(
        eventTypeID: UInt16,
        dataSetData: Data,
        transferSyntaxUID: String,
        callingAETitle: String
    ) async throws
}

/// Default implementation of StorageDelegate
extension StorageDelegate {
    public func shouldAcceptAssociation(from info: AssociationInfo) async -> Bool {
        true
    }

    public func associationRejectionReason(for info: AssociationInfo) async -> UInt8? {
        await shouldAcceptAssociation(from: info) ? nil : 1
    }
    
    public func willReceive(sopClassUID: String, sopInstanceUID: String) async -> Bool {
        true
    }
    
    public func didFail(error: Error, for sopInstanceUID: String?) async {
        // Default: do nothing
    }

    public func didReceiveStorageCommitmentEvent(
        eventTypeID: UInt16,
        dataSetData: Data,
        transferSyntaxUID: String,
        callingAETitle: String
    ) async throws {
        // Default: accept notification without extra action
    }
}

// MARK: - Association Info

/// Information about an incoming association
public struct AssociationInfo: Sendable {
    /// The calling AE title
    public let callingAETitle: String
    
    /// The called AE title (should match our AE)
    public let calledAETitle: String
    
    /// The remote host address
    public let remoteHost: String
    
    /// The remote port
    public let remotePort: UInt16
    
    /// The proposed SOP Classes
    public let proposedSOPClasses: [String]
    
    /// The proposed Transfer Syntaxes
    public let proposedTransferSyntaxes: [String]
    
    /// Creates association info
    public init(
        callingAETitle: String,
        calledAETitle: String,
        remoteHost: String,
        remotePort: UInt16,
        proposedSOPClasses: [String],
        proposedTransferSyntaxes: [String]
    ) {
        self.callingAETitle = callingAETitle
        self.calledAETitle = calledAETitle
        self.remoteHost = remoteHost
        self.remotePort = remotePort
        self.proposedSOPClasses = proposedSOPClasses
        self.proposedTransferSyntaxes = proposedTransferSyntaxes
    }
}

// MARK: - Storage Event

/// Events emitted by the Storage SCP
public enum StorageServerEvent: Sendable {
    /// Server started listening
    case started(port: UInt16)
    
    /// Server stopped
    case stopped
    
    /// A new association was established
    case associationEstablished(AssociationInfo)
    
    /// An association was released
    case associationReleased(callingAE: String)
    
    /// An association was rejected
    case associationRejected(callingAE: String, reason: String)
    
    /// A file was received
    case fileReceived(ReceivedFile)
    
    /// An error occurred
    case error(Error)
}

// MARK: - Default Storage Handler

/// Default storage handler that stores files to disk
public actor DefaultStorageHandler: StorageDelegate {
    /// The directory to store received files
    public let storageDirectory: URL
    
    /// Whether to organize files by patient/study/series
    public let organizeByHierarchy: Bool
    
    /// Creates a default storage handler
    ///
    /// - Parameters:
    ///   - storageDirectory: Directory to store files
    ///   - organizeByHierarchy: Whether to organize by Patient/Study/Series hierarchy
    public init(storageDirectory: URL, organizeByHierarchy: Bool = false) {
        self.storageDirectory = storageDirectory
        self.organizeByHierarchy = organizeByHierarchy
    }
    
    public func shouldAcceptAssociation(from info: AssociationInfo) async -> Bool {
        true
    }

    public func associationRejectionReason(for info: AssociationInfo) async -> UInt8? {
        await shouldAcceptAssociation(from: info) ? nil : 1
    }
    
    public func willReceive(sopClassUID: String, sopInstanceUID: String) async -> Bool {
        true
    }
    
    public func didReceive(file: ReceivedFile) async throws {
        // Create filename from SOP Instance UID
        let filename = "\(file.sopInstanceUID).dcm"
        let fileURL = storageDirectory.appendingPathComponent(filename)
        
        // Ensure directory exists
        try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        
        // Write the file
        try file.dataSetData.write(to: fileURL)
    }
    
    public func didFail(error: Error, for sopInstanceUID: String?) async {
        // Log the error
    }
}

#if canImport(Network)
import Network
// NEMA-verified: 2026a, checked 2026-09-28 — A-ASSOCIATE-RJ reasons per PS3.8 2026a Table 9-21, Protocol-version bit 0 per Table 9-11, maximum length per Annex D.1; C-STORE/C-ECHO responses per PS3.7 Tables 9.3-2/9.3-13 and PS3.4 Table B.2-1; unsupported operations answered 0211H (PS3.7 Annex C)

// MARK: - DICOM Storage Server

/// DICOM Storage Server (SCP)
///
/// Implements the DICOM Storage Service Class as a Service Class Provider (SCP).
/// This enables receiving DICOM files from remote Service Class Users (SCUs)
/// such as modalities, workstations, or PACS systems.
///
/// Reference: PS3.4 Annex B - Storage Service Class
/// Reference: PS3.7 Section 9.1.1 - C-STORE SCP behavior
///
/// ## Usage
///
/// ```swift
/// // Create configuration
/// let config = StorageSCPConfiguration(
///     aeTitle: try AETitle("MY_SCP"),
///     port: 11112
/// )
///
/// // Create handler
/// let handler = DefaultStorageHandler(storageDirectory: URL(fileURLWithPath: "/data/dicom"))
///
/// // Create and start server
/// let server = DICOMStorageServer(configuration: config, delegate: handler)
/// try await server.start()
///
/// // Listen for received files
/// for await event in server.events {
///     switch event {
///     case .fileReceived(let file):
///         print("Received: \(file.sopInstanceUID)")
///     case .error(let error):
///         print("Error: \(error)")
///     default:
///         break
///     }
/// }
///
/// // Stop server
/// await server.stop()
/// ```
/// A thread-safe one-shot guard used to ensure a continuation backed by an
/// `NWListener` state-update handler is resumed exactly once, even though
/// the handler may be invoked from Network framework's queue multiple times.
private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false

    /// Returns `true` the first time it's called, `false` on every call after.
    func trySet() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isSet { return false }
        isSet = true
        return true
    }
}

public actor DICOMStorageServer {
    
    /// Server configuration
    public let configuration: StorageSCPConfiguration
    
    /// Storage delegate for handling received files
    private let delegate: any StorageDelegate
    
    /// The network listener
    private var listener: NWListener?
    
    /// Active associations
    private var activeAssociations: [ObjectIdentifier: SCPAssociation] = [:]
    
    /// Event stream continuation
    private var eventContinuation: AsyncStream<StorageServerEvent>.Continuation?
    
    /// Whether the server is running
    public private(set) var isRunning: Bool = false

    /// Actual port the listener bound to (useful when `configuration.port == 0` ephemeral binding)
    public private(set) var boundPort: UInt16 = 0

    /// Whether accepting new incoming associations is currently paused
    public private(set) var isPaused: Bool = false

    /// How long `start()` waits for the listener to reach `.ready`/`.failed`
    /// before giving up on a listener stuck in `.waiting`.
    private static let listenerStartTimeout: TimeInterval = 10

    /// Creates a Storage SCP server
    ///
    /// - Parameters:
    ///   - configuration: Server configuration
    ///   - delegate: Storage delegate for handling received files
    public init(configuration: StorageSCPConfiguration, delegate: any StorageDelegate) {
        self.configuration = configuration
        self.delegate = delegate
    }
    
    /// Event stream for monitoring server activity
    public var events: AsyncStream<StorageServerEvent> {
        AsyncStream { continuation in
            self.eventContinuation = continuation
            continuation.onTermination = { @Sendable _ in
                Task { await self.handleStreamTermination() }
            }
        }
    }
    
    /// Starts the server
    ///
    /// - Throws: `DICOMNetworkError.connectionFailed` if server fails to start
    public func start() async throws {
        guard !isRunning else {
            throw DICOMNetworkError.invalidState("Server is already running")
        }
        
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let tlsOptions: NWProtocolTLS.Options?
        if let tlsConfig = configuration.tlsConfiguration {
            tlsOptions = try tlsConfig.makeNWProtocolTLSOptions()
        } else {
            tlsOptions = nil
        }
        let parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        parameters.allowLocalEndpointReuse = true

        let listener: NWListener
        if let host = configuration.bindHost, !host.isEmpty {
            let endpointPort: NWEndpoint.Port = configuration.port == 0
                ? .any
                : (NWEndpoint.Port(rawValue: configuration.port) ?? .any)
            parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: endpointPort)
            listener = try NWListener(using: parameters)
        } else if configuration.port == 0 {
            parameters.requiredLocalEndpoint = nil
            listener = try NWListener(using: parameters, on: .any)
        } else {
            parameters.requiredLocalEndpoint = nil
            guard let port = NWEndpoint.Port(rawValue: configuration.port) else {
                throw DICOMNetworkError.invalidPDU("Invalid port: \(configuration.port)")
            }
            listener = try NWListener(using: parameters, on: port)
        }
        self.listener = listener

        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            Task { await self.handleNewConnection(connection) }
        }

        // NWListener.start() is asynchronous: binding to the port (and thus
        // failures like EADDRINUSE) only surface later via the state-update
        // handler, not by throwing here. Wait for `.ready`/`.failed` before
        // reporting success, so callers never see a "started" event for a
        // listener that never actually bound the port.
        //
        // `.waiting` is deliberately NOT treated as terminal: Network.framework
        // uses it for transient conditions (e.g. the port not yet released from
        // a just-stopped listener) and will keep retrying on its own without
        // ever reaching `.ready` or `.failed`. Race the wait against a fixed
        // timeout so a listener stuck in `.waiting` fails the call instead of
        // hanging it forever.
        let resumed = LockedFlag()
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    try await withTaskCancellationHandler {
                        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                            listener.stateUpdateHandler = { state in
                                switch state {
                                case .ready:
                                    guard resumed.trySet() else { return }
                                    continuation.resume()
                                case .failed(let error):
                                    guard resumed.trySet() else { return }
                                    listener.cancel()
                                    continuation.resume(throwing: DICOMNetworkError.connectionFailed(error.localizedDescription))
                                case .cancelled:
                                    guard resumed.trySet() else { return }
                                    continuation.resume(throwing: CancellationError())
                                default:
                                    break
                                }
                            }
                            if Task.isCancelled {
                                listener.cancel()
                                if resumed.trySet() {
                                    continuation.resume(throwing: CancellationError())
                                }
                                return
                            }
                            if case .cancelled = listener.state {
                                if resumed.trySet() {
                                    continuation.resume(throwing: CancellationError())
                                }
                                return
                            }
                            listener.start(queue: .global(qos: .userInitiated))
                            if case .cancelled = listener.state {
                                if resumed.trySet() {
                                    continuation.resume(throwing: CancellationError())
                                }
                            }
                        }
                    } onCancel: {
                        listener.cancel()
                    }
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(Self.listenerStartTimeout))
                    throw DICOMNetworkError.timeout
                }
                try await group.next()
                group.cancelAll()
            }
        } catch {
            // Either branch could have won the race; make sure the listener
            // never lingers half-started (e.g. still `.waiting`) after start() throws.
            if resumed.trySet() {
                listener.cancel()
            }
            self.listener = nil
            throw error
        }

        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            Task { await self.handleListenerState(state) }
        }

        isRunning = true
        isPaused = false
        boundPort = listener.port?.rawValue ?? configuration.port

        eventContinuation?.yield(.started(port: boundPort))
    }

    /// Pauses accepting new incoming associations while allowing active associations to finish.
    public func pause() {
        isPaused = true
    }

    /// Resumes accepting new incoming associations after ``pause()`` or ``pauseAndDrain(timeout:)``.
    public func resume() {
        isPaused = false
    }

    /// Pauses new associations and waits up to `timeout` seconds for active associations to complete,
    /// aborting any remaining associations after the deadline.
    @discardableResult
    public func pauseAndDrain(timeout: TimeInterval = 5.0) async -> (drainedCleanly: Bool, abortedCount: Int) {
        isPaused = true
        let deadline = Date().addingTimeInterval(max(0.05, timeout))
        while !activeAssociations.isEmpty && !Task.isCancelled && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let remaining = activeAssociations.values
        let abortedCount = remaining.count
        for association in remaining {
            await association.abort()
        }
        activeAssociations.removeAll()
        return (abortedCount == 0, abortedCount)
    }
    
    /// Stops the server
    public func stop() async {
        guard isRunning else { return }
        
        if let listener = listener {
            // Wait for the listener to fully cancel so the port is released
            // before any subsequent restart attempt. Guard with LockedFlag and
            // check already-cancelled state so stop() can never hang or double-resume.
            let stopResumed = LockedFlag()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                listener.stateUpdateHandler = { state in
                    if case .cancelled = state {
                        guard stopResumed.trySet() else { return }
                        listener.stateUpdateHandler = nil
                        continuation.resume()
                    }
                }
                if case .cancelled = listener.state {
                    if stopResumed.trySet() {
                        listener.stateUpdateHandler = nil
                        continuation.resume()
                    }
                    return
                }
                listener.cancel()
                if case .cancelled = listener.state {
                    if stopResumed.trySet() {
                        listener.stateUpdateHandler = nil
                        continuation.resume()
                    }
                }
            }
        }
        listener = nil
        
        // Close all active associations
        for association in activeAssociations.values {
            await association.abort()
        }
        activeAssociations.removeAll()
        
        isRunning = false
        isPaused = false
        boundPort = 0
        eventContinuation?.yield(.stopped)
        eventContinuation?.finish()
    }
    
    /// Number of active associations
    public var activeAssociationCount: Int {
        activeAssociations.count
    }
    
    // MARK: - Private Methods
    
    private func handleStreamTermination() {
        eventContinuation = nil
    }
    
    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .failed(let error):
            // Clean up the failed listener so the port is released and
            // the server can be restarted on the same (or a different) port.
            listener?.cancel()
            listener = nil
            isRunning = false
            eventContinuation?.yield(.error(DICOMNetworkError.connectionFailed(error.localizedDescription)))
        case .cancelled:
            isRunning = false
        default:
            break
        }
    }
    
    private func handleNewConnection(_ connection: NWConnection) async {
        // Reject when paused or at maximum concurrent associations
        guard !isPaused, activeAssociations.count < configuration.maxConcurrentAssociations else {
            connection.cancel()
            return
        }
        
        // Create a new SCP association handler
        let association = SCPAssociation(
            connection: connection,
            configuration: configuration,
            delegate: delegate,
            eventHandler: { [weak self] event in
                await self?.handleAssociationEvent(event)
            },
            completionHandler: { [weak self] completedAssociation in
                await self?.removeAssociationAsync(completedAssociation)
            }
        )
        
        let id = ObjectIdentifier(association)
        activeAssociations[id] = association
        
        // Start handling the association
        await association.start()
    }
    
    private func handleAssociationEvent(_ event: StorageServerEvent) {
        eventContinuation?.yield(event)
    }
    
    nonisolated func removeAssociation(_ association: SCPAssociation) {
        Task {
            await self.removeAssociationAsync(association)
        }
    }
    
    private func removeAssociationAsync(_ association: SCPAssociation) {
        let id = ObjectIdentifier(association)
        activeAssociations.removeValue(forKey: id)
    }
}

// MARK: - SCP Association Handler

/// Handles a single SCP association
actor SCPAssociation {
    /// The network connection
    private let connection: NWConnection
    
    /// Server configuration
    private let configuration: StorageSCPConfiguration
    
    /// Storage delegate
    private let delegate: any StorageDelegate
    
    /// Event handler callback
    private let eventHandler: @Sendable (StorageServerEvent) async -> Void
    
    /// Completion handler called when association ends
    private let completionHandler: @Sendable (SCPAssociation) async -> Void
    
    /// Negotiated presentation contexts (context ID -> transfer syntax)
    private var acceptedContexts: [UInt8: (abstractSyntax: String, transferSyntax: String)] = [:]
    
    /// Calling AE title
    private var callingAETitle: String = ""
    
    /// Maximum PDU size for sending
    private var maxPDUSize: UInt32 = defaultMaxPDUSize
    
    /// Message assembler (enforces configured command & data set cumulative byte limits)
    private let messageAssembler: MessageAssembler
    
    /// Whether the association is established
    private var isEstablished: Bool = false

    /// Monotonic start instant for enforcing `configuration.maxAssociationLifetime`
    private let associationStart: ContinuousClock.Instant = .now

    /// 64 KiB read-ahead buffer so 6-byte PDU headers and P-DATA-TF fragments drain cleanly in coalesced syscalls
    private var readBuffer: Data = Data()
    private var readCursor: Int = 0
    
    /// Creates an SCP association handler
    init(
        connection: NWConnection,
        configuration: StorageSCPConfiguration,
        delegate: any StorageDelegate,
        eventHandler: @escaping @Sendable (StorageServerEvent) async -> Void,
        completionHandler: @escaping @Sendable (SCPAssociation) async -> Void
    ) {
        self.connection = connection
        self.configuration = configuration
        self.delegate = delegate
        self.eventHandler = eventHandler
        self.completionHandler = completionHandler
        self.messageAssembler = MessageAssembler(
            maxCommandBytes: configuration.maxCommandBytes,
            maxDataSetBytes: configuration.maxDataSetBytes
        )
    }
    
    /// Starts handling the association
    func start() async {
        // Install stateUpdateHandler BEFORE starting the connection so an immediate
        // loopback `.ready` transition can never be missed and hang the continuation.
        let resumed = LockedFlag()
        await withCheckedContinuation { continuation in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready, .failed, .cancelled:
                    guard resumed.trySet() else { return }
                    continuation.resume()
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
        
        // Reset state handler
        connection.stateUpdateHandler = nil
        
        guard connection.state == .ready else {
            await completionHandler(self)
            return
        }
        
        // Process the association
        do {
            try await handleAssociation()
        } catch {
            await eventHandler(.error(error))
        }
        
        // Notify server that this association is complete
        await completionHandler(self)
    }
    
    /// Aborts the association
    func abort() async {
        let abortPDU = AbortPDU(source: .serviceProvider, reason: AbortReason.notSpecified.rawValue)
        try? await send(pdu: abortPDU)
        connection.cancel()
    }
    
    // MARK: - Private Methods
    
    private func handleAssociation() async throws {
        // Wait for A-ASSOCIATE-RQ
        let requestPDU = try await receivePDU()
        
        guard let associateRequest = requestPDU as? AssociateRequestPDU else {
            // Send abort - unexpected PDU
            try await sendAbort(reason: .unexpectedPDU)
            return
        }
        
        callingAETitle = associateRequest.callingAETitle.value
        
        // PS3.8 Table 9-11: only bit 0 of Protocol-version is tested; reject
        // with source 2 (ACSE), reason 2 (protocol-version-not-supported)
        guard associateRequest.isProtocolVersionSupported else {
            try await sendAssociateReject(
                result: .rejectedPermanent,
                source: .serviceProviderACSE,
                reason: 2 // Protocol version not supported
            )
            await eventHandler(.associationRejected(callingAE: callingAETitle, reason: "Protocol version not supported"))
            return
        }
        
        // Check if calling AE is allowed
        guard configuration.isCallingAEAllowed(callingAETitle) else {
            try await sendAssociateReject(
                result: .rejectedPermanent,
                source: .serviceUser,
                reason: 3 // PS3.8 Table 9-21: calling-AE-title-not-recognized
            )
            await eventHandler(.associationRejected(callingAE: callingAETitle, reason: "Calling AE not allowed"))
            return
        }
        
        // Check if called AE matches
        let calledAE = associateRequest.calledAETitle.value
        guard calledAE == configuration.aeTitle.value else {
            try await sendAssociateReject(
                result: .rejectedPermanent,
                source: .serviceUser,
                reason: 7 // Called AE Title not recognized
            )
            await eventHandler(.associationRejected(callingAE: callingAETitle, reason: "Called AE mismatch"))
            return
        }
        
        // Build association info
        // Note: Remote port extraction from NWConnection.endpoint is not directly available
        // as endpoints may be various types (hostPort, service, etc.)
        let info = AssociationInfo(
            callingAETitle: callingAETitle,
            calledAETitle: calledAE,
            remoteHost: connection.endpoint.debugDescription,
            remotePort: 0, // Port not directly available from NWConnection endpoint
            proposedSOPClasses: associateRequest.presentationContexts.map { $0.abstractSyntax },
            proposedTransferSyntaxes: associateRequest.presentationContexts.flatMap { $0.transferSyntaxes }
        )
        
        // Ask delegate if we should accept (supports exact PS3.8 Table 9-21 service-user rejection reason)
        if let rejectionReason = await delegate.associationRejectionReason(for: info) {
            try await sendAssociateReject(
                result: .rejectedPermanent,
                source: .serviceUser,
                reason: rejectionReason
            )
            await eventHandler(.associationRejected(callingAE: callingAETitle, reason: "Rejected by delegate (reason \(rejectionReason))"))
            return
        }
        
        // Negotiate presentation contexts
        let acceptedPresentationContexts = negotiatePresentationContexts(associateRequest.presentationContexts)
        
        // Store negotiated maximum PDU size (PS3.8 Annex D.1: 0 = unlimited)
        maxPDUSize = negotiatedMaxPDUSize(local: configuration.maxPDUSize, remote: associateRequest.maxPDUSize)
        
        // Echo accepted SCU/SCP role selections when Storage Commitment Push Model is negotiated (PS3.4 J.3.3)
        let acceptedRoleSelections: [SCPSCURoleSelection] = associateRequest.roleSelections.compactMap { selection in
            guard configuration.acceptStorageCommitmentEvents,
                  selection.sopClassUID == storageCommitmentPushModelSOPClassUID else {
                return nil
            }
            return SCPSCURoleSelection(
                sopClassUID: selection.sopClassUID,
                scuRole: selection.scuRole,
                scpRole: selection.scpRole
            )
        }

        // Send A-ASSOCIATE-AC
        let acceptPDU = AssociateAcceptPDU(
            calledAETitle: configuration.aeTitle,
            callingAETitle: associateRequest.callingAETitle,
            presentationContexts: acceptedPresentationContexts,
            maxPDUSize: configuration.maxPDUSize,
            implementationClassUID: configuration.implementationClassUID,
            implementationVersionName: configuration.implementationVersionName,
            roleSelections: acceptedRoleSelections
        )
        
        try await send(pdu: acceptPDU)
        isEstablished = true
        
        await eventHandler(.associationEstablished(info))
        
        // Process DIMSE messages until release or abort
        try await processMessages()
    }
    
    private func negotiatePresentationContexts(_ proposed: [PresentationContext]) -> [AcceptedPresentationContext] {
        var accepted: [AcceptedPresentationContext] = []
        let effectiveSOPClasses = configuration.effectiveSOPClasses
        let effectiveTransferSyntaxes = configuration.effectiveTransferSyntaxes
        
        for context in proposed {
            // Check if we support this SOP Class
            let sopAllowed = effectiveSOPClasses.contains(context.abstractSyntax)
                || (configuration.acceptedSOPClasses == nil
                    && configuration.acceptAllStorageSOPClassesByPrefix
                    && context.abstractSyntax.hasPrefix("1.2.840.10008.5.1.4.1.1."))
            guard sopAllowed else {
                accepted.append(AcceptedPresentationContext(
                    id: context.id,
                    result: .abstractSyntaxNotSupported
                ))
                continue
            }
            
            // Find first supported transfer syntax
            var selectedTransferSyntax: String? = nil
            for ts in context.transferSyntaxes {
                if effectiveTransferSyntaxes.contains(ts) {
                    selectedTransferSyntax = ts
                    break
                }
            }
            
            if let ts = selectedTransferSyntax {
                accepted.append(AcceptedPresentationContext(
                    id: context.id,
                    result: .acceptance,
                    transferSyntax: ts
                ))
                acceptedContexts[context.id] = (context.abstractSyntax, ts)
            } else {
                accepted.append(AcceptedPresentationContext(
                    id: context.id,
                    result: .transferSyntaxesNotSupported
                ))
            }
        }
        
        return accepted
    }
    
    private func processMessages() async throws {
        while isEstablished {
            let pdu = try await receivePDU()
            
            switch pdu {
            case let dataPDU as DataTransferPDU:
                try await handleDataTransfer(dataPDU)
                
            case _ as ReleaseRequestPDU:
                // Send A-RELEASE-RP
                let releaseResponse = ReleaseResponsePDU()
                try await send(pdu: releaseResponse)
                isEstablished = false
                connection.cancel()
                await eventHandler(.associationReleased(callingAE: callingAETitle))
                
            case let abortPDU as AbortPDU:
                isEstablished = false
                connection.cancel()
                await eventHandler(.error(DICOMNetworkError.associationAborted(
                    source: abortPDU.source,
                    reason: abortPDU.reason
                )))
                
            default:
                try await sendAbort(reason: .unexpectedPDU)
                isEstablished = false
            }
        }
    }
    
    private func handleDataTransfer(_ dataPDU: DataTransferPDU) async throws {
        // Assemble ALL complete messages contained in this P-DATA-TF PDU
        let messages = try messageAssembler.addAllPDVs(from: dataPDU)
        guard !messages.isEmpty else {
            return
        }
        
        for message in messages {
            switch message.command {
            case .cEchoRequest:
                try await handleCEcho(message)
                
            case .cStoreRequest:
                try await handleCStore(message)

            case .nEventReportRequest where configuration.acceptStorageCommitmentEvents:
                try await handleStorageCommitmentEventReport(message)
                
            case .none:
                // Undecodable command field: abort rather than guess a response
                try await sendAbort(reason: .invalidPDUParameterValue)
                
            default:
                // PS3.7: every DIMSE request expects a response. Answer an
                // operation this SCP does not implement with the matching
                // response command carrying Unrecognized operation (0211H).
                try await sendUnrecognizedOperationResponse(for: message)
            }
        }
    }

    private func handleStorageCommitmentEventReport(_ message: AssembledMessage) async throws {
        guard let req = message.asNEventReportRequest(),
              let ctx = acceptedContexts[message.presentationContextID],
              req.affectedSOPClassUID == storageCommitmentPushModelSOPClassUID else {
            try await sendUnrecognizedOperationResponse(for: message)
            return
        }
        var status: DIMSEStatus = .success
        do {
            try await delegate.didReceiveStorageCommitmentEvent(
                eventTypeID: req.eventTypeID,
                dataSetData: message.dataSet ?? Data(),
                transferSyntaxUID: ctx.transferSyntax,
                callingAETitle: callingAETitle
            )
        } catch let statusError as StorageSCPStatusError {
            status = statusError.status
            await delegate.didFail(error: statusError, for: req.affectedSOPInstanceUID)
        } catch {
            status = .failedUnableToProcess
            await delegate.didFail(error: error, for: req.affectedSOPInstanceUID)
        }
        let rsp = NEventReportResponse(
            messageIDBeingRespondedTo: req.messageID,
            affectedSOPClassUID: req.affectedSOPClassUID,
            affectedSOPInstanceUID: req.affectedSOPInstanceUID,
            eventTypeID: req.eventTypeID,
            status: status,
            hasDataSet: false,
            presentationContextID: message.presentationContextID
        )
        let fragmenter = MessageFragmenter(maxPDUSize: maxPDUSize)
        let pdus = fragmenter.fragmentMessage(
            commandSet: rsp.commandSet,
            dataSet: nil,
            presentationContextID: message.presentationContextID
        )
        for pdu in pdus {
            try await send(pdu: pdu)
        }
    }
    
    /// Answers a DIMSE request this SCP does not implement.
    ///
    /// PS3.7 §10.1.x lists "Unrecognized operation (0211H)" for the N-services
    /// and every C-service defines a response; the response command is the
    /// request command with bit 15 set (PS3.7 Table E.1-1), and no data set is
    /// sent. C-CANCEL-RQ has no response and is ignored.
    private func sendUnrecognizedOperationResponse(for message: AssembledMessage) async throws {
        guard let command = message.command,
              command.isRequest,
              let responseCommand = command.responseCommand else {
            return
        }
            
        var commandSet = CommandSet()
        commandSet.setCommand(responseCommand)
        commandSet.setMessageIDBeingRespondedTo(message.commandSet.messageID ?? 0)
        if let sopClassUID = message.commandSet.affectedSOPClassUID
            ?? message.commandSet.requestedSOPClassUID {
            commandSet.setAffectedSOPClassUID(sopClassUID)
        }
        commandSet.setHasDataSet(false)
        commandSet.setStatus(DIMSEStatus.from(0x0211))
            
        let fragmenter = MessageFragmenter(maxPDUSize: maxPDUSize)
        let pdus = fragmenter.fragmentMessage(
            commandSet: commandSet,
            dataSet: nil,
            presentationContextID: message.presentationContextID
        )
        for pdu in pdus {
            try await send(pdu: pdu)
        }
    }
            
    private func handleCEcho(_ message: AssembledMessage) async throws {
        guard let request = message.asCEchoRequest() else { return }
        
        // Send C-ECHO-RSP
        let response = CEchoResponse(
            messageIDBeingRespondedTo: request.messageID,
            affectedSOPClassUID: request.affectedSOPClassUID,
            status: .success,
            presentationContextID: message.presentationContextID
        )
        
        try await sendDIMSEResponse(response)
    }
    
    private func handleCStore(_ message: AssembledMessage) async throws {
        guard let request = message.asCStoreRequest() else { return }
        
        let sopClassUID = request.affectedSOPClassUID
        let sopInstanceUID = request.affectedSOPInstanceUID

        // PS3.7 / PS3.8: verify the C-STORE arrived on an accepted presentation context
        // whose negotiated Abstract Syntax matches Affected SOP Class UID.
        guard let acceptedContext = acceptedContexts[message.presentationContextID],
              acceptedContext.abstractSyntax == sopClassUID else {
            let response = CStoreResponse(
                messageIDBeingRespondedTo: request.messageID,
                affectedSOPClassUID: sopClassUID,
                affectedSOPInstanceUID: sopInstanceUID,
                status: .refusedSOPClassNotSupported,
                presentationContextID: message.presentationContextID
            )
            try await sendDIMSEResponse(response)
            return
        }
        
        // Ask delegate if we should receive
        let shouldReceive = await delegate.willReceive(sopClassUID: sopClassUID, sopInstanceUID: sopInstanceUID)
        
        if !shouldReceive {
            // Send rejection
            let response = CStoreResponse(
                messageIDBeingRespondedTo: request.messageID,
                affectedSOPClassUID: sopClassUID,
                affectedSOPInstanceUID: sopInstanceUID,
                status: .refusedOutOfResources,
                presentationContextID: message.presentationContextID
            )
            try await sendDIMSEResponse(response)
            return
        }
        
        // Use the verified negotiated transfer syntax for this presentation context
        let transferSyntax = acceptedContext.transferSyntax
        
        // Create received file record
        let receivedFile = ReceivedFile(
            sopClassUID: sopClassUID,
            sopInstanceUID: sopInstanceUID,
            dataSetData: message.dataSet ?? Data(),
            transferSyntaxUID: transferSyntax,
            callingAETitle: callingAETitle,
            moveOriginatorAETitle: request.moveOriginatorAETitle,
            moveOriginatorMessageID: request.moveOriginatorMessageID,
            remotePeer: connection.endpoint.debugDescription
        )
        
        // Notify delegate
        do {
            try await delegate.didReceive(file: receivedFile)
            
            // Send success response
            let response = CStoreResponse(
                messageIDBeingRespondedTo: request.messageID,
                affectedSOPClassUID: sopClassUID,
                affectedSOPInstanceUID: sopInstanceUID,
                status: .success,
                presentationContextID: message.presentationContextID
            )
            try await sendDIMSEResponse(response)
            
            await eventHandler(.fileReceived(receivedFile))
            
        } catch let statusError as StorageSCPStatusError {
            let response = CStoreResponse(
                messageIDBeingRespondedTo: request.messageID,
                affectedSOPClassUID: sopClassUID,
                affectedSOPInstanceUID: sopInstanceUID,
                status: statusError.status,
                presentationContextID: message.presentationContextID
            )
            try await sendDIMSEResponse(response)
            
            await delegate.didFail(error: statusError, for: sopInstanceUID)
        } catch {
            // Send failure response
            let response = CStoreResponse(
                messageIDBeingRespondedTo: request.messageID,
                affectedSOPClassUID: sopClassUID,
                affectedSOPInstanceUID: sopInstanceUID,
                status: .failedUnableToProcess,
                presentationContextID: message.presentationContextID
            )
            try await sendDIMSEResponse(response)
            
            await delegate.didFail(error: error, for: sopInstanceUID)
        }
    }
    
    private func sendDIMSEResponse(_ response: DIMSEResponse) async throws {
        let fragmenter = MessageFragmenter(maxPDUSize: maxPDUSize)
        let pdus = fragmenter.fragmentMessage(
            commandSet: response.commandSet,
            dataSet: nil,
            presentationContextID: response.presentationContextID
        )
        
        for pdu in pdus {
            try await send(pdu: pdu)
        }
    }
    
    private func sendAssociateReject(result: AssociateRejectResult, source: AssociateRejectSource, reason: UInt8) async throws {
        let rejectPDU = AssociateRejectPDU(result: result, source: source, reason: reason)
        try await send(pdu: rejectPDU)
        connection.cancel()
    }
    
    private func sendAbort(reason: AbortReason) async throws {
        let abortPDU = AbortPDU(source: .serviceProvider, reason: reason.rawValue)
        try await send(pdu: abortPDU)
        connection.cancel()
        isEstablished = false
    }
    
    private func send(pdu: any PDU) async throws {
        let data = try pdu.encode()
        
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error = error {
                    continuation.resume(throwing: DICOMNetworkError.connectionFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }
    }
    
    private func receivePDU() async throws -> any PDU {
        var effectiveTimeout: TimeInterval? = nil
        if let idle = configuration.idleTimeout, idle.isFinite, idle > 0 {
            effectiveTimeout = idle
        }
        if let lifetime = configuration.maxAssociationLifetime, lifetime.isFinite, lifetime > 0 {
            let elapsedDuration = ContinuousClock.now - associationStart
            let elapsed = Double(elapsedDuration.components.seconds) + Double(elapsedDuration.components.attoseconds) / 1e18
            let remaining = lifetime - elapsed
            if remaining <= 0 {
                connection.cancel()
                throw DICOMNetworkError.timeout
            }
            effectiveTimeout = effectiveTimeout.map { min($0, remaining) } ?? remaining
        }
        if let timeout = effectiveTimeout {
            let conn = self.connection
            return try await withThrowingTaskGroup(of: (any PDU).self) { group in
                group.addTask { try await self.readNextPDU() }
                group.addTask {
                    try await Task.sleep(for: .seconds(min(timeout, 365.0 * 86_400.0)))
                    conn.cancel()
                    throw DICOMNetworkError.timeout
                }
                defer { group.cancelAll() }
                return try await group.next()!
            }
        }
        return try await readNextPDU()
    }

    private func readNextPDU() async throws -> any PDU {
        // Read PDU header (6 bytes)
        let headerData = try await receive(length: 6)
        let (pduType, pduLength) = try PDUDecoder.readHeader(from: headerData)
        
        // Validate PDU length (PS3.8 Annex D.1: the limit applies to P-DATA-TF only)
        try checkPDULength(type: pduType, length: pduLength, maxPDUSize: configuration.maxPDUSize)
        
        // Read PDU body
        let bodyData = try await receive(length: Int(pduLength))
        
        // Combine and decode
        var fullPDU = headerData
        fullPDU.append(bodyData)
        
        return try PDUDecoder.decode(from: fullPDU)
    }
    
    private func receive(length: Int) async throws -> Data {
        guard length > 0 else { return Data() }
        while readBuffer.count - readCursor < length {
            try Task.checkCancellation()
            let needed = max(1, length - (readBuffer.count - readCursor))
            let requestCap = max(65_536, needed)
            let conn = self.connection
            let chunk: Data = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                    conn.receive(minimumIncompleteLength: 1, maximumLength: requestCap) { data, _, isComplete, error in
                        if let error = error {
                            continuation.resume(throwing: DICOMNetworkError.connectionFailed(error.localizedDescription))
                        } else if let data = data, !data.isEmpty {
                            continuation.resume(returning: data)
                        } else if isComplete {
                            continuation.resume(throwing: DICOMNetworkError.connectionClosed)
                        } else {
                            continuation.resume(throwing: DICOMNetworkError.connectionClosed)
                        }
                    }
                }
            } onCancel: {
                conn.cancel()
            }
            readBuffer.append(chunk)
        }
        let slice = Data(readBuffer[readCursor..<(readCursor + length)])
        readCursor += length
        if readCursor == readBuffer.count {
            readBuffer.removeAll(keepingCapacity: true)
            readCursor = 0
        } else if readCursor >= 65_536 && readCursor * 2 >= readBuffer.count {
            readBuffer = Data(readBuffer[readCursor...])
            readCursor = 0
        }
        return slice
    }
}

#endif
