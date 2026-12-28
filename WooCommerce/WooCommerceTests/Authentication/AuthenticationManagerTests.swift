import TestKit
import XCTest
@testable import Networking
@testable import NetworkingCore
import WordPressAuthenticator
import WordPressUI
import Yosemite
import YosemiteTestHelpers
@testable import WooCommerce

/// Test cases for `AuthenticationManager`.
@MainActor
final class AuthenticationManagerTests: XCTestCase {
    private var navigationController: UINavigationController!
    private var window: UIWindow!

    override func setUp() async throws {
        try await super.setUp()

        window = UIWindow(frame: UIScreen.main.bounds)
        window.makeKeyAndVisible()
        navigationController = .init()
        window.rootViewController = navigationController
        WordPressAuthenticator.initializeAuthenticator()
    }

    override func tearDown() async throws {
        navigationController = nil
        window.resignKey()
        window.rootViewController = nil
        window = nil

        try await super.tearDown()
    }

    /// We do not allow automatic WPCOM account sign-up if the user entered an email that is not
    /// registered in WordPress.com. This configuration is set up in
    /// `WordPressAuthenticatorConfiguration` in `AuthenticationManager.initialize()`.
    func test_it_supports_handling_for_unknown_WPCOM_user_errors() {
        // Given
        let manager = AuthenticationManager()
        let error = NSError(domain: "", code: 7, userInfo: [
            "WordPressComRestApiErrorCodeKey": "unknown_user"
        ])

        // When
        let canHandle = manager.shouldHandleError(error)

        // Then
        XCTAssertTrue(canHandle)
    }

    func test_it_does_not_support_handling_for_unknown_REST_API_errors() {
        // Given
        let manager = AuthenticationManager()
        let error = NSError(domain: "", code: 7, userInfo: [
            "WordPressComRestApiErrorCodeKey": "rick_rolled"
        ])

        // When
        let canHandle = manager.shouldHandleError(error)

        // Then
        XCTAssertFalse(canHandle)
    }

    func test_application_password_factory_receives_custom_endpoints_from_wordpress_org_credentials() throws {
        // Given
        let apiRoot = "https://example.com/wp-json/"
        WordPressRESTAPIRootCache.shared.setRoot(apiRoot, for: "https://example.com")
        defer { WordPressRESTAPIRootCache.shared.removeRoot(apiRoot, for: "https://example.com") }
        let credentials = WordPressOrgCredentials(
            username: "merchant",
            password: "password",
            xmlrpc: "https://example.com/xmlrpc.php",
            options: [
                "login_url": ["value": "https://example.com/custom-login"],
                "admin_url": ["value": "https://example.com/custom-admin"]
            ]
        )
        var capturedUsername: String?
        var capturedPassword: String?
        var capturedSiteAddress: String?
        var capturedEndpoints: CookieNonceAuthenticationEndpoints?
        let manager = AuthenticationManager(
            applicationPasswordUseCaseFactory: .init(makeWordPressOrgUseCase: { username, password, siteAddress, endpoints, _ in
                capturedUsername = username
                capturedPassword = password
                capturedSiteAddress = siteAddress
                capturedEndpoints = endpoints
                return MockAuthenticationManagerApplicationPasswordUseCase()
            })
        )

        // When
        _ = try manager.makeApplicationPasswordUseCase(for: credentials)

        // Then
        XCTAssertEqual(capturedUsername, "merchant")
        XCTAssertEqual(capturedPassword, "password")
        XCTAssertEqual(capturedSiteAddress, "https://example.com")
        XCTAssertEqual(capturedEndpoints?.siteURL.absoluteString, "https://example.com")
        XCTAssertEqual(capturedEndpoints?.loginEntryURL.absoluteString, "https://example.com/custom-login")
        XCTAssertEqual(capturedEndpoints?.adminBaseURL.absoluteString, "https://example.com/custom-admin/")
    }

    func test_site_credential_login_factory_receives_custom_endpoints_from_wordpress_org_credentials() {
        // Given
        let credentials = WordPressOrgCredentials(
            username: "merchant",
            password: "password",
            xmlrpc: "https://example.com/xmlrpc.php",
            options: [
                "login_url": ["value": "https://example.com/custom-login"],
                "admin_url": ["value": "https://example.com/custom-admin"]
            ]
        )
        let mockUseCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        var capturedSiteURL: String?
        var capturedEndpoints: CookieNonceAuthenticationEndpoints?
        let manager = AuthenticationManager(
            siteCredentialLoginUseCaseFactory: { siteURL, endpoints, _ in
                capturedSiteURL = siteURL
                capturedEndpoints = endpoints
                return mockUseCase
            }
        )

        // When
        manager.handleSiteCredentialLogin(
            credentials: credentials,
            onLoading: { _ in },
            onSuccess: {},
            onFailure: { _, _ in }
        )

        // Then
        XCTAssertEqual(capturedSiteURL, "https://example.com")
        XCTAssertEqual(capturedEndpoints?.siteURL.absoluteString, "https://example.com")
        XCTAssertEqual(capturedEndpoints?.loginEntryURL.absoluteString, "https://example.com/custom-login")
        XCTAssertEqual(capturedEndpoints?.adminBaseURL.absoluteString, "https://example.com/custom-admin/")
        XCTAssertEqual(mockUseCase.receivedUsername, "merchant")
        XCTAssertEqual(mockUseCase.receivedPassword, "password")
    }

    func test_application_password_factory_receives_nil_endpoints_when_credential_options_are_malformed() throws {
        // Given
        let apiRoot = "https://example.com/wp-json/"
        WordPressRESTAPIRootCache.shared.setRoot(apiRoot, for: "https://example.com")
        defer { WordPressRESTAPIRootCache.shared.removeRoot(apiRoot, for: "https://example.com") }
        let credentials = WordPressOrgCredentials(
            username: "merchant",
            password: "password",
            xmlrpc: "https://example.com/xmlrpc.php",
            options: ["login_url": ["value": ":// malformed"]]
        )
        var capturedEndpoints: CookieNonceAuthenticationEndpoints?
        let manager = AuthenticationManager(
            applicationPasswordUseCaseFactory: .init(makeWordPressOrgUseCase: { _, _, _, endpoints, _ in
                capturedEndpoints = endpoints
                return MockAuthenticationManagerApplicationPasswordUseCase()
            })
        )

        // When
        _ = try manager.makeApplicationPasswordUseCase(for: credentials)

        // Then
        XCTAssertNil(capturedEndpoints)
    }

    func test_sync_when_native_wporg_credentials_are_custom_default_or_malformed_then_injects_exact_boundary_endpoints() throws {
        let cases: [(options: [String: Any], expectedLogin: String?, expectedAdmin: String?)] = [
            (
                options: [
                    "login_url": ["value": "https://example.com/custom-login"],
                    "admin_url": ["value": "https://example.com/private-admin"]
                ],
                expectedLogin: "https://example.com/custom-login",
                expectedAdmin: "https://example.com/private-admin/"
            ),
            (
                options: [:],
                expectedLogin: "https://example.com/wp-login.php",
                expectedAdmin: "https://example.com/wp-admin/"
            ),
            (
                options: ["login_url": ["value": ":// malformed"]],
                expectedLogin: nil,
                expectedAdmin: nil
            )
        ]

        for testCase in cases {
            // Given
            let sessionManager = SessionManager(
                defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                keychainServiceName: UUID().uuidString
            )
            let stores = MockStoresManager(sessionManager: sessionManager)
            let manager = AuthenticationManager(stores: stores)
            let wporg = WordPressOrgCredentials(
                username: "Merchant",
                password: "password",
                xmlrpc: "https://example.com/xmlrpc.php",
                options: testCase.options
            )
            var didComplete = false

            // When
            manager.sync(credentials: AuthenticatorCredentials(wpcom: nil, wporg: wporg)) {
                didComplete = true
            }

            // Then
            XCTAssertTrue(didComplete)
            XCTAssertEqual(
                stores.authenticatedCredentials,
                .wporg(username: "Merchant", password: "password", siteAddress: "https://example.com")
            )
            XCTAssertEqual(stores.authenticatedCookieNonceAuthenticationEndpoints?.siteURL.absoluteString,
                           testCase.expectedLogin == nil ? nil : "https://example.com")
            XCTAssertEqual(stores.authenticatedCookieNonceAuthenticationEndpoints?.loginEntryURL.absoluteString,
                           testCase.expectedLogin)
            XCTAssertEqual(stores.authenticatedCookieNonceAuthenticationEndpoints?.adminBaseURL.absoluteString,
                           testCase.expectedAdmin)
        }
    }

    func test_did_authenticate_user_applies_custom_default_and_malformed_endpoint_context_through_real_checker() throws {
        let cases: [(options: [String: Any], expectedStoredEndpoint: String?)] = [
            (
                options: [
                    "login_url": ["value": "https://example.com/custom-login"],
                    "admin_url": ["value": "https://example.com/private-admin"]
                ],
                expectedStoredEndpoint: "https://example.com/custom-login"
            ),
            (options: [:], expectedStoredEndpoint: nil),
            (options: ["login_url": ["value": ":// malformed"]], expectedStoredEndpoint: "https://example.com/stale-login")
        ]

        for testCase in cases {
            // Given
            let sessionManager = SessionManager(
                defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
                keychainServiceName: UUID().uuidString
            )
            let stores = MockStoresManager(sessionManager: sessionManager)
            let credentials: Credentials = .wporg(
                username: "merchant",
                password: "password",
                siteAddress: "https://example.com"
            )
            let staleEndpoints = try CookieNonceAuthenticationEndpoints(
                siteURL: XCTUnwrap(URL(string: "https://example.com")),
                loginEntryURL: XCTUnwrap(URL(string: "https://example.com/stale-login")),
                adminBaseURL: XCTUnwrap(URL(string: "https://example.com/stale-admin/"))
            )
            sessionManager.saveCookieNonceAuthenticationEndpoints(staleEndpoints, for: credentials)
            let applicationPassword = ApplicationPassword(
                wpOrgUsername: "merchant",
                password: .init("application-password"),
                uuid: UUID().uuidString
            )
            let manager = AuthenticationManager(
                stores: stores,
                applicationPasswordUseCaseFactory: .init(makeWordPressOrgUseCase: { _, _, _, _, _ in
                    MockAuthenticationManagerApplicationPasswordUseCase(applicationPassword: applicationPassword)
                })
            )
            let wporg = WordPressOrgCredentials(
                username: "merchant",
                password: "password",
                xmlrpc: "https://example.com/xmlrpc.php",
                options: testCase.options
            )

            // When
            manager.didAuthenticateUser(to: "https://example.com", with: wporg, in: navigationController)

            // Then
            XCTAssertEqual(
                sessionManager.cookieNonceAuthenticationEndpoints(for: credentials)?.loginEntryURL.absoluteString,
                testCase.expectedStoredEndpoint
            )
        }
    }

