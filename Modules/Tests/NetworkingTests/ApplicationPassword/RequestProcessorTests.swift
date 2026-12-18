import XCTest
import Synchronization
@testable import Networking
@testable import NetworkingCore
@testable import Alamofire

/// RequestProcessor Unit Tests
///
final class RequestProcessorTests: XCTestCase {
    private var mockRequestAuthenticator: MockRequestAuthenticator!
    private var sut: RequestProcessor!
    private var session: Alamofire.Session!
    private var mockNotificationCenter: MockNotificationCenter!
    private var creationGate: ApplicationPasswordCreationGate!
    private var connectionErrorRecorder: MockStoreConnectionErrorRecorder!

    private let url = URL(string: "https://test.com/")!

    override func setUp() {
        super.setUp()

        session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        mockRequestAuthenticator = MockRequestAuthenticator()
        mockNotificationCenter = MockNotificationCenter()
        creationGate = ApplicationPasswordCreationGate()
        connectionErrorRecorder = MockStoreConnectionErrorRecorder()
        sut = RequestProcessor(requestAuthenticator: mockRequestAuthenticator,
                               notificationCenter: mockNotificationCenter,
                               creationGate: creationGate,
                               connectionErrorRecorder: connectionErrorRecorder)
    }

    override func tearDown() {
        sut = nil
        mockRequestAuthenticator = nil
        session = nil
        mockNotificationCenter = nil
        creationGate = nil
        connectionErrorRecorder = nil

        super.tearDown()
    }

    // MARK: Request Authentication
    //
    func test_adapt_authenticates_the_urlrequest() throws {
        // Given
        let urlRequest = URLRequest(url: url)

        // When
        waitFor { done in
            self.sut.adapt(urlRequest, for: .default) { _ in
                done(())
            }
        }

        // Then
        XCTAssertTrue(mockRequestAuthenticator.authenticateCalled)
    }

    // MARK: Retry count
    //
    func test_request_with_zero_retryCount_is_scheduled_for_retry() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()

        // When
        request.fakeRetryCount = 0
        let shouldRetry = waitFor { promise in
            let error = RequestAuthenticatorError.applicationPasswordNotAvailable
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertTrue(shouldRetry.retryRequired)
    }

    func test_request_with_non_zero_retryCount_is_not_scheduled_for_retry() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()

        // When
        request.fakeRetryCount = 1
        let shouldRetry = waitFor { promise in
            let error = RequestAuthenticatorError.applicationPasswordNotAvailable
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertFalse(shouldRetry.retryRequired)
    }

    // MARK: `shouldRetry` from RequestAuthenticator
    //
    func test_request_is_scheduled_for_retry_when_request_authenticator_shouldRetry_returns_true() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()

        // When
        mockRequestAuthenticator.mockedShouldRetryValue = true
        let shouldRetry = waitFor { promise in
            let error = RequestAuthenticatorError.applicationPasswordNotAvailable
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertTrue(shouldRetry.retryRequired)
    }

    func test_request_is_not_scheduled_for_retry_when_request_authenticator_shouldRetry_returns_false() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()

        // When
        mockRequestAuthenticator.mockedShouldRetryValue = false
        let shouldRetry = waitFor { promise in
            let error = RequestAuthenticatorError.applicationPasswordNotAvailable
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertFalse(shouldRetry.retryRequired)
    }

    // MARK: Error type
    //
    func test_request_is_scheduled_for_retry_when_applicationPasswordNotAvailable_error_occurs() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()

