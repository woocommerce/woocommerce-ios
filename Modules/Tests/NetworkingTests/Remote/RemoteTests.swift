import Combine
import Synchronization
import XCTest
import Fakes
import TestKit
import protocol Alamofire.URLRequestConvertible

@testable import Networking
@testable import NetworkingCore


/// Remote UnitTests
///
@MainActor
final class RemoteTests: XCTestCase {

    /// Sample Request
    ///
    private let request = JetpackRequest(wooApiVersion: .mark3, method: .post, siteID: 123, path: "something", parameters: [:])

    private var cancellables = Set<AnyCancellable>()

    func test_enqueue_when_authorization_is_malformed_then_attaches_diagnostics_without_parsing_notification() throws {
        // Given
        let network = SuccessfulNetwork(data: try malformedAuthorizationResponse())
        let remote = Remote(network: network)
        let request = UnexpectedResponseRequest(original: RESTRequest(siteURL: "https://example.com", method: .get, path: ""))
        request.recordResponse(status: 202, contentType: "application/json", tunneled: false)
        let notifications = LockedCollector<ParsingErrorNotification>()
        let observer = NotificationCenter.default.addObserver(forName: .RemoteDidReceiveJSONParsingError, object: nil, queue: nil) { note in
            notifications.append(ParsingErrorNotification(note))
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // When
        let result: Result<WordPressSite, Error> = waitFor { promise in
            remote.enqueue(request, mapper: WordPressSiteMapper(validateAuthorization: true), completion: promise)
        }

        // Then
        let error = try XCTUnwrap(result.failure as? UnexpectedStoreResponseError)
        XCTAssertEqual(error.kind, .unexpectedContent)
        XCTAssertEqual(error.statusCode, 202)
        XCTAssertEqual(error.diagnostics?.contentType, "application/json")
        XCTAssertEqual(error.diagnostics?.request, "GET /wp-json")
        XCTAssertNil(error.diagnostics?.excerpt)
        XCTAssertTrue(notifications.values.isEmpty)
    }

    func test_fetchSiteInfo_when_authorization_is_malformed_then_returns_typed_failure_without_parsing_notification() async throws {
        // Given
        let network = SuccessfulNetwork(data: try malformedAuthorizationResponse())
        let remote = WordPressSiteRemote(network: network,
                                         apiRootCache: MockRESTAPIRootCache(stubbedRoot: "https://example.com/wp-json/"),
                                         discoverRESTAPIRoot: { _ in nil })
        let notifications = LockedCollector<ParsingErrorNotification>()
        let observer = NotificationCenter.default.addObserver(forName: .RemoteDidReceiveJSONParsingError, object: nil, queue: nil) { note in
            notifications.append(ParsingErrorNotification(note))
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // When
        do {
            _ = try await remote.fetchSiteInfo(for: "https://example.com", detectUnexpectedResponses: true)
            XCTFail("Expected invalid authorization metadata to be rejected")
        } catch {
            // Then
            let failure = try XCTUnwrap(error as? UnexpectedStoreResponseError)
            XCTAssertEqual(failure.kind, .unexpectedContent)
            XCTAssertEqual(failure.diagnostics?.request, "GET /wp-json")
            XCTAssertNil(failure.diagnostics?.excerpt)
        }
        XCTAssertTrue(notifications.values.isEmpty)
    }

    func test_enqueue_when_opted_in_mapper_fails_then_posts_sanitized_parsing_notification() throws {
        // Given
        let network = MockNetwork()
        network.simulateResponse(requestUrlSuffix: "", filename: "order")
        let remote = Remote(network: network)
        let notifications = LockedCollector<ParsingErrorNotification>()
        let notificationExpectation = expectation(forNotification: .RemoteDidReceiveJSONParsingError, object: nil) { note in
            notifications.append(ParsingErrorNotification(note))
            return true
        }
        // When
        let result: Result<Any, Error> = waitFor { promise in
            remote.enqueue(self.request, mapper: SensitiveFailingMapper(), detectUnexpectedResponses: true, completion: promise)
        }
        wait(for: [notificationExpectation], timeout: Constants.expectationTimeout)
        // Then
        XCTAssertTrue(result.failure is UnexpectedStoreResponseError)
        let notification = try XCTUnwrap(notifications.values.first)
        XCTAssertEqual(notifications.values.count, 1)
        XCTAssertEqual(notification.path, "something")
        XCTAssertEqual(notification.entity, "Any")
        XCTAssertTrue(notification.isDecodingError)
        XCTAssertFalse(notification.errorDescription?.contains("private-sentinel") == true)
    }

    func test_enqueue_async_when_opted_in_mapper_fails_then_posts_parsing_notification() async throws {
        // Given
        let network = MockNetwork()
        network.simulateResponse(requestUrlSuffix: "", filename: "order")
        let remote = Remote(network: network)
        let notifications = LockedCollector<ParsingErrorNotification>()
        let notificationExpectation = expectation(forNotification: .RemoteDidReceiveJSONParsingError, object: nil) { note in
            notifications.append(ParsingErrorNotification(note))
            return true
        }
        // When
        do {
            _ = try await remote.enqueue(request, mapper: SensitiveFailingMapper(), detectUnexpectedResponses: true)
            XCTFail("Expected a mapping failure")
        } catch {
            // Then
            XCTAssertTrue(error is UnexpectedStoreResponseError)
        }
        await fulfillment(of: [notificationExpectation], timeout: Constants.expectationTimeout)
        XCTAssertEqual(notifications.values.count, 1)
        XCTAssertEqual(notifications.values.first?.path, "something")
        XCTAssertEqual(notifications.values.first?.entity, "Any")
        XCTAssertEqual(notifications.values.first?.isDecodingError, true)
        XCTAssertFalse(notifications.values.first?.errorDescription?.contains("private-sentinel") == true)
    }

    func test_enqueue_when_opted_in_and_payload_shape_is_wrong_then_returns_typed_failure() async {
        // Given
        let network = MockNetwork()
        network.simulateResponse(requestUrlSuffix: "", filename: "order")
        let remote = Remote(network: network)
        // When
        do {
            _ = try await remote.enqueue(request, mapper: UserMapper(siteID: 123), detectUnexpectedResponses: true)
            XCTFail("Expected a malformed user response")
        } catch {
            // Then
            XCTAssertEqual((error as? UnexpectedStoreResponseError)?.kind, .unexpectedContent)
            XCTAssertNil((error as? UnexpectedStoreResponseError)?.diagnostics?.excerpt)
        }
    }

    func test_enqueue_when_not_opted_in_and_payload_shape_is_wrong_then_preserves_decoding_error() async {
        // Given
        let network = MockNetwork()
        network.simulateResponse(requestUrlSuffix: "", filename: "order")
        let remote = Remote(network: network)
        // When
        do {
            _ = try await remote.enqueue(request, mapper: UserMapper(siteID: 123))
            XCTFail("Expected a malformed user response")
        } catch {
            // Then
            XCTAssertTrue(error is DecodingError)
        }
    }

    func test_responseDataAndHeaders_when_called_from_mainActor_then_forwards_caller_isolation() async throws {
        // Given
        let network: any Network = IsolationCapturingNetwork()

        // When
        let response = try await network.responseDataAndHeaders(for: request)

        // Then
        XCTAssertEqual(response.0, Data([1]))
    }

    func test_responseData_when_called_from_mainActor_then_forwards_caller_isolation() async throws {
        // Given
        let network: any Network = IsolationCapturingNetwork()

        // When
        let response = try await network.responseData(for: request)

        // Then
        XCTAssertEqual(response, Data([1]))
    }

    /// Verifies that `enqueue:mapper:` properly wraps up the received request within an AuthenticatedRequest, with
    /// the remote credentials.
    ///
    func testEnqueueProperlyWrapsUpDataRequestsIntoAuthenticatedRequestWithCredentials() {
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let expectation = self.expectation(description: "Enqueue with Mapper")

        remote.enqueue(request, mapper: mapper) { payload, _ in
            guard let receivedRequest = network.requestsForResponseData.first as? JetpackRequest else {
                XCTFail()
                return
            }

            XCTAssertNil(payload)
            XCTAssert(network.requestsForResponseData.count == 1)
            XCTAssertEqual(receivedRequest.method, self.request.method)
            XCTAssertEqual(receivedRequest.path, self.request.path)

            expectation.fulfill()
        }

        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    /// Verifies that `enqueue:mapper:` with `Result` callback properly wraps up the received
    /// request within an AuthenticatedRequest, with the remote credentials.
    ///
    func testEnqueueWithResultProperlyWrapsUpDataRequestsIntoAuthenticatedRequestWithCredentials() throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        // When
        var result: Result<Any, Error>?
        waitForExpectation { expectation in
            remote.enqueue(request, mapper: mapper) { aResult in
                result = aResult
                expectation.fulfill()
            }
        }

        // Then
        let receivedRequest = try XCTUnwrap(network.requestsForResponseData.first as? JetpackRequest)

        XCTAssertTrue(try XCTUnwrap(result).isFailure)
        XCTAssert(network.requestsForResponseData.count == 1)
        XCTAssertEqual(receivedRequest.method, request.method)
        XCTAssertEqual(receivedRequest.path, request.path)
    }

    /// Verifies that `enqueuePublisher:` properly wraps up the received request within an AuthenticatedRequest, with
    /// the remote credentials.
    ///
    func test_enqueuePublisher_wraps_up_request_into_authenticated_request_with_credentials() throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        // When
        _ = waitFor { promise in
            remote.enqueue(self.request, mapper: mapper).sink { result in
                promise(result)
            }.store(in: &self.cancellables)
        }

        // Then
        guard let receivedRequest = network.requestsForResponseData.first as? JetpackRequest else {
            XCTFail()
            return
        }

        XCTAssertEqual(network.requestsForResponseData.count, 1)
        XCTAssertEqual(receivedRequest.method, request.method)
        XCTAssertEqual(receivedRequest.path, request.path)
    }

    /// Verifies that `enqueue:mapper:` relays any received payload over to the Mapper.
    ///
    func testEnqueueWithMapperProperlyRelaysReceivedPayloadToMapper() {
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        let expectation = self.expectation(description: "Enqueue with Mapper")

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        remote.enqueue(request, mapper: mapper) { _, _ in
            XCTAssertEqual(mapper.input, Loader.contentsOf("order"))
            XCTAssertNotNil(mapper.input)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    /// Verifies that `enqueue:mapper:` with `Result` callback relays any received payload over to the Mapper.
    ///
    func testEnqueueWithMapperAndResultCallbackProperlyRelaysReceivedPayloadToMapper() {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        // When
        waitForExpectation { expectation in
            remote.enqueue(request, mapper: mapper) { _ in
                expectation.fulfill()
            }
        }

        // Then
        XCTAssertEqual(mapper.input, Loader.contentsOf("order"))
        XCTAssertNotNil(mapper.input)
    }

    /// Verifies that `enqueue:mapper:` with `Result` callback delivers a successful result on the main thread,
    /// even though validation and parsing now run on a background queue.
    ///
    func test_enqueue_with_result_when_parsing_succeeds_then_completion_is_called_on_main_thread() {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        // When
        var isMainThread: Bool?
        waitForExpectation { expectation in
            remote.enqueue(request, mapper: mapper) { _ in
                isMainThread = Thread.isMainThread
                expectation.fulfill()
            }
        }

        // Then
        XCTAssertEqual(isMainThread, true)
    }

    /// Verifies that `enqueue:mapper:` with `Result` callback delivers a parsing failure on the main thread,
    /// so the error-handling notifications keep firing on the main thread.
    ///
    func test_enqueue_with_result_when_parsing_fails_then_completion_is_called_on_main_thread() {
        // Given
        let network = MockNetwork()
        let mapper = FailingDummyMapper()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        // When
        var isMainThread: Bool?
        waitForExpectation { expectation in
            remote.enqueue(request, mapper: mapper) { _ in
                isMainThread = Thread.isMainThread
                expectation.fulfill()
            }
        }

        // Then
        XCTAssertEqual(isMainThread, true)
    }

    /// Verifies that `enqueuePublisher` relays any received payload over to the Mapper.
    ///
    func test_enqueuePublisher_relays_received_payload_to_mapper() {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        // When
        waitForExpectation { expectation in
            remote.enqueue(request, mapper: mapper).sink { _ in
                expectation.fulfill()
            }.store(in: &cancellables)
        }

        // Then
        XCTAssertEqual(mapper.input, Loader.contentsOf("order"))
        XCTAssertNotNil(mapper.input)
    }

    /// Verifies that `enqueue:` posts a `RemoteDidReceiveJetpackTimeoutError` Notification whenever the backend returns a
    /// Request Timeout error.
    ///
    func testEnqueueRequestWithoutMapperPostJetpackTimeoutNotificationWhenTheResponseContainsTimeoutError() async throws {
        let network = MockNetwork()
        let remote = Remote(network: network)

        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveJetpackTimeoutError, object: nil, handler: nil)
        network.simulateResponse(requestUrlSuffix: "something", filename: "timeout_error")

        do {
            let _: String = try await remote.enqueue(request)
        } catch {
            let error = try XCTUnwrap(error as? DotcomError)
            XCTAssertEqual(error, .requestFailed())
        }

        await fulfillment(of: [expectationForNotification], timeout: Constants.expectationTimeout)
    }

    /// Verifies that `enqueue:` posts a `RemoteDidReceiveUnknownBlogError` Notification whenever the backend returns an
    /// `unknown_blog` error.
    ///
    func test_enqueue_posts_unknown_blog_notification_when_the_response_contains_unknown_blog_error() async throws {
        let network = MockNetwork()
        let remote = Remote(network: network)

        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveUnknownBlogError, object: nil, handler: nil)
        network.simulateResponse(requestUrlSuffix: "something", filename: "unknown_blog_error")

        do {
            let _: String = try await remote.enqueue(request)
        } catch {
            let error = try XCTUnwrap(error as? DotcomError)
            XCTAssertEqual(error, .unknownBlog())
        }

        await fulfillment(of: [expectationForNotification], timeout: Constants.expectationTimeout)
    }

    /// Verifies that a network-level failure is only mapped and re-thrown: it is NOT routed through
    /// `handleResponseError`, so no error notification is posted even for a failure that would map to one.
    func test_enqueue_when_the_network_request_fails_then_does_not_post_an_error_notification() async throws {
        // Given
        let network = MockNetwork()
        let remote = Remote(network: network)
        // `request` is a JetpackRequest, so this would post a Jetpack-timeout notification if the
        // network-failure path passed it to `handleResponseError` — which it must not.
        network.simulateError(requestUrlSuffix: "something", error: DotcomError.requestFailed())

        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveJetpackTimeoutError, object: nil, handler: nil)
        expectationForNotification.isInverted = true

        // When
        do {
            let _: String = try await remote.enqueue(request)
            XCTFail("Expected the request to throw")
        } catch {
            // Then: the error is mapped and re-thrown as-is, without handling it.
            XCTAssertEqual(error as? DotcomError, .requestFailed())
        }

        await fulfillment(of: [expectationForNotification], timeout: 1.0)
    }