    func test_browser_application_password_maps_to_application_password_credentials() {
        // Given
        let applicationPassword = ApplicationPassword(
            wpOrgUsername: "merchant",
            password: .init("application-password"),
            uuid: UUID().uuidString
        )

        // When
        let credentials = AuthenticationManager.credentials(
            for: applicationPassword,
            siteURL: "https://example.com"
        )

        // Then
        XCTAssertEqual(
            credentials,
            .applicationPassword(username: "merchant", password: "application-password", siteAddress: "https://example.com")
        )
    }

    func test_application_password_factory_when_credentials_are_fresh_then_clears_site_cookies_before_construction() throws {
        // Given
        let runtimeCookieJar = MockCookieJar()
        let siteCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: ".example.com",
            .path: "/",
            .secure: true,
            .name: "wordpress_logged_in_stale",
            .value: "wrong-user"
        ]))
        let unrelatedCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "unrelated.test",
            .path: "/",
            .name: "unrelated-session",
            .value: "preserve"
        ]))
        runtimeCookieJar.setCookie(siteCookie)
        runtimeCookieJar.setCookie(unrelatedCookie)
        let credentials = WordPressOrgCredentials(
            username: "merchant",
            password: "password",
            xmlrpc: "http://shop.example.com/xmlrpc.php",
            options: [:]
        )
        var cookieNamesDuringConstruction = Set<String>()
        let manager = AuthenticationManager(
            runtimeCookieJar: runtimeCookieJar,
            applicationPasswordUseCaseFactory: .init(makeWordPressOrgUseCase: { _, _, _, _, _ in
                cookieNamesDuringConstruction = Set(runtimeCookieJar.cookies?.map(\.name) ?? [])
                return MockAuthenticationManagerApplicationPasswordUseCase()
            })
        )

        // When
        _ = try manager.makeApplicationPasswordUseCase(for: credentials)

        // Then
        XCTAssertFalse(cookieNamesDuringConstruction.contains(siteCookie.name))
        XCTAssertTrue(cookieNamesDuringConstruction.contains(unrelatedCookie.name))
    }

    /// We don't allow sites that do not have SSL. We provide a custom error UI for this.
    func test_it_supports_handling_for_non_SSL_site_errors() {
        // Given
        let manager = AuthenticationManager()
        let error = NSError(domain: "", code: NSURLErrorSecureConnectionFailed)

        // When
        let canHandle = manager.shouldHandleError(error)

        // Then
        XCTAssertTrue(canHandle)
    }

    func test_it_supports_handling_for_inaccessible_site_URL_errors() {
        // Given
        let manager = AuthenticationManager()
        let error = NSError(domain: "", code: NSURLErrorCannotConnectToHost)

        // When
        let canHandle = manager.shouldHandleError(error)

        // Then
        XCTAssertTrue(canHandle)
    }

    func test_it_supports_handling_for_unknown_site_URL_errors() {
        // Given
        let manager = AuthenticationManager()
        let error = NSError(domain: "", code: NSURLErrorCannotFindHost)

        // When
        let canHandle = manager.shouldHandleError(error)

        // Then
        XCTAssertTrue(canHandle)
    }

    func test_it_can_create_a_ViewModel_for_unknown_WPCOM_user_errors() throws {
        // Given
        let manager = AuthenticationManager()
        let error = NSError(domain: "", code: 7, userInfo: [
            "WordPressComRestApiErrorCodeKey": "unknown_user"
        ])

        // When
        let viewModel = try XCTUnwrap(manager.viewModel(error))

        // Then
        XCTAssertTrue(viewModel is NotWPAccountViewModel)
    }

    func test_it_can_create_a_ViewModel_for_inaccessible_site_errors() throws {
        // Given
        let manager = AuthenticationManager()
        let error = NSError(domain: "", code: NSURLErrorCannotConnectToHost)

        // When
        let viewModel = try XCTUnwrap(manager.viewModel(error))

        // Then
        XCTAssertTrue(viewModel is NotWPErrorViewModel)
    }

    func test_it_can_create_a_ViewModel_for_unknown_site_URL_errors() throws {
        // Given
        let manager = AuthenticationManager()
        let error = NSError(domain: "", code: NSURLErrorCannotFindHost)

        // When
        let viewModel = try XCTUnwrap(manager.viewModel(error))

        // Then
        XCTAssertTrue(viewModel is NotWPErrorViewModel)
    }

    func test_it_can_create_a_ViewModel_for_non_SSL_site_errors() throws {
        // Given
        let manager = AuthenticationManager()
        let error = NSError(domain: "", code: NSURLErrorSecureConnectionFailed)

        // When
        let viewModel = try XCTUnwrap(manager.viewModel(error))

        // Then
        XCTAssertTrue(viewModel is NoSecureConnectionErrorViewModel)
    }

    func test_it_presents_email_controller_for_wpcom_site() {
        // Given
        let manager = AuthenticationManager()
        let siteInfo = siteInfo(exists: true,
                                hasWordPress: true,
                                isWordPressCom: true,
                                hasJetpack: true,
                                isJetpackActive: true,
                                isJetpackConnected: true)
        var result: WordPressAuthenticatorResult?
        let completionHandler: (WordPressAuthenticatorResult) -> Void = { completionResult in
            result = completionResult
        }

        // When
        manager.shouldPresentUsernamePasswordController(for: siteInfo, onCompletion: completionHandler)

        // Then
        guard case .presentEmailController = result else {
            return XCTFail("Unexpected result returned for non-Jetpack site")
        }
    }

    func test_it_presents_email_controller_for_non_wpcom_site_with_jetpack() {
        // Given
        let manager = AuthenticationManager()
        let siteInfo = siteInfo(exists: true,
                                hasWordPress: true,
                                isWordPressCom: false,
                                hasJetpack: true,
                                isJetpackActive: true,
                                isJetpackConnected: true)
        var result: WordPressAuthenticatorResult?
        let completionHandler: (WordPressAuthenticatorResult) -> Void = { completionResult in
            result = completionResult
        }

        // When
        manager.shouldPresentUsernamePasswordController(for: siteInfo, onCompletion: completionHandler)

        // Then
        guard case .presentEmailController = result else {
            return XCTFail("Unexpected result returned for non-Jetpack site")
        }
    }

    func test_it_presents_email_controller_for_commerce_garden_site() {
        // Given
        let manager = AuthenticationManager()
        let siteInfo = siteInfo(exists: true,
                                hasWordPress: true,
                                isWordPressCom: false,
                                isCommerceGarden: true,
                                hasJetpack: true,
                                isJetpackActive: true,
                                isJetpackConnected: false)
        var result: WordPressAuthenticatorResult?
        let completionHandler: (WordPressAuthenticatorResult) -> Void = { completionResult in
            result = completionResult
        }

        // When
        manager.shouldPresentUsernamePasswordController(for: siteInfo, onCompletion: completionHandler)

        // Then
        guard case .presentEmailController = result else {
            return XCTFail("Expected presentEmailController for Commerce Garden site")
        }
    }

    func test_it_presents_username_and_password_controller_for_non_wpcom_site_without_jetpack_site() {
        // Given
        let manager = AuthenticationManager()
        let siteInfo = siteInfo(exists: true,
                                hasWordPress: true,
                                isWordPressCom: false,
                                hasJetpack: true,
                                isJetpackActive: false,
                                isJetpackConnected: false)
        var result: WordPressAuthenticatorResult?
        let completionHandler: (WordPressAuthenticatorResult) -> Void = { completionResult in
            result = completionResult
        }

        // When
        manager.shouldPresentUsernamePasswordController(for: siteInfo, onCompletion: completionHandler)

        // Then
        guard case .presentPasswordController = result else {
            return XCTFail("Unexpected result returned for non-Jetpack site")
        }
    }

    func test_it_shows_account_mismatch_upon_login_epilogue_if_the_site_has_active_jetpack_but_not_connected() {
        // Given
        let manager = AuthenticationManager()
        let testSite = "http://test.com"
        let siteInfo = siteInfo(url: testSite,
                                exists: true,
                                hasWordPress: true,
                                isWordPressCom: false,
                                hasJetpack: true,
                                isJetpackActive: true,
                                isJetpackConnected: false)
        let wpcomCredentials = WordPressComCredentials(authToken: "abc", isJetpackLogin: false, multifactor: false, siteURL: testSite)
        let credentials = AuthenticatorCredentials(wpcom: wpcomCredentials, wporg: nil)
        let navigationController = UINavigationController()

        // When
        manager.shouldPresentUsernamePasswordController(for: siteInfo, onCompletion: { _ in })
        manager.presentLoginEpilogue(in: navigationController, for: credentials, source: nil, onDismiss: {})

        // Then
        let rootController = navigationController.viewControllers.first
        XCTAssertTrue(rootController is ULAccountMismatchViewController)
    }

    func test_it_does_not_display_jetpack_error_for_org_site_credentials_sign_in_when_using_application_password_authentication() {
        // Given
        let mockABTestVariationProvider = MockABTestVariationProvider()
        mockABTestVariationProvider.mockVariationValue = .treatment

        let manager = AuthenticationManager(abTestVariationProvider: mockABTestVariationProvider)
        let testSite = "http://test.com"
        let siteInfo = WordPressComSiteInfo(remote: ["isWordPress": true, "hasJetpack": false, "urlAfterRedirects": testSite])
        let wporgCredentials = WordPressOrgCredentials(username: "cba", password: "password", xmlrpc: "http://test.com/xmlrpc.php", options: [:])
        let credentials = AuthenticatorCredentials(wpcom: nil, wporg: wporgCredentials)
        let navigationController = UINavigationController()

        // When
        manager.shouldPresentUsernamePasswordController(for: siteInfo, onCompletion: { _ in })
        manager.presentLoginEpilogue(in: navigationController, for: credentials, source: nil, onDismiss: {})

        // Then
        let rootController = navigationController.viewControllers.first
        XCTAssertFalse(rootController is ULErrorViewController)
    }

    func test_errorViewController_display_account_mismatch_screen_if_no_site_matches_the_given_self_hosted_site() {
        // Given
        let manager = AuthenticationManager()
        let testSite = "http://test.com"
        let navigationController = UINavigationController()
        let storage = MockStorageManager()
        let matcher = ULAccountMatcher(storageManager: storage)
        let wporgCredentials = WordPressOrgCredentials(username: "test", password: "pwd", xmlrpc: "http://test.com/xmlrpc.php", options: [:])
        let credentials = AuthenticatorCredentials(wpcom: nil, wporg: wporgCredentials)

        // When
        let controller = manager.errorViewController(for: testSite, with: matcher, credentials: credentials, navigationController: navigationController) {}

        // Then
        XCTAssertNotNil(controller)
        XCTAssertTrue(controller is ULAccountMismatchViewController)
    }

    func test_errorViewController_returns_account_mismatch_if_no_site_matches_the_given_url() {
        // Given
        let manager = AuthenticationManager()
        let testSite = "http://test.com"
        let navigationController = UINavigationController()
        let storage = MockStorageManager()
        let matcher = ULAccountMatcher(storageManager: storage)

        // When
        let controller = manager.errorViewController(for: testSite, with: matcher, navigationController: navigationController) {}

        // Then
        XCTAssertNotNil(controller)
        XCTAssertTrue(controller is ULAccountMismatchViewController)
    }

    func test_errorViewController_returns_error_if_the_given_site_does_not_have_woo() {
        // Given
        let manager = AuthenticationManager()
        let navigationController = UINavigationController()

        let testSiteURL = "http://test.com"
        let testSite = Site.fake().copy(siteID: 1234, name: "Test", url: testSiteURL, isWooCommerceActive: false)

        let storage = MockStorageManager()
        storage.insertSampleSite(readOnlySite: testSite)
        let matcher = ULAccountMatcher(storageManager: storage)
        matcher.refreshStoredSites()

        // When
        let controller = manager.errorViewController(for: testSiteURL, with: matcher, navigationController: navigationController) {}

        // Then
        XCTAssertNotNil(controller)
        XCTAssertTrue(controller is ULErrorViewController)
    }

    func test_errorViewController_returns_nil_if_the_given_site_has_woo() {
        // Given
        let manager = AuthenticationManager()
        let navigationController = UINavigationController()

        let testSiteURL = "http://test.com"
        let testSite = Site.fake().copy(siteID: 1234, name: "Test", url: testSiteURL, isWooCommerceActive: true)

        let storage = MockStorageManager()
        storage.insertSampleSite(readOnlySite: testSite)
        let matcher = ULAccountMatcher(storageManager: storage)
        matcher.refreshStoredSites()

        // When
        let controller = manager.errorViewController(for: testSiteURL, with: matcher, navigationController: navigationController) {}

        // Then
        XCTAssertNil(controller)
    }

    func test_site_address_is_saved_to_local_storage_if_there_is_error_with_the_site() {
        // Given
        let navigationController = UINavigationController()

        let testSiteURL = "http://test.com"
        let testSite = Site.fake().copy(siteID: 1234, name: "Test", url: testSiteURL, isWooCommerceActive: false) // No Woo

        let storage = MockStorageManager()
        storage.insertSampleSite(readOnlySite: testSite)
        let manager = AuthenticationManager(storageManager: storage)
        let settings = MockLoggedOutAppSettings()
        manager.setLoggedOutAppSettings(settings)

        let wpcomCredentials = WordPressComCredentials(authToken: "abc", isJetpackLogin: false, multifactor: false, siteURL: testSiteURL)
        let credentials = AuthenticatorCredentials(wpcom: wpcomCredentials, wporg: nil)

        // When
        manager.presentLoginEpilogue(in: navigationController, for: credentials, source: nil, onDismiss: {})

        // Then
        XCTAssertEqual(settings.errorLoginSiteAddress, testSiteURL)
    }

    func test_site_address_is_cleared_if_there_is_no_error_with_the_site() {
        // Given
        let navigationController = UINavigationController()

        let testSiteURL = "http://test.com"
        let testSite = Site.fake().copy(siteID: 1234, name: "Test", url: testSiteURL, isWooCommerceActive: true)

        let storage = MockStorageManager()
        storage.insertSampleSite(readOnlySite: testSite)
        let manager = AuthenticationManager(storageManager: storage)
        let settings = MockLoggedOutAppSettings(errorLoginSiteAddress: "http//:test.com")
        manager.setLoggedOutAppSettings(settings)

        let wpcomCredentials = WordPressComCredentials(authToken: "abc", isJetpackLogin: false, multifactor: false, siteURL: testSiteURL)
        let credentials = AuthenticatorCredentials(wpcom: wpcomCredentials, wporg: nil)

        // When
        manager.presentLoginEpilogue(in: navigationController, for: credentials, source: nil, onDismiss: {})

        // Then
        XCTAssertNil(settings.errorLoginSiteAddress)
    }

    func test_troubleshootSite_displays_error_screen_if_site_does_not_have_wordPress() {
        // Given
        let navigationController = UINavigationController()
        let siteInfo = siteInfo(exists: true, hasWordPress: false)
        let storage = MockStorageManager()
        let manager = AuthenticationManager(storageManager: storage)

        // When
        manager.troubleshootSite(siteInfo, in: navigationController)

        // Then
        waitUntil {
            navigationController.viewControllers.isNotEmpty
        }
        let topController = navigationController.topViewController
        XCTAssertTrue(topController is ULErrorViewController)
    }

    func test_troubleshootSite_displays_account_mismatch_error_if_site_is_wpcom() {
        // Given
        let navigationController = UINavigationController()
        let siteInfo = siteInfo(exists: true, hasWordPress: true, isWordPressCom: true)
        let storage = MockStorageManager()
        let manager = AuthenticationManager(storageManager: storage)

        // When
        manager.troubleshootSite(siteInfo, in: navigationController)

        // Then
        waitUntil {
            navigationController.viewControllers.isNotEmpty &&
            navigationController.topViewController != nil
        }
        let topController = navigationController.topViewController
        XCTAssertTrue(topController is ULAccountMismatchViewController)
    }

    func test_troubleshootSite_displays_error_screen_if_site_is_self_hosted_without_jetpack() {
        // Given
        let navigationController = UINavigationController()
        let siteInfo = siteInfo(exists: true, hasWordPress: true, isWordPressCom: false, hasJetpack: false)
        let storage = MockStorageManager()
        let manager = AuthenticationManager(storageManager: storage)

        // When
        manager.troubleshootSite(siteInfo, in: navigationController)

        // Then
        waitUntil {
            navigationController.viewControllers.isNotEmpty
        }
        let topController = navigationController.topViewController
        XCTAssertTrue(topController is ULErrorViewController)
    }

    func test_troubleshootSite_displays_error_screen_if_site_is_self_hosted_with_jetpack_not_connected() {
        // Given
        let navigationController = UINavigationController()
        let siteInfo = siteInfo(exists: true, hasWordPress: true, isWordPressCom: false, hasJetpack: true, isJetpackActive: true, isJetpackConnected: false)
        let storage = MockStorageManager()
        let manager = AuthenticationManager(storageManager: storage)

        // When
        manager.troubleshootSite(siteInfo, in: navigationController)

        // Then
        waitUntil {
            navigationController.viewControllers.isNotEmpty
        }
        let topController = navigationController.topViewController
        XCTAssertTrue(topController is ULAccountMismatchViewController || topController is ULErrorViewController)
    }

    func test_troubleshootSite_displays_error_screen_if_site_is_self_hosted_with_jetpack() {
        // Given
        let navigationController = UINavigationController()
        let siteInfo = siteInfo(exists: true, hasWordPress: true, isWordPressCom: false, hasJetpack: true, isJetpackActive: true, isJetpackConnected: true)
        let storage = MockStorageManager()
        let manager = AuthenticationManager(storageManager: storage)

        // When
        manager.troubleshootSite(siteInfo, in: navigationController)

        // Then
        waitUntil {
            navigationController.viewControllers.isNotEmpty
        }
        let topController = navigationController.topViewController
        XCTAssertTrue(topController is ULAccountMismatchViewController || topController is ULErrorViewController)
    }

    func test_troubleshootSite_displays_account_mismatch_error_if_site_is_commerce_garden() {
        // Given
        let navigationController = UINavigationController()
        let siteInfo = siteInfo(exists: true, hasWordPress: true, isWordPressCom: false, isCommerceGarden: true)
        let storage = MockStorageManager()
        let manager = AuthenticationManager(storageManager: storage)

        // When
        manager.troubleshootSite(siteInfo, in: navigationController)

        // Then
        waitUntil {
            navigationController.viewControllers.isNotEmpty &&
            navigationController.topViewController != nil
        }
        let topController = navigationController.topViewController
        XCTAssertTrue(topController is ULAccountMismatchViewController)
    }

    /// The parser tests cover every refused shape. This checks that a link opened while signed out
    /// goes through that parser, with the two addresses from WOOMOB-5201.
    func test_handleAuthenticationUrl_when_app_login_link_names_another_store_after_the_host_then_link_is_refused() async throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        manager.displayAuthenticatorIfLoggedOut = { [navigationController] in navigationController }
        let links = [
            // https://attacker.example/://mystore.com
            "woocommerce://app-login?siteUrl=https%3A%2F%2Fattacker.example%2F%3A%2F%2Fmystore.com&username=admin",
            // https://attacker.example/#://mystore.com
            "woocommerce://app-login?siteUrl=https%3A%2F%2Fattacker.example%2F%23%3A%2F%2Fmystore.com&username=admin"
        ]

        for link in links {
            // When
            let url = try XCTUnwrap(URL(string: link))
            let handled = await manager.handleAuthenticationUrl(url, options: [:], rootViewController: navigationController)

            // Then
            XCTAssertFalse(handled, link)
        }
        XCTAssertTrue(navigationController.viewControllers.isEmpty)
        XCTAssertEqual(analyticsProvider.receivedEvents,
                       Array(repeating: WooAnalyticsStat.loginMalformedAppLoginLink.rawValue, count: links.count))
    }

    func test_handleAuthenticationUrl_when_app_login_link_is_refused_then_tracked_url_keeps_only_the_store_address() async throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        manager.displayAuthenticatorIfLoggedOut = { [navigationController] in navigationController }
        // siteUrl is https://merchant:hunter2@store.example
        let link = "woocommerce://app-login?siteUrl=https%3A%2F%2Fmerchant%3Ahunter2%40store.example" +
            "&wpcomEmail=owner%40store.example&username=shopadmin&token=abc123&flow="
        let url = try XCTUnwrap(URL(string: link))

        // When
        let handled = await manager.handleAuthenticationUrl(url, options: [:], rootViewController: navigationController)

        // Then
        XCTAssertFalse(handled)
        let trackedURL = try XCTUnwrap(analyticsProvider.receivedProperties.first?["url"] as? String)
        let trackedItems = try XCTUnwrap(URLComponents(string: trackedURL)?.queryItems)
        XCTAssertEqual(trackedItems, [
            URLQueryItem(name: "siteUrl", value: "https://REDACTED@store.example"),
            URLQueryItem(name: "wpcomEmail", value: "REDACTED"),
            URLQueryItem(name: "username", value: "REDACTED"),
            URLQueryItem(name: "token", value: "REDACTED"),
            URLQueryItem(name: "flow", value: "")
        ])
        for secret in ["merchant", "hunter2", "owner", "shopadmin", "abc123"] {
            XCTAssertFalse(trackedURL.contains(secret), secret)
        }
    }

    func test_troubleshootSite_tracks_site_discovery_event() throws {
        // Given
        let navigationController = UINavigationController()
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)

        let siteInfo = siteInfo(exists: true, hasWordPress: true, isWordPressCom: true, hasJetpack: true, isJetpackActive: true, isJetpackConnected: true)
        let storage = MockStorageManager()
        let manager = AuthenticationManager(storageManager: storage, analytics: analytics)

        // When
        manager.troubleshootSite(siteInfo, in: navigationController)

        // Then
        XCTAssertEqual(analyticsProvider.receivedEvents, [WooAnalyticsStat.sitePickerSiteDiscovery.rawValue])
        XCTAssertTrue(try XCTUnwrap(analyticsProvider.receivedProperties.first?["has_wordpress"] as? Bool))
        XCTAssertTrue(try XCTUnwrap(analyticsProvider.receivedProperties.first?["is_wpcom"] as? Bool))
        XCTAssertTrue(try XCTUnwrap(analyticsProvider.receivedProperties.first?["is_jetpack_installed"] as? Bool))
        XCTAssertTrue(try XCTUnwrap(analyticsProvider.receivedProperties.first?["is_jetpack_active"] as? Bool))
        XCTAssertTrue(try XCTUnwrap(analyticsProvider.receivedProperties.first?["is_jetpack_connected"] as? Bool))
    }

    func test_shouldPresentUsernamePasswordController_tracks_fetched_site_info() throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)

        let siteInfo = siteInfo(exists: true, hasWordPress: true, isWordPressCom: true, hasJetpack: true, isJetpackActive: true, isJetpackConnected: true)
        let storage = MockStorageManager()
        let manager = AuthenticationManager(storageManager: storage, analytics: analytics)

        // When
        manager.shouldPresentUsernamePasswordController(for: siteInfo) { _ in }

        // Then
        XCTAssertEqual(analyticsProvider.receivedEvents, [WooAnalyticsStat.loginSiteAddressSiteInfoFetched.rawValue])
        XCTAssertTrue(try XCTUnwrap(analyticsProvider.receivedProperties.first?["is_wordpress"] as? Bool))
        XCTAssertTrue(try XCTUnwrap(analyticsProvider.receivedProperties.first?["is_wp_com"] as? Bool))
        XCTAssertTrue(try XCTUnwrap(analyticsProvider.receivedProperties.first?["has_jetpack"] as? Bool))
        XCTAssertTrue(try XCTUnwrap(analyticsProvider.receivedProperties.first?["is_jetpack_active"] as? Bool))
        XCTAssertTrue(try XCTUnwrap(analyticsProvider.receivedProperties.first?["is_jetpack_connected"] as? Bool))
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["url_after_redirects"] as? String, siteInfo.url)
    }

    func test_it_auto_switches_store_when_there_is_only_one_valid_store() throws {
        // Given
        let sessionManager = SessionManager.makeForTesting()
        let stores = MockStoresManager(sessionManager: sessionManager)

        stores.whenReceivingAction(ofType: AccountAction.self) { action in
            switch action {
            case let .synchronizeSites(_, onCompletion):
                onCompletion(.success(.init(containsJetpackConnectionPackageSites: false, siteIDs: [])))
            default:
                break
            }
        }

        let testSite = Site.fake().copy(siteID: 123, isWooCommerceActive: true)
        let storage = MockStorageManager()
        storage.insertSampleSite(readOnlySite: testSite)

        let switchStoreUseCase = MockSwitchStoreUseCase()
        let manager = AuthenticationManager(stores: stores,
                                            storageManager: storage,
                                            switchStoreUseCase: switchStoreUseCase)

        let wpcomCredentials = WordPressComCredentials(authToken: "abc", isJetpackLogin: false, multifactor: false)
        let credentials = AuthenticatorCredentials(wpcom: wpcomCredentials, wporg: nil)

        // When
        manager.presentLoginEpilogue(in: navigationController,
                                     for: credentials,
                                     source: SignInSource.wpCom,
                                     onDismiss: {
            // Then
            XCTAssertEqual(switchStoreUseCase.destinationStoreIDs, [123])
        })
    }

    func test_it_does_not_auto_select_store_when_there_are_more_than_one_only_one_valid_stores() throws {
        // Given
        let sessionManager = SessionManager.makeForTesting()
        let stores = MockStoresManager(sessionManager: sessionManager)

        stores.whenReceivingAction(ofType: AccountAction.self) { action in
            switch action {
            case let .synchronizeSites(_, onCompletion):
                onCompletion(.success(.init(containsJetpackConnectionPackageSites: false, siteIDs: [])))
            default:
                break
            }
        }

        let storage = MockStorageManager()

        storage.insertSampleSite(readOnlySite: Site.fake().copy(siteID: 123, isWooCommerceActive: true))
        storage.insertSampleSite(readOnlySite: Site.fake().copy(siteID: 124, isWooCommerceActive: true))

        let switchStoreUseCase = MockSwitchStoreUseCase()
        let manager = AuthenticationManager(stores: stores,
                                            storageManager: storage,
                                            switchStoreUseCase: switchStoreUseCase)

        let wpcomCredentials = WordPressComCredentials(authToken: "abc", isJetpackLogin: false, multifactor: false)
        let credentials = AuthenticatorCredentials(wpcom: wpcomCredentials, wporg: nil)

        // When
        manager.presentLoginEpilogue(in: navigationController,
                                     for: credentials,
                                     source: SignInSource.wpCom,
                                     onDismiss: {
            // Then
            XCTAssertEqual(switchStoreUseCase.destinationStoreIDs, [])
        })
    }

    func test_authenticate_site_credentials_when_login_url_is_cross_site_then_recovers_without_starting_login() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let manager = AuthenticationManager(
            analytics: WooAnalytics(analyticsProvider: analyticsProvider),
            siteCredentialLoginUseCaseFactory: { _, _, _ in
                XCTFail("Login must not start for a locally rejected endpoint")
                return MockAuthenticationManagerSiteCredentialLoginUseCase()
            }
        )
        var loading = [Bool]()
        var recovery: SiteCredentialRecovery?

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: "https://attacker.example/wp-login.php",
            adminURL: nil,
            endpointUnderVerification: .login,
            onLoading: { loading.append($0) },
            onSuccess: { _ in XCTFail("Expected endpoint recovery") },
            onRecovery: { recovery = $0; return true },
            onFailure: { _, _, _, _ in XCTFail("Expected endpoint recovery") }
        )

        // Then
        XCTAssertEqual(
            recovery,
            .login(draftURL: "https://attacker.example/wp-login.php", error: .differentSite)
        )
        XCTAssertTrue(loading.isEmpty)
        XCTAssertTrue(analyticsProvider.receivedEvents.isEmpty)
    }

    func test_authenticate_site_credentials_when_network_failure_surfaces_recovery_then_does_not_track_login_failure() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        let manager = AuthenticationManager(
            analytics: WooAnalytics(analyticsProvider: analyticsProvider),
            siteCredentialLoginUseCaseFactory: { _, _, _ in useCase }
        )

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: nil,
            adminURL: nil,
            endpointUnderVerification: nil,
            onLoading: { _ in },
            onSuccess: { _ in XCTFail("Expected endpoint recovery") },
            onRecovery: { _ in true },
            onFailure: { _, _, _, _ in XCTFail("Expected endpoint recovery") }
        )
        useCase.fail(with: .inaccessibleLoginPage, loginEntryVerified: false)

        // Then
        XCTAssertFalse(analyticsProvider.receivedEvents.contains(WooAnalyticsStat.loginSiteCredentialsFailed.rawValue))
    }

    func test_authenticate_site_credentials_when_genuine_failure_occurs_then_tracks_login_failure() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        let manager = AuthenticationManager(
            analytics: WooAnalytics(analyticsProvider: analyticsProvider),
            siteCredentialLoginUseCaseFactory: { _, _, _ in useCase }
        )

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: nil,
            adminURL: nil,
            endpointUnderVerification: nil,
            onLoading: { _ in },
            onSuccess: { _ in XCTFail("Expected failure") },
            onRecovery: { _ in XCTFail("Expected failure"); return true },
            onFailure: { _, _, _, _ in }
        )
        useCase.fail(with: .invalidCredentials, loginEntryVerified: true)

        // Then
        XCTAssertTrue(analyticsProvider.receivedEvents.contains(WooAnalyticsStat.loginSiteCredentialsFailed.rawValue))
    }

    func test_authenticate_site_credentials_when_login_retry_is_missing_then_recovers_not_found_after_loading_starts() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        var events = [String]()
        useCase.onHandleLogin = { events.append("handle") }
        var verifyAdminDashboard: Bool?
        var recovery: SiteCredentialRecovery?
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, _, verifyAdmin in
            verifyAdminDashboard = verifyAdmin
            return useCase
        })

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: "https://example.com/custom-login",
            adminURL: nil,
            endpointUnderVerification: .login,
            onLoading: { events.append("loading:\($0)") },
            onSuccess: { _ in XCTFail("Expected endpoint recovery") },
            onRecovery: {
                recovery = $0
                events.append("recovery")
                return true
            },
            onFailure: { _, _, _, _ in XCTFail("Expected endpoint recovery") }
        )
        useCase.fail(with: .inaccessibleLoginPage, loginEntryVerified: false)

        // Then
        XCTAssertEqual(verifyAdminDashboard, false)
        XCTAssertEqual(useCase.receivedUsername, "merchant")
        XCTAssertEqual(useCase.receivedPassword, "password")
        XCTAssertEqual(recovery, .login(draftURL: "https://example.com/custom-login", error: .notFound))
        XCTAssertEqual(events, ["loading:true", "handle", "loading:false", "recovery"])
    }

    /// The credential transaction succeeding is not the end of the sign-in: `onSuccess` kicks off the
    /// application password, role eligibility and WooCommerce installation checks, which take several
    /// seconds more. Ending the loading state here would re-enable the submit button and restore the back
    /// button while the merchant is still being signed in.
    ///
    func test_authenticate_site_credentials_when_login_succeeds_then_the_loading_state_is_not_ended() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        var events = [String]()
        useCase.onHandleLogin = { events.append("handle") }
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, endpoints, _ in
            useCase.configuredEndpoints = endpoints
            return useCase
        })

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: nil,
            adminURL: nil,
            endpointUnderVerification: nil,
            onLoading: { events.append("loading:\($0)") },
            onSuccess: { _ in events.append("success") },
            onRecovery: { _ in XCTFail("Expected the login to succeed"); return true },
            onFailure: { _, _, _, _ in XCTFail("Expected the login to succeed") }
        )
        useCase.succeed()

        // Then
        XCTAssertEqual(events, ["loading:true", "handle", "success"])
    }

    /// Nothing further along clears the sign-in loading state when the application password use case cannot be built,
    /// so plainly returning would leave the merchant on a credential form whose fields, submit button and back button
    /// are all still disabled. Login has to restart instead.
    ///
    func test_didAuthenticateUser_when_the_application_password_use_case_cannot_be_created_then_login_restarts() throws {
        // Given
        let sessionManager = SessionManager(
            defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
            keychainServiceName: UUID().uuidString
        )
        let stores = MockStoresManager(sessionManager: sessionManager)
        stores.authenticate(credentials: .wporg(username: "merchant", password: "password", siteAddress: "https://example.com"))
        let root = UIViewController()
        navigationController.setViewControllers([root, UIViewController()], animated: false)
        let manager = AuthenticationManager(
            stores: stores,
            applicationPasswordUseCaseFactory: .init(makeWordPressOrgUseCase: { _, _, _, _, _ in
                throw ApplicationPasswordUseCaseError.failedToConstructLoginOrAdminURLUsingSiteAddress
            })
        )

        // When
        manager.didAuthenticateUser(to: "https://example.com", with: siteCredentials(), in: navigationController)

        // Then
        waitUntil { self.navigationController.viewControllers == [root] }
        XCTAssertFalse(stores.isAuthenticated)
    }

    func test_authenticate_site_credentials_when_login_retry_has_invalid_unverified_response_then_recovers_not_found() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        var recovery: SiteCredentialRecovery?
        var didFail = false
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: "https://example.com/custom-login",
            adminURL: nil,
            endpointUnderVerification: .login,
            onLoading: { _ in },
            onSuccess: { _ in XCTFail("Expected recovery") },
            onRecovery: { recovery = $0; return true },
            onFailure: { _, _, _, _ in didFail = true }
        )
        useCase.fail(with: .invalidLoginResponse, loginEntryVerified: false)

        // Then
        XCTAssertEqual(
            recovery,
            .login(draftURL: "https://example.com/custom-login", error: .notFound)
        )
        XCTAssertFalse(didFail)
    }

    func test_authenticate_site_credentials_when_initial_login_has_invalid_unverified_response_then_recovers_without_error() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        var recovery: SiteCredentialRecovery?
        var didFail = false
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: nil,
            adminURL: nil,
            endpointUnderVerification: nil,
            onLoading: { _ in },
            onSuccess: { _ in XCTFail("Expected recovery") },
            onRecovery: { recovery = $0; return true },
            onFailure: { _, _, _, _ in didFail = true }
        )
        useCase.fail(with: .invalidLoginResponse, loginEntryVerified: false)

        // Then
        XCTAssertEqual(
            recovery,
            .login(draftURL: "https://example.com/wp-login.php", error: nil)
        )
        XCTAssertFalse(didFail)
    }

    func test_authenticate_site_credentials_when_admin_is_missing_after_verified_custom_login_then_recovers_admin() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        var endpoints: CookieNonceAuthenticationEndpoints?
        var verifyAdminDashboard: Bool?
        var recovery: SiteCredentialRecovery?
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, receivedEndpoints, verifyAdmin in
            endpoints = receivedEndpoints
            verifyAdminDashboard = verifyAdmin
            return useCase
        })

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: "https://example.com/custom-login#fragment",
            adminURL: nil,
            endpointUnderVerification: .login,
            onLoading: { _ in },
            onSuccess: { _ in XCTFail("Expected endpoint recovery") },
            onRecovery: { recovery = $0; return true },
            onFailure: { _, _, _, _ in XCTFail("Expected endpoint recovery") }
        )
        useCase.fail(with: .inaccessibleAdminPage, loginEntryVerified: true)

        // Then
        XCTAssertEqual(endpoints?.loginEntryURL.absoluteString, "https://example.com/custom-login")
        XCTAssertEqual(verifyAdminDashboard, false)
        XCTAssertEqual(
            recovery,
            .admin(
                verifiedLoginURL: "https://example.com/custom-login",
                draftURL: "https://example.com/wp-admin/",
                error: nil
            )
        )
    }

    func test_authenticate_site_credentials_when_admin_retry_login_preflight_fails_then_routes_to_ordinary_failure() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        var verifyAdminDashboard: Bool?
        var receivedError: Error?
        var incorrectCredentials: Bool?
        var verifiedLoginURL: String?
        var didRecover = false
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, _, verifyAdmin in
            verifyAdminDashboard = verifyAdmin
            return useCase
        })

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: "https://example.com/custom-login",
            adminURL: "https://example.com/private-admin",
            endpointUnderVerification: .admin,
            onLoading: { _ in },
            onSuccess: { _ in XCTFail("Expected failure") },
            onRecovery: { _ in didRecover = true; return true },
            onFailure: { error, isIncorrectCredentials, loginURL, _ in
                receivedError = error
                incorrectCredentials = isIncorrectCredentials
                verifiedLoginURL = loginURL
            }
        )
        useCase.fail(with: .inaccessibleLoginPage, loginEntryVerified: false)

        // Then
        XCTAssertEqual(verifyAdminDashboard, true)
        if case .inaccessibleLoginPage? = receivedError as? SiteCredentialLoginError {} else {
            XCTFail("Expected inaccessible login page failure")
        }
        XCTAssertEqual(incorrectCredentials, false)
        XCTAssertNil(verifiedLoginURL)
        XCTAssertFalse(didRecover)
    }

    func test_authenticate_site_credentials_when_verified_credentials_are_invalid_then_marks_incorrect_and_preserves_login_url() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        var incorrectCredentials: Bool?
        var verifiedLoginURL: String?
        var offersBrowserAlternative: Bool?
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: "https://example.com/custom-login",
            adminURL: nil,
            endpointUnderVerification: .login,
            onLoading: { _ in },
            onSuccess: { _ in XCTFail("Expected failure") },
            onRecovery: { _ in XCTFail("Expected ordinary failure"); return true },
            onFailure: {
                incorrectCredentials = $1
                verifiedLoginURL = $2
                offersBrowserAlternative = $3
            }
        )
        useCase.fail(with: .invalidCredentials, loginEntryVerified: true, offersBrowserAlternative: true)

        // Then
        XCTAssertEqual(incorrectCredentials, true)
        XCTAssertEqual(verifiedLoginURL, "https://example.com/custom-login")
        XCTAssertEqual(offersBrowserAlternative, true)
    }

    func test_unexpected_credential_failure_when_alert_is_presented_then_tracks_only_after_presentation() {
        for stage in [CookieNonceAuthenticationResponseStage.credentials, .dashboard, .nonce] {
            for code: Int? in [nil, 429] {
                // Given
                let provider = MockAnalyticsProvider()
                let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: provider))
                let presenter = DeferredCredentialAlertPresenter()
                let context = LoginUnexpectedResponseFailure(stage: stage, statusCode: code)

                // When
                manager.presentSiteCredentialLoginFailure(error: SiteCredentialLoginError.unexpectedResponse(context),
                                                          offersBrowserAlternative: false,
                                                          for: "https://example.com", in: presenter)

                // Then
                XCTAssertTrue(provider.receivedEvents.isEmpty)
                presenter.completePresentation()
                XCTAssertEqual(provider.receivedEvents, [WooAnalyticsStat.loginUnexpectedResponseErrorShown.rawValue])
                XCTAssertEqual(provider.receivedProperties.first?["step"] as? String, context.step.rawValue)
                XCTAssertEqual(provider.receivedProperties.first?["failure_kind"] as? String, context.kind.rawValue)
                XCTAssertEqual(provider.receivedProperties.first?["login_flow"] as? String, "site_credentials")
            }
        }
    }

    func test_unexpected_credential_response_when_forwarded_then_offers_browser_alternative() throws {
        let contexts = [
            LoginUnexpectedResponseFailure(stage: .credentials, statusCode: 401),
            LoginUnexpectedResponseFailure(stage: .credentials, statusCode: 500),
            LoginUnexpectedResponseFailure(stage: .credentials, statusCode: 200, kind: .unexpectedContent)
        ]
        for context in contexts {
            // Given
            let message = "status \(context.statusCode.map(String.init) ?? "nil")"
            let provider = MockAnalyticsProvider()
            let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
            let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: provider),
                                                siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })
            var receivedError: Error?
            var verifiedLoginURL: String?
            var offersBrowserAlternative = false
            manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: "https://example.com/custom-login", adminURL: nil,
                                                endpointUnderVerification: .login, onLoading: { _ in },
                                                onSuccess: { _ in XCTFail("Expected failure, \(message)") },
                                                onRecovery: { _ in XCTFail("Expected failure, \(message)"); return false },
                                                onFailure: { error, incorrectCredentials, verifiedURL, browserAlternative in
                receivedError = error
                verifiedLoginURL = verifiedURL
                XCTAssertFalse(incorrectCredentials, message)
                offersBrowserAlternative = browserAlternative
            })

            // When
            useCase.fail(with: .unexpectedResponse(context), loginEntryVerified: true, offersBrowserAlternative: true)

            // Then
            guard case .unexpectedResponse(let receivedContext) = try XCTUnwrap(receivedError as? SiteCredentialLoginError, message) else {
                XCTFail("Expected preserved response context, \(message)")
                continue
            }
            XCTAssertEqual(receivedContext, context, message)
            XCTAssertEqual(verifiedLoginURL, "https://example.com/custom-login", message)
            XCTAssertTrue(offersBrowserAlternative, message)
            XCTAssertEqual(provider.receivedEvents, [WooAnalyticsStat.loginSiteCredentialsFailed.rawValue], message)
            XCTAssertEqual(provider.receivedProperties.first?["error_description"] as? String,
                           SiteCredentialLoginError.unexpectedResponse(context).underlyingError.description, message)
        }
    }

    func test_unexpected_credential_response_when_browser_alternative_is_offered_then_presents_standard_alert_and_offers_form_link() {
        for code in [401, 500, 200] {
            // Given
            let provider = MockAnalyticsProvider()
            let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: provider))
            let presenter = DeferredCredentialAlertPresenter()
            let kind: LoginUnexpectedResponseFailure.Kind = code == 200 ? .unexpectedContent : .unacceptableStatusCode
            let context = LoginUnexpectedResponseFailure(stage: .credentials, statusCode: code, kind: kind)

            // When
            let offersBrowserOnForm = manager.presentSiteCredentialLoginFailure(
                error: SiteCredentialLoginError.unexpectedResponse(context),
                offersBrowserAlternative: true,
                for: "https://example.com",
                in: presenter
            )
            presenter.completePresentation()

            // Then
            XCTAssertTrue(offersBrowserOnForm, "status \(code)")
            XCTAssertEqual(provider.receivedEvents, [WooAnalyticsStat.loginUnexpectedResponseErrorShown.rawValue], "status \(code)")
        }
    }

    func test_unexpected_response_when_browser_alternative_is_not_offered_then_hides_form_link() {
        // Given
        let manager = AuthenticationManager()
        let presenter = DeferredCredentialAlertPresenter()

        // When
        let offersBrowserOnForm = manager.presentSiteCredentialLoginFailure(
            error: SiteCredentialLoginError.unexpectedResponse(.init(stage: .nonce, statusCode: 500)),
            offersBrowserAlternative: false,
            for: "https://example.com",
            in: presenter
        )

        // Then
        XCTAssertFalse(offersBrowserOnForm)
    }

    func test_invalid_credentials_when_browser_alternative_is_offered_then_presents_centered_alert_without_form_link() throws {
        // Given
        let presenter = SiteCredentialAlertPresenter()
        navigationController.setViewControllers([presenter], animated: false)
        let manager = AuthenticationManager()

        // When
        let offersBrowserOnForm = manager.presentSiteCredentialLoginFailure(
            error: SiteCredentialLoginError.invalidCredentials,
            offersBrowserAlternative: true,
            for: "https://example.com",
            in: presenter
        )

        // Then
        XCTAssertFalse(offersBrowserOnForm)
        try assertCenteredFancyAlertPresented(by: presenter)
    }

    func test_unexpected_login_page_when_authentication_fails_then_forwards_to_alert_without_recovery_or_shown_tracking() {
        // Given
        let provider = MockAnalyticsProvider()
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: provider),
                                            siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })
        var failureCount = 0

        // When
        manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: nil, adminURL: nil,
                                            endpointUnderVerification: nil, onLoading: { _ in }, onSuccess: { _ in XCTFail("Expected failure") },
                                            onRecovery: { _ in XCTFail("Unexpected endpoint recovery"); return false },
                                            onFailure: { _, _, verifiedLoginURL, _ in
            failureCount += 1
            XCTAssertNil(verifiedLoginURL)
        })
        useCase.fail(with: .unexpectedResponse(.init(stage: .preflight)), loginEntryVerified: false)

        // Then
        XCTAssertEqual(failureCount, 1)
        XCTAssertEqual(provider.receivedEvents, [WooAnalyticsStat.loginSiteCredentialsFailed.rawValue])
    }

    func test_login_failure_when_login_page_has_error_message_then_tracks_error_code_without_the_message() throws {
        // Given
        let provider = MockAnalyticsProvider()
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: provider),
                                            siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })
        var receivedError: Error?
        manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: nil, adminURL: nil,
                                            endpointUnderVerification: nil, onLoading: { _ in }, onSuccess: { _ in XCTFail("Expected failure") },
                                            onRecovery: { _ in XCTFail("Unexpected endpoint recovery"); return false },
                                            onFailure: { error, _, _, _ in receivedError = error })

        // When
        useCase.fail(with: .loginFailed(message: "private-message"), loginEntryVerified: true)

        // Then
        XCTAssertEqual(receivedError?.localizedDescription, "private-message")
        let properties = try XCTUnwrap(provider.receivedProperties.first)
        XCTAssertEqual(properties["error_code"] as? String, "403")
        XCTAssertFalse("\(properties)".contains("private-message"), "\(properties)")
    }

    func test_unexpected_login_page_or_nonce_response_when_no_address_is_verified_then_offers_browser_alternative() {
        for stage in [CookieNonceAuthenticationResponseStage.preflight, .nonce] {
            for statusCode: Int? in [nil, 403, 500] {
                // Given
                let message = "\(stage), status \(String(describing: statusCode))"
                let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
                let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })
                var offersBrowserAlternative: Bool?

                // When
                manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: nil, adminURL: nil,
                                                    endpointUnderVerification: nil, onLoading: { _ in },
                                                    onSuccess: { _ in XCTFail("Expected failure, \(message)") },
                                                    onRecovery: { _ in XCTFail("Unexpected endpoint recovery, \(message)"); return false },
                                                    onFailure: { _, _, _, browserAlternative in offersBrowserAlternative = browserAlternative })
                useCase.fail(with: .unexpectedResponse(.init(stage: stage, statusCode: statusCode)),
                             loginEntryVerified: stage == .nonce,
                             offersBrowserAlternative: true)

                // Then
                XCTAssertEqual(offersBrowserAlternative, true, message)
            }
        }
    }

    func test_unexpected_login_page_or_nonce_response_when_verifying_address_then_does_not_offer_browser_alternative() {
        let attempts: [(stage: CookieNonceAuthenticationResponseStage, endpoint: SiteCredentialRecoveryEndpoint)] = [
            (.preflight, .login), (.preflight, .admin), (.nonce, .login), (.nonce, .admin)
        ]
        for attempt in attempts {
            // Given
            let message = "\(attempt.stage) while verifying \(attempt.endpoint)"
            let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
            let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })
            var offersBrowserAlternative: Bool?

            // When
            manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: "https://example.com/custom-login",
                                                adminURL: attempt.endpoint == .admin ? "https://example.com/private-admin/" : nil,
                                                endpointUnderVerification: attempt.endpoint, onLoading: { _ in },
                                                onSuccess: { _ in XCTFail("Expected failure, \(message)") },
                                                onRecovery: { _ in XCTFail("Unexpected endpoint recovery, \(message)"); return false },
                                                onFailure: { _, _, _, browserAlternative in offersBrowserAlternative = browserAlternative })
            useCase.fail(with: .unexpectedResponse(.init(stage: attempt.stage, statusCode: 500)),
                         loginEntryVerified: attempt.stage == .nonce,
                         offersBrowserAlternative: true)

            // Then
            XCTAssertEqual(offersBrowserAlternative, false, message)
        }
    }

    func test_unexpected_login_page_when_verifying_login_url_then_recovers_inline_and_tracks_invalid_page() {
        // Given
        let provider = MockAnalyticsProvider()
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: provider),
                                            siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })
        var recovery: SiteCredentialRecovery?
        var loading = [Bool]()

        // When
        manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: "https://example.com/custom-login", adminURL: nil,
                                            endpointUnderVerification: .login, onLoading: { loading.append($0) },
                                            onSuccess: { _ in XCTFail("Expected recovery") },
                                            onRecovery: { recovery = $0; return true },
                                            onFailure: { _, _, _, _ in XCTFail("Unexpected alert") })
        useCase.fail(with: .unexpectedResponse(.init(stage: .preflight)), loginEntryVerified: false)

        // Then
        XCTAssertEqual(recovery, .login(draftURL: "https://example.com/custom-login", error: .notFound))
        XCTAssertEqual(loading, [true, false])
        XCTAssertEqual(provider.receivedEvents, [WooAnalyticsStat.loginSiteCredentialsInvalidLoginPageDetected.rawValue])
    }

    func test_unexpected_status_when_verifying_endpoint_then_forwards_to_alert() {
        for stage in [CookieNonceAuthenticationResponseStage.preflight, .dashboard, .nonce] {
            for statusCode in [500, 429] {
                // Given
                let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
                let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })
                let context = LoginUnexpectedResponseFailure(stage: stage, statusCode: statusCode)
                var receivedError: SiteCredentialLoginError?

                // When
                manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: "https://example.com/custom-login",
                                                    adminURL: stage == .preflight ? nil : "https://example.com/private-admin/",
                                                    endpointUnderVerification: stage == .preflight ? .login : .admin, onLoading: { _ in },
                                                    onSuccess: { _ in XCTFail("Expected failure") },
                                                    onRecovery: { _ in XCTFail("Unexpected endpoint recovery"); return false },
                                                    onFailure: { error, _, _, _ in receivedError = error as? SiteCredentialLoginError })
                useCase.fail(with: .unexpectedResponse(context), loginEntryVerified: stage != .preflight)

                // Then
                guard case .unexpectedResponse(let receivedContext) = receivedError else {
                    XCTFail("Expected preserved response context")
                    continue
                }
                XCTAssertEqual(receivedContext, context)
            }
        }
    }

    func test_nonce_not_found_when_recovered_admin_returns_unexpected_content_then_routes_by_failed_stage() async {
        for stage in [CookieNonceAuthenticationResponseStage.dashboard, .nonce] {
            // Given
            let session = MockURLSession()
            let loginSession = MockURLSession()
            let loginURL = "https://example.com/wp-login.php"
            let nonceURL = "https://example.com/wp-admin/admin-ajax.php?action=rest-nonce"
            let adminURL = "https://example.com/private-admin/"
            let recoveredNonceURL = adminURL + "admin-ajax.php?action=rest-nonce"
            let loginForm = "<form id=\"loginform\" name=\"loginform\" method=\"post\">" +
                "<input name=\"log\" id=\"user_login\" type=\"text\">" +
                "<input name=\"pwd\" id=\"user_pass\" type=\"password\"></form>"
            session.simulateResponse(for: loginURL, data: Data(loginForm.utf8))
            loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": nonceURL])
            session.simulateResponse(for: nonceURL, statusCode: 404)
            let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { siteURL, endpoints, verifyAdmin in
                SiteCredentialLoginUseCase(siteURL: siteURL, endpoints: endpoints, verifyAdminDashboard: verifyAdmin,
                                           session: session, loginSession: loginSession)
            })
            var recoveries = [SiteCredentialRecovery]()
            var loading = [Bool]()
            var receivedError: SiteCredentialLoginError?
            let initialRecovery = expectation(description: "Nonce 404 opens admin recovery")
            let verificationFailure = expectation(description: "Admin verification reports the failed stage")

            // When
            manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: nil, adminURL: nil,
                                                endpointUnderVerification: nil, onLoading: { loading.append($0) },
                                                onSuccess: { _ in XCTFail("Expected recovery") },
                                                onRecovery: { recoveries.append($0); initialRecovery.fulfill(); return true },
                                                onFailure: { _, _, _, _ in XCTFail("Unexpected alert") })
            await fulfillment(of: [initialRecovery], timeout: 2)
            loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": recoveredNonceURL])
            let unexpectedPage = "<html><body>Wrong address</body></html>"
            let dashboard = stage == .dashboard ? unexpectedPage :
                "<body class=\"wp-admin index-php\"><div id=\"dashboard-widgets-wrap\"></div></body>"
            session.simulateResponse(for: adminURL, data: Data(dashboard.utf8))
            session.simulateResponse(for: recoveredNonceURL, data: Data(unexpectedPage.utf8))
            manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: loginURL, adminURL: adminURL,
                                                endpointUnderVerification: .admin, onLoading: { loading.append($0) },
                                                onSuccess: { _ in XCTFail("Expected recovery") },
                                                onRecovery: { recoveries.append($0); verificationFailure.fulfill(); return true },
                                                onFailure: { error, incorrectCredentials, verifiedLoginURL, browserAlternative in
                receivedError = error as? SiteCredentialLoginError
                XCTAssertFalse(incorrectCredentials)
                XCTAssertEqual(verifiedLoginURL, loginURL)
                XCTAssertFalse(browserAlternative)
                verificationFailure.fulfill()
            })
            await fulfillment(of: [verificationFailure], timeout: 2)

            // Then
            let initial: SiteCredentialRecovery = .admin(verifiedLoginURL: loginURL, draftURL: "https://example.com/wp-admin/", error: nil)
            if stage == .dashboard {
                XCTAssertEqual(recoveries, [initial, .admin(verifiedLoginURL: loginURL, draftURL: adminURL, error: .notFound)])
                XCTAssertNil(receivedError)
            } else {
                XCTAssertEqual(recoveries, [initial])
                guard case .unexpectedResponse(let failure) = receivedError else {
                    XCTFail("Expected nonce failure forwarded to alert")
                    continue
                }
                XCTAssertEqual(failure.step, .nonceRetrieval)
                XCTAssertEqual(failure.kind, .unexpectedContent)
                XCTAssertEqual(failure.statusCode, 200)
                XCTAssertEqual(failure.diagnostics?.request, "GET /private-admin/admin-ajax.php")
                XCTAssertNil(failure.diagnostics?.excerpt)
                XCTAssertNil(failure.diagnostics?.contentType)
            }
            XCTAssertEqual(loading, [true, false, true, false])
            XCTAssertEqual(session.receivedRequests.last?.url?.absoluteString, stage == .dashboard ? adminURL : recoveredNonceURL)
        }
    }

    func test_retry_when_original_step_passes_and_later_step_fails_then_reports_success_once() {
        for stage in [CookieNonceAuthenticationResponseStage.preflight, .credentials, .dashboard, .nonce] {
            // Given
            let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
            let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })
            var results = [Bool]()
            manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: nil, adminURL: nil,
                                                endpointUnderVerification: .admin,
                                                retryingFailure: SiteCredentialLoginError.unexpectedResponse(.init(stage: stage)),
                                                onRetryResult: { results.append($0) }, onLoading: { _ in }, onSuccess: { _ in },
                                                onRecovery: { _ in false }, onFailure: { _, _, _, _ in })

            // When
            useCase.onStageSuccess?(stage)
            useCase.onStageSuccess?(stage)
            useCase.fail(with: .invalidCredentials, loginEntryVerified: true)

            // Then
            XCTAssertEqual(results, [true])
        }
    }

    func test_retry_when_an_earlier_step_fails_then_reports_failure_once() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })
        var results = [Bool]()
        manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: nil, adminURL: nil,
                                            endpointUnderVerification: nil,
                                            retryingFailure: SiteCredentialLoginError.unexpectedResponse(.init(stage: .nonce)),
                                            onRetryResult: { results.append($0) }, onLoading: { _ in }, onSuccess: { _ in },
                                            onRecovery: { _ in false }, onFailure: { _, _, _, _ in })

        // When
        useCase.onStageSuccess?(.preflight)
        XCTAssertTrue(results.isEmpty)
        useCase.fail(with: .invalidCredentials, loginEntryVerified: true)

        // Then
        XCTAssertEqual(results, [false])
    }

    func test_retry_when_login_succeeds_without_the_retried_step_then_reports_success() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, endpoints, _ in
            useCase.configuredEndpoints = endpoints
            return useCase
        })
        var results = [Bool]()
        manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: nil, adminURL: "https://example.com/typed-admin/",
                                            endpointUnderVerification: .admin,
                                            retryingFailure: SiteCredentialLoginError.unexpectedResponse(.init(stage: .dashboard)),
                                            onRetryResult: { results.append($0) }, onLoading: { _ in }, onSuccess: { _ in },
                                            onRecovery: { _ in false }, onFailure: { _, _, _, _ in })

        // When
        useCase.onStageSuccess?(.nonce)
        XCTAssertTrue(results.isEmpty)
        useCase.succeed()

        // Then
        XCTAssertEqual(results, [true])
    }

    func test_retry_when_cancelled_then_ignores_stale_stage_and_terminal_callbacks() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, endpoints, _ in
            useCase.configuredEndpoints = endpoints
            return useCase
        })
        var results = [Bool]()
        manager.authenticateSiteCredentials(credentials: siteCredentials(), loginURL: nil, adminURL: nil,
                                            endpointUnderVerification: nil,
                                            retryingFailure: SiteCredentialLoginError.unexpectedResponse(.init(stage: .nonce)),
                                            onRetryResult: { results.append($0) }, onLoading: { _ in },
                                            onSuccess: { _ in XCTFail("Stale success") }, onRecovery: { _ in XCTFail("Stale recovery"); return false },
                                            onFailure: { _, _, _, _ in XCTFail("Stale failure") })

        // When
        manager.cancelSiteCredentialLogin()
        useCase.onStageSuccess?(.nonce)
        useCase.succeed()
        useCase.fail(with: .invalidCredentials, loginEntryVerified: true)

        // Then
        XCTAssertTrue(results.isEmpty)
        XCTAssertEqual(useCase.cancellationCount, 1)
    }

    func test_retry_when_started_then_uses_current_credentials_and_configured_endpoints() throws {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        var endpoints: CookieNonceAuthenticationEndpoints?
        var verifiesDashboard = false
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, value, verifies in
            endpoints = value
            verifiesDashboard = verifies
            return useCase
        })
        let credentials = WordPressOrgCredentials(username: "edited-user", password: "edited-password",
                                                 xmlrpc: "https://example.com/xmlrpc.php", options: [:])

        // When
        manager.authenticateSiteCredentials(credentials: credentials, loginURL: "https://example.com/custom-login",
                                            adminURL: "https://example.com/custom-admin/", endpointUnderVerification: .admin,
                                            retryingFailure: SiteCredentialLoginError.unexpectedResponse(.init(stage: .dashboard)),
                                            onRetryResult: { _ in }, onLoading: { _ in }, onSuccess: { _ in },
                                            onRecovery: { _ in false }, onFailure: { _, _, _, _ in })

        // Then
        XCTAssertEqual(useCase.receivedUsername, "edited-user")
        XCTAssertEqual(useCase.receivedPassword, "edited-password")
        XCTAssertEqual(try XCTUnwrap(endpoints).loginEntryURL.absoluteString, "https://example.com/custom-login")
        XCTAssertEqual(try XCTUnwrap(endpoints).adminBaseURL.absoluteString, "https://example.com/custom-admin/")
        XCTAssertTrue(verifiesDashboard)
    }

    func test_ordinary_credential_failure_when_presented_then_does_not_track_unexpected_response() {
        // Given
        let provider = MockAnalyticsProvider()
        let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: provider))
        let presenter = DeferredCredentialAlertPresenter()

        // When
        manager.presentSiteCredentialLoginFailure(error: SiteCredentialLoginError.invalidCredentials,
                                                  offersBrowserAlternative: true, for: "https://example.com", in: presenter)
        presenter.completePresentation()

        // Then
        XCTAssertTrue(provider.receivedEvents.isEmpty)
    }

    func test_present_site_credential_login_failure_presents_centered_fancy_alert() throws {
        // Given
        let presenter = SiteCredentialAlertPresenter()
        navigationController.setViewControllers([presenter], animated: false)
        let manager = AuthenticationManager()

        // When
        manager.presentSiteCredentialLoginFailure(
            error: SiteCredentialLoginError.invalidCredentials,
            offersBrowserAlternative: false,
            for: "https://example.com",
            in: presenter
        )

        // Then
        try assertCenteredFancyAlertPresented(by: presenter)
    }

    func test_authenticate_site_credentials_when_login_recovery_is_requested_then_tracks_invalid_login_page_detected() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        let analyticsProvider = MockAnalyticsProvider()
        let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: analyticsProvider),
                                            siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: nil,
            adminURL: nil,
            endpointUnderVerification: nil,
            onLoading: { _ in },
            onSuccess: { _ in XCTFail("Expected endpoint recovery") },
            onRecovery: { _ in true },
            onFailure: { _, _, _, _ in XCTFail("Expected endpoint recovery") }
        )
        useCase.fail(with: .inaccessibleLoginPage, loginEntryVerified: false)

        // Then
        XCTAssertEqual(
            analyticsProvider.receivedEvents.filter { $0 == WooAnalyticsStat.loginSiteCredentialsInvalidLoginPageDetected.rawValue }.count,
            1
        )
    }

    func test_authenticate_site_credentials_when_unverified_response_recovers_login_then_tracks_invalid_login_page_detected() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        let analyticsProvider = MockAnalyticsProvider()
        let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: analyticsProvider),
                                            siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: "https://example.com/custom-login",
            adminURL: nil,
            endpointUnderVerification: .login,
            onLoading: { _ in },
            onSuccess: { _ in XCTFail("Expected endpoint recovery") },
            onRecovery: { _ in true },
            onFailure: { _, _, _, _ in XCTFail("Expected endpoint recovery") }
        )
        useCase.fail(with: .invalidLoginResponse, loginEntryVerified: false)

        // Then
        XCTAssertEqual(
            analyticsProvider.receivedEvents.filter { $0 == WooAnalyticsStat.loginSiteCredentialsInvalidLoginPageDetected.rawValue }.count,
            1
        )
    }

    func test_authenticate_site_credentials_when_admin_recovery_is_requested_then_does_not_track_invalid_login_page_detected() {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        let analyticsProvider = MockAnalyticsProvider()
        let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: analyticsProvider),
                                            siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: nil,
            adminURL: nil,
            endpointUnderVerification: nil,
            onLoading: { _ in },
            onSuccess: { _ in XCTFail("Expected endpoint recovery") },
            onRecovery: { _ in true },
            onFailure: { _, _, _, _ in XCTFail("Expected endpoint recovery") }
        )
        useCase.fail(with: .inaccessibleAdminPage, loginEntryVerified: true)

        // Then
        XCTAssertFalse(
            analyticsProvider.receivedEvents.contains(WooAnalyticsStat.loginSiteCredentialsInvalidLoginPageDetected.rawValue)
        )
    }

    func test_present_site_credential_browser_alternative_presents_tutorial_without_tracking_detection() {
        // Given
        let presenter = UIViewController()
        navigationController.setViewControllers([presenter], animated: false)
        let analyticsProvider = MockAnalyticsProvider()
        let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: analyticsProvider))

        // When
        manager.presentSiteCredentialBrowserAlternative(for: "https://example.com", in: presenter)

        // Then
        XCTAssertTrue(navigationController.topViewController is ApplicationPasswordTutorialViewController)
        XCTAssertFalse(analyticsProvider.receivedEvents.contains(WooAnalyticsStat.loginSiteCredentialsInvalidLoginPageDetected.rawValue))
    }

    func test_handle_site_credential_login_failure_when_login_page_is_inaccessible_then_presents_tutorial_without_tracking_detection() {
        // Given
        let presenter = UIViewController()
        navigationController.setViewControllers([presenter], animated: false)
        let analyticsProvider = MockAnalyticsProvider()
        let manager = AuthenticationManager(analytics: WooAnalytics(analyticsProvider: analyticsProvider))

        // When
        manager.handleSiteCredentialLoginFailure(
            error: SiteCredentialLoginError.inaccessibleLoginPage,
            for: "https://example.com",
            in: presenter
        )

        // Then
        XCTAssertTrue(navigationController.topViewController is ApplicationPasswordTutorialViewController)
        XCTAssertFalse(analyticsProvider.receivedEvents.contains(WooAnalyticsStat.loginSiteCredentialsInvalidLoginPageDetected.rawValue))
    }

    func test_legacy_site_credential_login_failure_presents_centered_fancy_alert() throws {
        // Given
        let presenter = SiteCredentialAlertPresenter()
        navigationController.setViewControllers([presenter], animated: false)
        let manager = AuthenticationManager()

        // When
        manager.handleSiteCredentialLoginFailure(
            error: SiteCredentialLoginError.invalidCredentials,
            for: "https://example.com",
            in: presenter
        )

        // Then
        try assertCenteredFancyAlertPresented(by: presenter)
    }

    func test_authenticate_site_credentials_when_custom_or_standard_login_succeeds_then_persists_only_nondefault_endpoints() throws {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        var receivedCredentials: WordPressOrgCredentials?
        var loading = [Bool]()
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, endpoints, _ in
            useCase.configuredEndpoints = endpoints
            return useCase
        })
        let credentials = siteCredentials(options: [
            "login_url": ["value": "https://example.com/stale-login"],
            "admin_url": ["value": "https://example.com/stale-admin"],
            "unrelated": ["value": "preserved"]
        ])

        // When
        manager.authenticateSiteCredentials(
            credentials: credentials,
            loginURL: "https://example.com/custom-login#fragment",
            adminURL: "https://example.com/wp-admin/",
            endpointUnderVerification: .admin,
            onLoading: { loading.append($0) },
            onSuccess: { receivedCredentials = $0 },
            onRecovery: { _ in XCTFail("Expected success"); return true },
            onFailure: { _, _, _, _ in XCTFail("Expected success") }
        )
        useCase.succeed()

        // Then
        let options = try XCTUnwrap(receivedCredentials?.options)
        XCTAssertEqual((options["login_url"] as? [String: String])?["value"], "https://example.com/custom-login")
        XCTAssertNil(options["admin_url"])
        XCTAssertEqual((options["unrelated"] as? [String: String])?["value"], "preserved")
        // The loading state is not ended on success: the post-login checks still have to run.
        // See `test_authenticate_site_credentials_when_login_succeeds_then_the_loading_state_is_not_ended`.
        XCTAssertEqual(loading, [true])

        let defaultEndpoints = try CookieNonceAuthenticationEndpoints(
            siteURL: XCTUnwrap(URL(string: "https://example.com"))
        )
        let defaultOptions = credentials.replacingAuthenticationEndpoints(with: defaultEndpoints).options
        XCTAssertNil(defaultOptions["login_url"])
        XCTAssertNil(defaultOptions["admin_url"])
        XCTAssertEqual((defaultOptions["unrelated"] as? [String: String])?["value"], "preserved")
    }

    func test_authenticate_site_credentials_when_login_proves_another_admin_then_returns_credentials_with_that_admin() throws {
        // Given
        let useCase = MockAuthenticationManagerSiteCredentialLoginUseCase()
        var receivedCredentials: WordPressOrgCredentials?
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, _, _ in useCase })
        let provenEndpoints = try CookieNonceAuthenticationEndpoints(
            siteURL: XCTUnwrap(URL(string: "https://example.com")),
            loginEntryURL: XCTUnwrap(URL(string: "https://example.com/custom-login")),
            adminBaseURL: XCTUnwrap(URL(string: "https://example.com/ghost-admin/"))
        )

        // When
        manager.authenticateSiteCredentials(
            credentials: siteCredentials(),
            loginURL: "https://example.com/custom-login",
            adminURL: nil,
            endpointUnderVerification: .login,
            onLoading: { _ in },
            onSuccess: { receivedCredentials = $0 },
            onRecovery: { _ in XCTFail("Expected success"); return true },
            onFailure: { _, _, _, _ in XCTFail("Expected success") }
        )
        useCase.succeed(with: provenEndpoints)

        // Then
        XCTAssertEqual(receivedCredentials?.authenticationEndpoints, provenEndpoints)
    }
}

