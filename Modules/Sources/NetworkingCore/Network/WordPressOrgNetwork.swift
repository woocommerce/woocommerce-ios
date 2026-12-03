import Alamofire
import Combine
import Foundation
import os

/// Configuration for handling cookie nonce authentication.
///
public struct CookieNonceAuthenticatorConfiguration {
    let username: String
    let password: String
    let endpoints: CookieNonceAuthenticationEndpoints

    public init(username: String, password: String, endpoints: CookieNonceAuthenticationEndpoints) {
        self.username = username
        self.password = password
        self.endpoints = endpoints
    }
}

/// Class to handle WP.org REST API requests.
///
public final class WordPressOrgNetwork: Network, RouteReportingNetwork {

    private let authenticator: CookieNonceAuthenticator
    private let userAgent: String?
    private let requestConverter: RequestConverter

    /// Created on first use, like the `lazy var` it replaces; the lock makes the first use safe from any thread.
    /// `OSAllocatedUnfairLock` rather than `Mutex`, which needs watchOS 11.
    private let lazySession = OSAllocatedUnfairLock<Alamofire.Session?>(initialState: nil)

    private var alamofireSession: Alamofire.Session {
        lazySession.withLock { session in
            if let session {
                return session
            }
            let newSession = makeSession(configuration: .default)
            session = newSession
            return newSession
        }
    }

    public var session: URLSession { alamofireSession.session }

    public init(configuration: CookieNonceAuthenticatorConfiguration,
                siteAddress: String,
                userAgent: String = UserAgent.defaultUserAgent) {
        self.authenticator = CookieNonceAuthenticator(configuration: configuration)
        self.userAgent = userAgent
        self.requestConverter = RequestConverter(siteAddress: siteAddress)
    }

    /// This network converts eligible Jetpack requests to direct calls just like `AlamofireNetwork`, so
    /// only a request the converter leaves alone counts as tunnelled.
    ///
    public func usesJetpackTunnel(for request: URLRequestConvertible) -> Bool {
        request.originalResponseRequest is JetpackRequest && !requestConverter.convertsToDirectRequest(request.originalResponseRequest)
    }

    /// Executes the specified Network Request. Upon completion, the payload will be sent back to the caller as a Data instance.
    ///
    /// - Important:
    ///     - User agent and authenticator from the initializer will be injected through the `validate` call.
    ///
    /// - Parameters:
    ///     - request: Request that should be performed.
    ///     - completion: Closure to be executed upon completion.
    ///
    public func responseData(for request: URLRequestConvertible, completion: @escaping (Data?, Error?) -> Void) {
        let (sentRequest, routeReport) = RouteReportingRequest.unwrap(request)
        let responsePolicy = sentRequest as? UnexpectedResponseRequest
        let request = requestConverter.convert(sentRequest.originalResponseRequest)
        routeReport?.recordRoute(tunneled: request is JetpackRequest)
        alamofireSession.request(request)
            .validate()
            .responseData { response in
                do {
                    try Self.validateResponse(response.data)
                    if let responsePolicy, let error = response.unexpectedResponseError(for: responsePolicy, tunneled: request is JetpackRequest) {
                        throw error
                    }
                    completion(response.value, response.networkingError)
                } catch {
                    completion(nil, error)
                }
            }
    }

    /// Executes the specified Network Request. Upon completion, the payload will be sent back to the caller as a Data instance.
    ///
    /// - Important:
    ///     - User agent and authenticator from the initializer will be injected through the `validate` call..
    ///
    /// - Parameters:
    ///     - request: Request that should be performed.
    ///     - completion: Closure to be executed upon completion.
    ///
    public func responseData(for request: URLRequestConvertible, completion: @escaping (Swift.Result<Data, Error>) -> Void) {
        let (sentRequest, routeReport) = RouteReportingRequest.unwrap(request)
        let responsePolicy = sentRequest as? UnexpectedResponseRequest
        let request = requestConverter.convert(sentRequest.originalResponseRequest)
        routeReport?.recordRoute(tunneled: request is JetpackRequest)
        alamofireSession.request(request)
            .validate()
            .responseData { response in
                do {
                    try Self.validateResponse(response.data)
                    if let responsePolicy, let error = response.unexpectedResponseError(for: responsePolicy, tunneled: request is JetpackRequest) {
                        throw error
                    }
                    completion(response.result.mapError { $0 })
                } catch {
                    completion(.failure(error))
                }
            }
    }