    // MARK: - Store connection error detection

    func test_enqueue_when_the_response_body_names_the_invalid_signature_error_then_the_store_is_recorded_as_affected() async throws {
        // Given
        let network = MockNetwork()
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)
        network.simulateResponse(requestUrlSuffix: "something", filename: "rest_invalid_signature_error")

        // When
        do {
            let _: String = try await remote.enqueue(request)
            XCTFail("Expected the request to throw")
        } catch {
            XCTAssertEqual(error as? DotcomError, .invalidSignature())
        }

        // Then
        XCTAssertEqual(recorder.invalidSignatureSiteIDs, [123])
    }

    func test_enqueue_when_the_response_body_names_the_invalid_signature_code_then_the_store_is_recorded_as_affected() async throws {
        // Given
        let network = MockNetwork()
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)
        network.simulateResponse(requestUrlSuffix: "something", filename: "rest_invalid_signature_code_error")

        // When
        do {
            let _: String = try await remote.enqueue(request)
            XCTFail("Expected the request to throw")
        } catch {
            XCTAssertEqual(error as? DotcomError, .invalidSignature())
        }

        // Then
        XCTAssertEqual(recorder.invalidSignatureSiteIDs, [123])
    }

    /// The store's rejection can also reach us as a status code failure whose body names the code.
    ///
    func test_enqueue_when_the_request_fails_with_the_invalid_signature_status_code_then_the_store_is_recorded_as_affected() async throws {
        // Given
        let network = MockNetwork()
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)

        let responseBody = try XCTUnwrap(#"{"code":"rest_invalid_signature","message":"The request is not signed correctly."}"#.data(using: .utf8))
        network.simulateError(requestUrlSuffix: "something",
                              error: NetworkError.unacceptableStatusCode(statusCode: 400, response: responseBody))

        // When
        do {
            let _: String = try await remote.enqueue(request)
            XCTFail("Expected the request to throw")
        } catch {
            // Then
            XCTAssertEqual(recorder.invalidSignatureSiteIDs, [123])
        }
    }

    func test_enqueue_when_the_response_contains_another_error_then_the_store_is_not_recorded_as_affected() async throws {
        // Given
        let network = MockNetwork()
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)
        network.simulateResponse(requestUrlSuffix: "something", filename: "unknown_blog_error")

        // When
        do {
            let _: String = try await remote.enqueue(request)
            XCTFail("Expected the request to throw")
        } catch {
            // Then
            XCTAssertEqual(error as? DotcomError, .unknownBlog())
            XCTAssertTrue(recorder.invalidSignatureSiteIDs.isEmpty)
        }
    }

    func test_enqueue_when_the_request_succeeds_then_the_store_is_recorded_as_reachable() throws {
        // Given
        let network = MockNetwork()
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)
        network.simulateResponse(requestUrlSuffix: "something", filename: "generic_success_data")

        let expectationForRequest = expectation(description: "Request")

        // When
        remote.enqueue(request, mapper: DummyMapper()) { _, error in
            XCTAssertNil(error)
            expectationForRequest.fulfill()
        }
        wait(for: [expectationForRequest], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertEqual(recorder.successfulConnectionSiteIDs, [123])
    }

    /// A direct request authenticated with an application password never touches the Jetpack connection,
    /// so its success must not clear a store whose tunnel is still broken.
    ///
    func test_enqueue_when_the_request_succeeds_directly_with_an_application_password_then_the_store_is_not_recorded_as_reachable() throws {
        // Given
        let network = MockNetwork()
        network.simulatesJetpackTunnel = false
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)
        network.simulateResponse(requestUrlSuffix: "something", filename: "generic_success_data")

        let expectationForRequest = expectation(description: "Request")

        // When
        remote.enqueue(request, mapper: DummyMapper()) { _, error in
            XCTAssertNil(error)
            expectationForRequest.fulfill()
        }
        wait(for: [expectationForRequest], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertTrue(recorder.successfulConnectionSiteIDs.isEmpty)
    }

    /// A direct request that failed and was retried through the tunnel is answered by the tunnel, even
    /// though the network would still send the next request directly.
    ///
    func test_enqueue_when_the_network_reports_the_tunnel_route_then_the_tunnel_reply_is_recorded() throws {
        // Given
        let responseBody = try XCTUnwrap(#"{"code":"rest_invalid_signature","message":"The request is not signed correctly."}"#.data(using: .utf8))
        let network = SuccessfulNetwork(data: responseBody, reportedTunneledRoute: true, currentlyUsesJetpackTunnel: false)
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)

        let expectationForRequest = expectation(description: "Request")

        // When
        remote.enqueue(request, mapper: DummyMapper()) { _, _ in
            expectationForRequest.fulfill()
        }
        wait(for: [expectationForRequest], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertEqual(recorder.invalidSignatureSiteIDs, [123])
    }

    /// A network that does not record routes may decide how to send a request from its type, so it has
    /// to receive the request it was built with.
    ///
    func test_enqueue_when_the_network_does_not_report_routes_then_it_receives_the_original_request() {
        // Given
        let network = MockNetwork()
        let remote = Remote(network: network)
        network.simulateResponse(requestUrlSuffix: "something", filename: "generic_success_data")

        let expectationForRequest = expectation(description: "Request")

        // When
        remote.enqueue(request, mapper: DummyMapper()) { _, _ in
            expectationForRequest.fulfill()
        }
        wait(for: [expectationForRequest], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertTrue(network.requestsForResponseData.first is JetpackRequest)
    }

    /// A request sent directly before the network switched to the tunnel must not clear a store whose
    /// tunnel may still be broken.
    ///
    func test_enqueueWithResponseHeaders_when_the_network_reports_the_direct_route_then_the_store_is_not_recorded_as_reachable() async throws {
        // Given
        let responseBody = try XCTUnwrap("{}".data(using: .utf8))
        let network = SuccessfulNetwork(data: responseBody, reportedTunneledRoute: false, currentlyUsesJetpackTunnel: true)
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)

        // When
        _ = try await remote.enqueueWithResponseHeaders(request)

        // Then
        XCTAssertTrue(recorder.successfulConnectionSiteIDs.isEmpty)
    }

    /// The `(Output?, Error?)` overload parses the body even when the request failed, because the Jetpack
    /// tunnel returns a body worth reading alongside an error status. A body the validator has nothing to
    /// say about must not be mistaken for the store being reachable.
    ///
    func test_enqueue_when_the_response_has_both_a_body_and_a_transport_error_then_the_store_is_not_recorded_as_reachable() throws {
        // Given
        // `rest_no_route` is deliberately a code `DotcomValidator` ignores, so validation passes and the
        // only thing left saying the request failed is the transport error alongside it.
        let responseBody = try XCTUnwrap(#"{"code":"rest_no_route","message":"No route was found matching the URL."}"#.data(using: .utf8))
        let network = BodyAndErrorNetwork(data: responseBody,
                                          error: NetworkError.unacceptableStatusCode(statusCode: 400, response: responseBody))
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)

        let expectationForRequest = expectation(description: "Request")

        // When
        remote.enqueue(request, mapper: DummyMapper()) { _, _ in
            expectationForRequest.fulfill()
        }
        wait(for: [expectationForRequest], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertTrue(recorder.successfulConnectionSiteIDs.isEmpty)
    }

    /// Uploads are not status-code validated, so an error status reaches us as a body with no error at
    /// all. That is indistinguishable from a success here, so an upload must never be taken as evidence
    /// that the store is reachable.
    ///
    func test_enqueueMultipartFormDataUpload_when_the_upload_cannot_report_its_outcome_then_the_store_is_not_recorded_as_reachable() throws {
        // Given
        let responseBody = try XCTUnwrap(#"{"code":"rest_no_route","message":"No route was found matching the URL."}"#.data(using: .utf8))
        // This stub drops the error on the upload path, exactly as `AlamofireNetwork` does.
        let network = BodyAndErrorNetwork(data: responseBody,
                                          error: NetworkError.unacceptableStatusCode(statusCode: 400, response: responseBody))
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)

        let expectationForRequest = expectation(description: "Request")

        // When
        remote.enqueueMultipartFormDataUpload(request, mapper: DummyMapper(), multipartFormData: { _ in }) { _ in
            expectationForRequest.fulfill()
        }
        wait(for: [expectationForRequest], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertTrue(recorder.successfulConnectionSiteIDs.isEmpty)
    }

    /// The header-only overload parses no body, but it is a real store request: POS catalog syncing uses
    /// it, so it has to be able to clear a store that has recovered.
    ///
    func test_enqueueWithResponseHeaders_when_the_request_succeeds_then_the_store_is_recorded_as_reachable() async throws {
        // Given
        let responseBody = try XCTUnwrap("{}".data(using: .utf8))
        let network = SuccessfulNetwork(data: responseBody, headers: ["x-wp-total": "7"])
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)

        // When
        _ = try await remote.enqueueWithResponseHeaders(request)

        // Then
        XCTAssertEqual(recorder.successfulConnectionSiteIDs, [123])
    }

    /// The tunnel answers with a healthy status and an error body, so a 200 on its own says nothing
    /// about the store. This overload parses no body for its callers, but it still has to read one
    /// before deciding the store recovered.
    ///
    func test_enqueueWithResponseHeaders_when_the_body_carries_the_invalid_signature_error_then_the_store_is_not_recorded_as_reachable() async throws {
        // Given
        let responseBody = try XCTUnwrap(#"{"code":"rest_invalid_signature","message":"The request is not signed correctly."}"#.data(using: .utf8))
        let network = SuccessfulNetwork(data: responseBody)
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)

        // When
        _ = try await remote.enqueueWithResponseHeaders(request)

        // Then
        XCTAssertTrue(recorder.successfulConnectionSiteIDs.isEmpty)
        XCTAssertEqual(recorder.invalidSignatureSiteIDs, [123])
    }

    /// The `Result` overload sees a plain success whenever the transport was fine, so the body is the
    /// only thing standing between a tunneled error and the store being marked reachable.
    ///
    func test_enqueue_with_result_when_the_body_carries_the_invalid_signature_error_then_the_store_is_not_recorded_as_reachable() {
        // Given
        let network = MockNetwork()
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)
        network.simulateResponse(requestUrlSuffix: "something", filename: "rest_invalid_signature_code_error")

        let expectationForRequest = expectation(description: "Request")

        // When
        remote.enqueue(request, mapper: DummyMapper()) { (_: Result<Any, Error>) in
            expectationForRequest.fulfill()
        }
        wait(for: [expectationForRequest], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertTrue(recorder.successfulConnectionSiteIDs.isEmpty)
        XCTAssertEqual(recorder.invalidSignatureSiteIDs, [123])
    }

    func test_enqueue_publisher_when_the_body_carries_the_invalid_signature_error_then_the_store_is_not_recorded_as_reachable() {
        // Given
        let network = MockNetwork()
        let recorder = MockStoreConnectionErrorRecorder()
        let remote = Remote(network: network, storeConnectionErrorRecorder: recorder)
        network.simulateResponse(requestUrlSuffix: "something", filename: "rest_invalid_signature_code_error")

        let expectationForRequest = expectation(description: "Request")

        // When
        remote.enqueue(request, mapper: DummyMapper())
            .sink { _ in expectationForRequest.fulfill() }
            .store(in: &cancellables)
        wait(for: [expectationForRequest], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertTrue(recorder.successfulConnectionSiteIDs.isEmpty)
        XCTAssertEqual(recorder.invalidSignatureSiteIDs, [123])
    }

    /// Verifies that `enqueue:mapper:` posts a `RemoteDidReceiveJetpackTimeoutError` Notification whenever the backend returns a
    /// Request Timeout error.
    ///
    func testEnqueueRequestWithMapperPostsJetpackTimeoutNotificationWhenTheResponseContainsTimeoutError() {
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveJetpackTimeoutError, object: nil, handler: nil)
        let expectationForRequest = expectation(description: "Request")

        network.simulateResponse(requestUrlSuffix: "something", filename: "timeout_error")

        remote.enqueue(request, mapper: mapper) { payload, error in
            XCTAssertNil(payload)
            XCTAssert(error is DotcomError)
            expectationForRequest.fulfill()
        }

        wait(for: [expectationForNotification, expectationForRequest], timeout: Constants.expectationTimeout)
    }

    /// Verifies that `enqueue:mapper:` (with `Result`) posts a `RemoteDidReceiveJetpackTimeoutError`
    /// Notification whenever the backend returns a Request Timeout error.
    ///
    func testEnqueueRequestWithResultWithMapperPostsJetpackTimeoutNotificationWhenTheResponseContainsTimeoutError() throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "timeout_error")

        // When
        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveJetpackTimeoutError, object: nil, handler: nil)
        let expectationForRequest = expectation(description: "Request")

        var result: Result<Any, Error>?
        remote.enqueue(request, mapper: mapper) { aResult in
            result = aResult
            expectationForRequest.fulfill()
        }

        wait(for: [expectationForNotification, expectationForRequest], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertTrue(try XCTUnwrap(result).isFailure)
        XCTAssertTrue(try XCTUnwrap(result?.failure) is DotcomError)
    }

    /// Verifies that `enqueuePublisher` posts a `RemoteDidReceiveJetpackTimeoutError` Notification whenever the backend returns a Request Timeout error.
    ///
    func test_enqueuePublisher_posts_Jetpack_timeout_notification_when_the_response_contains_timeout_error() throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "timeout_error")

        // When
        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveJetpackTimeoutError, object: nil, handler: nil)
        let result: Result<Any, Error> = waitFor { promise in
            remote.enqueue(self.request, mapper: mapper).sink { result in
                promise(result)
            }.store(in: &self.cancellables)
        }
        wait(for: [expectationForNotification], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? DotcomError, DotcomError.requestFailed())
    }

    /// Verifies that dotcom v1.1 request parses DotcomError
    ///
    func test_dotcom_request_v1_1_parses_dotcom_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = DotcomRequest(wordpressApiVersion: .mark1_1, method: .get, path: "mock")

        network.simulateResponse(requestUrlSuffix: "mock", filename: "timeout_error")

        await assertThrowsError({ _ = try await remote.enqueue(request, mapper: mapper)}, errorAssert: { $0 is DotcomError })
    }

    /// Verifies that dotcom v1.1 request doesn't parse WordPressApiError
    ///
    func test_dotcom_request_v1_1_does_not_parse_wordpress_api_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = DotcomRequest(wordpressApiVersion: .mark1_1, method: .get, path: "mock")

        network.simulateResponse(requestUrlSuffix: "mock", filename: "error-wp-rest-forbidden")

        // When
        let result = try await remote.enqueue(request, mapper: mapper)
        XCTAssertNotNil(result)
    }

    /// Verifies that dotcom v1.2 request parses DotcomError
    ///
    func test_dotcom_request_v1_2_parses_dotcom_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = DotcomRequest(wordpressApiVersion: .mark1_2, method: .get, path: "mock")

        network.simulateResponse(requestUrlSuffix: "mock", filename: "timeout_error")

        await assertThrowsError({ _ = try await remote.enqueue(request, mapper: mapper)}, errorAssert: { $0 is DotcomError })
    }

    /// Verifies that dotcom v1.2 request doesn't parse WordPressApiError
    ///
    func test_dotcom_request_v1_2_does_not_parse_wordpress_api_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = DotcomRequest(wordpressApiVersion: .mark1_2, method: .get, path: "mock")

        network.simulateResponse(requestUrlSuffix: "mock", filename: "error-wp-rest-forbidden")

        // When
        let result = try await remote.enqueue(request, mapper: mapper)

        // Then
        XCTAssertNotNil(result)
    }

    /// Verifies that dotcom wpcom v2 request parses WordPressApiError
    ///
    func test_dotcom_request_wpcom_v2_parses_wordpress_api_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = DotcomRequest(wordpressApiVersion: .wpcomMark2, method: .get, path: "mock")

        network.simulateResponse(requestUrlSuffix: "mock", filename: "error-wp-rest-forbidden")

        await assertThrowsError({ _ = try await remote.enqueue(request, mapper: mapper)}, errorAssert: { $0 is WordPressApiError })
    }

    /// Verifies that dotcom wpcom v2 request doesn't parse DotcomError
    ///
    func test_dotcom_request_wpcom_v2_does_not_parse_dotcom_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = DotcomRequest(wordpressApiVersion: .wpcomMark2, method: .get, path: "mock")

        network.simulateResponse(requestUrlSuffix: "mock", filename: "timeout_error")

        // When
        let result = try await remote.enqueue(request, mapper: mapper)

        // Then
        XCTAssertNotNil(result)
    }

    /// Verifies that dotcom wp v2 request parses WordPressApiError
    ///
    func test_dotcom_request_wp_v2_parses_wordpress_api_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = DotcomRequest(wordpressApiVersion: .wpMark2, method: .get, path: "mock")

        network.simulateResponse(requestUrlSuffix: "mock", filename: "error-wp-rest-forbidden")

        await assertThrowsError({ _ = try await remote.enqueue(request, mapper: mapper)}, errorAssert: { $0 is WordPressApiError })
    }

    /// Verifies that dotcom wp v2 request doesn't parse DotcomError
    ///
    func test_dotcom_request_wp_v2_does_not_parse_dotcom_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = DotcomRequest(wordpressApiVersion: .wpMark2, method: .get, path: "mock")

        network.simulateResponse(requestUrlSuffix: "mock", filename: "timeout_error")

        // When
        let result = try await remote.enqueue(request, mapper: mapper)

        // Then
        XCTAssertNotNil(result)
    }

    /// Verifies that Jetpack request parses DotcomError
    ///
    func test_jetpack_request_parses_dotcom_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = JetpackRequest(wooApiVersion: .mark3, method: .post, siteID: 123, path: "mock", parameters: [:])

        network.simulateResponse(requestUrlSuffix: "mock", filename: "timeout_error")

        await assertThrowsError({ _ = try await remote.enqueue(request, mapper: mapper)}, errorAssert: { $0 is DotcomError })
    }

    /// Verifies that Jetpack request doesn't parse WordPressApiError
    ///
    func test_jetpack_request_does_not_parse_wordpress_api_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = JetpackRequest(wooApiVersion: .mark3, method: .post, siteID: 123, path: "mock", parameters: [:])

        network.simulateResponse(requestUrlSuffix: "mock", filename: "error-wp-rest-forbidden")

        // When
        let result = try await remote.enqueue(request, mapper: mapper)

        // Then
        XCTAssertNotNil(result)
    }

    /// Verifies that RESTRequest request doesn't parse WordPressApiError
    ///
    func test_wordpress_org_request_does_not_parse_wordpress_api_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = RESTRequest(siteURL: "https://example.com", method: .get, path: "mock")

        network.simulateResponse(requestUrlSuffix: "mock", filename: "timeout_error")

        // When
        let result = try await remote.enqueue(request, mapper: mapper)

        // Then
        XCTAssertNotNil(result)
    }

    /// Verifies that RESTRequest request doesn't parse DotcomError
    ///
    func test_wordpress_org_request_does_not_parse_dotcom_error() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)
        let request = RESTRequest(siteURL: "https://example.com", method: .get, path: "mock")

        network.simulateResponse(requestUrlSuffix: "mock", filename: "timeout_error")

        // When
        let result = try await remote.enqueue(request, mapper: mapper)

        // Then
        XCTAssertNotNil(result)
    }

    /// Verifies that `enqueue:mapper:` with a completion block posts a `RemoteDidReceiveJSONParsingError` Notification whenever
    /// the mapper throws a parsing error.
    ///
    func test_enqueue_request_with_mapper_posts_JSONParsingError_notification_when_parsing_fails() throws {
        // Given
        let network = MockNetwork()
        let mapper = FailingDummyMapper()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        // When
        let notifications = LockedCollector<ParsingErrorNotification>()
        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveJSONParsingError,
                                                     object: nil,
                                                     handler: { returnedNotification in
            notifications.append(ParsingErrorNotification(returnedNotification))
            return true
        })
        let result: (Any?, Error?) = waitFor { promise in
            remote.enqueue(self.request, mapper: mapper) { (output: Any?, error: Error?) in
                promise((output, error))
            }
        }

        wait(for: [expectationForNotification], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertNil(result.0)
        XCTAssertNotNil(result.1)
        XCTAssertTrue(result.1 is DecodingError)

        let path = try XCTUnwrap(notifications.values.first?.path)
        let entityName = try XCTUnwrap(notifications.values.first?.entity)
        XCTAssertEqual(path, "something")
        XCTAssertEqual(entityName, "Any")
    }

    /// Verifies that `enqueue:mapper:` (with `Result`) posts a `RemoteDidReceiveJSONParsingError` Notification whenever the mapper throws a parsing error.
    ///
    func test_enqueue_request_with_result_with_mapper_posts_JSONParsingError_notification_when_parsing_fails() throws {
        // Given
        let network = MockNetwork()
        let mapper = FailingDummyMapper()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        // When
        let notifications = LockedCollector<ParsingErrorNotification>()
        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveJSONParsingError,
                                                     object: nil,
                                                     handler: { returnedNotification in
            notifications.append(ParsingErrorNotification(returnedNotification))
            return true
        })
        let result: Result<Any, Error> = waitFor { promise in
            remote.enqueue(self.request, mapper: mapper) { result in
                promise(result)
            }
        }

        wait(for: [expectationForNotification], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertTrue(try XCTUnwrap(result.failure) is DecodingError)

        let path = try XCTUnwrap(notifications.values.first?.path)
        let entityName = try XCTUnwrap(notifications.values.first?.entity)
        XCTAssertEqual(path, "something")
        XCTAssertEqual(entityName, "Any")
    }

    /// Verifies that `enqueuePublisher` posts a `RemoteDidReceiveJSONParsingError` Notification whenever the mapper throws a parsing error.
    ///
    func test_enqueuePublisher_posts_JSONParsingError_notification_when_parsing_fails() throws {
        // Given
        let network = MockNetwork()
        let mapper = FailingDummyMapper()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        // When
        let notifications = LockedCollector<ParsingErrorNotification>()
        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveJSONParsingError,
                                                     object: nil,
                                                     handler: { returnedNotification in
            notifications.append(ParsingErrorNotification(returnedNotification))
            return true
        })
        let result: Result<Any, Error> = waitFor { promise in
            remote.enqueue(self.request, mapper: mapper).sink { result in
                promise(result)
            }.store(in: &self.cancellables)
        }
        wait(for: [expectationForNotification], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertTrue(try XCTUnwrap(result.failure) is DecodingError)

        let path = try XCTUnwrap(notifications.values.first?.path)
        let entityName = try XCTUnwrap(notifications.values.first?.entity)
        XCTAssertEqual(path, "something")
        XCTAssertEqual(entityName, "Any")
    }

    /// Verifies that `enqueue(_:mapper:)` async version posts a `RemoteDidReceiveJSONParsingError` Notification whenever the mapper throws
    /// a parsing error.
    ///
    func test_enqueueWithMapper_async_posts_JSONParsingError_notification_when_parsing_fails() async throws {
        // Given
        let network = MockNetwork()
        let mapper = FailingDummyMapper()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        // When
        let notifications = LockedCollector<ParsingErrorNotification>()
        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveJSONParsingError,
                                                     object: nil,
                                                     handler: { returnedNotification in
            notifications.append(ParsingErrorNotification(returnedNotification))
            return true
        })
        do {
            _ = try await remote.enqueue(request, mapper: mapper)
        } catch {
            await fulfillment(of: [expectationForNotification], timeout: Constants.expectationTimeout)

            // Then
            let path = try XCTUnwrap(notifications.values.first?.path)
            let entityName = try XCTUnwrap(notifications.values.first?.entity)
            XCTAssertEqual(path, "something")
            XCTAssertEqual(entityName, "Any")
        }
    }

    /// Verifies that `enqueue` async version posts a `RemoteDidReceiveJSONParsingError` Notification whenever the mapper throws a parsing error.
    ///
    func test_enqueue_async_posts_JSONParsingError_notification_when_parsing_fails() async throws {
        // Given
        let network = MockNetwork()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        // When
        let notifications = LockedCollector<ParsingErrorNotification>()
        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveJSONParsingError,
                                                     object: nil,
                                                     handler: { returnedNotification in
            notifications.append(ParsingErrorNotification(returnedNotification))
            return true
        })
        do {
            let _: [String] = try await remote.enqueue(request)
        } catch {
            await fulfillment(of: [expectationForNotification], timeout: Constants.expectationTimeout)

            // Then
            let path = try XCTUnwrap(notifications.values.first?.path)
            let entityName = try XCTUnwrap(notifications.values.first?.entity)
            XCTAssertEqual(path, "something")
            XCTAssertEqual(entityName, "Array<String>")
        }
    }

    /// Verifies that `enqueueMultipartFormDataUpload` posts a `RemoteDidReceiveJSONParsingError` Notification whenever the mapper throws
    /// a parsing error.
    ///
    func test_enqueueMultipartFormDataUpload_posts_JSONParsingError_notification_when_parsing_fails() async throws {
        // Given
        let network = MockNetwork()
        let mapper = FailingDummyMapper()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        // When
        let notifications = LockedCollector<ParsingErrorNotification>()
        let expectationForNotification = expectation(forNotification: .RemoteDidReceiveJSONParsingError,
                                                     object: nil,
                                                     handler: { returnedNotification in
            notifications.append(ParsingErrorNotification(returnedNotification))
            return true
        })
        let result: Result<Any, Error> = await waitForAsync { promise in
            remote.enqueueMultipartFormDataUpload(self.request, mapper: mapper, multipartFormData: { _ in }) { result in
                promise(result)
            }
        }
        await fulfillment(of: [expectationForNotification], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertTrue(try XCTUnwrap(result.failure) is DecodingError)

        let path = try XCTUnwrap(notifications.values.first?.path)
        let entityName = try XCTUnwrap(notifications.values.first?.entity)
        XCTAssertEqual(path, "something")
        XCTAssertEqual(entityName, "Any")
    }

    // MARK: Mapping `NetworkError`

    func test_enqueue_async_when_jetpack_network_error_response_contains_raw_body_then_logs_and_preserves_mapped_error() async throws {
        // Given
        let network = MockNetwork()
        let logger = SpyJetpackTunnelRawBodyErrorLogger()
        let remote = Remote(network: network, jetpackTunnelRawBodyErrorLogger: logger)
        let responseData = try XCTUnwrap(Loader.contentsOf("jetpack-tunnel-raw-body-error"))
        network.simulateError(
            requestUrlSuffix: "something",
            error: NetworkError.unacceptableStatusCode(statusCode: 500, response: responseData)
        )

        // When
        do {
            try await remote.enqueue(request)
            XCTFail("Expected the request to throw")
        } catch {
            // Then
            assertRawBodyDotcomError(error)
        }

        let call = try XCTUnwrap(logger.calls.first)
        XCTAssertEqual(logger.calls.count, 1)
        XCTAssertEqual(call.responseData, responseData)
        XCTAssertEqual(call.requestMethod, "POST")
        XCTAssertEqual(call.requestPath, "something")
        XCTAssertEqual(call.transportStatus, 500)
    }

    func test_enqueue_with_mapper_when_jetpack_validation_error_contains_raw_body_then_logs_and_preserves_completion_error() throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let logger = SpyJetpackTunnelRawBodyErrorLogger()
        let remote = Remote(network: network, jetpackTunnelRawBodyErrorLogger: logger)
        let responseData = try XCTUnwrap(Loader.contentsOf("jetpack-tunnel-raw-body-error"))
        network.simulateResponse(requestUrlSuffix: "something", filename: "jetpack-tunnel-raw-body-error")

        // When
        let result: (Any?, Error?) = waitFor { promise in
            remote.enqueue(self.request, mapper: mapper) { output, error in
                promise((output, error))
            }
        }

        // Then
        XCTAssertNil(result.0)
        assertRawBodyDotcomError(result.1)

        let call = try XCTUnwrap(logger.calls.first)
        XCTAssertEqual(logger.calls.count, 1)
        XCTAssertEqual(call.responseData, responseData)
        XCTAssertEqual(call.requestMethod, "POST")
        XCTAssertEqual(call.requestPath, "something")
        XCTAssertNil(call.transportStatus)
    }

    func test_enqueue_async_when_jetpack_network_error_response_contains_envelope_raw_body_then_logs_and_preserves_network_error() async throws {
        // Given
        let network = MockNetwork()
        let logger = SpyJetpackTunnelRawBodyErrorLogger()
        let remote = Remote(network: network, jetpackTunnelRawBodyErrorLogger: logger)
        let responseData = try XCTUnwrap(Loader.contentsOf("jetpack-tunnel-raw-body-envelope-error"))
        let expectedError = NetworkError.unacceptableStatusCode(statusCode: 500, response: responseData)
        network.simulateError(requestUrlSuffix: "something", error: expectedError)

        // When
        do {
            try await remote.enqueue(request)
            XCTFail("Expected the request to throw")
        } catch {
            // Then
            XCTAssertEqual(error as? NetworkError, expectedError)
        }

        let call = try XCTUnwrap(logger.calls.first)
        XCTAssertEqual(logger.calls.count, 1)
        XCTAssertEqual(call.responseData, responseData)
        XCTAssertEqual(call.requestMethod, "POST")
        XCTAssertEqual(call.requestPath, "something")
        XCTAssertEqual(call.transportStatus, 500)
    }

    func test_enqueue_async_when_non_jetpack_network_error_response_contains_raw_body_then_does_not_log() async throws {
        // Given
        let network = MockNetwork()
        let logger = SpyJetpackTunnelRawBodyErrorLogger()
        let remote = Remote(network: network, jetpackTunnelRawBodyErrorLogger: logger)
        let request = DotcomRequest(wordpressApiVersion: .mark1_1, method: .get, path: "something")
        let responseData = try XCTUnwrap(Loader.contentsOf("jetpack-tunnel-raw-body-error"))
        network.simulateError(
            requestUrlSuffix: "something",
            error: NetworkError.unacceptableStatusCode(statusCode: 500, response: responseData)
        )

        // When
        do {
            try await remote.enqueue(request)
            XCTFail("Expected the request to throw")
        } catch {
            // Then
            assertRawBodyDotcomError(error)
        }

        XCTAssertTrue(logger.calls.isEmpty)
    }

    /// Verifies that `enqueue:mapper:` (with `Result`) maps an error from `responseData` when error has proper response data
    ///
    func test_enqueue_request_with_result_throws_DotcomError_from_NetworkError_with_response_data() throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        let data = Loader.contentsOf("timeout_error")
        let errorsWithResponse: [NetworkError] = [
            .notFound(response: data),
            .timeout(response: data),
            .unacceptableStatusCode(statusCode: 403, response: data)
        ]
        for error in errorsWithResponse {
            network.simulateError(requestUrlSuffix: "something", error: error)

            // When
            let result: Result<Any, Error> = waitFor { promise in
                remote.enqueue(self.request, mapper: mapper) { result in
                    promise(result)
                }
            }

            // Then
            XCTAssertTrue(result.isFailure)
            XCTAssertTrue(try XCTUnwrap(result.failure) is DotcomError)
        }
    }

    /// Verifies that `enqueue:mapper:` (with `Result`) throws same error when NetworkError does not have proper response data
    ///
    func test_enqueue_request_with_result_throws_same_errors_for_NetworkError_without_response_data() throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        let errorsWithoutResponse: [NetworkError] = [
            .notFound(),
            .timeout(),
            .unacceptableStatusCode(statusCode: 500, response: nil),
            .invalidURL,
            .invalidCookieNonce
        ]

        for error in errorsWithoutResponse {
            network.simulateError(requestUrlSuffix: "something", error: error)

            // When
            let result: Result<Any, Error> = waitFor { promise in
                remote.enqueue(self.request, mapper: mapper) { result in
                    promise(result)
                }
            }

            // Then
            XCTAssertTrue(result.isFailure)
            XCTAssertTrue(try XCTUnwrap(result.failure) as? NetworkError == error)
        }
    }

    /// Verifies that `enqueuePublisher` maps an error from `responseData` when error has proper response data
    ///
    func test_enqueuePublisher_throws_DotcomError_from_NetworkError_with_response() throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        let data = Loader.contentsOf("timeout_error")
        let errorsWithResponse: [NetworkError] = [
            .notFound(response: data),
            .timeout(response: data),
            .unacceptableStatusCode(statusCode: 403, response: data)
        ]
        for error in errorsWithResponse {
            network.simulateError(requestUrlSuffix: "something", error: error)

            // When
            let result: Result<Any, Error> = waitFor { promise in
                remote.enqueue(self.request, mapper: mapper).sink { result in
                    promise(result)
                }.store(in: &self.cancellables)
            }

            // Then
            XCTAssertTrue(result.isFailure)
            XCTAssertTrue(try XCTUnwrap(result.failure) is DotcomError)
        }
    }

    /// Verifies that `enqueuePublisher` throws same error when NetworkError does not have response data.
    ///
    func test_enqueuePublisher_throws_same_error_for_NetworkError_without_response_data() throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        let errorsWithoutResponse: [NetworkError] = [
            .notFound(),
            .timeout(),
            .unacceptableStatusCode(statusCode: 500, response: nil),
            .invalidURL,
            .invalidCookieNonce
        ]

        for error in errorsWithoutResponse {
            network.simulateError(requestUrlSuffix: "something", error: error)

            // When
            let result: Result<Any, Error> = waitFor { promise in
                remote.enqueue(self.request, mapper: mapper).sink { result in
                    promise(result)
                }.store(in: &self.cancellables)
            }

            // Then
            XCTAssertTrue(result.isFailure)
            XCTAssertTrue(try XCTUnwrap(result.failure) as? NetworkError == error)
        }
    }

    /// Verifies that `enqueue` async version maps an error from `responseData` when error has proper response data.
    ///
    func test_enqueue_async_throws_DotcomError_from_NetworkError_with_proper_response_data() async throws {
        // Given
        let network = MockNetwork()
        let remote = Remote(network: network)

        let data = Loader.contentsOf("timeout_error")
        let errorsWithResponse: [NetworkError] = [
            .notFound(response: data),
            .timeout(response: data),
            .unacceptableStatusCode(statusCode: 403, response: data)
        ]

        for error in errorsWithResponse {
            network.simulateError(requestUrlSuffix: "something", error: error)

            // When
            do {
                _ = try await remote.enqueue(request)
            } catch {
                // Then
                XCTAssertTrue(error is DotcomError)
            }
        }
    }

    /// Verifies that `enqueue` async version throws same error when NetworkError doesn't have proper response data
    ///
    func test_enqueue_async_throws_same_error_for_NetworkError_without_response_data() async throws {
        // Given
        let network = MockNetwork()
        let remote = Remote(network: network)

        let errorsWithoutResponse: [NetworkError] = [
            .notFound(),
            .timeout(),
            .unacceptableStatusCode(statusCode: 500, response: nil),
            .invalidURL,
            .invalidCookieNonce
        ]

        for otherError in errorsWithoutResponse {
            network.simulateError(requestUrlSuffix: "something", error: otherError)
            // When
            do {
                _ = try await remote.enqueue(request)
            } catch {
                // Then
                XCTAssertTrue(error as? NetworkError == otherError)
            }
        }
    }

    /// Verifies that `enqueue` async version with return type maps an error from `responseData` when error has proper response data
    ///
    func test_enqueue_async_with_return_type_throws_DotcomError_from_NetworkError_with_proper_response_data() async throws {
        // Given
        let network = MockNetwork()
        let remote = Remote(network: network)

        let data = Loader.contentsOf("timeout_error")
        let errorsWithResponse: [NetworkError] = [
            .notFound(response: data),
            .timeout(response: data),
            .unacceptableStatusCode(statusCode: 403, response: data)
        ]

        for error in errorsWithResponse {
            network.simulateError(requestUrlSuffix: "something", error: error)

            // When
            do {
                let _: String = try await remote.enqueue(request)
            } catch {
                // Then
                XCTAssertTrue(error is DotcomError)
            }
        }
    }

    /// Verifies that `enqueue` async version with return type throws same error when NetworkError does not have proper response data
    ///
    ///
    func test_enqueue_async_with_return_type_throws_same_error_for_NetworkError_without_proper_response_data() async throws {
        // Given
        let network = MockNetwork()
        let remote = Remote(network: network)

        let errorsWithoutResponse: [NetworkError] = [
            .notFound(),
            .timeout(),
            .unacceptableStatusCode(statusCode: 500, response: nil),
            .invalidURL,
            .invalidCookieNonce
        ]

        for otherError in errorsWithoutResponse {
            network.simulateError(requestUrlSuffix: "something", error: otherError)
            // When
            do {
                let _: String = try await remote.enqueue(request)
            } catch {
                // Then
                XCTAssertTrue(error as? NetworkError == otherError)
            }
        }
    }

    /// Verifies that `enqueue` async version maps an error from `responseData` when error has proper response data
    ///
    func test_enqueueWithMapper_async_throws_DotcomError_from_NetworkError_with_proper_response_data() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        let data = Loader.contentsOf("timeout_error")
        let errorsWithResponse: [NetworkError] = [
            .notFound(response: data),
            .timeout(response: data),
            .unacceptableStatusCode(statusCode: 403, response: data)
        ]

        for error in errorsWithResponse {
            network.simulateError(requestUrlSuffix: "something", error: error)

            // When
            do {
                _ = try await remote.enqueue(request, mapper: mapper)
            } catch {
                XCTAssertTrue(error is DotcomError)
            }
        }
    }


    /// Verifies that `enqueue` async version throws same error when NetworkError does not have proper response data
    ///
    func test_enqueueWithMapper_async_throws_same_error_for_NetworkError_without_proper_response_data() async throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        let errorsWithoutResponse: [NetworkError] = [
            .notFound(),
            .timeout(),
            .unacceptableStatusCode(statusCode: 500, response: nil),
            .invalidURL,
            .invalidCookieNonce
        ]

        for otherError in errorsWithoutResponse {
            network.simulateError(requestUrlSuffix: "something", error: otherError)
            // When
            do {
                _ = try await remote.enqueue(request, mapper: mapper)
            } catch {
                XCTAssertTrue(error as? NetworkError == otherError)
            }
        }
    }

    /// Verifies that `enqueue:mapper:` maps an error from `responseData` when error has proper response data
    ///
    func test_enqueue_request_throws_DotcomError_from_NetworkError_with_proper_response_data() throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        let data = Loader.contentsOf("timeout_error")
        let errorsWithResponse: [NetworkError] = [
            .notFound(response: data),
            .timeout(response: data),
            .unacceptableStatusCode(statusCode: 403, response: data)
        ]

        for error in errorsWithResponse {
            network.simulateError(requestUrlSuffix: "something", error: error)

            // When
            let result: (Any?, Error?) = waitFor { promise in
                remote.enqueue(self.request, mapper: mapper) { (output: Any?, error: Error?) in
                    promise((output, error))
                }
            }

            // Then
            XCTAssertNil(result.0)
            XCTAssertNotNil(result.1)
            XCTAssertTrue(result.1 is DotcomError)
        }
    }

    /// Verifies that `enqueue:mapper:` throws same error when NetworkError does not have proper response data
    ///
    func test_enqueue_request_throws_same_error_for_NetworkError_without_proper_response_data() throws {
        // Given
        let network = MockNetwork()
        let mapper = DummyMapper()
        let remote = Remote(network: network)

        let errorsWithoutResponse: [NetworkError] = [
            .notFound(),
            .timeout(),
            .unacceptableStatusCode(statusCode: 500, response: nil),
            .invalidURL,
            .invalidCookieNonce
        ]

        for error in errorsWithoutResponse {
            network.simulateError(requestUrlSuffix: "something", error: error)

            // When
            let result: (Any?, Error?) = waitFor { promise in
                remote.enqueue(self.request, mapper: mapper) { (output: Any?, error: Error?) in
                    promise((output, error))
                }
            }

            // Then
            XCTAssertNil(result.0)
            XCTAssertNotNil(result.1)
            XCTAssertTrue(result.1 as? NetworkError == error)
        }
    }

    // MARK: - Tests for enqueueWithResponseHeaders

    /// Verifies that `enqueueWithResponseHeaders` properly wraps up the received request and returns headers
    ///
    func test_enqueueWithResponseHeaders_wraps_up_request_and_returns_headers() async throws {
        // Given
        let network = MockNetwork()
        let remote = Remote(network: network)
        let expectedHeaders = ["Content-Type": "application/json", "X-Total-Count": "150"]

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")
        network.responseHeaders = expectedHeaders

        // When
        let headers = try await remote.enqueueWithResponseHeaders(request)

        // Then
        let receivedRequest = try XCTUnwrap(network.requestsForResponseData.first as? JetpackRequest)
        XCTAssertEqual(network.requestsForResponseData.count, 1)
        XCTAssertEqual(receivedRequest.method, request.method)
        XCTAssertEqual(receivedRequest.path, request.path)
        XCTAssertEqual(headers, expectedHeaders)
    }

    /// Verifies that `enqueueWithResponseHeaders` returns empty dictionary when no headers are provided
    ///
    func test_enqueueWithResponseHeaders_returns_empty_dictionary_when_no_headers() async throws {
        // Given
        let network = MockNetwork()
        let remote = Remote(network: network)

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")

        // When
        let headers = try await remote.enqueueWithResponseHeaders(request)

        // Then
        XCTAssertEqual(headers, [:])
    }

    /// Verifies that `enqueueWithResponseHeaders` propagates NetworkError properly
    ///
    func test_enqueueWithResponseHeaders_propagates_NetworkError() async throws {
        // Given
        let network = MockNetwork()
        let remote = Remote(network: network)
        let expectedError = NetworkError.notFound()

        network.simulateError(requestUrlSuffix: "something", error: expectedError)

        // When/Then
        do {
            _ = try await remote.enqueueWithResponseHeaders(request)
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error as? NetworkError == expectedError)
        }
    }

    /// Verifies that `enqueueWithResponseHeaders` handles various header types correctly
    ///
    func test_enqueueWithResponseHeaders_handles_various_header_types() async throws {
        // Given
        let network = MockNetwork()
        let remote = Remote(network: network)
        let expectedHeaders = [
            "Content-Type": "application/json",
            "X-Total-Count": "500",
            "X-WC-Total": "250",
            "Cache-Control": "no-cache",
            "Set-Cookie": "session=abc123"
        ]

        network.simulateResponse(requestUrlSuffix: "something", filename: "order")
        network.responseHeaders = expectedHeaders

        // When
        let headers = try await remote.enqueueWithResponseHeaders(request)

        // Then
        XCTAssertEqual(headers.count, expectedHeaders.count)
        for (key, value) in expectedHeaders {
            XCTAssertEqual(headers[key], value, "Header \(key) should match expected value")
        }
    }

    // MARK: - DotcomError log message

    func test_dotcomErrorLogMessage_when_request_is_tunneled_then_names_code_site_path_and_jetpack_tunnel() {
        // Given
        let error = DotcomError.jetpackNotConnected(code: "unknown_token")

        // When
        let message = Remote.dotcomErrorLogMessage(error, request: request, tunneled: true)

        // Then
        XCTAssertTrue(message.contains("case=jetpackNotConnected"))
        XCTAssertTrue(message.contains("code=unknown_token"))
        XCTAssertTrue(message.contains("site_id=123"))
        XCTAssertTrue(message.contains("path=something"))
        XCTAssertTrue(message.contains("connection=jetpack_tunnel"))
    }

    func test_dotcomErrorLogMessage_when_jetpack_request_is_not_tunneled_then_names_application_password() {
        // Given
        let error = DotcomError.jetpackNotConnected(code: "invalid_blog")

        // When
        let message = Remote.dotcomErrorLogMessage(error, request: request, tunneled: false)

        // Then
        XCTAssertTrue(message.contains("code=invalid_blog"))
        XCTAssertTrue(message.contains("site_id=123"))
        XCTAssertTrue(message.contains("connection=application_password"))
    }

    func test_dotcomErrorLogMessage_when_request_is_dotcom_then_has_no_site_and_names_wpcom() {
        // Given
        let error = DotcomError.jetpackNotConnected(code: "unknown_token")
        let request = DotcomRequest(wordpressApiVersion: .mark1_1, method: .get, path: "mock")

        // When
        let message = Remote.dotcomErrorLogMessage(error, request: request, tunneled: false)

        // Then
        XCTAssertTrue(message.contains("site_id=none"))
        XCTAssertTrue(message.contains("path=mock"))
        XCTAssertTrue(message.contains("connection=wpcom"))
    }

    func test_dotcomErrorLogMessage_when_error_is_unknown_then_names_case_and_code_without_message() {
        // Given
        let error = DotcomError.unknown(code: "invalid_device_token", message: "Invalid device token.", data: nil)

        // When
        let message = Remote.dotcomErrorLogMessage(error, request: request, tunneled: true)

        // Then
        XCTAssertTrue(message.contains("case=unknown"))
        XCTAssertTrue(message.contains("code=invalid_device_token"))
        XCTAssertFalse(message.contains("Invalid device token."))
    }

    func test_dotcomErrorLogMessage_when_error_has_no_raw_code_then_logs_code_none() {
        // Given
        let error = DotcomError.jetpackNotConnected(code: nil)

        // When
        let message = Remote.dotcomErrorLogMessage(error, request: request, tunneled: true)

        // Then
        XCTAssertTrue(message.contains("case=jetpackNotConnected"))
        XCTAssertTrue(message.contains("code=none"))
    }
}

