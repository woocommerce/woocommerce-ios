import XCTest
import Alamofire
@testable import Networking
@testable import NetworkingCore

final class DefaultRequestAuthenticatorTests: XCTestCase {

    /// Sample Application Password
    ///
    private let applicationPassword = ApplicationPassword(wpOrgUsername: "username", password: .init("password"), uuid: "8ef68e6b-4670-4cfd-8ca0-456e616bcd5e")

    func test_factory_when_detection_is_configured_then_passes_flag_to_injected_use_case() throws {
        for enabled in [false, true] {
            // Given
            var capturedDetection: Bool?
            let factory = ApplicationPasswordUseCaseFactory(makeWordPressOrgUseCase: { _, _, _, _, detectUnexpectedResponses in
                capturedDetection = detectUnexpectedResponses
                return MockApplicationPasswordUseCase()
            })

            // When
            _ = try factory.makeForWordPressOrg(username: "demo", password: "secret", siteAddress: "https://test.com",
                                               authenticationEndpoints: nil, detectUnexpectedResponses: enabled)

            // Then
            XCTAssertEqual(capturedDetection, enabled)
        }
    }

    func test_wporg_credentials_and_custom_endpoints_reach_final_application_password_use_case_factory() throws {
        // Given
        let credentials: Credentials = .wporg(username: "merchant", password: "secret", siteAddress: "https://example.com")
        let endpoints = try CookieNonceAuthenticationEndpoints(
            siteURL: XCTUnwrap(URL(string: "https://example.com")),
            loginEntryURL: XCTUnwrap(URL(string: "https://example.com/custom-login")),
            adminBaseURL: XCTUnwrap(URL(string: "https://example.com/private-admin/"))
        )
        var capturedUsername: String?
        var capturedPassword: String?
        var capturedSiteAddress: String?
        var capturedEndpoints: CookieNonceAuthenticationEndpoints?

        // When
        _ = DefaultRequestAuthenticator(
            credentials: credentials,
            cookieNonceAuthenticationEndpoints: endpoints,
            applicationPasswordUseCaseFactory: .init(makeWordPressOrgUseCase: { username, password, siteAddress, endpoints, _ in
                capturedUsername = username
                capturedPassword = password
                capturedSiteAddress = siteAddress
                capturedEndpoints = endpoints
                return MockApplicationPasswordUseCase()
            })
        )

        // Then
        XCTAssertEqual(capturedUsername, "merchant")
        XCTAssertEqual(capturedPassword, "secret")
        XCTAssertEqual(capturedSiteAddress, "https://example.com")
        XCTAssertEqual(capturedEndpoints, endpoints)
    }

    func test_authenticateRequest_returns_unauthenticated_request_for_non_REST_request_without_WPCOM_credentials() throws {
        // Given
        let authenticator = DefaultRequestAuthenticator(credentials: nil)
        let jetpackRequest = JetpackRequest(wooApiVersion: .mark1, method: .get, siteID: 123, path: "test", availableAsRESTRequest: false)

        // When
        let request = try jetpackRequest.asURLRequest()
        let updatedRequest = try authenticator.authenticate(request)

        // Then
        XCTAssertNil(updatedRequest.allHTTPHeaderFields?["Authorization"])
    }

    func test_authenticatedRequest_returns_authenticated_request_for_non_REST_request_with_WPCOM_credentials() throws {
        // Given
        let credentials = Credentials(authToken: "secret")
        let authenticator = DefaultRequestAuthenticator(credentials: credentials)
        let jetpackRequest = JetpackRequest(wooApiVersion: .mark1, method: .get, siteID: 123, path: "test", availableAsRESTRequest: false)

        // When
        let request = try jetpackRequest.asURLRequest()
        let updatedRequest = try authenticator.authenticate(request)

        // Then
        let authorizationValue = try XCTUnwrap(updatedRequest.allHTTPHeaderFields?["Authorization"])
        XCTAssertTrue(authorizationValue.hasPrefix("Bearer"))
    }

