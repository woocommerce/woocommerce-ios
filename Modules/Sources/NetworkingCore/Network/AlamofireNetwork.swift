import Combine
import Foundation
import Alamofire
import os

/// Helper type to observe selected site info
public struct JetpackSite: Equatable, Sendable {
    let siteID: Int64
    let siteAddress: String
    let applicationPasswordAvailable: Bool

    public init(siteID: Int64, siteAddress: String, applicationPasswordAvailable: Bool) {
        self.siteID = siteID
        self.siteAddress = siteAddress
        self.applicationPasswordAvailable = applicationPasswordAvailable
    }
}

public enum RequestAuthenticationMode: String, Sendable {
    case appPasswords = "app_passwords"
    case appPasswordsWithJetpack = "app_passwords_with_jetpack" // switching to app password for Jetpack sites
    case jetpackTunnel = "jetpack_tunnel"
}

extension Alamofire.MultipartFormData: MultipartFormData {
    public func append(_ data: Data, withName name: String) {
        self.append(data, withName: name, fileName: nil, mimeType: nil)
    }
}

// `@unchecked` for three stored values that are not `Sendable` but are safe here: `selectedSite` (an `AnyPublisher`,
// only subscribed from `init` and the app password subscription), `userDefaults` (documented thread-safe), and the
// subscriptions, kept in `subscriptions`. The state requests read is in `routing`.
/// AlamofireWrapper: Encapsulates all of the Alamofire OP's
///
public final class AlamofireNetwork: Network, RouteReportingNetwork, @unchecked Sendable {

    /// What the site and app password subscriptions change while requests read it from any thread.
    ///
    private struct Routing: Sendable {
        var authenticationMode: RequestAuthenticationMode?

        /// Converter to convert Jetpack tunnel requests into REST API requests if applicable
        ///
        var requestConverter: RequestConverter
    }

    private struct Subscriptions {
        var site: AnyCancellable?
        var appPasswordSupport: AnyCancellable?
    }

    /// `OSAllocatedUnfairLock` rather than `Mutex`, which needs watchOS 11.
    private let routing: OSAllocatedUnfairLock<Routing>

    private let subscriptions = OSAllocatedUnfairLock(uncheckedState: Subscriptions())

    /// authentication mode for requests
    public var authenticationMode: RequestAuthenticationMode? {
        routing.withLock { $0.authenticationMode }
    }

    /// Session manager used for Alamofire requests.
    private let alamofireSession: Alamofire.Session

    private let credentials: Credentials?

    private let selectedSite: AnyPublisher<JetpackSite?, Never>?

    private let userDefaults: UserDefaults

    private var requestConverter: RequestConverter {
        routing.withLock { $0.requestConverter }
    }

    /// Authenticator to update requests authorization header if possible.
    ///
    private let requestAuthenticator: RequestProcessor

    public var session: URLSession { Session.default.session }

    /// Thread-safe error handler for failure tracking and retry logic
    private let errorHandler: AlamofireNetworkErrorHandler

    /// Background task that discovers the REST API root URL eagerly on init, so REST requests
    /// made immediately after authentication use the correct base path.
    ///
    private let discoveryTask: Task<Void, Never>?