        // When
        let error = RequestAuthenticatorError.applicationPasswordNotAvailable
        let shouldRetry = waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertTrue(shouldRetry.retryRequired)
    }

    func test_request_is_scheduled_for_retry_when_requestAdaptationFailed_error_occurs() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()

        // When
        let error = AFError.requestAdaptationFailed(error: RequestAuthenticatorError.applicationPasswordNotAvailable)
        let shouldRetry = waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertTrue(shouldRetry.retryRequired)
    }

    func test_request_is_scheduled_for_retry_when_401_error_occurs() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()

        // When
        let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
        let shouldRetry = waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertTrue(shouldRetry.retryRequired)
    }

    func test_request_is_not_scheduled_for_retry_when_irrelavant_error_occurs() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()

        // When
        let error = AFError.invalidURL(url: url)
        let shouldRetry = waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertFalse(shouldRetry.retryRequired)
    }

    // MARK: Generate application password
    //
    func test_application_password_is_generated_upon_retrying_a_request() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()

        // When
        let error = RequestAuthenticatorError.applicationPasswordNotAvailable
        waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { _ in
                promise(())
            }
        }

        // Then
        XCTAssertTrue(mockRequestAuthenticator.generateApplicationPasswordCalled)
    }

    func test_application_password_is_not_generated_when_a_request_is_not_eligible_for_retry() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()

        // When
        mockRequestAuthenticator.mockedShouldRetryValue = false
        waitFor { promise in
            let error = RequestAuthenticatorError.applicationPasswordNotAvailable
            self.sut.retry(request, for: session, dueTo: error) { _ in
                promise(())
            }
        }

        // Then
        XCTAssertFalse(mockRequestAuthenticator.generateApplicationPasswordCalled)
    }

    // MARK: Validate application password
    //
    func test_application_password_is_validated_when_generation_is_not_available() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()
        mockRequestAuthenticator.mockedCanGenerateApplicationPassword = false
        mockRequestAuthenticator.mockedCanValidateApplicationPassword = true
        mockRequestAuthenticator.mockApplicationPasswordValidationResult = .valid

        // When
        let shouldRetry = waitFor { promise in
            let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertFalse(shouldRetry.retryRequired)
        XCTAssertTrue(mockRequestAuthenticator.validateApplicationPasswordCalled)
        XCTAssertFalse(mockRequestAuthenticator.generateApplicationPasswordCalled)
        XCTAssertNil(mockNotificationCenter.notificationName)
    }

    func test_application_password_invalidation_notification_is_posted_when_validation_finds_invalid_password() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()
        let validationError = NetworkError.unacceptableStatusCode(statusCode: 401)
        mockRequestAuthenticator.mockedCanGenerateApplicationPassword = false
        mockRequestAuthenticator.mockedCanValidateApplicationPassword = true
        mockRequestAuthenticator.mockApplicationPasswordValidationResult = .invalid(validationError)

        // When
        let shouldRetry = waitFor { promise in
            let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertFalse(shouldRetry.retryRequired)
        XCTAssertTrue(mockRequestAuthenticator.validateApplicationPasswordCalled)
        XCTAssertEqual(mockNotificationCenter.notificationName, .ApplicationPasswordInvalidated)
        XCTAssertEqual(mockNotificationCenter.notificationObject as? NetworkError, validationError)
    }

    func test_application_password_invalidation_notification_is_not_posted_when_validation_fails_with_network_error() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()
        mockRequestAuthenticator.mockedCanGenerateApplicationPassword = false
        mockRequestAuthenticator.mockedCanValidateApplicationPassword = true
        mockRequestAuthenticator.mockErrorWhileValidatingPassword = NetworkError.timeout()

        // When
        let shouldRetry = waitFor { promise in
            let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertFalse(shouldRetry.retryRequired)
        XCTAssertTrue(mockRequestAuthenticator.validateApplicationPasswordCalled)
        XCTAssertNil(mockNotificationCenter.notificationName)
    }

    @MainActor
    func test_concurrent_requests_share_single_application_password_validation() async throws {
        // Given
        mockRequestAuthenticator.mockedCanGenerateApplicationPassword = false
        mockRequestAuthenticator.mockedCanValidateApplicationPassword = true
        mockRequestAuthenticator.mockApplicationPasswordValidationResult = .valid
        mockRequestAuthenticator.mockValidationDelayNanoseconds = 100_000_000

        let completionExpectation = expectation(description: "All retry completions are called")
        completionExpectation.expectedFulfillmentCount = 3
        var retryResults: [RetryResult] = []

        // When
        for _ in 0..<3 {
            let request = try mockRequest()
            let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
            sut.retry(request, for: session, dueTo: error) { result in
                retryResults.append(result)
                completionExpectation.fulfill()
            }
        }

        await fulfillment(of: [completionExpectation], timeout: 2)

        // Then
        XCTAssertEqual(mockRequestAuthenticator.validateApplicationPasswordCallCount, 1)
        XCTAssertEqual(retryResults.count, 3)
        XCTAssertTrue(retryResults.allSatisfy { $0.retryRequired == false })
    }

    func test_retry_when_the_store_rejects_a_password_that_cannot_be_replaced_then_records_it_without_logging_out() throws {
        // Given
        mockRequestAuthenticator.mockedCanGenerateApplicationPassword = false
        mockRequestAuthenticator.mockedCanValidateApplicationPassword = true
        mockRequestAuthenticator.mockApplicationPasswordValidationResult = .rejected(rejection)

        // When
        let result = try retryResult()

        // Then
        XCTAssertFalse(result.retryRequired)
        XCTAssertEqual(connectionErrorRecorder.rejections, [.init(siteID: -1, reason: .applicationPasswordRejected(rejection))])
        XCTAssertNil(mockNotificationCenter.notificationName)
    }

    // MARK: Check the application password before replacing it
    //
    func test_retry_when_the_store_rejects_a_replaceable_password_then_keeps_it_and_records_the_rejection() throws {
        // Given
        mockRequestAuthenticator.mockedCanValidateApplicationPassword = true
        mockRequestAuthenticator.mockApplicationPasswordValidationResult = .rejected(rejection)

        // When
        let results = try [retryResult(), retryResult()]

        // Then
        for result in results {
            guard case .doNotRetry = result else {
                return XCTFail("Expected the original error to be kept, got \(result)")
            }
        }
        // The second request checks again, so the rejection didn't pause anything.
        XCTAssertEqual(mockRequestAuthenticator.validateApplicationPasswordCallCount, 2)
        XCTAssertFalse(mockRequestAuthenticator.generateApplicationPasswordCalled)
        XCTAssertEqual(connectionErrorRecorder.rejections.last, .init(siteID: -1, reason: .applicationPasswordRejected(rejection)))
        XCTAssertTrue(mockNotificationCenter.notifications.isEmpty)
    }

    func test_retry_when_the_saved_password_is_valid_then_retries_without_replacing_it() throws {
        // Given
        mockRequestAuthenticator.mockedCanValidateApplicationPassword = true
        mockRequestAuthenticator.mockApplicationPasswordValidationResult = .valid

        // When
        let result = try retryResult()

        // Then
        XCTAssertTrue(result.retryRequired)
        XCTAssertFalse(mockRequestAuthenticator.generateApplicationPasswordCalled)
        XCTAssertTrue(connectionErrorRecorder.rejections.isEmpty)
    }

    func test_retry_when_the_saved_password_is_wrong_or_cannot_be_checked_then_replaces_it() throws {
        // Given
        mockRequestAuthenticator.mockedCanValidateApplicationPassword = true
        mockRequestAuthenticator.mockApplicationPasswordValidationResult = .invalid(NetworkError.unacceptableStatusCode(statusCode: 401))

        // When
        let wrongPasswordResult = try retryResult()
        mockRequestAuthenticator.mockErrorWhileValidatingPassword = NetworkError.timeout()
        let failedCheckResult = try retryResult()

        // Then
        XCTAssertTrue(wrongPasswordResult.retryRequired)
        XCTAssertTrue(failedCheckResult.retryRequired)
        XCTAssertEqual(mockRequestAuthenticator.generateApplicationPasswordCallCount, 2)
    }

    func test_retry_when_application_passwords_are_disabled_for_the_user_then_posts_invalidation_without_replacing_it() throws {
        // Given
        mockRequestAuthenticator.mockedCanValidateApplicationPassword = true
        mockRequestAuthenticator.mockApplicationPasswordValidationResult = .invalid(ApplicationPasswordUseCaseError.applicationPasswordsDisabled)

        // When
        let result = try retryResult()

        // Then
        XCTAssertFalse(result.retryRequired)
        XCTAssertFalse(mockRequestAuthenticator.generateApplicationPasswordCalled)
        XCTAssertEqual(mockNotificationCenter.notifications.map(\.name), [.ApplicationPasswordInvalidated])
        XCTAssertEqual(mockNotificationCenter.notificationObject as? ApplicationPasswordUseCaseError, .applicationPasswordsDisabled)
    }

    // MARK: Notification center
    //
    func test_notification_is_posted_when_application_password_generation_is_successful() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest(url: URL(string: "https://test.com/?rest_route=/wc/v3/orders&page=1"))

        // When
        let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
        waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { _ in
                promise(())
            }
        }

        // Then
        waitUntil {
            self.mockNotificationCenter.notificationName == .ApplicationPasswordsNewPasswordCreated
        }
        XCTAssertEqual(mockNotificationCenter.notificationUserInfo?[ApplicationPasswordGenerationUserInfoKey.isRegeneration] as? Bool, true)
        XCTAssertEqual(mockNotificationCenter.notificationUserInfo?[ApplicationPasswordGenerationUserInfoKey.path] as? String, "/wc/v3/orders")
    }

    func test_notification_is_posted_when_application_password_generation_fails() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest(url: URL(string: "https://test.com/wp-json/wc/v3/orders"))
        mockRequestAuthenticator.credentials = .wporg(username: "merchant", password: "secret", siteAddress: "https://test.com")
        mockRequestAuthenticator.mockErrorWhileGeneratingPassword = ApplicationPasswordUseCaseError.applicationPasswordsDisabled

        // When
        let error = RequestAuthenticatorError.applicationPasswordNotAvailable
        waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { _ in
                promise(())
            }
        }

        // Then
        waitUntil {
            self.mockNotificationCenter.notificationName == .ApplicationPasswordsGenerationFailed
        }
        let userInfo = try XCTUnwrap(mockNotificationCenter.notificationUserInfo)
        XCTAssertEqual(userInfo[ApplicationPasswordGenerationUserInfoKey.isRegeneration] as? Bool, false)
        XCTAssertEqual(userInfo[ApplicationPasswordGenerationUserInfoKey.path] as? String, "/wp-json/wc/v3/orders")
        XCTAssertEqual(userInfo[ApplicationPasswordGenerationUserInfoKey.siteAddress] as? String, "https://test.com")
        XCTAssertEqual(userInfo[ApplicationPasswordGenerationUserInfoKey.username] as? String, "merchant")
        XCTAssertFalse(userInfo.values.contains { $0 as? String == "secret" })
    }

    func test_posted_notification_holds_expected_error_when_application_password_generation_fails() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()
        let applicationPasswordGenerationError = ApplicationPasswordUseCaseError.applicationPasswordsDisabled
        mockRequestAuthenticator.mockErrorWhileGeneratingPassword = applicationPasswordGenerationError

        // When
        let error = RequestAuthenticatorError.applicationPasswordNotAvailable
        waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { _ in
                promise(())
            }
        }

        // Then
        waitUntil {
            (self.mockNotificationCenter.notificationObject as? ApplicationPasswordUseCaseError) == applicationPasswordGenerationError
        }
    }

    @MainActor
    func test_retry_when_creation_failed_recently_then_returns_last_failure_without_new_attempt_or_notification() async throws {
        // Given
        let failure = NSError(domain: "ApplicationPasswordCreation", code: 1)
        mockRequestAuthenticator.onGenerate = { throw failure }
        let firstCompletion = expectation(description: "First request completes")
        let error = RequestAuthenticatorError.applicationPasswordNotAvailable

        // When
        sut.retry(try mockRequest(), for: session, dueTo: error) { result in
            guard case .doNotRetryWithError = result else {
                return XCTFail("Expected the creation failure")
            }
            firstCompletion.fulfill()
        }
        await fulfillment(of: [firstCompletion], timeout: 2)

        let secondCompletion = expectation(description: "Skipped request completes")
        sut.retry(try mockRequest(), for: session, dueTo: error) { result in
            guard case let .doNotRetryWithError(lastFailure) = result else {
                return XCTFail("Expected the last creation failure")
            }
            XCTAssertEqual((lastFailure as NSError).code, failure.code)
            secondCompletion.fulfill()
        }
        await fulfillment(of: [secondCompletion], timeout: 2)

        // Then
        XCTAssertEqual(mockRequestAuthenticator.generateApplicationPasswordCallCount, 1)
        XCTAssertEqual(mockNotificationCenter.notifications.map(\.name), [.ApplicationPasswordsGenerationFailed])
    }

    // MARK: Creation shared between processors
    //
    @MainActor
    func test_retry_when_two_processors_need_a_password_at_the_same_time_then_creates_it_once() async throws {
        // Given
        let gate = ApplicationPasswordCreationGate()
        let processors = makeProcessorsSharingCreation(gate: gate)
        let completions = expectation(description: "Both processors' requests complete")
        completions.expectedFulfillmentCount = 2
        var results: [RetryResult] = []

        // When
        for processor in processors {
            processor.sut.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
                results.append(result)
                completions.fulfill()
            }
        }
        await fulfillment(of: [completions], timeout: 2)

        // Then
        XCTAssertEqual(processors.map { $0.authenticator.generateApplicationPasswordCallCount }.reduce(0, +), 1)
        XCTAssertTrue(results.allSatisfy { $0.retryRequired })
        XCTAssertEqual(processors.flatMap { $0.notificationCenter.notifications }.map(\.name), [.ApplicationPasswordsNewPasswordCreated])
    }

    @MainActor
    func test_retry_when_a_shared_creation_fails_then_both_requests_fail_and_only_one_failure_is_reported() async throws {
        // Given
        let gate = ApplicationPasswordCreationGate()
        let failure = NSError(domain: "ApplicationPasswordCreation", code: 1)
        let processors = makeProcessorsSharingCreation(gate: gate, afterJoin: { _ in throw failure })
        let completions = expectation(description: "Both processors' requests complete")
        completions.expectedFulfillmentCount = 2
        var results: [RetryResult] = []

        // When
        for processor in processors {
            processor.sut.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
                results.append(result)
                completions.fulfill()
            }
        }
        await fulfillment(of: [completions], timeout: 2)

        // Then
        XCTAssertEqual(processors.map { $0.authenticator.generateApplicationPasswordCallCount }.reduce(0, +), 1)
        XCTAssertTrue(results.allSatisfy { $0.retryRequired == false && $0.error != nil })
        XCTAssertEqual(processors.flatMap { $0.notificationCenter.notifications }.map(\.name), [.ApplicationPasswordsGenerationFailed])
    }

    @MainActor
    func test_retry_when_a_shared_creation_recovers_from_a_duplicate_name_then_both_processors_retry() async throws {
        // Given
        let gate = ApplicationPasswordCreationGate()
        let processors = makeProcessorsSharingCreation(gate: gate, afterJoin: { attempt in
            if attempt == 1 {
                throw NetworkError.unacceptableStatusCode(statusCode: 409, response: nil)
            }
        })
        let completions = expectation(description: "Both processors' requests complete")
        completions.expectedFulfillmentCount = 2
        var results: [RetryResult] = []

        // When
        for processor in processors {
            processor.sut.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
                results.append(result)
                completions.fulfill()
            }
        }
        await fulfillment(of: [completions], timeout: 2)

        // Then
        let creator = try XCTUnwrap(processors.first { $0.authenticator.generateApplicationPasswordCallCount > 0 })
        XCTAssertEqual(processors.map { $0.authenticator.generateApplicationPasswordCallCount }.reduce(0, +), 2)
        XCTAssertTrue(creator.authenticator.deleteApplicationPasswordCalled)
        XCTAssertTrue(results.allSatisfy { $0.retryRequired })
        XCTAssertEqual(processors.flatMap { $0.notificationCenter.notifications }.map(\.name),
                       [.ApplicationPasswordsGenerationFailed, .ApplicationPasswordsNewPasswordCreated])
    }

    @MainActor
    func test_retry_when_a_creation_for_the_same_store_succeeded_after_the_request_found_no_password_then_retries_without_creating_one() async throws {
        // Given
        mockRequestAuthenticator.jetpackSiteID = 123
        sut.updateAuthenticator(mockRequestAuthenticator)
        let completion = expectation(description: "Request completes")
        var retryResult: RetryResult?

        // When
        sut.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
            retryResult = result
            completion.fulfill()
        }
        // Another processor's creation for the same store finishes before this processor's attempt starts.
        creationGate.finish(key: RequestProcessor.creationKey(for: mockRequestAuthenticator), with: .success(()))
        await fulfillment(of: [completion], timeout: 2)

        // Then
        XCTAssertEqual(retryResult?.retryRequired, true)
        XCTAssertEqual(mockRequestAuthenticator.generateApplicationPasswordCallCount, 0)
        XCTAssertTrue(mockNotificationCenter.notifications.isEmpty)
    }

    @MainActor
    func test_retry_when_the_saved_password_is_rejected_then_creates_a_new_one() async throws {
        // Given
        mockRequestAuthenticator.jetpackSiteID = 123
        sut.updateAuthenticator(mockRequestAuthenticator)
        let completion = expectation(description: "Request completes")

        // When
        let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
        sut.retry(try mockRequest(), for: session, dueTo: error) { _ in
            completion.fulfill()
        }
        creationGate.finish(key: RequestProcessor.creationKey(for: mockRequestAuthenticator), with: .success(()))
        await fulfillment(of: [completion], timeout: 2)

        // Then
        XCTAssertEqual(mockRequestAuthenticator.generateApplicationPasswordCallCount, 1)
    }

    @MainActor
    func test_updateAuthenticator_when_store_changes_during_pause_then_next_request_attempts_creation() async throws {
        // Given
        mockRequestAuthenticator.jetpackSiteID = 123
        sut.updateAuthenticator(mockRequestAuthenticator)
        mockRequestAuthenticator.mockErrorWhileGeneratingPassword = NSError(domain: "ApplicationPasswordCreation", code: 1)
        let firstCompletion = expectation(description: "First request completes")

        // When
        sut.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { _ in
            firstCompletion.fulfill()
        }
        await fulfillment(of: [firstCompletion], timeout: 2)
        mockRequestAuthenticator.mockErrorWhileGeneratingPassword = nil
        mockRequestAuthenticator.jetpackSiteID = 456
        sut.updateAuthenticator(mockRequestAuthenticator)

        let secondCompletion = expectation(description: "Request after authenticator update completes")
        sut.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
            XCTAssertTrue(result.retryRequired)
            secondCompletion.fulfill()
        }
        await fulfillment(of: [secondCompletion], timeout: 2)

        // Then
        XCTAssertEqual(mockRequestAuthenticator.generateApplicationPasswordCallCount, 2)
    }

    @MainActor
    func test_retry_when_site_changes_during_failed_attempt_then_next_request_attempts_creation() async throws {
        // Given
        let authenticatorA = MockRequestAuthenticator()
        authenticatorA.jetpackSiteID = 123
        let authenticatorB = MockRequestAuthenticator()
        authenticatorB.jetpackSiteID = 456
        sut.updateAuthenticator(authenticatorA)
        let processor = try XCTUnwrap(sut)
        let failure = NSError(domain: "ApplicationPasswordCreation", code: 1)
        authenticatorA.onGenerate = {
            processor.updateAuthenticator(authenticatorB)
            throw failure
        }
        let firstCompletion = expectation(description: "First request completes")

        // When
        processor.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
            guard case .doNotRetry = result else {
                return XCTFail("Expected the first store's request to finish without a retry")
            }
            firstCompletion.fulfill()
        }
        await fulfillment(of: [firstCompletion], timeout: 2)

        let secondCompletion = expectation(description: "Second store's request completes")
        processor.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
            XCTAssertTrue(result.retryRequired)
            secondCompletion.fulfill()
        }
        await fulfillment(of: [secondCompletion], timeout: 2)

        // Then
        XCTAssertEqual(authenticatorA.generateApplicationPasswordCallCount, 1)
        XCTAssertEqual(authenticatorB.generateApplicationPasswordCallCount, 1)
    }

    @MainActor
    func test_retry_when_store_changes_before_queued_attempt_starts_then_each_attempt_uses_its_own_authenticator_and_left_store_is_not_retried() async throws {
        // Given
        let processor = try XCTUnwrap(sut)
        let authenticatorA = MockRequestAuthenticator()
        authenticatorA.jetpackSiteID = 123
        let authenticatorB = MockRequestAuthenticator()
        authenticatorB.jetpackSiteID = 456
        processor.updateAuthenticator(authenticatorA)
        let storeACompletion = expectation(description: "Store A's request completes")
        let storeBCompletion = expectation(description: "Store B's request completes")

        // When
        processor.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
            guard case .doNotRetry = result else {
                return XCTFail("Expected store A's request to finish without a retry")
            }
            storeACompletion.fulfill()
        }
        processor.updateAuthenticator(authenticatorB)
        processor.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
            XCTAssertTrue(result.retryRequired)
            storeBCompletion.fulfill()
        }
        await fulfillment(of: [storeACompletion, storeBCompletion], timeout: 2)

        // Then
        XCTAssertEqual(authenticatorA.generateApplicationPasswordCallCount, 1)
        XCTAssertEqual(authenticatorB.generateApplicationPasswordCallCount, 1)
    }

    @MainActor
    func test_retry_when_new_store_finds_no_password_during_previous_store_creation_then_it_creates_its_own() async throws {
        // Given
        let processor = try XCTUnwrap(sut)
        let testSession = try XCTUnwrap(session)
        let authenticatorA = MockRequestAuthenticator()
        authenticatorA.jetpackSiteID = 123
        let authenticatorB = MockRequestAuthenticator()
        authenticatorB.jetpackSiteID = 456
        processor.updateAuthenticator(authenticatorA)
        let storeBRequest = try mockRequest()
        let storeBCompletion = expectation(description: "Store B's request completes")
        // Store A's creation succeeds after the switch, so the shared keychain slot holds store A's password.
        authenticatorA.onGenerate = {
            processor.updateAuthenticator(authenticatorB)
            processor.retry(storeBRequest, for: testSession, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
                XCTAssertTrue(result.retryRequired)
                storeBCompletion.fulfill()
            }
        }

        // When
        processor.retry(try mockRequest(), for: testSession, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { _ in }
        await fulfillment(of: [storeBCompletion], timeout: 2)

        // Then
        // Store B's request is retried only after store B's own creation, never with store A's password.
        XCTAssertEqual(authenticatorA.generateApplicationPasswordCallCount, 1)
        XCTAssertEqual(authenticatorB.generateApplicationPasswordCallCount, 1)
    }

    @MainActor
    func test_retry_when_new_store_request_arrives_during_attempt_then_its_creation_starts_after_and_gets_its_own_result() async throws {
        // Given
        let processor = try XCTUnwrap(sut)
        let testSession = try XCTUnwrap(session)
        let delegate = MockRequestProcessorDelegate()
        processor.delegate = delegate
        let authenticatorA = MockRequestAuthenticator()
        authenticatorA.jetpackSiteID = 123
        let authenticatorB = MockRequestAuthenticator()
        authenticatorB.jetpackSiteID = 456
        processor.updateAuthenticator(authenticatorA)
        let storeARequest = try mockRequest(url: URL(string: "https://test.com/wp-json/wc/v3/orders"))
        let storeBRequest = try mockRequest(url: URL(string: "https://test.com/?rest_route=/wc/v3/products"))
        let storeACompletion = expectation(description: "Store A's request finishes without a retry")
        let storeBCreationStarted = expectation(description: "Store B's creation starts")
        let storeBCompletion = expectation(description: "Store B's request gets store B's success")
        let storeBError = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
        authenticatorA.onGenerate = {
            processor.updateAuthenticator(authenticatorB)
            processor.retry(storeBRequest, for: testSession, dueTo: storeBError) { result in
                XCTAssertTrue(result.retryRequired)
                storeBCompletion.fulfill()
            }
            throw NetworkError.notFound(response: nil)
        }
        authenticatorB.onGenerate = {
            storeBCreationStarted.fulfill()
        }

        // When
        processor.retry(storeARequest, for: testSession, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
            guard case .doNotRetry = result else {
                return XCTFail("Expected store A's request to finish without a retry")
            }
            storeACompletion.fulfill()
        }
        await fulfillment(of: [storeACompletion, storeBCreationStarted, storeBCompletion], timeout: 2, enforceOrder: true)

        // Then
        XCTAssertEqual(authenticatorA.generateApplicationPasswordCallCount, 1)
        XCTAssertEqual(authenticatorB.generateApplicationPasswordCallCount, 1)
        XCTAssertEqual(delegate.didFailToAuthenticateRequestForSiteID, 123)
        let failurePost = try XCTUnwrap(mockNotificationCenter.notifications.first { $0.name == .ApplicationPasswordsGenerationFailed })
        let successPost = try XCTUnwrap(mockNotificationCenter.notifications.first { $0.name == .ApplicationPasswordsNewPasswordCreated })
        let storeAUserInfo = try XCTUnwrap(failurePost.userInfo)
        let storeBUserInfo = try XCTUnwrap(successPost.userInfo)
        XCTAssertEqual(storeAUserInfo[ApplicationPasswordGenerationUserInfoKey.path] as? String, "/wp-json/wc/v3/orders")
        XCTAssertEqual(storeAUserInfo[ApplicationPasswordGenerationUserInfoKey.isRegeneration] as? Bool, false)
        XCTAssertEqual(storeBUserInfo[ApplicationPasswordGenerationUserInfoKey.path] as? String, "/wc/v3/products")
        XCTAssertEqual(storeBUserInfo[ApplicationPasswordGenerationUserInfoKey.isRegeneration] as? Bool, true)
    }

    @MainActor
    func test_retry_when_store_changes_twice_during_attempt_then_only_selected_store_gets_a_creation() async throws {
        // Given
        let processor = try XCTUnwrap(sut)
        let testSession = try XCTUnwrap(session)
        let authenticatorA = MockRequestAuthenticator()
        authenticatorA.jetpackSiteID = 123
        let authenticatorB = MockRequestAuthenticator()
        authenticatorB.jetpackSiteID = 456
        let authenticatorC = MockRequestAuthenticator()
        authenticatorC.jetpackSiteID = 789
        processor.updateAuthenticator(authenticatorA)
        let storeBRequest = try mockRequest()
        let storeCRequest = try mockRequest()
        let storeACompletion = expectation(description: "Store A's request completes")
        let storeBCompletion = expectation(description: "Store B's request finishes without a retry")
        let storeCCompletion = expectation(description: "Store C's request gets store C's success")
        authenticatorA.onGenerate = {
            processor.updateAuthenticator(authenticatorB)
            processor.retry(storeBRequest, for: testSession, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
                guard case .doNotRetry = result else {
                    return XCTFail("Expected store B's request to finish without a retry")
                }
                storeBCompletion.fulfill()
            }
            processor.updateAuthenticator(authenticatorC)
            processor.retry(storeCRequest, for: testSession, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
                XCTAssertTrue(result.retryRequired)
                storeCCompletion.fulfill()
            }
        }

        // When
        processor.retry(try mockRequest(), for: testSession, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { _ in
            storeACompletion.fulfill()
        }
        await fulfillment(of: [storeACompletion, storeBCompletion, storeCCompletion], timeout: 2)

        // Then
        XCTAssertEqual(authenticatorB.generateApplicationPasswordCallCount, 0)
        XCTAssertEqual(authenticatorC.generateApplicationPasswordCallCount, 1)
    }

    @MainActor
    func test_retry_when_store_changes_before_duplicate_name_recovery_then_recovery_uses_attempt_authenticator() async throws {
        // Given
        let processor = try XCTUnwrap(sut)
        let authenticatorA = MockRequestAuthenticator()
        authenticatorA.jetpackSiteID = 123
        let authenticatorB = MockRequestAuthenticator()
        authenticatorB.jetpackSiteID = 456
        processor.updateAuthenticator(authenticatorA)
        authenticatorA.onGenerate = { [weak authenticatorA] in
            guard authenticatorA?.generateApplicationPasswordCallCount == 1 else {
                return
            }
            processor.updateAuthenticator(authenticatorB)
            throw NetworkError.unacceptableStatusCode(statusCode: 409, response: nil)
        }
        let completion = expectation(description: "Store A's request completes")

        // When
        processor.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { _ in
            completion.fulfill()
        }
        await fulfillment(of: [completion], timeout: 2)

        // Then
        XCTAssertTrue(authenticatorA.deleteApplicationPasswordCalled)
        XCTAssertEqual(authenticatorA.generateApplicationPasswordCallCount, 2)
        XCTAssertFalse(authenticatorB.deleteApplicationPasswordCalled)
        XCTAssertEqual(authenticatorB.generateApplicationPasswordCallCount, 0)
    }

    @MainActor
    func test_updateAuthenticator_when_store_is_unchanged_during_pause_then_next_request_is_skipped() async throws {
        // Given
        mockRequestAuthenticator.jetpackSiteID = 123
        sut.updateAuthenticator(mockRequestAuthenticator)
        mockRequestAuthenticator.mockErrorWhileGeneratingPassword = NSError(domain: "ApplicationPasswordCreation", code: 1)
        let firstCompletion = expectation(description: "First request completes")
        sut.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { _ in
            firstCompletion.fulfill()
        }
        await fulfillment(of: [firstCompletion], timeout: 2)
        let rebuiltAuthenticator = MockRequestAuthenticator()
        rebuiltAuthenticator.jetpackSiteID = 123

        // When
        sut.updateAuthenticator(rebuiltAuthenticator)
        let secondCompletion = expectation(description: "Request after the rebuild completes")
        sut.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
            XCTAssertFalse(result.retryRequired)
            secondCompletion.fulfill()
        }
        await fulfillment(of: [secondCompletion], timeout: 2)

        // Then
        XCTAssertEqual(rebuiltAuthenticator.generateApplicationPasswordCallCount, 0)
    }

    @MainActor
    func test_retry_when_requests_arrive_during_creation_then_they_share_one_attempt_and_one_notification() async throws {
        // Given
        let processor = try XCTUnwrap(sut)
        mockRequestAuthenticator.jetpackSiteID = 123
        processor.updateAuthenticator(mockRequestAuthenticator)
        let rebuiltAuthenticator = MockRequestAuthenticator()
        rebuiltAuthenticator.jetpackSiteID = 123
        let failure = NSError(domain: "ApplicationPasswordCreation", code: 1)
        let waitingRequests = [try mockRequest(), try mockRequest()]
        let testSession = try XCTUnwrap(session)
        let completions = expectation(description: "All waiting requests complete")
        completions.expectedFulfillmentCount = 3
        mockRequestAuthenticator.onGenerate = {
            processor.updateAuthenticator(rebuiltAuthenticator)
            for request in waitingRequests {
                processor.retry(request, for: testSession, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
                    guard case .doNotRetryWithError = result else {
                        return XCTFail("Expected the shared creation failure")
                    }
                    completions.fulfill()
                }
            }
            throw failure
        }

        // When
        processor.retry(try mockRequest(), for: session, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
            guard case .doNotRetryWithError = result else {
                return XCTFail("Expected the first creation failure")
            }
            completions.fulfill()
        }
        await fulfillment(of: [completions], timeout: 2)

        // Then
        XCTAssertEqual(mockRequestAuthenticator.generateApplicationPasswordCallCount, 1)
        XCTAssertEqual(rebuiltAuthenticator.generateApplicationPasswordCallCount, 0)
        XCTAssertEqual(mockNotificationCenter.notifications.map(\.name), [.ApplicationPasswordsGenerationFailed])
    }

    @MainActor
    func test_retry_when_request_reenters_from_success_notification_then_it_waits_for_its_own_attempt() async throws {
        // Given
        let processor = try XCTUnwrap(sut)
        let authenticator = mockRequestAuthenticator!
        let notificationCenter = mockNotificationCenter!
        let testSession = try XCTUnwrap(session)
        let secondRequest = try mockRequest()
        let secondFailure = NSError(domain: "ApplicationPasswordCreation", code: 2)
        authenticator.onGenerate = { [weak authenticator] in
            if authenticator?.generateApplicationPasswordCallCount == 2 {
                throw secondFailure
            }
        }
        let firstCompletion = expectation(description: "First request retries after password creation")
        let secondCompletion = expectation(description: "Request started from success notification completes")
        notificationCenter.onPost = { name, _, _ in
            guard name == .ApplicationPasswordsNewPasswordCreated else {
                return
            }
            processor.retry(secondRequest, for: testSession, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
                guard case let .doNotRetryWithError(error) = result else {
                    return XCTFail("Expected the second attempt's failure")
                }
                XCTAssertEqual((error as NSError).code, secondFailure.code)
                secondCompletion.fulfill()
            }
        }

        // When
        processor.retry(try mockRequest(), for: testSession, dueTo: RequestAuthenticatorError.applicationPasswordNotAvailable) { result in
            XCTAssertTrue(result.retryRequired)
            firstCompletion.fulfill()
        }
        await fulfillment(of: [firstCompletion, secondCompletion], timeout: 2)

        // Then
        XCTAssertEqual(authenticator.generateApplicationPasswordCallCount, 2)
        XCTAssertEqual(notificationCenter.notifications.map(\.name), [
            .ApplicationPasswordsNewPasswordCreated,
            .ApplicationPasswordsGenerationFailed
        ])
    }

    // MARK: Error handling when isAuthenticatedWithWPCom is true

    func test_delegate_called_when_404_error_occurs_with_wpcom_authentication() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()
        let wpcomCredentials = Networking.Credentials.wpcom(username: "test", authToken: "token", siteAddress: "test.com")
        let mockDelegate = MockRequestProcessorDelegate()

        mockRequestAuthenticator.credentials = wpcomCredentials
        mockRequestAuthenticator.jetpackSiteID = 123
        sut.updateAuthenticator(mockRequestAuthenticator)
        sut.delegate = mockDelegate

        let notFound404Error = NetworkError.notFound(response: nil)
        mockRequestAuthenticator.mockErrorWhileGeneratingPassword = notFound404Error

        // When
        let error = RequestAuthenticatorError.applicationPasswordNotAvailable
        let shouldRetry = waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertFalse(shouldRetry.retryRequired)
        waitUntil {
            mockDelegate.didFailToAuthenticateRequestForSiteID == 123
        }
    }

    func test_delegate_called_when_application_password_disabled() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()
        let wpcomCredentials = Networking.Credentials.wpcom(username: "test", authToken: "token", siteAddress: "test.com")
        let mockDelegate = MockRequestProcessorDelegate()

        mockRequestAuthenticator.credentials = wpcomCredentials
        mockRequestAuthenticator.jetpackSiteID = 123
        sut.updateAuthenticator(mockRequestAuthenticator)
        sut.delegate = mockDelegate

        let response = ["error": "application_passwords_disabled"]
        let data = try JSONEncoder().encode(response)
        let notSupportedError = NetworkError.unacceptableStatusCode(statusCode: 501, response: data)
        mockRequestAuthenticator.mockErrorWhileGeneratingPassword = notSupportedError

        // When
        let error = RequestAuthenticatorError.applicationPasswordNotAvailable
        let shouldRetry = waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertFalse(shouldRetry.retryRequired)
        waitUntil {
            mockDelegate.didFailToAuthenticateRequestForSiteID == 123
        }
    }

    func test_delegate_called_when_application_password_disabled_for_user() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()
        let wpcomCredentials = Networking.Credentials.wpcom(username: "test", authToken: "token", siteAddress: "test.com")
        let mockDelegate = MockRequestProcessorDelegate()

        mockRequestAuthenticator.credentials = wpcomCredentials
        mockRequestAuthenticator.jetpackSiteID = 123
        sut.updateAuthenticator(mockRequestAuthenticator)
        sut.delegate = mockDelegate

        let response = ["error": "application_passwords_disabled_for_user"]
        let data = try JSONEncoder().encode(response)
        let notSupportedError = NetworkError.unacceptableStatusCode(statusCode: 501, response: data)
        mockRequestAuthenticator.mockErrorWhileGeneratingPassword = notSupportedError

        // When
        let error = RequestAuthenticatorError.applicationPasswordNotAvailable
        let shouldRetry = waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertFalse(shouldRetry.retryRequired)
        waitUntil {
            mockDelegate.didFailToAuthenticateRequestForSiteID == 123
        }
    }

    func test_request_not_retried_when_other_error_occurs_with_wpcom_authentication() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()
        let wpcomCredentials = Networking.Credentials.wpcom(username: "test", authToken: "token", siteAddress: "test.com")
        let mockDelegate = MockRequestProcessorDelegate()

        mockRequestAuthenticator.credentials = wpcomCredentials
        mockRequestAuthenticator.jetpackSiteID = 123
        sut.updateAuthenticator(mockRequestAuthenticator)
        sut.delegate = mockDelegate

        let genericError = NSError(domain: "TestError", code: 500, userInfo: nil)
        mockRequestAuthenticator.mockErrorWhileGeneratingPassword = genericError

        // When
        let error = RequestAuthenticatorError.applicationPasswordNotAvailable
        let shouldRetry = waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertFalse(shouldRetry.retryRequired)
        XCTAssertFalse(mockRequestAuthenticator.deleteApplicationPasswordCalled)
    }

    func test_request_not_retried_when_password_deletion_fails_after_409_error_with_wpcom_authentication() throws {
        // Given
        let session = Alamofire.Session(configuration: URLSessionConfiguration.default)
        let request = try mockRequest()
        let wpcomCredentials = Networking.Credentials.wpcom(username: "test", authToken: "token", siteAddress: "test.com")

        mockRequestAuthenticator.credentials = wpcomCredentials
        mockRequestAuthenticator.jetpackSiteID = 123
        sut.updateAuthenticator(mockRequestAuthenticator)

        let conflict409Error = NetworkError.unacceptableStatusCode(statusCode: 409, response: nil)
        let deletionError = NSError(domain: "TestError", code: 500, userInfo: nil)
        mockRequestAuthenticator.mockErrorWhileGeneratingPassword = conflict409Error
        mockRequestAuthenticator.mockErrorWhileDeletingPassword = deletionError

        // When
        let error = RequestAuthenticatorError.applicationPasswordNotAvailable
        let shouldRetry = waitFor { promise in
            self.sut.retry(request, for: session, dueTo: error) { shouldRetry in
                promise(shouldRetry)
            }
        }

        // Then
        XCTAssertTrue(mockRequestAuthenticator.deleteApplicationPasswordCalled)
        XCTAssertFalse(shouldRetry.retryRequired)
    }

    /// Simulates race condition of concurrent `delegate` reads and writes from different threads.
    /// Verifies the synchronized implementation does not crash. Best run with Thread Sanitizer enabled.
    func test_concurrent_delegate_access_does_not_trigger_race_condition() {
        // Given
        let sut = RequestProcessor(
            requestAuthenticator: MockRequestAuthenticator(),
            notificationCenter: MockNotificationCenter()
        )
        let iterations = 20000
        let queue = DispatchQueue(
            label: "com.woocommerce.tests.requestProcessor.delegate-race",
            qos: .userInitiated,
            attributes: .concurrent
        )
        let group = DispatchGroup()
        let delegates = (0..<iterations / 2).map { _ in MockRequestProcessorDelegate() }

        // When
        for index in 0..<iterations {
            queue.async(group: group) {
                if index.isMultiple(of: 2) {
                    sut.delegate = delegates[index / 2]
                } else {
                    _ = sut.delegate
                }
            }
        }

        // Then
        let result = group.wait(timeout: .now() + 20)
        XCTAssertEqual(result, .success)
    }

    /// Simulates race condition of multiple `updateAuthenticator` calls from different threads
    /// Should cause a crash on old/non-synchronized `RequestProcessor` implementatoin
    /// Should work fine on synchronized version of `RequestProcessor`
    func test_concurrent_authenticator_updates_does_not_trigger_race_condition() throws {
        let credentials = Networking.Credentials.wpcom(
            username: "initial",
            authToken: UUID().uuidString,
            siteAddress: "https://example.com"
        )
        let authenticator = DefaultRequestAuthenticator(credentials: credentials)
        let sut = RequestProcessor(
            requestAuthenticator: authenticator,
            notificationCenter: MockNotificationCenter()
        )

        let request = URLRequest(url: url)
        let iterations = 20000
        let queue = DispatchQueue(
            label: "com.woocommerce.tests.requestProcessor.race",
            qos: .userInitiated,
            attributes: .concurrent
        )
        let group = DispatchGroup()

        for index in 0..<iterations {
            queue.async(group: group) {
                if index.isMultiple(of: 2) {
                    let credentials = Networking.Credentials.wpcom(
                        username: "user-\(index)",
                        authToken: UUID().uuidString,
                        siteAddress: "https://example.com"
                    )
                    let authenticator = DefaultRequestAuthenticator(credentials: credentials)
                    sut.updateAuthenticator(authenticator)
                } else {
                    sut.adapt(request, for: .default) { _ in }
                }
            }
        }

        let result = group.wait(timeout: .now() + 20)
        XCTAssertEqual(result, .success)
    }
}

