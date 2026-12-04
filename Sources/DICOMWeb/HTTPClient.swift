import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security
#endif

// NEMA-verified: 2026a, checked 2026-10-06 — a URLSession wrapper (generic HTTP headers and status classes, 2026-09-28); the one standard rule is applyTLSProfile: a PS3.15 2026a B.12 / B.13 profile sets TLS 1.2 as the minimum and no maximum (B.12: TLS 1.2 shall, 1.3 attempted; B.13: 1.2 or 1.3, 1.3 attempted)
/// HTTP client for DICOMweb operations
///
/// Provides a configurable HTTP client layer with retry support,
/// interceptors, and progress reporting.
#if canImport(FoundationNetworking) || os(macOS) || os(iOS) || os(visionOS) || os(tvOS) || os(watchOS)
public final class HTTPClient: @unchecked Sendable {
    
    // MARK: - Types
    
    /// HTTP request method
    public enum Method: String, Sendable {
        case get = "GET"
        case head = "HEAD"
        case post = "POST"
        case put = "PUT"
        case delete = "DELETE"
        case patch = "PATCH"
    }
    
    /// HTTP request
    public struct Request: Sendable {
        /// Request URL
        public let url: URL
        
        /// HTTP method
        public let method: Method
        
        /// Request headers
        public var headers: [String: String]
        
        /// Request body
        public let body: Data?

        /// Additional non-2xx HTTP status codes that should be returned rather than thrown (e.g., `[406]` for WADO-RS negotiation).
        public let additionalAllowedStatuses: Set<Int>

        /// Optional per-request maximum response body cap in bytes (overrides `configuration.maxResponseBytes`).
        public let maxResponseBytes: Int?

        /// Optional per-request wall-clock deadline in seconds (overrides `configuration.timeouts.readTimeout`).
        public let timeout: TimeInterval?

        /// Optional per-request redirect policy validator invoked before following a same-origin GET/HEAD redirect.
        public let redirectValidator: (@Sendable (URL, String) throws -> Void)?

        /// Optional per-request TLS trust policy override.
        public let tlsTrustPolicy: DICOMwebConfiguration.TLSTrustPolicy?
        
        /// Creates an HTTP request
        /// - Parameters:
        ///   - url: The request URL
        ///   - method: The HTTP method
        ///   - headers: Request headers
        ///   - body: Optional request body
        ///   - additionalAllowedStatuses: Non-2xx status codes returned cleanly instead of throwing
        ///   - maxResponseBytes: Optional per-request byte ceiling
        ///   - timeout: Optional per-request deadline in seconds
        ///   - redirectValidator: Optional per-request redirect validator
        ///   - tlsTrustPolicy: Optional per-request TLS trust policy
        public init(
            url: URL,
            method: Method = .get,
            headers: [String: String] = [:],
            body: Data? = nil,
            additionalAllowedStatuses: Set<Int> = [],
            maxResponseBytes: Int? = nil,
            timeout: TimeInterval? = nil,
            redirectValidator: (@Sendable (URL, String) throws -> Void)? = nil,
            tlsTrustPolicy: DICOMwebConfiguration.TLSTrustPolicy? = nil
        ) {
            self.url = url
            self.method = method
            self.headers = headers
            self.body = body
            self.additionalAllowedStatuses = additionalAllowedStatuses
            self.maxResponseBytes = maxResponseBytes
            self.timeout = timeout
            self.redirectValidator = redirectValidator
            self.tlsTrustPolicy = tlsTrustPolicy
        }
    }
    
    /// HTTP response
    public struct Response: Sendable {
        /// HTTP status code
        public let statusCode: Int
        
        /// Response headers
        public let headers: [String: String]
        
        /// Response body
        public let body: Data
        
        /// Whether the response indicates success (2xx)
        public var isSuccess: Bool {
            return (200..<300).contains(statusCode)
        }
        
        /// Whether the response indicates a client error (4xx)
        public var isClientError: Bool {
            return (400..<500).contains(statusCode)
        }
        
        /// Whether the response indicates a server error (5xx)
        public var isServerError: Bool {
            return statusCode >= 500
        }
        