    /// Public Initializer
    ///
    /// - Parameters:
    ///   - credentials: Authentication credentials for requests.
    ///   - selectedSite: Publisher for site selection changes.
    ///   This is necessary if you wish to enable network switching to direct requests while authenticated with WPCOM for better performance.
    ///   - sessionManager: Optional pre-configured session manager.
    ///   - discoveryHandler: Optional override for REST API discovery. When provided, it is always
    ///   called instead of the default `WordPressAPIDiscovery` (useful for testing). When `nil`,
    ///   discovery runs only when no `sessionManager` is injected (production mode).
    public required init(credentials: Credentials?,
                         selectedSite: AnyPublisher<JetpackSite?, Never>?,
                         appPasswordSupportState: AnyPublisher<Bool, Never>?,
                         cookieNonceAuthenticationEndpoints: CookieNonceAuthenticationEndpoints? = nil,
                         userDefaults: UserDefaults = .standard,
                         sessionManager: Alamofire.Session? = nil,
                         discoveryHandler: ((String) async -> Void)? = nil) {
        self.credentials = credentials
        self.selectedSite = selectedSite
        self.userDefaults = userDefaults
        self.errorHandler = AlamofireNetworkErrorHandler(credentials: credentials, userDefaults: userDefaults)
        let requestConverter: RequestConverter = {
            let siteAddress: String? = {
                switch credentials {
                case let .wporg(_, _, siteAddress):
                    return siteAddress
                case let .applicationPassword(_, _, siteAddress):
                    return siteAddress
                default:
                    return nil
                }
            }()
            return RequestConverter(siteAddress: siteAddress)
        }()
        self.routing = OSAllocatedUnfairLock(initialState: Routing(authenticationMode: nil, requestConverter: requestConverter))
        let requestAuthenticator = RequestProcessor(requestAuthenticator: DefaultRequestAuthenticator(
            credentials: credentials,
            cookieNonceAuthenticationEndpoints: cookieNonceAuthenticationEndpoints
        ))
        self.requestAuthenticator = requestAuthenticator
        if let sessionManager {
            self.alamofireSession = sessionManager
        } else {
            let delegate = StreamableUploadSessionDelegate()
            self.alamofireSession = Alamofire.Session(
                configuration: .default,
                delegate: delegate,
                interceptor: requestAuthenticator,
                eventMonitors: [delegate.uploadStreamProvider]
            )
        }

        // Eagerly discover the REST API root URL so that REST requests made immediately after
        // a relaunch use the correct base path.
        // When a discoveryHandler is injected (test mode), always run it so tests can observe
        // which siteURL was extracted. Otherwise, skip when a sessionManager is injected
        // (production heuristic — sessionManager injection implies test mode).
        self.discoveryTask = {
            let siteURL: String? = {
                switch credentials {
                case let .wporg(_, _, siteAddress): return siteAddress
                case let .applicationPassword(_, _, siteAddress): return siteAddress
                case let .wpcom(_, _, siteAddress): return siteAddress
                case .none: return nil
                }
            }()
            guard let siteURL else { return nil }
            if let discoveryHandler {
                return Task { await discoveryHandler(siteURL) }
            }
            guard sessionManager == nil else { return nil }
            return Task {
                guard WordPressRESTAPIRootCache.shared.root(for: siteURL) == nil else { return }
                _ = await WordPressAPIDiscovery().resolveRESTAPIRootURL(for: siteURL)
            }
        }()

        let authenticationMode: RequestAuthenticationMode? = {
            switch credentials {
            case .wporg, .applicationPassword:
                return .appPasswords
            case .wpcom:
                return .jetpackTunnel
            case .none:
                return nil
            }
        }()
        updateAuthenticationMode(authenticationMode)
        if let appPasswordSupportState {
            observeAppPasswordSupportState(appPasswordSupportState)
        }
    }

    /// Executes the specified Network Request. Upon completion, the payload will be sent back to the caller as a Data instance.
    ///
    /// - Important:
    ///     - Authentication Headers will be injected, based on the Network's Credentials.
    ///
    /// - Parameters:
    ///     - request: Request that should be performed.
    ///     - completion: Closure to be executed upon completion.
    ///
    /// - Note:
    ///     - The response body will always be returned (when possible), even when there's a networking error.
    ///       This differs slightly from the standard Alamofire `.validate()` behavior, and it's required so that
    ///       the upper layers can properly detect "Jetpack Tunnel" Errors.
    ///     - Yes. We do the above because the Jetpack Tunnel endpoint doesn't properly relay the correct statusCode.
    ///
    public func responseData(for request: URLRequestConvertible, completion: @escaping (Data?, Error?) -> Void) {
        let (sentRequest, routeReport) = RouteReportingRequest.unwrap(request)
        let convertedRequest = convertRequestIfNeeded(sentRequest.originalResponseRequest)
        performAfterDiscovery(for: convertedRequest) { [weak self] in
            self?.alamofireSession.request(convertedRequest)
                .validateIfRestRequest(for: convertedRequest)
                .responseData { [weak self] response in
                    self?.errorHandler.handleFailureForDirectRequestIfNeeded(
                        originalRequest: sentRequest.originalResponseRequest,
                        convertedRequest: convertedRequest,
                        failure: response.networkingError,
                        statusCode: response.response?.statusCode,
                        onRetry: {
                            self?.responseData(for: request, completion: completion)
                        },
                        onCompletion: {
                            routeReport?.recordRoute(tunneled: convertedRequest is JetpackRequest)
                            let unexpectedError = response.unexpectedResponseError(for: sentRequest, tunneled: convertedRequest is JetpackRequest)
                            if unexpectedError == nil {
                                response.logFailureIfNeeded()
                            }
                            completion(unexpectedError == nil ? response.value : nil, unexpectedError ?? response.networkingError)
                        }
                    )
                }
        }
    }