// MARK: Helpers
//
private extension RequestProcessorTests {
    var rejection: ApplicationPasswordRejection {
        ApplicationPasswordRejection(code: "invalid_application_credentials", message: "Error: API login for user disabled.")
    }

    func retryResult() throws -> RetryResult {
        let request = try mockRequest()
        let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
        return waitFor { promise in
            self.sut.retry(request, for: self.session, dueTo: error) { promise($0) }
        }
    }

    func mockRequest(url: URL? = nil) throws -> MockRequest {
        let urlRequest = URLRequest(url: url ?? self.url)
        return MockRequest(
            convertible: urlRequest,
            underlyingQueue: .global(),
            serializationQueue: .global(),
            eventMonitor: nil,
            interceptor: nil,
            delegate: session
        )
    }

    /// Two processors for the same site and account, like two `AlamofireNetwork`s in the app.
    /// On its first attempt, whichever processor creates the password waits until the other has joined,
    /// so their creations overlap. `afterJoin` receives the attempt number and can throw to fail it.
    func makeProcessorsSharingCreation(gate: ApplicationPasswordCreationGate,
                                       afterJoin: @escaping @MainActor (_ attempt: Int) throws -> Void = { _ in })
    -> [(sut: RequestProcessor, authenticator: MockRequestAuthenticator, notificationCenter: MockNotificationCenter)] {
        (0..<2).map { _ in
            let authenticator = MockRequestAuthenticator()
            authenticator.jetpackSiteID = 123
            authenticator.onGenerate = { [weak authenticator] in
                let attempt = authenticator?.generateApplicationPasswordCallCount ?? 0
                if attempt == 1 {
                    guard await gate.waitForJoinedCallers() else {
                        throw NoCallerJoinedError()
                    }
                }
                try afterJoin(attempt)
            }
            let notificationCenter = MockNotificationCenter()
            let sut = RequestProcessor(requestAuthenticator: authenticator, notificationCenter: notificationCenter, creationGate: gate)
            return (sut, authenticator, notificationCenter)
        }
    }
}