        /// Gets a header value (case-insensitive)
        /// - Parameter name: Header name
        /// - Returns: Header value if present
        public func header(_ name: String) -> String? {
            let lowercased = name.lowercased()
            return headers.first { $0.key.lowercased() == lowercased }?.value
        }
        
        /// Gets the Content-Type header as DICOMMediaType
        public var contentType: DICOMMediaType? {
            guard let ct = header("Content-Type") else { return nil }
            return DICOMMediaType.parse(ct)
        }
    }
    
    /// Progress information
    public struct Progress: Sendable {
        /// Bytes completed
        public let completedBytes: Int64
        
        /// Total bytes expected (may be unknown)
        public let totalBytes: Int64?
        
        /// Fraction completed (0.0 to 1.0)
        public var fractionCompleted: Double {
            guard let total = totalBytes, total > 0 else { return 0 }
            return Double(completedBytes) / Double(total)
        }
    }
    
    /// Request interceptor for modifying requests before sending
    public typealias RequestInterceptor = @Sendable (inout Request) -> Void
    
    /// Response interceptor for processing responses
    public typealias ResponseInterceptor = @Sendable (Response) -> Void
    
    // MARK: - Properties
    
    /// The underlying URL session
    private let session: URLSession
    
    /// Configuration for this client
    public let configuration: DICOMwebConfiguration

    /// Configured maximum HTTP connections per host on the underlying `URLSession`
    public let maxConnectionsPerHost: Int

    /// Shared delegate multiplexing chunked streaming, redirect validation, byte limits, and TLS trust
    private let sessionDelegate: SessionDelegate
    
    /// Connection pool for managing HTTP connections
    private let connectionPool: HTTPConnectionPool
    
    /// Request pipeline for request batching
    private let requestPipeline: HTTPRequestPipeline
    
    /// Prefetch manager for predictive caching
    private let prefetchManager: HTTPPrefetchManager
    
    /// Request interceptors
    private var requestInterceptors: [RequestInterceptor] = []
    
    /// Response interceptors
    private var responseInterceptors: [ResponseInterceptor] = []

    /// Lock protecting interceptor arrays
    private let interceptorLock = NSLock()

    /// Per-task bounded streaming state managed by `SessionDelegate`.
    private final class TaskState: @unchecked Sendable {
        private let lock = NSLock()
        let originalURL: URL
        let method: String
        let maxResponseBytes: Int?
        let maxSameOriginGETRedirects: Int
        let followRedirects: Bool
        let redirectValidator: (@Sendable (URL, String) throws -> Void)?
        let tlsTrustPolicy: DICOMwebConfiguration.TLSTrustPolicy
        private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
        private var response: HTTPURLResponse?
        private var buffer = Data()
        private var redirectCount = 0
        private var cancelled = false
        private weak var task: URLSessionDataTask?
        private var watchdog: Task<Void, Never>?

        init(
            originalURL: URL,
            method: String,
            maxResponseBytes: Int?,
            followRedirects: Bool,
            maxSameOriginGETRedirects: Int,
            redirectValidator: (@Sendable (URL, String) throws -> Void)?,
            tlsTrustPolicy: DICOMwebConfiguration.TLSTrustPolicy
        ) {
            self.originalURL = originalURL
            self.method = method
            self.maxResponseBytes = maxResponseBytes
            self.followRedirects = followRedirects
            self.maxSameOriginGETRedirects = maxSameOriginGETRedirects
            self.redirectValidator = redirectValidator
            self.tlsTrustPolicy = tlsTrustPolicy
        }

        func attach(task: URLSessionDataTask, continuation: CheckedContinuation<(Data, URLResponse), Error>, timeout: TimeInterval?) {
            let shouldResumeCancel: Bool = lock.withLock {
                if cancelled { return true }
                self.task = task
                self.continuation = continuation
                if let timeout, timeout.isFinite, timeout > 0 {
                    self.watchdog = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
                        self?.finish(.failure(DICOMwebError.timeout(operation: "HTTP request")))
                    }
                }
                return false
            }
            if shouldResumeCancel {
                continuation.resume(throwing: CancellationError())
                task.cancel()
            } else {
                task.resume()
            }
        }