    /// Executes the specified Network Request. Upon completion, the payload will be sent back to the caller as a Data instance.
    ///
    /// - Important:
    ///     - Authentication Headers will be injected, based on the Network's Credentials.
    ///
    /// - Parameters:
    ///     - request: Request that should be performed.
    ///     - completion: Closure to be executed upon completion.
    ///
    public func responseData(for request: URLRequestConvertible, completion: @escaping (Swift.Result<Data, Error>) -> Void) {
        let (sentRequest, routeReport) = RouteReportingRequest.unwrap(request)
        let convertedRequest = convertRequestIfNeeded(sentRequest.originalResponseRequest)
        performAfterDiscovery(for: convertedRequest) { [weak self] in
            self?.alamofireSession.request(convertedRequest)
                .validateIfRestRequest(for: convertedRequest)
                .responseData { [weak self] response in
                    self?.errorHandler.handleFailureForDirectRequestIfNeeded(
                        originalRequest: sentRequest.originalResponseRequest,
                        convertedRequest: convertedRequest,
                        failure: response.networkingError,
                        statusCode: response.response?.statusCode,
                        onRetry: {
                            self?.responseData(for: request, completion: completion)
                        },
                        onCompletion: {
                            routeReport?.recordRoute(tunneled: convertedRequest is JetpackRequest)
                            let unexpectedError = response.unexpectedResponseError(for: sentRequest, tunneled: convertedRequest is JetpackRequest)
                            if unexpectedError == nil {
                                response.logFailureIfNeeded()
                            }
                            if let error = unexpectedError ?? response.networkingError {
                                completion(.failure(error))
                            } else {
                                completion(response.result.mapError { $0 })
                            }
                        }
                    )
                }
        }
    }

    public func responseDataAndHeaders(for request: URLRequestConvertible,
                                       isolation: isolated (any Actor)?) async throws -> (Data, ResponseHeaders?) {
        let (sentRequest, routeReport) = RouteReportingRequest.unwrap(request)
        let convertedRequest = convertRequestIfNeeded(sentRequest.originalResponseRequest)
        await withDiscoveryIfNeeded(for: convertedRequest, isolation: isolation)
        let sessionRequest = alamofireSession.request(convertedRequest)
            .validateIfRestRequest(for: convertedRequest)
        let response = await sessionRequest.serializingData().response
        let failure = response.networkingError

        if errorHandler.shouldRetryJetpackRequest(
            originalRequest: sentRequest.originalResponseRequest,
            convertedRequest: convertedRequest,
            failure: failure
        ) {
            return try await responseDataAndHeaders(for: request, isolation: isolation)
        }

        errorHandler.flagSiteAsUnsupportedForAppPasswordIfNeeded(originalRequest: sentRequest.originalResponseRequest, failure: failure)
        errorHandler.recordConnectionIfNeeded(convertedRequest: convertedRequest, statusCode: response.response?.statusCode)
        routeReport?.recordRoute(tunneled: convertedRequest is JetpackRequest)
        let unexpectedError = response.unexpectedResponseError(for: sentRequest, tunneled: convertedRequest is JetpackRequest)
        if unexpectedError == nil {
            response.logFailureIfNeeded()
        }

        if let error = unexpectedError ?? response.networkingError {
            throw error
        }
        switch response.result {
            case .success(let data):
                return (data, response.response?.headers.dictionary)
            case .failure(let error):
                throw error
        }
    }

    /// A Jetpack request that the converter leaves alone goes through the tunnel; one it turns into a
    /// `RESTRequest` goes directly to the site with an application password.
    ///
    /// Answered from the converter's current state, so it describes the next request rather than one
    /// already answered: a direct request can fall back to the tunnel, and the converter can be swapped
    /// while a request is in flight. The route of an answered request is recorded on the
    /// `RouteReportingRequest` that `Remote` sends instead.
    ///
    public func usesJetpackTunnel(for request: URLRequestConvertible) -> Bool {
        guard request.originalResponseRequest is JetpackRequest else {
            return false
        }
        return !requestConverter.convertsToDirectRequest(request.originalResponseRequest)
    }