private extension RemoteTests {
    func malformedAuthorizationResponse() throws -> Data {
        let response = try XCTUnwrap(Loader.contentsOf("wordpress-site-info-with-auth-url"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: response) as? [String: Any])
        json["authentication"] = ["application-passwords": ["endpoints": ["authorization": "/relative"]]]
        return try JSONSerialization.data(withJSONObject: json)
    }

    func assertRawBodyDotcomError(_ error: Error?, file: StaticString = #filePath, line: UInt = #line) {
        guard let error,
              case let DotcomError.unknown(code, _, _) = error else {
            return XCTFail("Expected DotcomError.unknown", file: file, line: line)
        }

        XCTAssertEqual(code, "no_response_body", file: file, line: line)
    }
}

/// Models what `AlamofireNetwork` hands back for a failing Jetpack request, which `MockNetwork` cannot
/// express because it returns either a body or an error, never both.
///
/// The two paths differ on purpose, matching production. `responseData` reports `networkingError`, which
/// is derived from the status code. `uploadMultipartFormData` reports Alamofire's own `response.error`,
/// and uploads are not `.validate()`d, so an error status arrives with no error at all: body present,
/// error nil.
///
/// Collects values appended from the notification observer, which runs off the test's isolation.
///
private final class LockedCollector<Value: Sendable>: Sendable {
    private let storage = Mutex<[Value]>([])