    func test_authenticatedRequest_returns_REST_request_with_authorization_header_if_application_password_is_available() throws {
        // Given
        let siteURL = "https://test.com/"
        let credentials: Credentials = .wporg(username: "admin", password: "supersecret", siteAddress: siteURL)
        let useCase = MockApplicationPasswordUseCase(mockApplicationPassword: applicationPassword)
        let authenticator = DefaultRequestAuthenticator(credentials: credentials, applicationPasswordUseCase: useCase)
        let wooAPIVersion = WooAPIVersion.mark1
        let restRequest = RESTRequest(siteURL: siteURL, wooApiVersion: wooAPIVersion, method: .get, path: "test")

        // When
        let request = try restRequest.asURLRequest()
        let updatedRequest = try authenticator.authenticate(request)

        // Then
        let expectedURL = "https://test.com/wp-json\(wooAPIVersion.path)test"
        assertEqual(expectedURL, updatedRequest.url?.absoluteString)
        let authorizationValue = try XCTUnwrap(updatedRequest.allHTTPHeaderFields?["Authorization"])
        XCTAssertTrue(authorizationValue.hasPrefix("Basic"))
    }

    func test_authenticatedRequest_attaches_application_password_when_http_site_url_is_normalized_to_https() throws {
        // Given
        let siteURL = "http://test.com/"
        let credentials: Credentials = .applicationPassword(username: "admin", password: "supersecret", siteAddress: siteURL)
        let useCase = MockApplicationPasswordUseCase(mockApplicationPassword: applicationPassword)
        let authenticator = DefaultRequestAuthenticator(credentials: credentials, applicationPasswordUseCase: useCase)
        let restRequest = RESTRequest(siteURL: siteURL, wooApiVersion: .mark1, method: .get, path: "test")

        // When
        let request = try restRequest.asURLRequest()
        let updatedRequest = try authenticator.authenticate(request)

        // Then
        XCTAssertEqual(updatedRequest.url?.scheme, "https")
        XCTAssertTrue(try XCTUnwrap(updatedRequest.value(forHTTPHeaderField: "Authorization")).hasPrefix("Basic"))
    }

    func test_authenticatedRequest_returns_REST_request_with_authorization_header_if_authenticated_with_application_password() throws {
        // Given
        let siteURL = "https://test.com/"
        let credentials: Credentials = .applicationPassword(username: "admin", password: "supersecret", siteAddress: siteURL)
        let useCase = MockApplicationPasswordUseCase(mockApplicationPassword: applicationPassword)
        let authenticator = DefaultRequestAuthenticator(credentials: credentials, applicationPasswordUseCase: useCase)
        let wooAPIVersion = WooAPIVersion.mark1
        let restRequest = RESTRequest(siteURL: siteURL, wooApiVersion: wooAPIVersion, method: .get, path: "test")

        // When
        let request = try restRequest.asURLRequest()
        let updatedRequest = try authenticator.authenticate(request)

        // Then
        let expectedURL = "https://test.com/wp-json\(wooAPIVersion.path)test"
        assertEqual(expectedURL, updatedRequest.url?.absoluteString)
        let authorizationValue = try XCTUnwrap(updatedRequest.allHTTPHeaderFields?["Authorization"])
        XCTAssertTrue(authorizationValue.hasPrefix("Basic"))
    }

    func test_authenticatedRequest_returns_REST_request_with_authorization_header_if_application_password_generation_succeeds() async throws {
        // Given
        let siteURL = "https://test.com/"
        let credentials: Credentials = .wporg(username: "admin", password: "supersecret", siteAddress: siteURL)
        let useCase = MockApplicationPasswordUseCase(mockGeneratedPassword: applicationPassword)
        let authenticator = DefaultRequestAuthenticator(credentials: credentials, applicationPasswordUseCase: useCase)
        let wooAPIVersion = WooAPIVersion.mark1
        let restRequest = RESTRequest(siteURL: siteURL, wooApiVersion: wooAPIVersion, method: .get, path: "test")

        // When
        let request = try restRequest.asURLRequest()

        do {
            let _ = try authenticator.authenticate(request)
        } catch RequestAuthenticatorError.applicationPasswordNotAvailable {
            try await authenticator.generateApplicationPassword()
        }

        let updatedRequest = try authenticator.authenticate(request)

        // Then
        let expectedURL = "https://test.com/wp-json\(wooAPIVersion.path)test"
        assertEqual(expectedURL, updatedRequest.url?.absoluteString)
        let authorizationValue = try XCTUnwrap(updatedRequest.allHTTPHeaderFields?["Authorization"])
        XCTAssertTrue(authorizationValue.hasPrefix("Basic"))
    }