    /// Executes the specified Network Request. Upon completion, the payload or error will be emitted to the publisher.
    /// Only one value will be emitted and the request cannot be retried.
    ///
    /// - Important:
    ///     - Authentication Headers will be injected, based on the Network's Credentials.
    ///
    /// - Parameter request: Request that should be performed.
    /// - Returns: A publisher that emits the result of the given request.
    public func responseDataPublisher(for request: URLRequestConvertible) -> AnyPublisher<Swift.Result<Data, Error>, Never> {
        return Future() { [weak self] promise in
            guard let self else { return }
            let (sentRequest, routeReport) = RouteReportingRequest.unwrap(request)
            let convertedRequest = self.convertRequestIfNeeded(sentRequest)
            self.performAfterDiscovery(for: convertedRequest) { [weak self] in
                self?.alamofireSession
                    .request(convertedRequest)
                    .validateIfRestRequest(for: convertedRequest)
                    .responseData { [weak self] response in
                        self?.errorHandler.handleFailureForDirectRequestIfNeeded(
                            originalRequest: sentRequest,
                            convertedRequest: convertedRequest,
                            failure: response.networkingError,
                            statusCode: response.response?.statusCode,
                            onRetry: {
                                self?.responseData(for: request) { result in
                                    promise(.success(result))
                                }
                            },
                            onCompletion: {
                                routeReport?.recordRoute(tunneled: convertedRequest is JetpackRequest)
                                response.logFailureIfNeeded()
                                if let error = response.networkingError {
                                    promise(.success(.failure(error)))
                                } else {
                                    promise(.success(response.result.mapError { $0 }))
                                }
                            }
                        )
                    }
            }
        }.eraseToAnyPublisher()
    }

    public func uploadMultipartFormData(multipartFormData: @escaping (MultipartFormData) -> Void,
                                        to request: URLRequestConvertible,
                                        completion: @escaping (Data?, Error?) -> Void) {
        let (sentRequest, routeReport) = RouteReportingRequest.unwrap(request)
        let convertedRequest = self.convertRequestIfNeeded(sentRequest)
        performAfterDiscovery(for: convertedRequest) { [weak self] in
            self?.alamofireSession
                .upload(multipartFormData: multipartFormData, with: convertedRequest)
                .responseData { [weak self] response in
                    self?.errorHandler.handleFailureForDirectRequestIfNeeded(
                        originalRequest: sentRequest,
                        convertedRequest: convertedRequest,
                        failure: response.networkingError,
                        statusCode: response.response?.statusCode,
                        onRetry: {
                            self?.uploadMultipartFormData(multipartFormData: multipartFormData, to: request, completion: completion)
                        },
                        onCompletion: {
                            routeReport?.recordRoute(tunneled: convertedRequest is JetpackRequest)
                            completion(response.value, response.error)
                        }
                    )
                }
        }
    }
}

private extension AlamofireNetwork {

    func observeAppPasswordSupportState(_ appPasswordSupportState: AnyPublisher<Bool, Never>) {
        let subscription = appPasswordSupportState
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.updateAppPasswordSwitching(enabled: enabled)
            }
        subscriptions.withLockUnchecked { $0.appPasswordSupport = subscription }
    }

    func updateAppPasswordSwitching(enabled: Bool) {
        guard let credentials, case .wpcom = credentials else { return }
        if enabled, let selectedSite {
            observeSelectedSite(selectedSite)
        } else {
            setRequestConverter(RequestConverter(siteAddress: nil))
            requestAuthenticator.updateAuthenticator(DefaultRequestAuthenticator(credentials: credentials))
            requestAuthenticator.delegate = nil
            updateAuthenticationMode(.jetpackTunnel)
            subscriptions.withLockUnchecked { $0.site = nil }
        }
    }

    /// Updates `requestConverter` and `requestAuthenticator` when selected site changes
    ///
    func observeSelectedSite(_ selectedSite: AnyPublisher<JetpackSite?, Never>) {
        let subscription = selectedSite
            .removeDuplicates()
            .combineLatest(userDefaults.publisher(for: \.applicationPasswordUnsupportedList))
            .sink { [weak self] site, unsupportedList in
                guard let self else { return }
                guard let site, site.applicationPasswordAvailable,
                      errorHandler.siteFlaggedAsUnsupported(
                        siteID: site.siteID,
                        unsupportedList: unsupportedList
                      ) == false else {
                    setRequestConverter(RequestConverter(siteAddress: nil))
                    requestAuthenticator.updateAuthenticator(DefaultRequestAuthenticator(credentials: credentials))
                    requestAuthenticator.delegate = nil
                    updateAuthenticationMode(.jetpackTunnel)
                    return
                }
                setRequestConverter(RequestConverter(siteAddress: site.siteAddress))
                requestAuthenticator.updateAuthenticator(DefaultRequestAuthenticator(
                    credentials: credentials,
                    selectedSite: site,
                    network: self
                ))
                requestAuthenticator.delegate = self
                errorHandler.prepareAppPasswordSupport(for: site.siteID) // reset failure count
                updateAuthenticationMode(.appPasswordsWithJetpack)
            }
        subscriptions.withLockUnchecked { $0.site = subscription }
    }

    func setRequestConverter(_ requestConverter: RequestConverter) {
        routing.withLock { $0.requestConverter = requestConverter }
    }

    func updateAuthenticationMode(_ mode: RequestAuthenticationMode?) {
        DispatchQueue.main.async { [weak self] in
            self?.routing.withLock { $0.authenticationMode = mode }
        }
    }
}