private struct NoCallerJoinedError: Error {}

private class MockRequestAuthenticator: RequestAuthenticator, @unchecked Sendable {
    var mockedShouldRetryValue: Bool?
    var mockedCanGenerateApplicationPassword = true
    var mockedCanValidateApplicationPassword = false

    private(set) var authenticateCalled = false
    private(set) var generateApplicationPasswordCalled = false
    private(set) var generateApplicationPasswordCallCount = 0
    private(set) var deleteApplicationPasswordCalled = false
    private(set) var validateApplicationPasswordCallCount = 0

    var validateApplicationPasswordCalled: Bool {
        validateApplicationPasswordCallCount > 0
    }

    var credentials: Networking.Credentials? = nil
    var jetpackSiteID: Int64?

    var mockErrorWhileGeneratingPassword: Error?
    var mockErrorWhileDeletingPassword: Error?
    var mockErrorWhileValidatingPassword: Error?
    var mockApplicationPasswordValidationResult: ApplicationPasswordValidationResult = .valid
    var mockValidationDelayNanoseconds: UInt64?
    var onGenerate: (@MainActor () async throws -> Void)?

    func authenticate(_ urlRequest: URLRequest) throws -> URLRequest {
        authenticateCalled = true
        return urlRequest
    }

    func canGenerateApplicationPassword() -> Bool {
        return mockedCanGenerateApplicationPassword
    }