    func test_authenticatedRequest_returns_error_if_generating_application_password_fails_for_REST_request() async throws {
        // Given
        let siteURL = "https://test.com/"
        let credentials: Credentials = .wporg(username: "admin", password: "supersecret", siteAddress: siteURL)
        let useCase = MockApplicationPasswordUseCase(mockGenerationError: NetworkError.timeout())
        let authenticator = DefaultRequestAuthenticator(credentials: credentials, applicationPasswordUseCase: useCase)
        let wooAPIVersion = WooAPIVersion.mark1
        let restRequest = RESTRequest(siteURL: siteURL, wooApiVersion: wooAPIVersion, method: .get, path: "test")

        let exp = expectation(description: "Failed with `NetworkError.timeout` error")

        // When
        let request = try restRequest.asURLRequest()
        do {
            let _ = try authenticator.authenticate(request)
        } catch RequestAuthenticatorError.applicationPasswordNotAvailable {
            // Then
            do {
                try await authenticator.generateApplicationPassword()
                let _ = try authenticator.authenticate(request)
            } catch NetworkError.timeout {
                exp.fulfill()
            }
        }
        await fulfillment(of: [exp], timeout: Constants.expectationTimeout)
    }

    func test_authenticate_returns_REST_request_with_authorization_header_when_authenticated_with_wpcom_and_selected_site_is_provided() throws {
        // Given
        let siteURL = "https://test.com/"
        let credentials: Credentials = .wpcom(username: "username", authToken: "auth_token", siteAddress: siteURL)
        let selectedSite = JetpackSite(siteID: 123, siteAddress: siteURL, applicationPasswordAvailable: true)
        let useCase = MockApplicationPasswordUseCase(mockApplicationPassword: applicationPassword)
        let authenticator = DefaultRequestAuthenticator(credentials: credentials, selectedSite: selectedSite, applicationPasswordUseCase: useCase)
        let wooAPIVersion = WooAPIVersion.mark1
        let restRequest = RESTRequest(siteURL: siteURL, wooApiVersion: wooAPIVersion, method: .get, path: "test")

        // When
        let request = try restRequest.asURLRequest()
        let updatedRequest = try authenticator.authenticate(request)

        // Then
        let expectedURL = "https://test.com/wp-json\(wooAPIVersion.path)test"
        assertEqual(expectedURL, updatedRequest.url?.absoluteString)
        let authorizationValue = try XCTUnwrap(updatedRequest.allHTTPHeaderFields?["Authorization"])
        XCTAssertTrue(authorizationValue.hasPrefix("Basic"))
    }

    func test_authenticate_when_request_goes_to_WordPressCom_API_then_attaches_WPCOM_token() throws {
        // Given
        let authenticator = DefaultRequestAuthenticator(credentials: Credentials(authToken: "secret"))
        let urls = [
            "https://public-api.wordpress.com/rest/v1.1/me",
            "https://PUBLIC-API.WordPress.com:443/rest/v1.1/me"
        ]

        for url in urls {
            // When
            let updatedRequest = try authenticator.authenticate(URLRequest(url: XCTUnwrap(URL(string: url))))

            // Then
            XCTAssertEqual(updatedRequest.value(forHTTPHeaderField: "Authorization"), "Bearer secret", url)
        }
    }

    func test_authenticate_when_request_origin_differs_from_WordPressCom_API_then_does_not_attach_WPCOM_token() throws {
        // Given
        let authenticator = DefaultRequestAuthenticator(credentials: Credentials(authToken: "secret"))
        let urls = [
            "http://public-api.wordpress.com/rest/v1.1/me",
            "https://public-api.wordpress.com:8443/rest/v1.1/me",
            "https://public-api.wordpress.com.store.example/rest/v1.1/me",
            "https://public-api.wordpress.com@store.example/rest/v1.1/me",
            "https://wordpress.com/rest/v1.1/me",
            "https://store.example/public-api.wordpress.com"
        ]

        for url in urls {
            // When
            let updatedRequest = try authenticator.authenticate(URLRequest(url: XCTUnwrap(URL(string: url))))

            // Then
            XCTAssertNil(updatedRequest.value(forHTTPHeaderField: "Authorization"), url)
        }
    }