    func append(_ value: Value) {
        storage.withLock { $0.append(value) }
    }

    var values: [Value] {
        storage.withLock { $0 }
    }
}

/// The fields of a `RemoteDidReceiveJSONParsingError` notification the tests assert on, copied out of the
/// non-Sendable `Notification` inside the observer so they can cross back to the test.
///
private struct ParsingErrorNotification: Sendable {
    let path: String?
    let entity: String?
    let isDecodingError: Bool
    let errorDescription: String?

    init(_ notification: Notification) {
        path = notification.userInfo?["path"] as? String
        entity = notification.userInfo?["entity"] as? String
        isDecodingError = notification.object is DecodingError
        errorDescription = (notification.object as? DecodingError).map { String(describing: $0) }
    }
}

private final class BodyAndErrorNetwork: Network {
    private let data: Data
    private let error: Error

    init(data: Data, error: Error) {
        self.data = data
        self.error = error
    }

    var session: URLSession { URLSession(configuration: .default) }

    /// Stands in for a store reached through the tunnel.
    ///
    func usesJetpackTunnel(for request: URLRequestConvertible) -> Bool {
        request is JetpackRequest
    }

    func responseData(for request: URLRequestConvertible, completion: @escaping (Data?, Error?) -> Void) {
        completion(data, error)
    }

