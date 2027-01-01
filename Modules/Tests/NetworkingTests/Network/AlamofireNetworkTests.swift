import Alamofire
import CocoaLumberjackSwift
import Combine
import Synchronization
import XCTest
@testable import Networking
@testable import NetworkingCore

/// AlamofireNetwork Tests
///
final class AlamofireNetworkTests: XCTestCase {
    private var responseDataSubscription: AnyCancellable?
    private var userDefaults: UserDefaults!
    private let userDefaultsKey = "alamofireNetworkTestsKey"

    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: UUID().uuidString)
    }

    override func tearDown() {
        MockURLProtocol.Mocks.reset()
        super.tearDown()
    }

    @MainActor
    func test_remote_when_opted_in_mapper_fails_then_preserves_successful_response_metadata() throws {
        // Given
        let request = RESTRequest(siteURL: "https://example.com", method: .get, path: "wp/v2/users/me")
        MockURLProtocol.Mocks.mockResponse(["code": "blocked", "message": "Contact admin@example.com", "data": "private-sentinel"],
                                          statusCode: 202, for: try request.asURLRequest(),
                                          headers: ["Content-Type": "application/json; charset=utf-8"])
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol())
        let remote = Remote(network: network)

        // When
        let result: Result<User, Error> = waitFor { promise in
            remote.enqueue(request, mapper: UserMapper(siteID: 123), detectUnexpectedResponses: true, completion: promise)
        }

        // Then
        let error = try XCTUnwrap(result.failure as? UnexpectedStoreResponseError)
        XCTAssertEqual(error.kind, .unexpectedContent)
        XCTAssertEqual(error.statusCode, 202)
        XCTAssertEqual(error.diagnostics?.contentType, "application/json")
        XCTAssertEqual(error.diagnostics?.excerpt, "blocked | Contact [email]")
    }

    @MainActor
    func test_remote_async_when_opted_in_mapper_fails_then_preserves_successful_response_metadata() async throws {
        // Given
        let request = RESTRequest(siteURL: "https://example.com", method: .get, path: "wp/v2/users/me")
        MockURLProtocol.Mocks.mockResponse(["code": "blocked", "message": "Contact admin@example.com", "data": "private-sentinel"],
                                          statusCode: 202, for: try request.asURLRequest(),
                                          headers: ["Content-Type": "application/json; charset=utf-8"])
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol())
        let remote = Remote(network: network)

        // When
        do {
            _ = try await remote.enqueue(request, mapper: UserMapper(siteID: 123), detectUnexpectedResponses: true)
            XCTFail("Expected a malformed user response")
        } catch {
            // Then
            let error = try XCTUnwrap(error as? UnexpectedStoreResponseError)
            XCTAssertEqual(error.kind, .unexpectedContent)
            XCTAssertEqual(error.statusCode, 202)
            XCTAssertEqual(error.diagnostics?.contentType, "application/json")
            XCTAssertEqual(error.diagnostics?.excerpt, "blocked | Contact [email]")
        }
    }

    func test_responseData_when_direct_500_is_opted_in_then_preserves_status_in_typed_error() throws {
        // Given
        let request = RESTRequest(siteURL: "https://example.com", method: .get, path: "wp-json")
        MockURLProtocol.Mocks.mockResponse(["code": "critical_error"], statusCode: 500, for: try request.asURLRequest())
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol())
        // When
        let error = waitFor { promise in
            network.responseData(for: UnexpectedResponseRequest(original: request)) { _, error in promise(error) }
        }
        // Then
        XCTAssertEqual((error as? UnexpectedStoreResponseError)?.kind, .unacceptableStatusCode)
        XCTAssertEqual((error as? UnexpectedStoreResponseError)?.statusCode, 500)
    }

    func test_responseData_when_known_501_is_opted_in_then_preserves_disabled_password_error() throws {
        // Given
        let request = RESTRequest(siteURL: "https://example.com", method: .post, path: "wp-json")
        MockURLProtocol.Mocks.mockResponse(["code": "application_passwords_disabled"], statusCode: 501, for: try request.asURLRequest())
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol())
        // When
        let error = waitFor { promise in
            network.responseData(for: UnexpectedResponseRequest(original: request)) { _, error in promise(error) }
        }
        // Then
        XCTAssertEqual(error as? ApplicationPasswordUseCaseError, .applicationPasswordsDisabled)
    }

    func test_requests_when_response_is_page_then_log_one_excerpt_each() throws {
        // Given
        let paths = ["log/callback", "log/result", "log/async", "log/publisher"]
        let requests = paths.map { RESTRequest(siteURL: "https://example.com", method: .get, path: $0) }
        for request in requests {
            MockURLProtocol.Mocks.mockPage("<html><body>Just a moment...</body></html>", statusCode: 403, for: try request.asURLRequest())
        }
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol())
        let logger = MessageLogger()
        DDLog.add(logger)
        defer { DDLog.remove(logger) }

        // When
        network.responseData(for: requests[0]) { (_: Data?, _: Error?) in }
        network.responseData(for: requests[1]) { (_: Result<Data, Error>) in }
        let asyncRequest = requests[2]
        Task { _ = try? await network.responseDataAndHeaders(for: asyncRequest) }
        responseDataSubscription = network.responseDataPublisher(for: requests[3]).sink { _ in }

        // Then
        for path in paths {
            waitUntil { logger.messages.contains { $0.contains(path) } }
            let messages = logger.messages.filter { $0.contains(path) }
            XCTAssertEqual(messages.count, 1, path)
            XCTAssertTrue(messages.first?.contains("excerpt=Just a moment...") == true, path)
        }
    }

    // MARK: - `responseData` with data and error in the callback

    func test_responseData_completion_block_returns_NetworkError_unacceptableStatusCode_when_status_code_is_invalid() throws {
        // Given
        let request = JetpackRequest(wooApiVersion: .mark1,
                                     method: .get,
                                     siteID: 1,
                                     path: "test")
        let urlRequest = try XCTUnwrap(try? request.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(["error": "http_request_failed"], statusCode: 401, for: urlRequest)

        // When
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil, sessionManager: createSessionWithMockURLProtocol())
        let error = waitFor { promise in
            network.responseData(for: request) { _, error in
                promise(error)
            }
        }

        // Then
        let responseData = try JSONSerialization.data(withJSONObject: ["error": "http_request_failed"])
        assertEqual(NetworkError.unacceptableStatusCode(statusCode: 401, response: responseData), error as? NetworkError)
    }

    func test_responseData_completion_block_returns_NetworkError_notFound_when_status_code_is_404() throws {
        // Given
        let request = JetpackRequest(wooApiVersion: .mark1,
                                     method: .get,
                                     siteID: 1,
                                     path: "test")
        let urlRequest = try XCTUnwrap(try? request.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(["error": "not_found"], statusCode: 404, for: urlRequest)

        // When
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil, sessionManager: createSessionWithMockURLProtocol())
        let error = waitFor { promise in
            network.responseData(for: request) { _, error in
                promise(error)
            }
        }

        // Then
        let responseData = try JSONSerialization.data(withJSONObject: ["error": "not_found"])
        assertEqual(NetworkError.notFound(response: responseData), error as? NetworkError)
    }

    func test_responseData_completion_block_returns_nil_error_when_status_code_is_200() throws {
        // Given
        let request = JetpackRequest(wooApiVersion: .mark1,
                                     method: .get,
                                     siteID: 1,
                                     path: "test")
        let urlRequest = try XCTUnwrap(try? request.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(["error": "http_request_failed"], statusCode: 200, for: urlRequest)

        // When
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil, sessionManager: createSessionWithMockURLProtocol())
        let error = waitFor { promise in
            network.responseData(for: request) { _, error in
                promise(error)
            }
        }

        // Then
        XCTAssertNil(error)
    }

    // MARK: - `responseData` with `Result` in the callback

    func test_responseData_completion_result_returns_NetworkError_unacceptableStatusCode_when_status_code_is_invalid() throws {
        // Given
        let request = JetpackRequest(wooApiVersion: .mark1,
                                     method: .get,
                                     siteID: 1,
                                     path: "test")
        let urlRequest = try XCTUnwrap(try? request.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(["error": "http_request_failed"], statusCode: 500, for: urlRequest)

        // When
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil, sessionManager: createSessionWithMockURLProtocol())
        let result = waitFor { promise in
            network.responseData(for: request) { result in
                promise(result)
            }
        }

        // Then
        let responseData = try JSONSerialization.data(withJSONObject: ["error": "http_request_failed"])
        assertEqual(NetworkError.unacceptableStatusCode(statusCode: 500, response: responseData), result.failure as? NetworkError)
    }

    func test_responseData_completion_result_returns_success_when_status_code_is_200() throws {
        // Given
        let request = JetpackRequest(wooApiVersion: .mark1,
                                     method: .get,
                                     siteID: 1,
                                     path: "test")
        let urlRequest = try XCTUnwrap(try? request.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(["error": "http_request_failed"], statusCode: 200, for: urlRequest)

        // When
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil, sessionManager: createSessionWithMockURLProtocol())
        let result = waitFor { promise in
            network.responseData(for: request) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
    }

    // MARK: - `responseDataPublisher`

    func test_responseDataPublisher_returns_NetworkError_unacceptableStatusCode_when_status_code_is_invalid() throws {
        // Given
        let request = JetpackRequest(wooApiVersion: .mark1,
                                     method: .get,
                                     siteID: 1,
                                     path: "test")
        let urlRequest = try XCTUnwrap(try? request.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(["error": "http_request_failed"], statusCode: 500, for: urlRequest)

        // When
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil, sessionManager: createSessionWithMockURLProtocol())
        let result = waitFor { promise in
            self.responseDataSubscription = network.responseDataPublisher(for: request)
                .sink { result in
                    promise(result)
                }
        }

        // Then
        let responseData = try JSONSerialization.data(withJSONObject: ["error": "http_request_failed"])
        assertEqual(NetworkError.unacceptableStatusCode(statusCode: 500, response: responseData), result.failure as? NetworkError)
    }

    func test_responseDataPublisher_returns_success_when_status_code_is_200() throws {
        // Given
        let request = JetpackRequest(wooApiVersion: .mark1,
                                     method: .get,
                                     siteID: 1,
                                     path: "test")
        let urlRequest = try XCTUnwrap(try? request.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(["error": "http_request_failed"], statusCode: 200, for: urlRequest)

        // When
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil, sessionManager: createSessionWithMockURLProtocol())
        let result = waitFor { promise in
            self.responseDataSubscription = network.responseDataPublisher(for: request)
                .sink { result in
                    promise(result)
                }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
    }

    // MARK: - `didFailToAuthenticateRequestWithAppPassword`

    func test_didFailToAuthenticateRequestWithAppPassword_adds_siteID_to_unsupported_list() {
        // Given
        let siteID: Int64 = 123
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil, userDefaults: userDefaults)
        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.isEmpty)

        // When
        network.didFailToAuthenticateRequestWithAppPassword(siteID: siteID, error: NetworkError.notFound(response: nil))

        // Then
        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.keys.contains(String(siteID)))
    }

    func test_didFailToAuthenticateRequestWithAppPassword_appends_to_existing_unsupported_list() {
        // Given
        let existingSiteID: Int64 = 456
        let newSiteID: Int64 = 123
        userDefaults.applicationPasswordUnsupportedList = [String(existingSiteID): Date()]
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil, userDefaults: userDefaults)

        // When
        network.didFailToAuthenticateRequestWithAppPassword(siteID: newSiteID, error: NetworkError.notFound(response: nil))

        // Then
        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.keys.contains(String(existingSiteID)))
        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.keys.contains(String(newSiteID)))
    }

    // MARK: - Session Initialization Tests

    func test_concurrent_requests_do_not_fail_with_sessionDeinitialized_error() async throws {
        // Given
        let url = try XCTUnwrap(URL(string: "http://localhost:991929281"))
        let request = URLRequest(url: url, timeoutInterval: 0.001)
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil)

        // When
        async let request1 = network.responseDataAndHeaders(for: request)
        async let request2 = network.responseDataAndHeaders(for: request)
        async let request3 = network.responseDataAndHeaders(for: request)

        do {
            _ = try await [request1, request2, request3]
            XCTFail("Requests should fail")
        } catch Alamofire.AFError.sessionDeinitialized {
            XCTFail("Requests should not fail with sessionDeinitialized error")
        } catch {
            // Then
            XCTAssertTrue(true)
        }
    }

    // MARK: - Jetpack tunnel detection

    func test_usesJetpackTunnel_when_no_site_is_selected_then_it_is_true_for_a_jetpack_request() {
        // Given
        let network = AlamofireNetwork(credentials: createWPComCredentials(),
                                       selectedSite: nil,
                                       appPasswordSupportState: nil,
                                       userDefaults: userDefaults,
                                       sessionManager: createSessionWithMockURLProtocol())
        let request = createJetpackRequest(siteID: 123, path: "products")

        // When
        let usesTunnel = network.usesJetpackTunnel(for: request)

        // Then
        XCTAssertTrue(usesTunnel)
    }

    func test_usesJetpackTunnel_when_the_site_uses_application_passwords_then_it_is_false_for_a_convertible_request() {
        // Given
        let network = createNetworkWithSelectedSite(siteID: 123, userDefaults: userDefaults)
        let request = createJetpackRequest(siteID: 123, path: "products")

        // When
        let usesTunnel = network.usesJetpackTunnel(for: request)

        // Then
        XCTAssertFalse(usesTunnel)
    }

    func test_usesJetpackTunnel_when_the_site_uses_application_passwords_then_it_is_true_for_a_tunnel_only_request() {
        // Given
        let network = createNetworkWithSelectedSite(siteID: 123, userDefaults: userDefaults)
        let request = JetpackRequest(wooApiVersion: .mark3,
                                     method: .get,
                                     siteID: 123,
                                     path: "products",
                                     parameters: nil,
                                     availableAsRESTRequest: false)

        // When
        let usesTunnel = network.usesJetpackTunnel(for: request)

        // Then
        XCTAssertTrue(usesTunnel)
    }

    func test_usesJetpackTunnel_when_the_selected_site_has_no_application_password_then_it_is_true_for_a_convertible_request() {
        // Given
        let site = JetpackSite(siteID: 123, siteAddress: "https://example.com", applicationPasswordAvailable: false)
        let network = AlamofireNetwork(credentials: createWPComCredentials(),
                                       selectedSite: Just(site).eraseToAnyPublisher(),
                                       appPasswordSupportState: Just(true).eraseToAnyPublisher(),
                                       userDefaults: userDefaults,
                                       sessionManager: createSessionWithMockURLProtocol())
        let request = createJetpackRequest(siteID: 123, path: "products")

        // When
        let usesTunnel = network.usesJetpackTunnel(for: request)

        // Then
        XCTAssertTrue(usesTunnel)
    }

    func test_usesJetpackTunnel_when_application_password_switching_is_off_then_it_is_true_for_a_convertible_request() {
        // Given
        let network = createNetworkWithSelectedSite(siteID: 123, userDefaults: userDefaults, appPasswordSupport: Just(false).eraseToAnyPublisher())
        let request = createJetpackRequest(siteID: 123, path: "products")

        // When
        let usesTunnel = network.usesJetpackTunnel(for: request)

        // Then
        XCTAssertTrue(usesTunnel)
    }

    func test_responseData_with_completion_when_opted_in_direct_request_fails_then_returns_tunnel_success() throws {
        // Given
        let siteID: Int64 = 123
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "products")
        let restRequest = createRESTRequest(path: "products")
        let network = createNetworkWithSelectedSite(siteID: siteID)

        try setupMockForDirectRequestFailure(jetpackRequest: jetpackRequest,
                                             restRequest: restRequest,
                                             failureStatusCode: 500,
                                             failureResponse: ["error": "unauthorized"])

        // When
        let result = waitFor { promise in
            network.responseData(for: UnexpectedResponseRequest(original: jetpackRequest)) { data, error in
                promise((data, error))
            }
        }

        // Then
        XCTAssertNil(result.1)
        XCTAssertNotNil(result.0)
        let responseDict = try JSONSerialization.jsonObject(with: try XCTUnwrap(result.0), options: []) as? [String: String]
        XCTAssertEqual(responseDict?["success"], "data")
    }

    func test_responseData_with_result_when_opted_in_direct_request_fails_then_returns_tunnel_success() throws {
        // Given
        let siteID: Int64 = 456
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "orders")
        let restRequest = createRESTRequest(path: "orders")
        let network = createNetworkWithSelectedSite(siteID: siteID)

        try setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                             restRequest: restRequest,
                                                             failureStatusCode: 500,
                                                             failureResponse: ["error": "forbidden"],
                                                             successResponse: ["success": "orders"])

        // When
        let result = waitFor { promise in
            network.responseData(for: UnexpectedResponseRequest(original: jetpackRequest)) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let data = try XCTUnwrap(result.get())
        let responseDict = try JSONSerialization.jsonObject(with: data, options: []) as? [String: String]
        XCTAssertEqual(responseDict?["success"], "orders")
    }

    @MainActor
    func test_responseDataAndHeaders_when_opted_in_direct_request_fails_then_returns_tunnel_success() async throws {
        // Given
        let siteID: Int64 = 101
        let testParameters: RequestParameterDictionary = ["name": "Test Product"]
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "products", method: .post, parameters: testParameters)
        let restRequest = createRESTRequest(path: "products", method: .post, parameters: testParameters)
        let network = createNetworkWithSelectedSite(siteID: siteID)

        try setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                             restRequest: restRequest,
                                                             failureStatusCode: 500,
                                                             failureResponse: ["error": "rate_limited"],
                                                             successResponse: ["product": "created"])

        // When
        let result = try await network.responseDataAndHeaders(for: UnexpectedResponseRequest(original: jetpackRequest))

        // Then
        let responseDict = try JSONSerialization.jsonObject(with: result.0, options: []) as? [String: String]
        XCTAssertEqual(responseDict?["product"], "created")
    }

    // MARK: - Reported route

    func test_responseData_with_completion_when_direct_request_succeeds_then_reports_the_direct_route() throws {
        // Given
        let siteID: Int64 = 123
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "products")
        let restRequest = createRESTRequest(path: "products")
        MockURLProtocol.Mocks.mockResponse(["success": "data"], statusCode: 200, for: try restRequest.asURLRequest())
        let network = createNetworkWithSelectedSite(siteID: siteID, userDefaults: userDefaults)
        let route = RouteReportingRequest(jetpackRequest)

        // When
        waitForExpectation { expectation in
            network.responseData(for: route) { _, _ in
                expectation.fulfill()
            }
        }

        // Then
        XCTAssertEqual(route.tunneled, false)
    }

    /// A 500 does not mark the site unsupported, so the converter still sends the next request directly
    /// while this one was answered by the tunnel.
    ///
    func test_responseData_with_completion_when_direct_request_fails_with_500_and_falls_back_then_reports_the_tunnel_route() throws {
        // Given
        let siteID: Int64 = 123
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "orders")
        let restRequest = createRESTRequest(path: "orders")
        try setupMockForDirectRequestFailure(jetpackRequest: jetpackRequest, restRequest: restRequest, failureStatusCode: 500)
        let network = createNetworkWithSelectedSite(siteID: siteID, userDefaults: userDefaults)
        let route = RouteReportingRequest(jetpackRequest)

        // When
        waitForExpectation { expectation in
            network.responseData(for: route) { _, _ in
                expectation.fulfill()
            }
        }

        // Then
        XCTAssertEqual(route.tunneled, true)
        XCTAssertFalse(network.usesJetpackTunnel(for: jetpackRequest))
    }

    func test_responseDataAndHeaders_when_direct_request_fails_with_500_and_falls_back_then_reports_the_tunnel_route() async throws {
        // Given
        let siteID: Int64 = 123
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "orders")
        let restRequest = createRESTRequest(path: "orders")
        try setupMockForDirectRequestFailure(jetpackRequest: jetpackRequest, restRequest: restRequest, failureStatusCode: 500)
        let network = createNetworkWithSelectedSite(siteID: siteID, userDefaults: userDefaults)
        let route = RouteReportingRequest(jetpackRequest)

        // When
        _ = try await network.responseDataAndHeaders(for: route)

        // Then
        XCTAssertEqual(route.tunneled, true)
        XCTAssertFalse(network.usesJetpackTunnel(for: jetpackRequest))
    }

    // MARK: - Recovery of self-hosted stores

    @MainActor
    func test_responseDataAndHeaders_when_a_self_hosted_store_answers_again_then_clears_its_recorded_rejection() async throws {
        // Given
        let monitor = recordRejectionOfSelfHostedStore()
        MockURLProtocol.Mocks.mockResponse(["data": "success"], statusCode: 200, for: try createRESTRequest(path: "orders").asURLRequest())

        // When
        _ = try await createSelfHostedNetwork().responseDataAndHeaders(for: createJetpackRequest(siteID: WooConstants.placeholderSiteID, path: "orders"))

        // Then
        XCTAssertNil(monitor.connectionError)
    }

    @MainActor
    func test_responseDataAndHeaders_when_a_self_hosted_store_does_not_answer_then_keeps_its_recorded_rejection() async throws {
        // Given
        let monitor = recordRejectionOfSelfHostedStore()

        // When
        // Without a mocked response the request fails before any answer arrives, like it does offline.
        _ = try? await createSelfHostedNetwork().responseDataAndHeaders(for: createJetpackRequest(siteID: WooConstants.placeholderSiteID, path: "orders"))

        // Then
        XCTAssertNotNil(monitor.connectionError)
    }

    // MARK: - Retry Logic Tests

    func test_responseData_with_completion_retries_direct_request_when_converted_request_fails() throws {
        // Given
        let siteID: Int64 = 123
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "products")
        let restRequest = createRESTRequest(path: "products")
        let network = createNetworkWithSelectedSite(siteID: siteID)

        try setupMockForDirectRequestFailure(jetpackRequest: jetpackRequest,
                                             restRequest: restRequest,
                                             failureStatusCode: 401,
                                             failureResponse: ["error": "unauthorized"])

        // When
        let result = waitFor { promise in
            network.responseData(for: jetpackRequest) { data, error in
                promise((data, error))
            }
        }

        // Then
        XCTAssertNil(result.1)
        XCTAssertNotNil(result.0)
        let responseDict = try JSONSerialization.jsonObject(with: result.0!, options: []) as? [String: String]
        XCTAssertEqual(responseDict?["success"], "data")
    }

    func test_responseData_with_result_retries_direct_request_when_converted_request_fails() throws {
        // Given
        let siteID: Int64 = 456
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "orders")
        let restRequest = createRESTRequest(path: "orders")
        let network = createNetworkWithSelectedSite(siteID: siteID)

        try setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                             restRequest: restRequest,
                                                             failureStatusCode: 403,
                                                             failureResponse: ["error": "forbidden"],
                                                             successResponse: ["success": "orders"])

        // When
        let result = waitFor { promise in
            network.responseData(for: jetpackRequest) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let data = try XCTUnwrap(result.get())
        let responseDict = try JSONSerialization.jsonObject(with: data, options: []) as? [String: String]
        XCTAssertEqual(responseDict?["success"], "orders")
    }

    func test_responseData_flags_site_as_unsupported_when_jetpack_retry_succeeds_after_401_failure() throws {
        // Given
        let siteID: Int64 = 789
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "customers")
        let restRequest = createRESTRequest(path: "customers")
        let network = createNetworkWithSelectedSite(siteID: siteID, userDefaults: userDefaults)

        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.isEmpty)

        try setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                             restRequest: restRequest,
                                                             failureStatusCode: 401,
                                                             failureResponse: ["error": "unauthorized"],
                                                             successResponse: ["success": "customers"])

        // When
        let result = waitFor { promise in
            network.responseData(for: jetpackRequest) { data, error in
                promise((data, error))
            }
        }

        // Then
        XCTAssertNil(result.1)
        XCTAssertNotNil(result.0)
        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.keys.contains(String(siteID)))
    }

    func test_responseDataAndHeaders_retries_direct_request_when_converted_request_fails() async throws {
        // Given
        let siteID: Int64 = 101
        let testParameters: RequestParameterDictionary = ["name": "Test Product"]
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "products", method: .post, parameters: testParameters)
        let restRequest = createRESTRequest(path: "products", method: .post, parameters: testParameters)
        let network = createNetworkWithSelectedSite(siteID: siteID)

        try setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                             restRequest: restRequest,
                                                             failureStatusCode: 429,
                                                             failureResponse: ["error": "rate_limited"],
                                                             successResponse: ["product": "created"])

        // When
        let result = try await network.responseDataAndHeaders(for: jetpackRequest)

        // Then
        let responseDict = try JSONSerialization.jsonObject(with: result.0, options: []) as? [String: String]
        XCTAssertEqual(responseDict?["product"], "created")
    }

    func test_responseDataAndHeaders_flags_site_as_unsupported_when_jetpack_retry_succeeds_after_403_failure() async throws {
        // Given
        let siteID: Int64 = 202
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "reports")
        let restRequest = createRESTRequest(path: "reports")
        let network = createNetworkWithSelectedSite(siteID: siteID, userDefaults: userDefaults)

        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.isEmpty)

        try setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                             restRequest: restRequest,
                                                             failureStatusCode: 403,
                                                             failureResponse: ["error": "forbidden"],
                                                             successResponse: ["reports": "data"])

        // When
        let result = try await network.responseDataAndHeaders(for: jetpackRequest)

        // Then
        let responseDict = try JSONSerialization.jsonObject(with: result.0, options: []) as? [String: String]
        XCTAssertEqual(responseDict?["reports"], "data")
        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.keys.contains(String(siteID)))
    }

    func test_responseDataPublisher_retries_direct_request_when_converted_request_fails() {
        // Given
        let siteID: Int64 = 303
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "settings")
        let restRequest = createRESTRequest(path: "settings")
        let network = createNetworkWithSelectedSite(siteID: siteID)

        try! setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                              restRequest: restRequest,
                                                              failureStatusCode: 500,
                                                              failureResponse: ["error": "server_error"],
                                                              successResponse: ["settings": "values"])

        // When
        let result = waitFor { promise in
            self.responseDataSubscription = network.responseDataPublisher(for: jetpackRequest)
                .sink { result in
                    promise(result)
                }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let data = try! result.get()
        let responseDict = try! JSONSerialization.jsonObject(with: data, options: []) as! [String: String]
        XCTAssertEqual(responseDict["settings"], "values")
    }

    func test_responseDataPublisher_flags_site_as_unsupported_when_jetpack_retry_succeeds_after_429_failure() {
        // Given
        let siteID: Int64 = 404
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "stats")
        let restRequest = createRESTRequest(path: "stats")
        let network = createNetworkWithSelectedSite(siteID: siteID, userDefaults: userDefaults)

        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.isEmpty)

        try! setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                              restRequest: restRequest,
                                                              failureStatusCode: 429,
                                                              failureResponse: ["error": "rate_limited"],
                                                              successResponse: ["stats": "data"])

        // When
        let result = waitFor { promise in
            self.responseDataSubscription = network.responseDataPublisher(for: jetpackRequest)
                .sink { result in
                    promise(result)
                }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.keys.contains(String(siteID)))
    }

    func test_uploadMultipartFormData_retries_direct_request_when_converted_request_fails() {
        // Given
        let siteID: Int64 = 505
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "media", method: .post)
        let restRequest = createRESTRequest(path: "media", method: .post)
        let network = createNetworkWithSelectedSite(siteID: siteID)

        try! setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                              restRequest: restRequest,
                                                              failureStatusCode: 400,
                                                              failureResponse: ["error": "upload_failed"],
                                                              successResponse: ["media": "uploaded"])

        // When
        let result = waitFor { promise in
            network.uploadMultipartFormData(multipartFormData: { formData in
                let testData = "test data".data(using: .utf8)!
                formData.append(testData, withName: "file")
            }, to: jetpackRequest) { data, error in
                promise((data, error))
            }
        }

        // Then
        XCTAssertNil(result.1)
        XCTAssertNotNil(result.0)
        let responseDict = try! JSONSerialization.jsonObject(with: result.0!, options: []) as! [String: String]
        XCTAssertEqual(responseDict["media"], "uploaded")
    }

    func test_uploadMultipartFormData_flags_site_as_unsupported_when_jetpack_retry_succeeds_after_failure() {
        // Given
        let siteID: Int64 = 606
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "media", method: .post)
        let restRequest = createRESTRequest(path: "media", method: .post)
        let network = createNetworkWithSelectedSite(siteID: siteID, userDefaults: userDefaults)

        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.isEmpty)

        try! setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                              restRequest: restRequest,
                                                              failureStatusCode: 401,
                                                              failureResponse: ["error": "unauthorized"],
                                                              successResponse: ["upload": "success"])

        // When
        let result = waitFor { promise in
            network.uploadMultipartFormData(multipartFormData: { formData in
                let imageData = "fake image data".data(using: .utf8)!
                formData.append(imageData, withName: "image")
            }, to: jetpackRequest) { data, error in
                promise((data, error))
            }
        }

        // Then
        XCTAssertNil(result.1)
        XCTAssertNotNil(result.0)
        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.keys.contains(String(siteID)))
    }

    // MARK: - Application Password Error Code Tests

    func test_responseData_flags_site_as_unsupported_when_jetpack_retry_succeeds_after_application_passwords_disabled_error() throws {
        // Given
        let siteID: Int64 = 707
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "plugins")
        let restRequest = createRESTRequest(path: "plugins")
        let network = createNetworkWithSelectedSite(siteID: siteID, userDefaults: userDefaults)

        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.isEmpty)

        try setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                             restRequest: restRequest,
                                                             failureStatusCode: 400,
                                                             failureResponse: [
                                                                "code": "application_passwords_disabled",
                                                                "message": "Application passwords are disabled"
                                                             ],
                                                             successResponse: ["plugins": "list"])

        // When
        let result = waitFor { promise in
            network.responseData(for: jetpackRequest) { data, error in
                promise((data, error))
            }
        }

        // Then
        XCTAssertNil(result.1)
        XCTAssertNotNil(result.0)
        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.keys.contains(String(siteID)))
    }

    func test_responseData_increments_failure_count_when_jetpack_retry_succeeds_after_unknown_error() throws {
        // Given
        let siteID: Int64 = 808
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "system_status")
        let restRequest = createRESTRequest(path: "system_status")
        let network = createNetworkWithSelectedSite(siteID: siteID, userDefaults: userDefaults)

        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.isEmpty)

        try setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                             restRequest: restRequest,
                                                             failureStatusCode: 400,
                                                             failureResponse: [
                                                                "code": "unknown_error",
                                                                "message": "Some unknown error"
                                                             ],
                                                             successResponse: ["status": "ok"])

        // When - Call once, should not flag site yet
        let result = waitFor { promise in
            network.responseData(for: jetpackRequest) { data, error in
                promise((data, error))
            }
        }

        // Then
        XCTAssertNil(result.1)
        XCTAssertNotNil(result.0)
        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.isEmpty)
    }

    func test_responseData_flags_site_as_unsupported_when_unknown_error_threshold_reached() throws {
        // Given
        let siteID: Int64 = 909
        let network = createNetworkWithSelectedSite(siteID: siteID, userDefaults: userDefaults)

        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.isEmpty)

        // When - Call 10 times to reach threshold
        for i in 1...10 {
            let jetpackRequest = createJetpackRequest(siteID: siteID, path: "test_\(i)")
            let restRequest = createRESTRequest(path: "test_\(i)")

            try setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: jetpackRequest,
                                                                 restRequest: restRequest,
                                                                 failureStatusCode: 400,
                                                                 failureResponse: [
                                                                    "code": "random_error",
                                                                    "message": "Random error \(i)"
                                                                 ],
                                                                 successResponse: ["result": "success_\(i)"])

            let result = waitFor { promise in
                network.responseData(for: jetpackRequest) { data, error in
                    promise((data, error))
                }
            }

            XCTAssertNil(result.1)
            XCTAssertNotNil(result.0)
        }

        // Then
        XCTAssertTrue(userDefaults.applicationPasswordUnsupportedList.keys.contains(String(siteID)))
    }

    func test_responseData_does_not_retry_when_jetpack_request_not_available_as_rest() throws {
        // Given
        let siteID: Int64 = 111
        let jetpackRequest = JetpackRequest(wooApiVersion: .mark3,
                                            method: .get,
                                            siteID: siteID,
                                            path: "test",
                                            availableAsRESTRequest: false)
        let network = createNetworkWithSelectedSite(siteID: siteID, userDefaults: userDefaults)

        // Mock Jetpack request to fail
        let jetpackUrlRequest = try XCTUnwrap(try? jetpackRequest.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(["error": "failed"], statusCode: 400, for: jetpackUrlRequest)

        // When
        let result = waitFor { promise in
            network.responseData(for: jetpackRequest) { data, error in
                promise((data, error))
            }
        }

        // Then - Should return error without retrying
        XCTAssertNotNil(result.1)
        let networkError = result.1 as? NetworkError
        XCTAssertEqual(networkError?.errorCode, "failed")
    }

    func test_responseData_does_not_retry_when_credentials_not_wpcom() throws {
        // Given
        let siteID: Int64 = 333
        let restRequest = createRESTRequest(path: "test")
        let wporgCredentials = Credentials.wporg(username: "user", password: "pass", siteAddress: "https://example.com")
        let network = createNetworkWithSelectedSite(siteID: siteID, credentials: wporgCredentials, userDefaults: userDefaults)

        // Mock Jetpack request to fail
        let urlRequest = try XCTUnwrap(try? restRequest.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(["error": "failed"], statusCode: 400, for: urlRequest)

        // When
        let result = waitFor { promise in
            network.responseData(for: restRequest) { data, error in
                promise((data, error))
            }
        }

        // Then - Should return error without retrying
        XCTAssertNotNil(result.1)
        let networkError = result.1 as? NetworkError
        XCTAssertEqual(networkError?.errorCode, "failed")
    }

    func test_responseData_does_not_retry_when_no_selected_site_injected() throws {
        // Given
        let siteID: Int64 = 333
        let jetpackRequest = createJetpackRequest(siteID: siteID, path: "test")
        let wpcomCredentials = createWPComCredentials()
        let network = AlamofireNetwork(credentials: wpcomCredentials,
                                       selectedSite: nil,
                                       appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol())

        // Mock Jetpack request to fail
        let jetpackUrlRequest = try XCTUnwrap(try? jetpackRequest.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(["error": "failed"], statusCode: 400, for: jetpackUrlRequest)

        // When
        let result = waitFor { promise in
            network.responseData(for: jetpackRequest) { data, error in
                promise((data, error))
            }
        }

        // Then - Should return error without retrying since no selected site means no request conversion
        XCTAssertNotNil(result.1)
        let networkError = result.1 as? NetworkError
        XCTAssertEqual(networkError?.errorCode, "failed")
    }

    // MARK: - Discovery Logic Tests

    func test_discovery_is_triggered_with_siteAddress_for_wporg_credentials() async {
        // Given
        let siteAddress = "https://wporg-site.example.com"
        let credentials = Credentials.wporg(username: "user", password: "pass", siteAddress: siteAddress)
        var network: AlamofireNetwork?

        // When
        let discoveredURL = await withCheckedContinuation { continuation in
            network = AlamofireNetwork(credentials: credentials,
                                       selectedSite: nil,
                                       appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol(),
                                       discoveryHandler: { siteURL in
                                           continuation.resume(returning: siteURL)
                                       })
        }

        // Then
        XCTAssertEqual(discoveredURL, siteAddress)
        _ = network
    }

    func test_discovery_is_triggered_with_siteAddress_for_applicationPassword_credentials() async {
        // Given
        let siteAddress = "https://apppw-site.example.com"
        let credentials = Credentials.applicationPassword(username: "user", password: "pass", siteAddress: siteAddress)
        var network: AlamofireNetwork?

        // When
        let discoveredURL = await withCheckedContinuation { continuation in
            network = AlamofireNetwork(credentials: credentials,
                                       selectedSite: nil,
                                       appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol(),
                                       discoveryHandler: { siteURL in
                                           continuation.resume(returning: siteURL)
                                       })
        }

        // Then
        XCTAssertEqual(discoveredURL, siteAddress)
        _ = network
    }

    func test_discovery_is_triggered_with_siteAddress_for_wpcom_credentials() async {
        // Given
        let siteAddress = "https://wpcom-site.example.com"
        let credentials = Credentials.wpcom(username: "user", authToken: "token", siteAddress: siteAddress)
        var network: AlamofireNetwork?

        // When
        let discoveredURL = await withCheckedContinuation { continuation in
            network = AlamofireNetwork(credentials: credentials,
                                       selectedSite: nil,
                                       appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol(),
                                       discoveryHandler: { siteURL in
                                           continuation.resume(returning: siteURL)
                                       })
        }

        // Then
        XCTAssertEqual(discoveredURL, siteAddress)
        _ = network
    }

    func test_discovery_is_not_triggered_when_credentials_are_nil() async {
        // Given
        let expectation = expectation(description: "Discovery should not be called")
        expectation.isInverted = true

        // When
        let network = AlamofireNetwork(credentials: nil,
                                       selectedSite: nil,
                                       appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol(),
                                       discoveryHandler: { _ in expectation.fulfill() })
        await fulfillment(of: [expectation], timeout: 0.1)

        // Then — expectation is inverted; reaching here means the handler was never called
        _ = network
    }

    // MARK: - Authentication Mode Tests
    //
    // `authenticationMode` is written on the main queue by `updateAuthenticationMode`, so each test reads it
    // from a main-queue block to ensure the update has been delivered before asserting.

    func test_authenticationMode_is_appPasswords_for_wporg_credentials() {
        // Given
        let wporgCredentials = Credentials.wporg(username: "user", password: "pass", siteAddress: "https://example.com")

        // When
        let network = AlamofireNetwork(credentials: wporgCredentials,
                                       selectedSite: nil,
                                       appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol())

        // Then
        let expectation = XCTestExpectation(description: "Authentication mode should be set")
        DispatchQueue.main.async {
            XCTAssertEqual(network.authenticationMode, .appPasswords)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
    }

    func test_authenticationMode_is_appPasswords_for_applicationPassword_credentials() {
        // Given
        let appPasswordCredentials = Credentials.applicationPassword(username: "user", password: "pass", siteAddress: "https://example.com")

        // When
        let network = AlamofireNetwork(credentials: appPasswordCredentials,
                                       selectedSite: nil,
                                       appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol())

        // Then
        let expectation = XCTestExpectation(description: "Authentication mode should be set")
        DispatchQueue.main.async {
            XCTAssertEqual(network.authenticationMode, .appPasswords)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
    }

    func test_authenticationMode_is_jetpackTunnel_for_wpcom_credentials() {
        // Given
        let wpcomCredentials = createWPComCredentials()

        // When
        let network = AlamofireNetwork(credentials: wpcomCredentials,
                                       selectedSite: nil,
                                       appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol())

        // Then
        let expectation = XCTestExpectation(description: "Authentication mode should be set")
        DispatchQueue.main.async {
            XCTAssertEqual(network.authenticationMode, .jetpackTunnel)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
    }

    func test_authenticationMode_is_nil_for_no_credentials() {
        // When
        let network = AlamofireNetwork(credentials: nil,
                                       selectedSite: nil,
                                       appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol())

        // Then
        let expectation = XCTestExpectation(description: "Authentication mode should be set")
        DispatchQueue.main.async {
            XCTAssertNil(network.authenticationMode)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
    }

    func test_authenticationMode_changes_to_appPasswordsWithJetpack_when_app_password_switching_enabled() {
        // Given
        let siteID: Int64 = 123
        let wpcomCredentials = createWPComCredentials()
        let appPasswordSupportStream = CurrentValueSubject<Bool, Never>(false)
        let network = createNetworkWithSelectedSite(
            siteID: siteID,
            credentials: wpcomCredentials,
            userDefaults: userDefaults,
            appPasswordSupport: appPasswordSupportStream.eraseToAnyPublisher()
        )

        // When - Enable app password switching
        appPasswordSupportStream.send(true)

        // Then
        let expectation = XCTestExpectation(description: "Authentication mode should change")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(network.authenticationMode, .appPasswordsWithJetpack)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
    }

    func test_authenticationMode_reverts_to_jetpackTunnel_when_app_password_switching_disabled() {
        // Given
        let siteID: Int64 = 456
        let wpcomCredentials = createWPComCredentials()
        let appPasswordSupportStream = CurrentValueSubject<Bool, Never>(false)
        let network = createNetworkWithSelectedSite(
            siteID: siteID,
            credentials: wpcomCredentials,
            userDefaults: userDefaults,
            appPasswordSupport: appPasswordSupportStream.eraseToAnyPublisher()
        )

        // When - Enable then disable app password switching
        appPasswordSupportStream.send(true)
        appPasswordSupportStream.send(false)

        // Then
        let expectation = XCTestExpectation(description: "Authentication mode should revert")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(network.authenticationMode, .jetpackTunnel)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
    }

    func test_authenticationMode_remains_jetpackTunnel_when_site_flagged_as_unsupported() {
        // Given
        let siteID: Int64 = 789
        let wpcomCredentials = createWPComCredentials()
        let appPasswordSupportStream = CurrentValueSubject<Bool, Never>(false)
        userDefaults.applicationPasswordUnsupportedList = [String(siteID): Date()]
        let network = createNetworkWithSelectedSite(
            siteID: siteID,
            credentials: wpcomCredentials,
            userDefaults: userDefaults,
            appPasswordSupport: appPasswordSupportStream.eraseToAnyPublisher()
        )

        // When - Enable app password switching for an unsupported site
        appPasswordSupportStream.send(true)

        // Then
        let expectation = XCTestExpectation(description: "Authentication mode should remain jetpackTunnel")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(network.authenticationMode, .jetpackTunnel)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
    }

    func test_authenticationMode_does_not_change_for_non_wpcom_credentials() {
        // Given
        let wporgCredentials = Credentials.wporg(username: "user", password: "pass", siteAddress: "https://example.com")
        let network = AlamofireNetwork(credentials: wporgCredentials,
                                       selectedSite: nil,
                                       appPasswordSupportState: nil,
                                       sessionManager: createSessionWithMockURLProtocol())

        // Then
        let expectation = XCTestExpectation(description: "Authentication mode should remain unchanged")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(network.authenticationMode, .appPasswords)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
    }
}

private extension AlamofireNetworkTests {
    func createSessionWithMockURLProtocol() -> Session {
        let configuration = URLSessionConfiguration.default
        configuration.protocolClasses = [MockURLProtocol.self]
        return Session(configuration: configuration)
    }

    func createJetpackRequest(siteID: Int64, path: String, method: HTTPMethod = .get, parameters: RequestParameterDictionary? = nil) -> JetpackRequest {
        return JetpackRequest(wooApiVersion: .mark3,
                             method: method,
                             siteID: siteID,
                             path: path,
                             parameters: parameters,
                             availableAsRESTRequest: true)
    }

    func createRESTRequest(path: String, method: HTTPMethod = .get, parameters: RequestParameterDictionary? = nil) -> RESTRequest {
        return RESTRequest(siteURL: "https://example.com",
                          wooApiVersion: .mark3,
                          method: method,
                          path: path,
                          parameters: parameters)
    }

    func createWPComCredentials() -> Credentials {
        return Credentials.wpcom(username: "user", authToken: "token", siteAddress: "https://example.com")
    }

    func createSelfHostedNetwork() -> AlamofireNetwork {
        AlamofireNetwork(credentials: .applicationPassword(username: "user", password: "pass", siteAddress: "https://example.com"),
                         selectedSite: nil,
                         appPasswordSupportState: nil,
                         sessionManager: createSessionWithMockURLProtocol())
    }

    func recordRejectionOfSelfHostedStore() -> StoreConnectionErrorMonitor {
        let monitor = StoreConnectionErrorMonitor.shared
        addTeardownBlock { monitor.recordSuccessfulConnection(siteID: WooConstants.placeholderSiteID) }
        monitor.recordApplicationPasswordRejection(.init(code: "blocked_by_plugin", message: nil), siteID: WooConstants.placeholderSiteID)
        return monitor
    }

    func createSelectedSitePublisher(siteID: Int64) -> AnyPublisher<JetpackSite?, Never> {
        let site = JetpackSite(siteID: siteID, siteAddress: "https://example.com", applicationPasswordAvailable: true)
        return Just(site).eraseToAnyPublisher()
    }

    func createNetworkWithSelectedSite(
        siteID: Int64,
        credentials: Credentials? = nil,
        userDefaults: UserDefaults? = nil,
        appPasswordSupport: AnyPublisher<Bool, Never> = Just(true).eraseToAnyPublisher()
    ) -> AlamofireNetwork {
        let networkCredentials = credentials ?? createWPComCredentials()
        let selectedSite = createSelectedSitePublisher(siteID: siteID)
        let network = AlamofireNetwork(
            credentials: networkCredentials,
            selectedSite: selectedSite,
            appPasswordSupportState: appPasswordSupport,
            userDefaults: userDefaults ?? .standard,
            sessionManager: createSessionWithMockURLProtocol()
        )
        return network
    }

    func setupMockForDirectRequestFailure(jetpackRequest: JetpackRequest,
                                          restRequest: RESTRequest,
                                          failureStatusCode: Int,
                                          failureResponse: AnyCodable = ["error": "failed"]) throws {
        // Mock REST request to fail
        let restUrlRequest = try XCTUnwrap(try? restRequest.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(failureResponse, statusCode: failureStatusCode, for: restUrlRequest)

        // Mock Jetpack request to succeed
        let jetpackUrlRequest = try XCTUnwrap(try? jetpackRequest.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(["success": "data"], statusCode: 200, for: jetpackUrlRequest)
    }

    func setupMockForDirectRequestFailureWithRetrySuccess(jetpackRequest: JetpackRequest,
                                                          restRequest: RESTRequest,
                                                          failureStatusCode: Int,
                                                          failureResponse: AnyCodable = ["error": "failed"],
                                                          successResponse: AnyCodable) throws {
        // Mock REST request to fail
        let restUrlRequest = try XCTUnwrap(try? restRequest.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(failureResponse, statusCode: failureStatusCode, for: restUrlRequest)

        // Mock Jetpack request to succeed with custom response
        let jetpackUrlRequest = try XCTUnwrap(try? jetpackRequest.asURLRequest())
        MockURLProtocol.Mocks.mockResponse(successResponse, statusCode: 200, for: jetpackUrlRequest)
    }
}

/// Keeps the logged messages in memory.
private final class MessageLogger: DDAbstractLogger {
    private let storage = Mutex<[String]>([])

    var messages: [String] {
        storage.withLock { $0 }
    }

    override func log(message logMessage: DDLogMessage) {
        storage.withLock { $0.append(logMessage.message) }
    }
}