    func generateApplicationPassword() async throws {
        generateApplicationPasswordCalled = true
        generateApplicationPasswordCallCount += 1
        try await onGenerate?()
        if let mockErrorWhileGeneratingPassword {
            throw mockErrorWhileGeneratingPassword
        }
    }

    func canValidateApplicationPassword() -> Bool {
        mockedCanValidateApplicationPassword
    }

    func validateApplicationPassword() async throws -> ApplicationPasswordValidationResult {
        validateApplicationPasswordCallCount += 1
        if let mockValidationDelayNanoseconds {
            try? await Task.sleep(nanoseconds: mockValidationDelayNanoseconds)
        }
        if let mockErrorWhileValidatingPassword {
            throw mockErrorWhileValidatingPassword
        }
        return mockApplicationPasswordValidationResult
    }

    func deleteApplicationPassword() async throws {
        deleteApplicationPasswordCalled = true
        if let mockErrorWhileDeletingPassword {
            throw mockErrorWhileDeletingPassword
        }
    }

    func shouldRetry(_ urlRequest: URLRequest) -> Bool {
        mockedShouldRetryValue ?? true
    }
}

private class MockNotificationCenter: NotificationCenter, @unchecked Sendable {
    private(set) var notificationName: NSNotification.Name?
    private(set) var notificationObject: Any?
    private(set) var notificationUserInfo: [AnyHashable: Any]?
    private(set) var notifications: [(name: NSNotification.Name, object: Any?, userInfo: [AnyHashable: Any]?)] = []
    var onPost: ((NSNotification.Name, Any?, [AnyHashable: Any]?) -> Void)?

    override func post(name aName: NSNotification.Name, object anObject: Any?, userInfo aUserInfo: [AnyHashable: Any]? = nil) {
        notificationName = aName
        notificationObject = anObject
        notificationUserInfo = aUserInfo
        notifications.append((aName, anObject, aUserInfo))
        onPost?(aName, anObject, aUserInfo)
    }
}

private class MockRequest: Alamofire.DataRequest, @unchecked Sendable {
    var fakeRetryCount: Int = 0

    override var retryCount: Int {
        return fakeRetryCount
    }

    override var request: URLRequest? {
        return self.convertible.urlRequest
    }
}

private final class MockRequestProcessorDelegate: RequestProcessorDelegate, Sendable {
    private let failedSiteID = Mutex<Int64?>(nil)

    var didFailToAuthenticateRequestForSiteID: Int64? {
        failedSiteID.withLock { $0 }
    }

    func didFailToAuthenticateRequestWithAppPassword(siteID: Int64, error: Error) {
        failedSiteID.withLock { $0 = siteID }
    }
}