    func responseData(for request: URLRequestConvertible, completion: @escaping (Swift.Result<Data, Error>) -> Void) {
        completion(.failure(error))
    }

    func responseDataAndHeaders(for request: URLRequestConvertible,
                                isolation: isolated (any Actor)?) async throws -> (Data, ResponseHeaders?) {
        throw error
    }

    func responseDataPublisher(for request: URLRequestConvertible) -> AnyPublisher<Swift.Result<Data, Error>, Never> {
        Just<Swift.Result<Data, Error>>(.failure(error)).eraseToAnyPublisher()
    }

    func uploadMultipartFormData(multipartFormData: @escaping (MultipartFormData) -> Void,
                                 to request: URLRequestConvertible,
                                 completion: @escaping (Data?, Error?) -> Void) {
        completion(data, nil)
    }
}

/// Reports a successful response for every path, for exercising the self-healing clear.
///
private final class SuccessfulNetwork: RouteReportingNetwork {
    private let data: Data
    private let headers: Network.ResponseHeaders?
    private let reportedTunneledRoute: Bool?
    private let currentlyUsesJetpackTunnel: Bool

    /// - Parameters:
    ///   - reportedTunneledRoute: The route recorded for each answered call, or `nil` to record none.
    ///   - currentlyUsesJetpackTunnel: Where a Jetpack request would go if it were sent now.
    init(data: Data, headers: Network.ResponseHeaders? = [:], reportedTunneledRoute: Bool? = nil, currentlyUsesJetpackTunnel: Bool = true) {
        self.data = data
        self.headers = headers
        self.reportedTunneledRoute = reportedTunneledRoute
        self.currentlyUsesJetpackTunnel = currentlyUsesJetpackTunnel
    }