        func cancel() {
            lock.withLock { cancelled = true }
            finish(.failure(CancellationError()))
        }

        func finish(_ result: Result<(Data, URLResponse), Error>) {
            let pending: (CheckedContinuation<(Data, URLResponse), Error>, URLSessionDataTask?, Task<Void, Never>?)? = lock.withLock {
                guard let cont = self.continuation else { return nil }
                let captured = (cont, self.task, self.watchdog)
                self.continuation = nil
                self.task = nil
                self.watchdog = nil
                self.buffer = Data()
                return captured
            }
            guard let (cont, task, watchdog) = pending else { return }
            watchdog?.cancel()
            if case .failure = result {
                task?.cancel()
            }
            cont.resume(with: result)
        }

        func handleResponse(_ response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            guard let http = response as? HTTPURLResponse else {
                completionHandler(.cancel)
                finish(.failure(DICOMwebError.connectionFailed(underlying: nil)))
                return
            }
            if let limit = maxResponseBytes, response.expectedContentLength > 0, response.expectedContentLength > Int64(limit) {
                completionHandler(.cancel)
                finish(.failure(DICOMwebError.payloadTooLarge(limit: limit)))
                return
            }
            if let encoding = http.value(forHTTPHeaderField: "Content-Encoding")?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !encoding.isEmpty,
               !["identity", "gzip", "deflate", "br"].contains(encoding) {
                completionHandler(.cancel)
                finish(.failure(DICOMwebError.httpError(statusCode: http.statusCode, message: "Unsupported HTTP Content-Encoding (\(encoding))")))
                return
            }
            lock.withLock {
                self.response = http
                if response.expectedContentLength > 0 {
                    let cap = maxResponseBytes.map { min(Int(response.expectedContentLength), $0) } ?? Int(response.expectedContentLength)
                    self.buffer.reserveCapacity(min(cap, 16 * 1024 * 1024))
                }
            }
            completionHandler(.allow)
        }

        func handleData(_ data: Data) {
            let exceededLimit: Int? = lock.withLock {
                guard continuation != nil else { return nil }
                if let limit = maxResponseBytes, data.count > limit - buffer.count {
                    return limit
                }
                buffer.append(data)
                return nil
            }
            if let limit = exceededLimit {
                finish(.failure(DICOMwebError.payloadTooLarge(limit: limit)))
            }
        }

        func handleCompletion(error: Error?) {
            if let error {
                let wasCancelled = lock.withLock { self.cancelled }
                if wasCancelled {
                    finish(.failure(CancellationError()))
                } else {
                    finish(.failure(error))
                }
                return
            }
            let payload: (Data, URLResponse)? = lock.withLock {
                guard continuation != nil, let http = self.response else { return nil }
                return (self.buffer, http)
            }
            if let payload {
                finish(.success(payload))
            } else {
                finish(.failure(DICOMwebError.connectionFailed(underlying: nil)))
            }
        }

        private static func effectivePort(for url: URL) -> Int {
            if let port = url.port { return port }
            return url.scheme?.lowercased() == "https" ? 443 : 80
        }