    func test_authenticate_when_WordPressCom_API_base_URL_is_overridden_then_attaches_WPCOM_token_to_that_origin_only() throws {
        // Given
        let authenticator = DefaultRequestAuthenticator(credentials: Credentials(authToken: "secret"), wordpressApiBaseURL: "http://localhost:8282/")
        let mockedAPIURL = try XCTUnwrap(URL(string: "http://localhost:8282/rest/v1.1/me"))
        let otherURLs = [
            "http://localhost:8080/rest/v1.1/me",
            "https://public-api.wordpress.com/rest/v1.1/me"
        ]

        // When
        let mockedAPIRequest = try authenticator.authenticate(URLRequest(url: mockedAPIURL))

        // Then
        XCTAssertEqual(mockedAPIRequest.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        for url in otherURLs {
            let updatedRequest = try authenticator.authenticate(URLRequest(url: XCTUnwrap(URL(string: url))))
            XCTAssertNil(updatedRequest.value(forHTTPHeaderField: "Authorization"), url)
        }
    }

    func test_authenticate_when_selected_site_address_has_non_ASCII_character_then_does_not_attach_WPCOM_token() throws {
        for siteAddress in ["https://store.example/tienda-ñ", "https://bücher.example"] {
            // Given
            let authenticator = wpcomAuthenticator(selectedSiteAddress: siteAddress)
            let request = try directOrdersRequest(siteAddress: siteAddress)

            // When
            let updatedRequest = try authenticator.authenticate(request)

            // Then
            XCTAssertNotEqual(updatedRequest.url?.host(), "public-api.wordpress.com", siteAddress)
            XCTAssertNil(updatedRequest.value(forHTTPHeaderField: "Authorization"), siteAddress)
        }
    }

    func test_authenticate_when_cached_REST_API_root_has_character_to_encode_then_does_not_attach_WPCOM_token() throws {
        // Given
        let siteAddress = "https://store.example"
        let root = "https://store.example/wp-json/|/"
        WordPressRESTAPIRootCache.shared.setRoot(root, for: siteAddress)
        addTeardownBlock {
            WordPressRESTAPIRootCache.shared.removeRoot(root, for: siteAddress)
        }
        let authenticator = wpcomAuthenticator(selectedSiteAddress: siteAddress)
        let request = try directOrdersRequest(siteAddress: siteAddress)

        // When
        let updatedRequest = try authenticator.authenticate(request)

        // Then
        XCTAssertEqual(updatedRequest.url?.absoluteString, "https://store.example/wp-json/%7C/wc/v3/orders")
        XCTAssertNil(updatedRequest.value(forHTTPHeaderField: "Authorization"))
    }

    func test_authenticate_when_wpcom_credentials_have_no_selected_site_then_does_not_attach_WPCOM_token_to_REST_request() throws {
        // Given
        let siteAddress = "https://store.example"
        let credentials: Credentials = .wpcom(username: "username", authToken: "secret", siteAddress: siteAddress)
        let authenticator = DefaultRequestAuthenticator(credentials: credentials)
        let restRequest = RESTRequest(siteURL: siteAddress, method: .post, path: "/jetpack/v4/remote_provision")

        // When
        let updatedRequest = try authenticator.authenticate(try restRequest.asURLRequest())

        // Then
        XCTAssertEqual(updatedRequest.url?.absoluteString, "https://store.example/wp-json/jetpack/v4/remote_provision")
        XCTAssertNil(updatedRequest.value(forHTTPHeaderField: "Authorization"))
    }

    func test_shouldRetry_returns_true_for_REST_request() throws {
        // Given
        let siteURL = "https://test.com/"
        let credentials: Credentials = .wporg(username: "admin", password: "supersecret", siteAddress: siteURL)
        let useCase = MockApplicationPasswordUseCase(mockGenerationError: NetworkError.timeout())
        let authenticator = DefaultRequestAuthenticator(credentials: credentials, applicationPasswordUseCase: useCase)
        let wooAPIVersion = WooAPIVersion.mark1
        let restRequest = RESTRequest(siteURL: siteURL, wooApiVersion: wooAPIVersion, method: .get, path: "test")

        // When
        let request = try restRequest.asURLRequest()

        // Then
        XCTAssertTrue(authenticator.shouldRetry(request))
    }

    func test_shouldRetry_returns_true_for_non_REST_request() throws {
        // Given
        let siteURL = "https://test.com/"
        let credentials: Credentials = .wporg(username: "admin", password: "supersecret", siteAddress: siteURL)
        let useCase = MockApplicationPasswordUseCase(mockGenerationError: NetworkError.timeout())
        let authenticator = DefaultRequestAuthenticator(credentials: credentials, applicationPasswordUseCase: useCase)
        let jetpackRequest = JetpackRequest(wooApiVersion: .mark1, method: .get, siteID: 123, path: "test", availableAsRESTRequest: false)

        // When
        let request = try jetpackRequest.asURLRequest()

        // Then
        XCTAssertFalse(authenticator.shouldRetry(request))
    }

    func test_shouldRetry_returns_true_for_REST_request_when_authenticated_with_wpcom_credentials_and_selected_site_is_provided() throws {
        // Given
        let siteURL = "https://test.com/"
        let credentials: Credentials = .wpcom(username: "username", authToken: "auth_token", siteAddress: siteURL)
        let selectedSite = JetpackSite(siteID: 123, siteAddress: siteURL, applicationPasswordAvailable: true)
        let useCase = MockApplicationPasswordUseCase(mockApplicationPassword: applicationPassword)
        let authenticator = DefaultRequestAuthenticator(credentials: credentials, selectedSite: selectedSite, applicationPasswordUseCase: useCase)
        let wooAPIVersion = WooAPIVersion.mark1
        let restRequest = RESTRequest(siteURL: siteURL, wooApiVersion: wooAPIVersion, method: .get, path: "test")

        // When
        let request = try restRequest.asURLRequest()

        // Then
        XCTAssertTrue(authenticator.shouldRetry(request))
    }
}

/// MOCK: application password use case
///
private extension DefaultRequestAuthenticatorTests {
    func wpcomAuthenticator(selectedSiteAddress: String) -> DefaultRequestAuthenticator {
        let credentials: Credentials = .wpcom(username: "username", authToken: "secret", siteAddress: "https://wordpress.com")
        let selectedSite = JetpackSite(siteID: 123, siteAddress: selectedSiteAddress, applicationPasswordAvailable: true)
        let useCase = MockApplicationPasswordUseCase(mockApplicationPassword: applicationPassword)
        return DefaultRequestAuthenticator(credentials: credentials, selectedSite: selectedSite, applicationPasswordUseCase: useCase)
    }