    var session: URLSession { URLSession(configuration: .default) }

    /// Stands in for a store reached through the tunnel, unless told otherwise.
    ///
    func usesJetpackTunnel(for request: URLRequestConvertible) -> Bool {
        currentlyUsesJetpackTunnel && request is JetpackRequest
    }

    func responseData(for request: URLRequestConvertible, completion: @escaping (Data?, Error?) -> Void) {
        reportRoute(for: request)
        completion(data, nil)
    }

    func responseData(for request: URLRequestConvertible, completion: @escaping (Swift.Result<Data, Error>) -> Void) {
        reportRoute(for: request)
        completion(.success(data))
    }

    func responseDataAndHeaders(for request: URLRequestConvertible,
                                isolation: isolated (any Actor)?) async throws -> (Data, ResponseHeaders?) {
        reportRoute(for: request)
        return (data, headers)
    }

    private func reportRoute(for request: URLRequestConvertible) {
        guard let reportedTunneledRoute else {
            return
        }
        RouteReportingRequest.unwrap(request).report?.recordRoute(tunneled: reportedTunneledRoute)
    }

    func responseDataPublisher(for request: URLRequestConvertible) -> AnyPublisher<Swift.Result<Data, Error>, Never> {
        Just<Swift.Result<Data, Error>>(.success(data)).eraseToAnyPublisher()
    }