// MARK: Helper methods for error handling
//
private extension AlamofireNetwork {
    func convertRequestIfNeeded(_ request: URLRequestConvertible) -> URLRequestConvertible {
        if errorHandler.isRequestRetried(request) {
            return request // do not convert
        }
        return requestConverter.convert(request)
    }

    /// Waits for REST API discovery to complete before invoking `work` for REST requests.
    /// For non-REST requests, `work` is called immediately on the current call stack.
    ///
    func performAfterDiscovery(for request: URLRequestConvertible, work: @escaping () -> Void) {
        if request is RESTRequest, let discoveryTask {
            Task { await discoveryTask.value; work() }
        } else {
            work()
        }
    }

    /// Awaits REST API discovery for REST requests. No-op for non-REST requests.
    ///
    func withDiscoveryIfNeeded(for request: URLRequestConvertible,
                               isolation: isolated (any Actor)?) async {
        guard request is RESTRequest, let discoveryTask else { return }
        await discoveryTask.value
    }
}

// MARK: `RequestProcessorDelegate` conformance
//
extension AlamofireNetwork: RequestProcessorDelegate {
    func didFailToAuthenticateRequestWithAppPassword(siteID: Int64, error: Error) {
        errorHandler.flagSiteAsUnsupported(
            for: siteID,
            flow: .appPasswordGeneration,
            cause: .majorError,
            error: error
        )
    }
}


private extension DataRequest {
    /// Validates only for `RESTRequest`
    ///
    ///   Only `RESTRequest` needs to be checked for status codes and retried if applicable by `RequestProcessor`
    ///
    func validateIfRestRequest(for request: URLRequestConvertible) -> Self {
        guard request is RESTRequest else {
            return self
        }
        return validate()
    }
}

// MARK: - Alamofire.DataResponse: Helper Methods
//
extension Alamofire.DataResponse {

    /// Returns the Networking Layer Error (if any):
    ///
    ///     -   Whenever the statusCode is not within the [200, 300) range.
    ///     -   Whenever there's a `NSURLErrorDomain` error: Bad Certificate, Unreachable, Cancelled (and few others!)
    ///
    /// NOTE: that we're not doing the standard Alamofire Validation, because the stock routine, on error, will never relay
    /// back the response body. And since the Jetpack Tunneling API does not relay the proper statusCodes, we're left in
    /// the dark.
    ///
    /// Precisely: Request Timeout should be a 408, but we just get a 400, with the details in the response's body.
    ///
    var networkingError: Error? {

        // Passthru URL Errors: These are right there, even without calling Alamofire's validation.
        if let error = error as NSError?, error.domain == NSURLErrorDomain {
            return error
        }

        if case .some(AFError.requestRetryFailed) = error?.asAFError {
            return error?.asAFError
        }

        return response.flatMap { response in
            NetworkError(responseData: data,
                         statusCode: response.statusCode)
        }
    }
}

// MARK: - Helper extension to save internal flag for app password availability
//
extension UserDefaults {
    @objc dynamic var applicationPasswordUnsupportedList: [String: Date] {
        get { value(forKey: Key.applicationPasswordUnsupportedList.rawValue) as? [String: Date] ?? [:] }
        set { setValue(newValue, forKey: Key.applicationPasswordUnsupportedList.rawValue) }
    }

    enum Key: String {
        case applicationPasswordUnsupportedList
    }
}