    public func responseDataAndHeaders(for request: URLRequestConvertible,
                                       isolation: isolated (any Actor)?) async throws -> (Data, ResponseHeaders?) {
        let (sentRequest, routeReport) = RouteReportingRequest.unwrap(request)
        let responsePolicy = sentRequest as? UnexpectedResponseRequest
        let request = requestConverter.convert(sentRequest.originalResponseRequest)
        routeReport?.recordRoute(tunneled: request is JetpackRequest)
        let sessionRequest = alamofireSession.request(request).validate()
        let response = await sessionRequest.serializingData().response
        do {
            try Self.validateResponse(response.data)
            if let responsePolicy, let error = response.unexpectedResponseError(for: responsePolicy, tunneled: request is JetpackRequest) {
                throw error
            }
            switch response.result {
                case .success(let data):
                    return (data, response.response?.headers.dictionary)
                case .failure(let error):
                    throw error
            }
        } catch {
            throw error
        }
    }

    /// Executes the specified Network Request. Upon completion, the payload or error will be emitted to the publisher.
    /// Only one value will be emitted and the request cannot be retried.
    ///
    /// - Important:
    ///     - User agent and authenticator from the initializer will be injected through the `validate` call..
    ///
    /// - Parameter request: Request that should be performed.
    /// - Returns: A publisher that emits the result of the given request.
    public func responseDataPublisher(for request: URLRequestConvertible) -> AnyPublisher<Swift.Result<Data, Error>, Never> {
        let (sentRequest, routeReport) = RouteReportingRequest.unwrap(request)
        let request = requestConverter.convert(sentRequest)
        routeReport?.recordRoute(tunneled: request is JetpackRequest)
        return Future() { [weak self] promise in
            guard let self else { return }
            self.alamofireSession.request(request).validate().responseData { response in
                do {
                    try Self.validateResponse(response.data)
                    let result: Result<Data, Error> = response.result.mapError { $0 }
                    promise(Swift.Result.success(result))
                } catch {
                    promise(Swift.Result.success(.failure(error)))
                }
            }
        }.eraseToAnyPublisher()
    }

    public func uploadMultipartFormData(multipartFormData: @escaping (MultipartFormData) -> Void,
                                        to request: URLRequestConvertible,
                                        completion: @escaping (Data?, Error?) -> Void) {
        let (sentRequest, routeReport) = RouteReportingRequest.unwrap(request)
        let request = requestConverter.convert(sentRequest)
        routeReport?.recordRoute(tunneled: request is JetpackRequest)
        alamofireSession
            .upload(multipartFormData: multipartFormData, with: request)
            .responseData() { response in
                do {
                    try Self.validateResponse(response.data)
                    completion(response.value, response.error)
                } catch {
                    completion(nil, error)
                }
            }
    }
}

private extension WordPressOrgNetwork {
    /// Creates a session manager with injected user agent and authenticator for handling cookie-nonce/token
    ///
    func makeSession(configuration sessionConfiguration: URLSessionConfiguration) -> Alamofire.Session {
        var additionalHeaders: [String: AnyObject] = [:]
        if let userAgent = self.userAgent {
            additionalHeaders["User-Agent"] = userAgent as AnyObject?
        }

        sessionConfiguration.httpAdditionalHeaders = additionalHeaders

        let delegate = StreamableUploadSessionDelegate()
        return Alamofire.Session(
            configuration: sessionConfiguration,
            delegate: delegate,
            interceptor: authenticator,
            eventMonitors: [delegate.uploadStreamProvider]
        )
    }

    /// Validates whether the REST API request failed with an invalid cookie nonce.
    ///
    static func validateResponse(_ data: Data?) throws {
        if let data,
           let error = try? JSONDecoder().decode(ErrorResponse.self, from: data),
           error.code == "rest_cookie_invalid_nonce" {
            throw NetworkError.invalidCookieNonce
        }
    }
}

private extension WordPressOrgNetwork {
    /// Error response for REST API requests.
    struct ErrorResponse: Decodable {
        /// Error code
        let code: String

        /// Error message
        let message: String
    }
}