    func uploadMultipartFormData(multipartFormData: @escaping (MultipartFormData) -> Void,
                                 to request: URLRequestConvertible,
                                 completion: @escaping (Data?, Error?) -> Void) {
        completion(data, nil)
    }
}

/// Returns whether the call carried MainActor isolation in its response body.
private struct IsolationCapturingNetwork: Network {
    var session: URLSession { URLSession(configuration: .default) }

    func responseData(for request: URLRequestConvertible, completion: @escaping (Data?, Error?) -> Void) { }

    func responseData(for request: URLRequestConvertible, completion: @escaping (Swift.Result<Data, Error>) -> Void) { }

    func responseDataAndHeaders(for request: URLRequestConvertible,
                                isolation: isolated (any Actor)?) async throws -> (Data, ResponseHeaders?) {
        (Data([isolation === MainActor.shared ? 1 : 0]), nil)
    }

    func responseDataPublisher(for request: URLRequestConvertible) -> AnyPublisher<Swift.Result<Data, Error>, Never> {
        Empty<Swift.Result<Data, Error>, Never>().eraseToAnyPublisher()
    }

    func uploadMultipartFormData(multipartFormData: @escaping (MultipartFormData) -> Void,
                                 to request: URLRequestConvertible,
                                 completion: @escaping (Data?, Error?) -> Void) { }