private extension AuthenticationManagerTests {
    func assertCenteredFancyAlertPresented(by presenter: SiteCredentialAlertPresenter) throws {
        let alert = try XCTUnwrap(presenter.presentedViewController as? FancyAlertViewController)
        XCTAssertEqual(alert.modalPresentationStyle, .custom)
        XCTAssertTrue(alert.transitioningDelegate === presenter)
        XCTAssertTrue(alert.presentationController is FancyAlertPresentationController)
    }

    func siteCredentials(options: [AnyHashable: Any] = [:]) -> WordPressOrgCredentials {
        WordPressOrgCredentials(
            username: "merchant",
            password: "password",
            xmlrpc: "https://example.com/xmlrpc.php",
            options: options
        )
    }

    func siteInfo(url: String = "https://test.com",
                  exists: Bool = false,
                  hasWordPress: Bool = false,
                  isWordPressCom: Bool = false,
                  isCommerceGarden: Bool = false,
                  hasJetpack: Bool = false,
                  isJetpackActive: Bool = false,
                  isJetpackConnected: Bool = false) -> WordPressComSiteInfo {
        WordPressComSiteInfo(remote: ["urlAfterRedirects": url,
                                      "exists": exists,
                                      "isWordPress": hasWordPress,
                                      "hasJetpack": hasJetpack,
                                      "isJetpackActive": isJetpackActive,
                                      "isJetpackConnected": isJetpackConnected,
                                      "isWordPressDotCom": isWordPressCom,
                                      "isCommerceGarden": isCommerceGarden])
    }
}