    /// The request that `AlamofireNetwork` sends to a site that supports direct requests.
    func directOrdersRequest(siteAddress: String) throws -> URLRequest {
        let jetpackRequest = JetpackRequest(wooApiVersion: .mark3, method: .get, siteID: 123, path: "orders", availableAsRESTRequest: true)
        return try RequestConverter(siteAddress: siteAddress).convert(jetpackRequest).asURLRequest()
    }
}

private final class MockApplicationPasswordUseCase: ApplicationPasswordUseCase {
    var mockApplicationPassword: ApplicationPassword?
    let mockGeneratedPassword: ApplicationPassword?
    let mockGenerationError: Error?
    let mockDeletionError: Error?
    init(mockApplicationPassword: ApplicationPassword? = nil,
         mockGeneratedPassword: ApplicationPassword? = nil,
         mockGenerationError: Error? = nil,
         mockDeletionError: Error? = nil) {
        self.mockApplicationPassword = mockApplicationPassword
        self.mockGeneratedPassword = mockGeneratedPassword
        self.mockGenerationError = mockGenerationError
        self.mockDeletionError = mockDeletionError
    }

    var applicationPassword: Networking.ApplicationPassword? {
        mockApplicationPassword
    }

    var canRegenerateApplicationPassword: Bool { true }

    func generateNewPassword() async throws -> Networking.ApplicationPassword {
        if let mockGeneratedPassword {
            // Store the newly generated password
            mockApplicationPassword = mockGeneratedPassword
            return mockGeneratedPassword
        }
        throw mockGenerationError ?? NetworkError.notFound()
    }

    func deletePassword(locally: Bool) async throws {
        throw mockDeletionError ?? NetworkError.notFound()
    }
}