        func handleRedirect(response: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            if followRedirects {
                completionHandler(newRequest)
                return
            }
            guard maxSameOriginGETRedirects > 0 else {
                completionHandler(nil)
                return
            }
            guard method == "GET" || method == "HEAD" else {
                completionHandler(nil)
                finish(.failure(DICOMwebError.httpError(
                    statusCode: response.statusCode,
                    message: "Refused HTTP \(response.statusCode) redirect on mutating \(method) request."
                )))
                return
            }
            let hop = lock.withLock { () -> Int in
                redirectCount += 1
                return redirectCount
            }
            let effectiveMethod = (newRequest.httpMethod ?? method).uppercased()
            if hop <= maxSameOriginGETRedirects,
               (effectiveMethod == "GET" || effectiveMethod == "HEAD"),
               let targetURL = newRequest.url,
               targetURL.scheme?.lowercased() == originalURL.scheme?.lowercased(),
               targetURL.host?.lowercased() == originalURL.host?.lowercased(),
               Self.effectivePort(for: targetURL) == Self.effectivePort(for: originalURL) {
                do {
                    try redirectValidator?(targetURL, effectiveMethod)
                    completionHandler(newRequest)
                    return
                } catch {
                    completionHandler(nil)
                    finish(.failure(error))
                    return
                }
            }
            completionHandler(nil)
            finish(.failure(DICOMwebError.httpError(
                statusCode: response.statusCode,
                message: "Refused cross-origin or excessive HTTP redirect (\(response.statusCode))."
            )))
        }
    }

    /// Non-retaining URLSession delegate enforcing chunked streaming, byte limits, redirect policy, and custom TLS trust.
    private final class SessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let defaultFollowRedirects: Bool
        let defaultTLSTrustPolicy: DICOMwebConfiguration.TLSTrustPolicy
        let ephemeralSession: Bool
        private let lock = NSLock()
        private var statesByTaskID: [Int: TaskState] = [:]

        init(followRedirects: Bool, tlsTrustPolicy: DICOMwebConfiguration.TLSTrustPolicy, ephemeralSession: Bool) {
            self.defaultFollowRedirects = followRedirects
            self.defaultTLSTrustPolicy = tlsTrustPolicy
            self.ephemeralSession = ephemeralSession
        }

        func register(_ state: TaskState, for task: URLSessionTask) {
            lock.withLock { statesByTaskID[task.taskIdentifier] = state }
        }

        func unregister(taskID: Int) -> TaskState? {
            lock.withLock { statesByTaskID.removeValue(forKey: taskID) }
        }

        private func state(for task: URLSessionTask) -> TaskState? {
            lock.withLock { statesByTaskID[task.taskIdentifier] }
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            guard let state = state(for: dataTask) else {
                completionHandler(.allow)
                return
            }
            state.handleResponse(response, completionHandler: completionHandler)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            state(for: dataTask)?.handleData(data)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let state = unregister(taskID: task.taskIdentifier)
            state?.handleCompletion(error: error)
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            if let state = state(for: task) {
                state.handleRedirect(response: response, newRequest: request, completionHandler: completionHandler)
            } else {
                completionHandler(defaultFollowRedirects ? request : nil)
            }
        }

        #if canImport(Security)
        // Intentionally implement ONLY the task-level authentication challenge delegate so
        // URLSession always routes server-trust challenges here and per-request `tlsTrustPolicy`
        // overrides are honored (implementing the session-level delegate would shadow this).
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            let policy = state(for: task)?.tlsTrustPolicy ?? defaultTLSTrustPolicy
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  let serverTrust = challenge.protectionSpace.serverTrust else {
                completionHandler(ephemeralSession ? .cancelAuthenticationChallenge : .performDefaultHandling, nil)
                return
            }
            evaluateTrust(serverTrust, host: challenge.protectionSpace.host, policy: policy, completionHandler: completionHandler)
        }

        private func evaluateTrust(
            _ serverTrust: SecTrust,
            host: String,
            policy: DICOMwebConfiguration.TLSTrustPolicy,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            switch policy {
            case .system:
                completionHandler(.performDefaultHandling, nil)
            case .disabled:
                completionHandler(.useCredential, URLCredential(trust: serverTrust))
            case .customAnchors(let derCerts, let allowNetworkFetch):
                let anchors = derCerts.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
                guard !anchors.isEmpty,
                      SecTrustSetAnchorCertificates(serverTrust, anchors as CFArray) == errSecSuccess else {
                    completionHandler(.cancelAuthenticationChallenge, nil)
                    return
                }
                SecTrustSetAnchorCertificatesOnly(serverTrust, true)
                if !allowNetworkFetch {
                    SecTrustSetNetworkFetchAllowed(serverTrust, false)
                }
                var error: CFError?
                if SecTrustEvaluateWithError(serverTrust, &error) {
                    completionHandler(.useCredential, URLCredential(trust: serverTrust))
                } else {
                    completionHandler(.cancelAuthenticationChallenge, nil)
                }
            case .pinnedCertificates(let pinnedDERs):
                guard !pinnedDERs.isEmpty,
                      let chain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate],
                      let leaf = chain.first else {
                    completionHandler(.cancelAuthenticationChallenge, nil)
                    return
                }
                let leafDER = SecCertificateCopyData(leaf) as Data
                if pinnedDERs.contains(leafDER) {
                    completionHandler(.useCredential, URLCredential(trust: serverTrust))
                } else {
                    completionHandler(.cancelAuthenticationChallenge, nil)
                }
            }
        }
        #endif
    }
    
    // MARK: - Initialization
    
    /// Applies a PS3.15 2026a Annex B TLS profile to a session configuration: B.12 and B.13
    /// both make TLS 1.2 the minimum and require a client to attempt TLS 1.3, so the minimum
    /// is TLS 1.2 and the maximum is left open. Nil leaves the session's defaults. URLSession
    /// has no cipher-suite setting (see `DICOMwebConfiguration.TLSProfile`).
    static func applyTLSProfile(
        _ profile: DICOMwebConfiguration.TLSProfile?,
        minimumVersion: DICOMwebConfiguration.TLSVersion? = nil,
        to sessionConfig: URLSessionConfiguration
    ) {
        #if canImport(Darwin)
        if let minimumVersion {
            sessionConfig.tlsMinimumSupportedProtocolVersion = (minimumVersion == .tls13) ? .TLSv13 : .TLSv12
            return
        }
        guard profile != nil else { return }
        sessionConfig.tlsMinimumSupportedProtocolVersion = .TLSv12
        #endif
    }

    /// Creates an HTTP client with the specified configuration
    /// - Parameters:
    ///   - configuration: The DICOMweb configuration
    ///   - connectionPoolConfig: Optional connection pool configuration
    ///   - pipelineConfig: Optional pipeline configuration
    ///   - prefetchConfig: Optional prefetch configuration
    public init(
        configuration: DICOMwebConfiguration,
        connectionPoolConfig: HTTPConnectionPoolConfiguration = .default,
        pipelineConfig: HTTPPipelineConfiguration = .default,
        prefetchConfig: HTTPPrefetchConfiguration = .default
    ) {
        self.configuration = configuration
        self.maxConnectionsPerHost = connectionPoolConfig.maxConnectionsPerHost
        self.connectionPool = HTTPConnectionPool(configuration: connectionPoolConfig)
        self.requestPipeline = HTTPRequestPipeline(configuration: pipelineConfig)
        self.prefetchManager = HTTPPrefetchManager(configuration: prefetchConfig)
        
        let sessionConfig: URLSessionConfiguration = configuration.ephemeralSession
            ? .ephemeral
            : .default
        sessionConfig.timeoutIntervalForRequest = configuration.timeouts.readTimeout
        sessionConfig.timeoutIntervalForResource = configuration.timeouts.resourceTimeout
        sessionConfig.httpMaximumConnectionsPerHost = connectionPoolConfig.maxConnectionsPerHost
        if configuration.ephemeralSession {
            sessionConfig.httpCookieAcceptPolicy = .never
            sessionConfig.httpShouldSetCookies = false
            sessionConfig.httpCookieStorage = nil
            sessionConfig.urlCredentialStorage = nil
        }

        // DICOMweb responses are DYNAMIC — a QIDO-RS query, a WADO-RS retrieve, or a
        // UPS-RS state read must always reflect the live server, never a previously
        // cached body. The default URLSession keeps a shared on-disk + in-memory
        // URLCache and uses .useProtocolCachePolicy, so in a long-lived process (the
        // app) a repeated query would be served the STALE earlier response while a
        // fresh CLI subprocess returns the live one. Disable caching entirely so every
        // request hits the origin.
        sessionConfig.urlCache = nil
        sessionConfig.requestCachePolicy = .reloadIgnoringLocalCacheData

        Self.applyTLSProfile(configuration.tlsProfile, minimumVersion: configuration.minimumTLSVersion, to: sessionConfig)
        
        #if os(macOS) || os(iOS) || os(visionOS) || os(tvOS) || os(watchOS)
        if #available(macOS 10.13, iOS 11.0, *) {
            sessionConfig.waitsForConnectivity = !configuration.ephemeralSession
        }
        #endif
        
        // Enable HTTP/2 if configured
        if connectionPoolConfig.enableHTTP2 {
            sessionConfig.httpAdditionalHeaders = [
                "Accept-Encoding": "gzip, deflate"
            ]
        }

        let delegate = SessionDelegate(
            followRedirects: configuration.followRedirects,
            tlsTrustPolicy: configuration.tlsTrustPolicy,
            ephemeralSession: configuration.ephemeralSession
        )
        self.sessionDelegate = delegate
        let delegateQueue = OperationQueue()
        delegateQueue.name = "com.dicomkit.dicomweb.httpclient.delegate"
        // Serial delegate queue guarantees strict per-task ordering of response/data/completion callbacks.
        delegateQueue.maxConcurrentOperationCount = 1
        self.session = URLSession(configuration: sessionConfig, delegate: delegate, delegateQueue: delegateQueue)
        
        // Start connection pool, pipeline, and prefetch manager
        Task {
            await connectionPool.start()
            await requestPipeline.start()
            await prefetchManager.start()
        }
    }
    
    /// Cleanup
    deinit {
        session.finishTasksAndInvalidate()
        let pool = self.connectionPool
        let pipeline = self.requestPipeline
        let prefetch = self.prefetchManager
        Task {
            await pool.stop()
            await pipeline.stop()
            await prefetch.stop()
        }
    }
    
    // MARK: - Interceptors
    
    /// Adds a request interceptor
    /// - Parameter interceptor: The interceptor to add
    public func addRequestInterceptor(_ interceptor: @escaping RequestInterceptor) {
        interceptorLock.withLock {
            requestInterceptors.append(interceptor)
        }
    }
    
    /// Adds a response interceptor
    /// - Parameter interceptor: The interceptor to add
    public func addResponseInterceptor(_ interceptor: @escaping ResponseInterceptor) {
        interceptorLock.withLock {
            responseInterceptors.append(interceptor)
        }
    }
    
    // MARK: - Connection Pool & Performance
    
    /// Returns connection pool statistics
    /// - Returns: Current connection pool statistics
    public func connectionPoolStatistics() async -> HTTPConnectionPoolStatistics {
        return await connectionPool.statistics()
    }
    
    /// Returns request pipeline statistics
    /// - Returns: Current pipeline statistics
    public func pipelineStatistics() async -> HTTPPipelineStatistics {
        return await requestPipeline.statistics()
    }
    
    /// Returns prefetch manager statistics
    /// - Returns: Current prefetch statistics
    public func prefetchStatistics() async -> HTTPPrefetchStatistics {
        return await prefetchManager.statistics()
    }
    
    /// Enqueues URLs for prefetching
    /// - Parameters:
    ///   - urls: URLs to prefetch
    ///   - priority: Priority level for prefetch requests
    public func enqueuePrefetch(urls: [URL], priority: HTTPPrefetchConfiguration.Priority = .low) async {
        await prefetchManager.enqueuePrefetch(urls: urls, priority: priority)
    }
    
    /// Checks if a URL has been prefetched and is cached
    /// - Parameter url: The URL to check
    /// - Returns: True if the URL is cached
    public func isPrefetched(_ url: URL) async -> Bool {
        return await prefetchManager.isCached(url)
    }
    
    /// Clears the prefetch cache
    public func clearPrefetchCache() async {
        await prefetchManager.clearCache()
    }

    
    // MARK: - Request Execution
    
    /// Executes an HTTP request
    /// - Parameter request: The request to execute
    /// - Returns: The HTTP response
    /// - Throws: DICOMwebError on failure
    public func execute(_ request: Request) async throws -> Response {
        var modifiedRequest = request
        
        // Apply request interceptors
        let reqInterceptors = interceptorLock.withLock { requestInterceptors }
        for interceptor in reqInterceptors {
            interceptor(&modifiedRequest)
        }
        
        // Build URLRequest
        var urlRequest = URLRequest(url: modifiedRequest.url)
        urlRequest.httpMethod = modifiedRequest.method.rawValue
        urlRequest.httpBody = modifiedRequest.body
        if let reqTimeout = modifiedRequest.timeout, reqTimeout.isFinite, reqTimeout > 0 {
            urlRequest.timeoutInterval = reqTimeout
        }
        // Never serve a cached body — DICOMweb responses must reflect the live server
        // (see the session's disabled URLCache above; this guards against any session
        // whose configuration still carries a cache).
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        
        // Apply headers from configuration
        let headers = configuration.headers(additionalHeaders: modifiedRequest.headers)
        for (name, value) in headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        
        // Acquire connection from pool
        let host = modifiedRequest.url.host ?? "unknown"
        let connectionID = await connectionPool.acquireConnection(for: host)
        
        defer {
            // Release connection back to pool
            Task {
                await connectionPool.releaseConnection(connectionID, for: host)
            }
        }
        
        // Execute request
        let (data, urlResponse) = try await executeWithRetry(
            urlRequest,
            maxResponseBytes: modifiedRequest.maxResponseBytes ?? configuration.maxResponseBytes,
            timeout: modifiedRequest.timeout,
            redirectValidator: modifiedRequest.redirectValidator ?? configuration.redirectValidator,
            tlsTrustPolicy: modifiedRequest.tlsTrustPolicy ?? configuration.tlsTrustPolicy
        )
        
        guard let httpResponse = urlResponse as? HTTPURLResponse else {
            throw DICOMwebError.connectionFailed(underlying: nil)
        }
        
        // Build response
        var responseHeaders: [String: String] = [:]
        for (key, value) in httpResponse.allHeaderFields {
            if let keyStr = key as? String, let valueStr = value as? String {
                responseHeaders[keyStr] = valueStr
            }
        }
        
        let response = Response(
            statusCode: httpResponse.statusCode,
            headers: responseHeaders,
            body: data
        )
        
        // Apply response interceptors
        let respInterceptors = interceptorLock.withLock { responseInterceptors }
        for interceptor in respInterceptors {
            interceptor(response)
        }
        
        // Check for errors (allow caller-opted statuses such as HTTP 406 WADO-RS negotiation)
        if !response.isSuccess && !modifiedRequest.additionalAllowedStatuses.contains(response.statusCode) {
            throw DICOMwebError.fromHTTPStatus(
                response.statusCode,
                message: String(data: data, encoding: .utf8),
                headers: responseHeaders
            )
        }
        
        return response
    }
    
    /// Executes a GET request
    /// - Parameters:
    ///   - url: The URL to request
    ///   - headers: Additional headers
    /// - Returns: The HTTP response
    /// - Throws: DICOMwebError on failure
    public func get(_ url: URL, headers: [String: String] = [:]) async throws -> Response {
        return try await execute(Request(url: url, method: .get, headers: headers))
    }
    
    /// Executes a POST request
    /// - Parameters:
    ///   - url: The URL to request
    ///   - body: Request body
    ///   - headers: Additional headers
    /// - Returns: The HTTP response
    /// - Throws: DICOMwebError on failure
    public func post(_ url: URL, body: Data, headers: [String: String] = [:]) async throws -> Response {
        return try await execute(Request(url: url, method: .post, headers: headers, body: body))
    }
    
    /// Executes a DELETE request
    /// - Parameters:
    ///   - url: The URL to request
    ///   - headers: Additional headers
    /// - Returns: The HTTP response
    /// - Throws: DICOMwebError on failure
    public func delete(_ url: URL, headers: [String: String] = [:]) async throws -> Response {
        return try await execute(Request(url: url, method: .delete, headers: headers))
    }
    
    // MARK: - Private Methods
    
    private func executeWithRetry(
        _ request: URLRequest,
        maxResponseBytes: Int?,
        timeout: TimeInterval?,
        redirectValidator: (@Sendable (URL, String) throws -> Void)?,
        tlsTrustPolicy: DICOMwebConfiguration.TLSTrustPolicy
    ) async throws -> (Data, URLResponse) {
        var lastError: Error?
        var retryCount = 0
        let maxRetries = configuration.retryOnTransientFailure ? 3 : 0
        
        while retryCount <= maxRetries {
            try Task.checkCancellation()
            do {
                return try await performChunkedDataRequest(
                    request,
                    maxResponseBytes: maxResponseBytes,
                    timeout: timeout,
                    redirectValidator: redirectValidator,
                    tlsTrustPolicy: tlsTrustPolicy
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch let dwError as DICOMwebError {
                throw dwError
            } catch let error as URLError {
                if error.code == .cancelled {
                    throw CancellationError()
                }
                lastError = error
                
                // Only retry on transient errors when configured
                if maxRetries > 0 {
                    switch error.code {
                    case .timedOut, .networkConnectionLost, .notConnectedToInternet,
                         .cannotConnectToHost, .cannotFindHost:
                        retryCount += 1
                        if retryCount <= maxRetries {
                            let delay = TimeInterval(pow(2.0, Double(retryCount - 1)))
                            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                            continue
                        }
                    default:
                        break
                    }
                }
                
                throw mapURLError(error)
            } catch {
                // Propagate custom errors thrown by `redirectValidator` directly!
                throw error
            }
        }
        
        throw DICOMwebError.connectionFailed(underlying: lastError)
    }

    private func performChunkedDataRequest(
        _ request: URLRequest,
        maxResponseBytes: Int?,
        timeout: TimeInterval?,
        redirectValidator: (@Sendable (URL, String) throws -> Void)?,
        tlsTrustPolicy: DICOMwebConfiguration.TLSTrustPolicy
    ) async throws -> (Data, URLResponse) {
        if let maxResponseBytes, maxResponseBytes < 0 {
            throw DICOMwebError.payloadTooLarge(limit: maxResponseBytes)
        }
        guard let url = request.url else {
            throw DICOMwebError.invalidURL(url: "")
        }
        let state = TaskState(
            originalURL: url,
            method: (request.httpMethod ?? "GET").uppercased(),
            maxResponseBytes: maxResponseBytes,
            followRedirects: configuration.followRedirects,
            maxSameOriginGETRedirects: configuration.maxSameOriginGETRedirects,
            redirectValidator: redirectValidator,
            tlsTrustPolicy: tlsTrustPolicy
        )
        let dataTask = session.dataTask(with: request)
        sessionDelegate.register(state, for: dataTask)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.attach(task: dataTask, continuation: continuation, timeout: timeout)
            }
        } onCancel: {
            state.cancel()
            _ = sessionDelegate.unregister(taskID: dataTask.taskIdentifier)
        }
    }
    
    private func mapURLError(_ error: URLError) -> DICOMwebError {
        switch error.code {
        case .timedOut:
            return .timeout(operation: "HTTP request")
        case .notConnectedToInternet, .networkConnectionLost:
            return .connectionFailed(underlying: error)
        case .cannotFindHost:
            return .dnsLookupFailed(host: error.failingURL?.host)
        case .serverCertificateUntrusted, .clientCertificateRejected, .secureConnectionFailed:
            return .sslError(message: error.localizedDescription)
        default:
            return .connectionFailed(underlying: error)
        }
    }
}

// MARK: - Convenience Methods

extension HTTPClient {
    /// Retrieves JSON data and parses it
    /// - Parameters:
    ///   - url: The URL to request
    ///   - type: The type to decode
    /// - Returns: The decoded object
    /// - Throws: DICOMwebError on failure
    public func getJSON<T: Decodable>(_ url: URL, as type: T.Type) async throws -> T {
        let response = try await get(url, headers: ["Accept": "application/json"])
        return try JSONDecoder().decode(T.self, from: response.body)
    }
    
    /// Posts JSON data
    /// - Parameters:
    ///   - url: The URL to post to
    ///   - body: The object to encode as JSON
    /// - Returns: The HTTP response
    /// - Throws: DICOMwebError on failure
    public func postJSON<T: Encodable>(_ url: URL, body: T) async throws -> Response {
        let data = try JSONEncoder().encode(body)
        return try await post(url, body: data, headers: ["Content-Type": "application/json"])
    }
}
#endif