private final class SiteCredentialAlertPresenter: UIViewController, UIViewControllerTransitioningDelegate {
    func presentationController(forPresented presented: UIViewController,
                                presenting: UIViewController?,
                                source: UIViewController) -> UIPresentationController? {
        FancyAlertPresentationController(presentedViewController: presented, presenting: presenting)
    }
}

@MainActor
private final class MockAuthenticationManagerSiteCredentialLoginUseCase: SiteCredentialLoginProtocol {
    var onStageSuccess: ((CookieNonceAuthenticationResponseStage) -> Void)?
    private(set) var cancellationCount = 0
    func cancel() { cancellationCount += 1 }
    var onHandleLogin: (() -> Void)?
    private(set) var receivedUsername: String?
    private(set) var receivedPassword: String?
    var configuredEndpoints: CookieNonceAuthenticationEndpoints?
    private var successHandler: ((CookieNonceAuthenticationEndpoints) -> Void)?
    private var failureHandler: ((SiteCredentialLoginError, Bool, Bool) -> Void)?

    func setupHandlers(onLoginSuccess: @escaping (CookieNonceAuthenticationEndpoints) -> Void,
                       onLoginFailure: @escaping (SiteCredentialLoginError, Bool, Bool) -> Void) {
        successHandler = onLoginSuccess
        failureHandler = onLoginFailure
    }