    func usesJetpackTunnel(for request: URLRequestConvertible) -> Bool {
        request is JetpackRequest
    }
}

private final class MockStoreConnectionErrorRecorder: StoreConnectionErrorRecording {
    private struct Recorded {
        var invalidSignatureSiteIDs: [Int64] = []
        var successfulConnectionSiteIDs: [Int64] = []
    }

    private let recorded = Mutex(Recorded())

    var invalidSignatureSiteIDs: [Int64] { recorded.withLock { $0.invalidSignatureSiteIDs } }
    var successfulConnectionSiteIDs: [Int64] { recorded.withLock { $0.successfulConnectionSiteIDs } }

    func recordInvalidSignature(siteID: Int64) {
        recorded.withLock { $0.invalidSignatureSiteIDs.append(siteID) }
    }

    func recordSuccessfulConnection(siteID: Int64) {
        recorded.withLock { $0.successfulConnectionSiteIDs.append(siteID) }
    }
}

private final class SpyJetpackTunnelRawBodyErrorLogger: JetpackTunnelRawBodyErrorLogging {
    struct Call {
        let responseData: Data?
        let requestMethod: String?
        let requestPath: String?
        let transportStatus: Int?
    }

    private let recordedCalls = Mutex<[Call]>([])

    var calls: [Call] { recordedCalls.withLock { $0 } }

    func logIfNeeded(responseData: Data?, request: Request, transportStatus: Int?) {
        let jetpackRequest = request as? JetpackRequest
        let call = Call(
            responseData: responseData,
            requestMethod: jetpackRequest?.method.rawValue.uppercased(),
            requestPath: jetpackRequest?.path,
            transportStatus: transportStatus
        )
        recordedCalls.withLock { $0.append(call) }
    }
}


/// Dummy Mapper: Useful only for Remote UnitTests
///
private class DummyMapper: Mapper {

    /// Contains the last received `response` (via the map method).
    ///
    var input: Data?

    func map(response: Data) throws -> Any {
        input = response
        return response
    }
}

/// Failing Dummy Mapper: Useful only for Remote Unit Tests with parsing failure.
///
private class FailingDummyMapper: Mapper {

    func map(response: Data) throws -> Any {
        let decoder = JSONDecoder()
        return try decoder.decode(String.self, from: Data())
    }
}

private struct SensitiveFailingMapper: Mapper {
    func map(response: Data) throws -> Any {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "private-sentinel"))
    }
}