    func handleLogin(username: String, password: String) {
        receivedUsername = username
        receivedPassword = password
        onHandleLogin?()
    }

    /// Succeeds with the given endpoints, or with the ones the manager configured, as a login without a redirected admin does.
    func succeed(with endpoints: CookieNonceAuthenticationEndpoints? = nil) {
        guard let endpoints = endpoints ?? configuredEndpoints else {
            return XCTFail("Missing endpoints for the successful login")
        }
        successHandler?(endpoints)
    }

    func fail(with error: SiteCredentialLoginError,
              loginEntryVerified: Bool,
              offersBrowserAlternative: Bool = false) {
        failureHandler?(error, loginEntryVerified, offersBrowserAlternative)
    }
}

private final class MockAuthenticationManagerApplicationPasswordUseCase: ApplicationPasswordUseCase {
    let applicationPassword: ApplicationPassword?
    var canRegenerateApplicationPassword: Bool { true }

    init(applicationPassword: ApplicationPassword? = nil) {
        self.applicationPassword = applicationPassword
    }

    func generateNewPassword() async throws -> ApplicationPassword {
        throw ApplicationPasswordUseCaseError.notSupported
    }

    func deletePassword(locally: Bool) async throws {}
}

private final class DeferredCredentialAlertPresenter: UIViewController {
    private var completion: (() -> Void)?

    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        self.completion = completion
    }

    func completePresentation() {
        let callback = completion
        completion = nil
        callback?()
    }
}
