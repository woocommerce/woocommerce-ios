import Codegen
import Combine
import Experiments
import XCTest
import Networking
import Storage
import Synchronization
import TestKit
import WordPressAuthenticator
@testable import WooCommerce
@testable import PointOfSale
import Yosemite

/// StoresManager Unit Tests
///
final class StoresManagerTests: XCTestCase {
    private var cancellable: AnyCancellable?
    private var pushNotificationDefaults: UserDefaults!

    private let pushNotificationDefaultsSuiteName = "StoresManagerTests.connectedSites"

    // MARK: - Overridden Methods

    override func setUp() {
        super.setUp()
        let session = SessionManager.testingInstance
        session.reset()
        pushNotificationDefaults = UserDefaults(suiteName: pushNotificationDefaultsSuiteName)
        pushNotificationDefaults.removePersistentDomain(forName: pushNotificationDefaultsSuiteName)
    }

    override func tearDown() {
        cancellable?.cancel()
        pushNotificationDefaults.removePersistentDomain(forName: pushNotificationDefaultsSuiteName)
        pushNotificationDefaults = nil
        waitFor { promise in
            ServiceLocator.storageManager.reset(onCompletion: { promise(()) })
        }
        super.tearDown()
    }

    /// Verifies that the Initial State is Deauthenticated, whenever there are no Default Credentials.
    ///
    func testInitialStateIsDeauthenticatedAssumingCredentialsWereMissing() {
        // Action
        let manager = DefaultStoresManager.testingInstance
        var isLoggedInValues = [Bool]()
        cancellable = manager.isLoggedInPublisher.sink { isLoggedIn in
            isLoggedInValues.append(isLoggedIn)
        }

        // Assert
        XCTAssertFalse(manager.isAuthenticated)
        XCTAssertFalse(manager.isAuthenticatedWithoutWPCom)
        XCTAssertEqual(isLoggedInValues, [false])
    }


    /// Verifies that the Initial State is Authenticated with wpcom credentials.
    ///
    func test_initial_state_is_authenticated_if_defaultCredentials_is_wpcom() {
        // Arrange
        let session = SessionManager.testingInstance
        session.defaultCredentials = SessionSettings.wpcomCredentials

        // Action
        let manager = DefaultStoresManager.testingInstance
        var isLoggedInValues = [Bool]()
        cancellable = manager.isLoggedInPublisher.sink { isLoggedIn in
            isLoggedInValues.append(isLoggedIn)
        }

        // Assert
        XCTAssertTrue(manager.isAuthenticated)
        XCTAssertFalse(manager.isAuthenticatedWithoutWPCom)
        XCTAssertEqual(isLoggedInValues, [true])
    }

    /// Verifies that the Initial State is Authenticated with wporg credentials.
    ///
    func test_initial_state_is_authenticated_if_defaultCredentials_is_wporg() {
        // Arrange
        let session = SessionManager.testingInstance
        session.defaultCredentials = SessionSettings.wporgCredentials

        // Action
        let manager = DefaultStoresManager.testingInstance
        var isLoggedInValues = [Bool]()
        cancellable = manager.isLoggedInPublisher.sink { isLoggedIn in
            isLoggedInValues.append(isLoggedIn)
        }

        // Assert
        XCTAssertTrue(manager.isAuthenticated)
        XCTAssertTrue(manager.isAuthenticatedWithoutWPCom)
        XCTAssertEqual(isLoggedInValues, [true])
    }

    func test_restore_wordpress_site_when_wpcom_hosted_and_authenticated_with_application_password_then_marks_site_as_non_wpcom() throws {
        // Given
        let session = MockSessionManager()
        session.defaultCredentials = SessionSettings.applicationPasswordCredentials
        session.defaultStoreID = WooConstants.placeholderStoreID
        let state = MockAuthenticatedStoresManagerState(
            credentials: SessionSettings.applicationPasswordCredentials,
            sessionManager: session
        )
        let siteInfo = WordPressComSiteInfo(remote: ["isWordPressDotCom": true])
        let manager = DefaultStoresManager(
            sessionManager: session,
            notificationCenter: MockNotificationCenter.testingInstance,
            stateFactory: { _ in state },
            wordPressComSiteInfoFetcher: { _, completion in
                completion(.success(siteInfo))
            }
        )
        let site = Site.fake().copy(isWordPressComStore: false)

        // When
        manager.initializeAfterDependenciesAreInitialized()
        let action = try XCTUnwrap(state.receivedActions.first { $0 is WordPressSiteAction } as? WordPressSiteAction)
        guard case let .fetchSiteInfo(_, _, completion) = action else {
            return XCTFail("Expected a fetchSiteInfo action")
        }
        completion(.success(site))

        // Then
        XCTAssertFalse(try XCTUnwrap(session.defaultSite).isWordPressComStore)
    }

    func test_restore_wordpress_site_when_wpcom_hosted_and_authenticated_with_wpcom_then_marks_site_as_wpcom() throws {
        // Given
        let session = MockSessionManager()
        session.defaultCredentials = SessionSettings.wpcomCredentials
        session.defaultStoreID = WooConstants.placeholderStoreID
        let state = MockAuthenticatedStoresManagerState(
            credentials: SessionSettings.wpcomCredentials,
            sessionManager: session
        )
        let siteInfo = WordPressComSiteInfo(remote: ["isWordPressDotCom": true])
        let manager = DefaultStoresManager(
            sessionManager: session,
            notificationCenter: MockNotificationCenter.testingInstance,
            stateFactory: { _ in state },
            wordPressComSiteInfoFetcher: { _, completion in
                completion(.success(siteInfo))
            }
        )
        let site = Site.fake().copy(isWordPressComStore: false)

        // When
        manager.initializeAfterDependenciesAreInitialized()
        let action = try XCTUnwrap(state.receivedActions.first { $0 is WordPressSiteAction } as? WordPressSiteAction)
        guard case let .fetchSiteInfo(_, _, completion) = action else {
            return XCTFail("Expected a fetchSiteInfo action")
        }
        completion(.success(site))

        // Then
        XCTAssertTrue(try XCTUnwrap(session.defaultSite).isWordPressComStore)
    }

    func test_push_session_flag_is_true_for_restored_site_credentials() {
        // Given
        let sessionManager = MockSessionManager()
        sessionManager.defaultCredentials = SessionSettings.applicationPasswordCredentials

        // When
        let manager = DefaultStoresManager(sessionManager: sessionManager, pushNotificationDefaults: pushNotificationDefaults)

        // Then
        XCTAssertTrue(manager.isAuthenticated)
        XCTAssertTrue(PushNotificationRegistrationState(defaults: pushNotificationDefaults).isAuthenticatedWithoutWPCom)
    }

    func test_push_session_flag_is_false_for_restored_wpcom_session_and_clears_stale_flag() {
        // Given
        pushNotificationDefaults.set(true, forKey: PushNotificationSharedConstants.UserDefaultsKeys.isAuthenticatedWithoutWPCom)
        let sessionManager = MockSessionManager()
        sessionManager.defaultCredentials = SessionSettings.wpcomCredentials

        // When
        _ = DefaultStoresManager(sessionManager: sessionManager, pushNotificationDefaults: pushNotificationDefaults)

        // Then
        XCTAssertFalse(PushNotificationRegistrationState(defaults: pushNotificationDefaults).isAuthenticatedWithoutWPCom)
    }

    func test_authenticate_updates_push_session_flag_from_credentials() {
        // Given
        let sessionManager = MockSessionManager()
        let manager = DefaultStoresManager(sessionManager: sessionManager, pushNotificationDefaults: pushNotificationDefaults)
        let state = PushNotificationRegistrationState(defaults: pushNotificationDefaults)

        // When
        manager.authenticate(credentials: SessionSettings.applicationPasswordCredentials)

        // Then
        XCTAssertTrue(state.isAuthenticatedWithoutWPCom)

        // When
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)

        // Then
        XCTAssertFalse(state.isAuthenticatedWithoutWPCom)
    }

    func test_deauthenticate_clears_push_session_flag_and_saved_blog_id() {
        // Given
        let sessionManager = MockSessionManager()
        let manager = DefaultStoresManager(sessionManager: sessionManager, pushNotificationDefaults: pushNotificationDefaults)
        let state = PushNotificationRegistrationState(defaults: pushNotificationDefaults)
        state.isAuthenticatedWithoutWPCom = true
        state.siteCredentialsBlogID = 123

        // When
        manager.deauthenticate()

        // Then
        XCTAssertFalse(state.isAuthenticatedWithoutWPCom)
        XCTAssertNil(state.siteCredentialsBlogID)
    }

    func test_authenticated_state_relaunch_passes_restored_custom_endpoints_to_network_factory() throws {
        // Given
        let sessionManager = SessionManager(
            defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
            keychainServiceName: UUID().uuidString
        )
        let credentials: Credentials = .wporg(
            username: "merchant",
            password: "password",
            siteAddress: "https://example.com"
        )
        let endpoints = try CookieNonceAuthenticationEndpoints(
            siteURL: XCTUnwrap(URL(string: "https://example.com")),
            loginEntryURL: XCTUnwrap(URL(string: "https://example.com/custom-login")),
            adminBaseURL: XCTUnwrap(URL(string: "https://example.com/private-admin/"))
        )
        sessionManager.defaultCredentials = credentials
        sessionManager.saveCookieNonceAuthenticationEndpoints(endpoints, for: credentials)
        var capturedCredentials: Credentials?
        var capturedEndpoints: CookieNonceAuthenticationEndpoints?

        // When
        let state = AuthenticatedState(sessionManager: sessionManager) { credentials, _, _, endpoints in
            capturedCredentials = credentials
            capturedEndpoints = endpoints
            return AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil)
        }

        // Then
        XCTAssertNotNil(state)
        XCTAssertEqual(capturedCredentials, credentials)
        XCTAssertEqual(capturedEndpoints, endpoints)
    }

    func test_authenticated_state_transient_custom_endpoints_pass_to_network_factory() throws {
        // Given
        let sessionManager = SessionManager(
            defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
            keychainServiceName: UUID().uuidString
        )
        let credentials: Credentials = .wporg(
            username: "merchant",
            password: "password",
            siteAddress: "https://example.com"
        )
        let endpoints = try CookieNonceAuthenticationEndpoints(
            siteURL: XCTUnwrap(URL(string: "https://example.com")),
            loginEntryURL: XCTUnwrap(URL(string: "https://example.com/custom-login")),
            adminBaseURL: XCTUnwrap(URL(string: "https://example.com/private-admin/"))
        )
        var capturedCredentials: Credentials?
        var capturedEndpoints: CookieNonceAuthenticationEndpoints?

        // When
        _ = AuthenticatedState(
            credentials: credentials,
            sessionManager: sessionManager,
            cookieNonceAuthenticationEndpoints: endpoints,
            networkFactory: { credentials, _, _, endpoints in
                capturedCredentials = credentials
                capturedEndpoints = endpoints
                return AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil)
            }
        )

        // Then
        XCTAssertEqual(capturedCredentials, credentials)
        XCTAssertEqual(capturedEndpoints, endpoints)
    }

    func test_AuthenticatedState_when_created_then_fetches_feature_flags_with_the_account_network() throws {
        // Given
        let accountNetwork = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil)
        let usesAccountNetwork = Mutex<[Bool]>([])
        let featureFlagService = FetchedFeatureFlagService(makeRemote: { network in
            usesAccountNetwork.withLock { $0.append((network as? AlamofireNetwork) === accountNetwork) }
            return FailingFeatureFlagRemote()
        }, defaults: DefaultFeatureFlagService(), overrideStore: nil, userDefaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)))

        // When
        _ = AuthenticatedState(credentials: .wpcom(username: "merchant", authToken: "token", siteAddress: "https://example.com"),
                               sessionManager: MockSessionManager(),
                               networkFactory: { _, _, _, _ in accountNetwork },
                               featureFlagService: featureFlagService)

        // Then
        // The service starts logged out, so the first remote is the anonymous one.
        XCTAssertEqual(usesAccountNetwork.withLock { $0 }, [false, true])
    }

    func test_authenticated_state_in_session_reauthentication_restores_custom_endpoints_when_transient_value_is_missing() throws {
        // Given
        let sessionManager = SessionManager(
            defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)),
            keychainServiceName: UUID().uuidString
        )
        let credentials: Credentials = .wporg(
            username: "merchant",
            password: "password",
            siteAddress: "https://example.com"
        )
        let endpoints = try CookieNonceAuthenticationEndpoints(
            siteURL: XCTUnwrap(URL(string: "https://example.com")),
            loginEntryURL: XCTUnwrap(URL(string: "https://example.com/custom-login")),
            adminBaseURL: XCTUnwrap(URL(string: "https://example.com/private-admin/"))
        )
        sessionManager.defaultCredentials = credentials
        sessionManager.saveCookieNonceAuthenticationEndpoints(endpoints, for: credentials)
        var capturedEndpoints: CookieNonceAuthenticationEndpoints?

        // When
        _ = AuthenticatedState(
            credentials: credentials,
            sessionManager: sessionManager,
            cookieNonceAuthenticationEndpoints: nil,
            networkFactory: { _, _, _, endpoints in
                capturedEndpoints = endpoints
                return AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil)
            }
        )

        // Then
        XCTAssertEqual(capturedEndpoints, endpoints)
    }

    /// Verifies that the Initial State is Authenticated with application password credentials.
    ///
    func test_initial_state_is_authenticated_if_defaultCredentials_is_application_password() {
        // Arrange
        let session = SessionManager.testingInstance
        session.defaultCredentials = SessionSettings.applicationPasswordCredentials

        // Action
        let manager = DefaultStoresManager.testingInstance
        var isLoggedInValues = [Bool]()
        cancellable = manager.isLoggedInPublisher.sink { isLoggedIn in
            isLoggedInValues.append(isLoggedIn)
        }

        // Assert
        XCTAssertTrue(manager.isAuthenticated)
        XCTAssertTrue(manager.isAuthenticatedWithoutWPCom)
        XCTAssertEqual(isLoggedInValues, [true])
    }

    /// Verifies that `authenticate(username: authToken:)` effectively switches the Manager to an Authenticated State.
    ///
    func testAuthenticateEffectivelyTogglesStoreManagerToAuthenticatedState() {
        // Arrange
        let manager = DefaultStoresManager.testingInstance
        var isLoggedInValues = [Bool]()
        cancellable = manager.isLoggedInPublisher.sink { isLoggedIn in
            isLoggedInValues.append(isLoggedIn)
        }

        // Action
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)

        XCTAssertTrue(manager.isAuthenticated)
        XCTAssertEqual(isLoggedInValues, [false, true])
    }

    /// A site-credentials login that fails a later check keeps the manager authenticated with no store
    /// while the login screens stay up, and the merchant can start a QR login from them.
    ///
    func test_dispatch_QR_login_scan_when_authenticated_with_site_credentials_and_no_store_then_completion_is_called() throws {
        // Given
        let manager = DefaultStoresManager.testingInstance
        manager.authenticate(credentials: SessionSettings.wporgCredentials)
        XCTAssertTrue(manager.needsDefaultStore)

        // URLSession rejects this scheme without a network request, so the scan fails right away.
        let siteURL = try XCTUnwrap(URL(string: "unsupported-scheme://shop.example"))
        let device = QRLoginScanDevice(os: "iOS", osVersion: "26.0", model: "iPhone", brand: "Apple", appVersion: "26.0")
        let completionCalled = expectation(description: "QR login scan completion is called")

        // When
        manager.dispatch(QRLoginAction.selfHostedScan(siteURL: siteURL, token: "token", device: device) { _ in
            completionCalled.fulfill()
        })

        // Then
        wait(for: [completionCalled], timeout: 5)
    }


    /// Verifies that `deauthenticate` effectively switches the Manager to a Deauthenticated State.
    ///
    @MainActor
    func testDeauthenticateEffectivelyTogglesStoreManagerToDeauthenticatedState() {
        // Arrange
        let mockAuthenticationManager = MockAuthenticationManager()
        let manager = DefaultStoresManager.testingInstance
        var isLoggedInValues = [Bool]()
        cancellable = manager.isLoggedInPublisher.sink { isLoggedIn in
            isLoggedInValues.append(isLoggedIn)
        }
        let appCoordinator = AppCoordinator(window: UIWindow(frame: .zero),
                                            stores: manager,
                                            authenticationManager: mockAuthenticationManager,
                                            loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true))
        appCoordinator.start()

        // Action
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)
        manager.deauthenticate()

        // Assert
        XCTAssertFalse(manager.isAuthenticated)
        XCTAssertTrue(mockAuthenticationManager.authenticationUIInvoked)
        XCTAssertEqual(isLoggedInValues, [false, true, false])
    }

    @MainActor
    func test_deauthenticate_when_custom_amount_tax_choices_exist_then_clears_all_stores() throws {
        // Given
        let suiteName = "StoresManagerTests.customAmountTax.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let manager = DefaultStoresManager(sessionManager: MockSessionManager(), defaults: defaults)
        let preferences = POSCustomAmountTaxPreferences(userDefaults: defaults)
        preferences.setTaxable(true, for: 123)
        preferences.setTaxable(true, for: 456)

        // When
        manager.deauthenticate()

        // Then
        XCTAssertNil(defaults.object(forKey: POSCustomAmountTaxPersistence.key(for: 123)))
        XCTAssertNil(defaults.object(forKey: POSCustomAmountTaxPersistence.key(for: 456)))
    }

    @MainActor
    func test_deauthenticate_when_account_feature_flags_are_saved_then_drops_them_before_the_login_screen_reads_them() throws {
        // Given
        let suiteName = "StoresManagerTests.featureFlags.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set([FeatureFlag.null.rawValue: false], forKey: "fetched-feature-flags")
        let featureFlagService = FetchedFeatureFlagService(makeRemote: { _ in FailingFeatureFlagRemote() },
                                                           defaults: DefaultFeatureFlagService(),
                                                           overrideStore: nil,
                                                           userDefaults: defaults)
        let manager = DefaultStoresManager(sessionManager: MockSessionManager(), defaults: defaults, featureFlagService: featureFlagService)
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)
        XCTAssertFalse(featureFlagService.isFeatureFlagEnabled(.null))
        var valueWhenLoginScreenIsBuilt: Bool?
        cancellable = manager.isLoggedInPublisher.filter { !$0 }.sink { _ in
            valueWhenLoginScreenIsBuilt = featureFlagService.isFeatureFlagEnabled(.null)
        }

        // When
        manager.deauthenticate()

        // Then
        XCTAssertEqual(valueWhenLoginScreenIsBuilt, true)
    }

    @MainActor
    func test_removeDefaultStore_when_custom_amount_tax_choices_exist_then_preserves_them() throws {
        // Given
        let suiteName = "StoresManagerTests.customAmountTax.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let manager = DefaultStoresManager(sessionManager: MockSessionManager(), defaults: defaults)
        let preferences = POSCustomAmountTaxPreferences(userDefaults: defaults)
        preferences.setTaxable(true, for: 123)
        preferences.setTaxable(false, for: 456)

        // When
        manager.removeDefaultStore()

        // Then
        XCTAssertTrue(preferences.isTaxable(for: 123))
        XCTAssertEqual(defaults.object(forKey: POSCustomAmountTaxPersistence.key(for: 456)) as? Bool, false)
    }

    @MainActor
    func test_deauthenticate_when_onboarding_guide_is_completed_then_clears_all_stores() throws {
        // Given
        let suiteName = "StoresManagerTests.onboardingGuide.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let manager = DefaultStoresManager(sessionManager: MockSessionManager(), defaults: defaults)
        let preferences = POSOnboardingGuidePreferences(userDefaults: defaults)
        preferences.markGuideCompleted(for: 123)
        preferences.markGuideCompleted(for: 456)

        // When
        manager.deauthenticate()

        // Then
        XCTAssertFalse(preferences.hasCompletedGuide(for: 123))
        XCTAssertFalse(preferences.hasCompletedGuide(for: 456))
    }

    @MainActor
    func test_removeDefaultStore_when_onboarding_guide_is_completed_then_preserves_it() throws {
        // Given
        let suiteName = "StoresManagerTests.onboardingGuide.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let manager = DefaultStoresManager(sessionManager: MockSessionManager(), defaults: defaults)
        let preferences = POSOnboardingGuidePreferences(userDefaults: defaults)
        preferences.markGuideCompleted(for: 123)

        // When
        manager.removeDefaultStore()

        // Then
        XCTAssertTrue(preferences.hasCompletedGuide(for: 123))
    }

    /// Verifies that `deauthenticate` invalidates card present payment onboarding state cache.
    ///
    func testDeauthenticate_invalidates_card_present_payment_onboarding_state_cache() {
        let cardPresentPaymentOnboardingStateCache = CardPresentPaymentOnboardingStateCache()
        cardPresentPaymentOnboardingStateCache.update(.loading)
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: MockNotificationCenter.testingInstance,
                                           cardPresentPaymentOnboardingStateCache: cardPresentPaymentOnboardingStateCache)

        manager.deauthenticate()

        XCTAssertNil(cardPresentPaymentOnboardingStateCache.value)
    }

    /// Verifies that `deauthenticate` handles catalog sync cleanup gracefully when there is a default store.
    ///
    @MainActor
    func testDeauthenticate_handles_catalog_sync_cleanup_with_default_store() async {
        // Arrange
        let sessionManager = SessionManager.testingInstance
        let manager = DefaultStoresManager(sessionManager: sessionManager,
                                           notificationCenter: MockNotificationCenter.testingInstance)
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)
        manager.updateDefaultStore(storeID: 123)

        XCTAssertEqual(sessionManager.defaultStoreID, 123, "Store ID should be set before deauthentication")

        // Action - should not crash even with default store ID set
        manager.deauthenticate()

        // Give any async cleanup time to execute
        try? await Task.sleep(nanoseconds: 100_000_000) // 0.1 seconds

        // Assert - verify deauthentication completed successfully
        XCTAssertFalse(manager.isAuthenticated, "Manager should be deauthenticated")
        XCTAssertNil(sessionManager.defaultStoreID, "Default store ID should be cleared after deauthentication")
    }

    @MainActor
    func test_deauthenticate_does_not_reset_grdb_manager_when_it_was_not_initialized() {
        // Arrange
        let sessionManager = SessionManager.testingInstance
        let grdbManagerProvider = MockGRDBManagerProvider(grdbManager: nil)
        let manager = DefaultStoresManager(sessionManager: sessionManager,
                                           notificationCenter: MockNotificationCenter.testingInstance,
                                           grdbManagerProvider: grdbManagerProvider)
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)
        manager.updateDefaultStore(storeID: 123)

        // Action
        manager.deauthenticate()

        // Assert
        XCTAssertEqual(grdbManagerProvider.initializedGRDBManagerReadCount, 1)
    }

    @MainActor
    func test_deauthenticate_resets_existing_grdb_manager() async {
        // Arrange
        let sessionManager = SessionManager.testingInstance
        let resetExpectation = expectation(description: "GRDB reset is called")
        let grdbManager = MockGRDBManager {
            resetExpectation.fulfill()
        }
        let grdbManagerProvider = MockGRDBManagerProvider(grdbManager: grdbManager)
        let manager = DefaultStoresManager(sessionManager: sessionManager,
                                           notificationCenter: MockNotificationCenter.testingInstance,
                                           grdbManagerProvider: grdbManagerProvider)
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)
        manager.updateDefaultStore(storeID: 123)

        // Action
        manager.deauthenticate()

        // Assert
        await fulfillment(of: [resetExpectation], timeout: 1)
    }

    /// Verifies that `updateDefaultStore` handles catalog sync cleanup gracefully when switching stores.
    ///
    func test_updateDefaultStore_handles_catalog_sync_cleanup_when_switching_stores() {
        // Given
        let sessionManager = SessionManager.testingInstance
        let manager = DefaultStoresManager(sessionManager: sessionManager,
                                           notificationCenter: MockNotificationCenter.testingInstance)
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)
        manager.updateDefaultStore(storeID: 123)

        XCTAssertEqual(sessionManager.defaultStoreID, 123)

        // When - switch to a different store
        manager.updateDefaultStore(storeID: 456)

        // Then
        XCTAssertEqual(sessionManager.defaultStoreID, 456, "Store ID should be updated to the new store")
    }

    /// Verifies that `authenticate(username: authToken:)` persists the Credentials in the Keychain Storage.
    ///
    func testAuthenticatePersistsDefaultCredentialsInKeychain() {
        let manager = DefaultStoresManager.testingInstance
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)

        let session = SessionManager.testingInstance
        XCTAssertEqual(session.defaultCredentials, SessionSettings.wpcomCredentials)
    }

    /// Verifies the user remains authenticated after site switching
    ///
    func testRemoveDefaultStoreLeavesUserAuthenticated() {
        // Arrange
        let manager = DefaultStoresManager.testingInstance
        var isLoggedInValues = [Bool]()
        cancellable = manager.isLoggedInPublisher.sink { isLoggedIn in
            isLoggedInValues.append(isLoggedIn)
        }

        // Action
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)
        manager.removeDefaultStore()

        // Assert
        XCTAssertTrue(manager.isAuthenticated)
        XCTAssertEqual(isLoggedInValues, [false, true])
    }

    /// Verify the session manager resets properties after site switching
    ///
    func testRemoveDefaultStoreDeletesSessionManagerDefaultsExceptCredentials() {
        let manager = DefaultStoresManager.testingInstance
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)

        let session = SessionManager.testingInstance
        manager.removeDefaultStore()

        XCTAssertNotNil(session.defaultCredentials)
        XCTAssertNil(session.defaultAccount)
        XCTAssertNil(session.defaultStoreID)
        XCTAssertNil(session.defaultSite)
    }

    // MARK: `siteID` observable

    func test_siteID_observable_emits_initial_and_subsequent_values_after_authenticating_and_deauthenticating() {
        // Arrange
        let mockAuthenticationManager = MockAuthenticationManager()
        ServiceLocator.setAuthenticationManager(mockAuthenticationManager)
        let manager = DefaultStoresManager.testingInstance
        var siteIDValues = [Int64?]()
        cancellable = manager.siteID.sink { siteID in
            siteIDValues.append(siteID)
        }

        // Action
        let siteID: Int64 = 134
        manager.updateDefaultStore(storeID: siteID)
        manager.deauthenticate()

        // Assert
        XCTAssertEqual(siteIDValues, [nil, siteID, nil])
    }

    // MARK: `updateDefaultStore(_ site: Site)`

    func test_updateDefaultStore_with_the_same_siteID_updates_site_but_does_not_emit_siteID() {
        // Arrange
        let mockAuthenticationManager = MockAuthenticationManager()
        ServiceLocator.setAuthenticationManager(mockAuthenticationManager)
        let manager = DefaultStoresManager.testingInstance
        var siteIDValues = [Int64?]()
        cancellable = manager.siteID.sink { siteID in
            siteIDValues.append(siteID)
        }
        let siteID: Int64 = 134

        // Action
        // Default site ID needs to be set before the site can be updated.
        manager.updateDefaultStore(storeID: siteID)

        let jcpSite = Site.fake().copy(siteID: siteID, isJetpackThePluginInstalled: false, isJetpackConnected: true)
        manager.updateDefaultStore(jcpSite)
        let siteIDValuesAfterUpdatingWithJCPSite = siteIDValues

        let jetpackSite = Site.fake().copy(siteID: siteID, isJetpackThePluginInstalled: true, isJetpackConnected: true)
        manager.updateDefaultStore(jetpackSite)
        let siteIDValuesAfterUpdatingWithJetpackSite = siteIDValues

        // Assert
        XCTAssertEqual(siteIDValuesAfterUpdatingWithJCPSite, [nil, siteID])
        XCTAssertEqual(siteIDValuesAfterUpdatingWithJetpackSite, [nil, siteID])
        XCTAssertEqual(manager.sessionManager.defaultSite, jetpackSite)
    }

    func test_updateDefaultStore_with_site_of_a_different_siteID_does_not_update_site_nor_emit_siteID() {
        // Arrange
        let mockAuthenticationManager = MockAuthenticationManager()
        ServiceLocator.setAuthenticationManager(mockAuthenticationManager)
        let manager = DefaultStoresManager.testingInstance
        var siteIDValues = [Int64?]()
        cancellable = manager.siteID.sink { siteID in
            siteIDValues.append(siteID)
        }

        // Action
        let siteID: Int64 = 134
        manager.updateDefaultStore(storeID: siteID)

        let differentSiteID: Int64 = 256
        let differentSite = Site.fake().copy(siteID: differentSiteID, isJetpackThePluginInstalled: false, isJetpackConnected: true)
        manager.updateDefaultStore(differentSite)

        // Assert
        XCTAssertEqual(siteIDValues, [nil, siteID])
        XCTAssertNil(manager.sessionManager.defaultSite)
    }

    func test_updateDefaultStore_with_site_without_setting_previous_siteID_does_not_update_site_nor_emit_siteID() {
        // Arrange
        let mockAuthenticationManager = MockAuthenticationManager()
        ServiceLocator.setAuthenticationManager(mockAuthenticationManager)
        let manager = DefaultStoresManager.testingInstance
        var siteIDValues = [Int64?]()
        cancellable = manager.siteID.sink { siteID in
            siteIDValues.append(siteID)
        }

        // Action
        let siteID: Int64 = 134
        let site = Site.fake().copy(siteID: siteID, isJetpackThePluginInstalled: false, isJetpackConnected: true)
        manager.updateDefaultStore(site)

        // Assert
        XCTAssertEqual(siteIDValues, [nil])
        XCTAssertNil(manager.sessionManager.defaultSite)
    }

    func test_site_endpoint_overlay_when_direct_site_identities_match_then_replaces_only_login_and_admin_urls() throws {
        // Given
        let site = Site.fake().copy(
            siteID: WooConstants.placeholderStoreID,
            url: "https://example.com/store",
            adminURL: "https://example.com/store/wp-admin/",
            loginURL: "https://example.com/store/wp-login.php"
        )
        let endpoints = try makeCookieNonceAuthenticationEndpoints(siteAddress: "https://example.com/store/")
        let (sut, sessionManager) = makeStoresManager(
            credentials: .wporg(username: "merchant", password: "secret", siteAddress: "https://example.com/store/"),
            endpoints: endpoints
        )

        // When
        let result = sut.siteByApplyingCookieNonceAuthenticationEndpoints(to: site)

        // Then
        XCTAssertEqual(result, site.copy(adminURL: endpoints.adminBaseURL.absoluteString, loginURL: endpoints.loginEntryURL.absoluteString))
        XCTAssertEqual(sessionManager.cookieNonceAuthenticationEndpointCredentials, sessionManager.defaultCredentials)
    }

    func test_site_endpoint_overlay_when_site_is_default_port_HTTPS_promotion_then_replaces_login_and_admin_urls() throws {
        // Given
        let credentialSiteAddress = "http://example.com:80/store/"
        let site = Site.fake().copy(
            siteID: WooConstants.placeholderStoreID,
            url: "https://example.com/store",
            adminURL: "https://example.com/store/wp-admin/",
            loginURL: "https://example.com/store/wp-login.php"
        )
        let endpoints = try CookieNonceAuthenticationEndpoints(
            siteURL: XCTUnwrap(URL(string: credentialSiteAddress)),
            loginEntryURL: XCTUnwrap(URL(string: "https://example.com/store/hidden-login")),
            adminBaseURL: XCTUnwrap(URL(string: "https://example.com/store/hidden-admin/"))
        )
        let (sut, _) = makeStoresManager(
            credentials: .wporg(username: "merchant", password: "secret", siteAddress: credentialSiteAddress),
            endpoints: endpoints
        )

        // When
        let result = sut.siteByApplyingCookieNonceAuthenticationEndpoints(to: site)

        // Then
        XCTAssertEqual(result, site.copy(adminURL: endpoints.adminBaseURL.absoluteString, loginURL: endpoints.loginEntryURL.absoluteString))
    }

    func test_site_endpoint_overlay_when_non_default_port_changes_scheme_then_leaves_site_unchanged() throws {
        // Given
        let credentialSiteAddress = "http://example.com:8080/store"
        let site = Site.fake().copy(siteID: WooConstants.placeholderStoreID, url: "https://example.com:8080/store")
        let endpoints = try makeCookieNonceAuthenticationEndpoints(siteAddress: credentialSiteAddress)
        let (sut, _) = makeStoresManager(
            credentials: .wporg(username: "merchant", password: "secret", siteAddress: credentialSiteAddress),
            endpoints: endpoints
        )

        // When
        let result = sut.siteByApplyingCookieNonceAuthenticationEndpoints(to: site)

        // Then
        XCTAssertEqual(result, site)
    }

    func test_site_endpoint_overlay_when_site_has_positive_id_then_leaves_site_unchanged() throws {
        // Given
        let site = Site.fake().copy(siteID: 42, url: "https://example.com")
        let endpoints = try makeCookieNonceAuthenticationEndpoints(siteAddress: site.url)
        let (sut, sessionManager) = makeStoresManager(
            credentials: .wporg(username: "merchant", password: "secret", siteAddress: site.url),
            endpoints: endpoints
        )
        sessionManager.resetCookieNonceAuthenticationEndpointCredentials()

        // When
        let result = sut.siteByApplyingCookieNonceAuthenticationEndpoints(to: site)

        // Then
        XCTAssertEqual(result, site)
        XCTAssertNil(sessionManager.cookieNonceAuthenticationEndpointCredentials)
    }

    func test_site_endpoint_overlay_when_any_identity_differs_then_leaves_site_unchanged() throws {
        // Given
        let site = Site.fake().copy(siteID: WooConstants.placeholderStoreID, url: "https://site.example")
        let siteEndpoints = try makeCookieNonceAuthenticationEndpoints(siteAddress: site.url)
        let otherEndpoints = try makeCookieNonceAuthenticationEndpoints(siteAddress: "https://other.example")
        let cases: [(Credentials, CookieNonceAuthenticationEndpoints?)] = [
            (.wporg(username: "merchant", password: "secret", siteAddress: "https://credentials.example"), siteEndpoints),
            (.wporg(username: "merchant", password: "secret", siteAddress: site.url), otherEndpoints),
            (.wpcom(username: "merchant", authToken: "token", siteAddress: site.url), siteEndpoints),
            (.wporg(username: "merchant", password: "secret", siteAddress: site.url), nil)
        ]

        // When
        let results = cases.map { credentials, endpoints in
            makeStoresManager(credentials: credentials, endpoints: endpoints).0
                .siteByApplyingCookieNonceAuthenticationEndpoints(to: site)
        }

        // Then
        XCTAssertEqual(results, Array(repeating: site, count: cases.count))
    }

    func test_update_default_store_when_direct_site_api_copy_completes_then_reapplies_latest_endpoints() throws {
        // Given
        let site = Site.fake().copy(
            siteID: WooConstants.placeholderStoreID,
            url: "https://example.com",
            applicationPasswordAvailable: false
        )
        let initialEndpoints = try makeCookieNonceAuthenticationEndpoints(siteAddress: site.url, pathPrefix: "initial")
        let latestEndpoints = try makeCookieNonceAuthenticationEndpoints(siteAddress: site.url, pathPrefix: "latest")
        let sessionManager = MockSessionManager()
        let sut = DeferredSiteAPIStoresManager(sessionManager: sessionManager)
        sessionManager.defaultCredentials = .wporg(username: "merchant", password: "secret", siteAddress: site.url)
        sessionManager.cookieNonceAuthenticationEndpointsToReturn = initialEndpoints
        sessionManager.defaultStoreID = site.siteID
        sut.updateDefaultStore(site)
        XCTAssertEqual(
            sessionManager.defaultSite,
            site.copy(adminURL: initialEndpoints.adminBaseURL.absoluteString, loginURL: initialEndpoints.loginEntryURL.absoluteString)
        )
        sessionManager.cookieNonceAuthenticationEndpointsToReturn = latestEndpoints

        // When
        sut.completeSiteAPI(with: .success(SiteAPI(siteID: site.siteID, namespaces: [], applicationPasswordAvailable: true)))

        // Then
        XCTAssertEqual(
            sessionManager.defaultSite,
            site.copy(
                adminURL: latestEndpoints.adminBaseURL.absoluteString,
                loginURL: latestEndpoints.loginEntryURL.absoluteString,
                applicationPasswordAvailable: true
            )
        )
    }

    func test_updateDefaultStore_when_previous_store_site_loads_after_switching_then_defaultSite_is_not_replaced() {
        // Given
        let previousSite = Site.fake().copy(siteID: 134)
        let sessionManager = MockSessionManager()
        let sut = CapturingSiteRestoreStoresManager(sessionManager: sessionManager)
        sut.updateDefaultStore(storeID: previousSite.siteID)
        sut.updateDefaultStore(storeID: 256)

        // When
        sut.completeSiteLoad(with: previousSite)

        // Then
        XCTAssertNil(sessionManager.defaultSite)
    }

    func test_updateDefaultStore_when_previous_store_site_API_completes_after_switching_then_defaultSite_is_not_replaced() {
        // Given
        let previousSite = Site.fake().copy(siteID: 134)
        let currentSite = Site.fake().copy(siteID: 256)
        let sessionManager = MockSessionManager()
        let sut = CapturingSiteRestoreStoresManager(sessionManager: sessionManager)
        sut.updateDefaultStore(storeID: previousSite.siteID)
        sut.completeSiteLoad(with: previousSite)
        XCTAssertEqual(sessionManager.defaultSite, previousSite)
        sut.updateDefaultStore(storeID: currentSite.siteID)
        sut.completeSiteLoad(with: currentSite)
        XCTAssertEqual(sessionManager.defaultSite, currentSite)

        // When
        sut.completeSiteAPI(with: SiteAPI(siteID: previousSite.siteID, namespaces: [], applicationPasswordAvailable: true))

        // Then
        XCTAssertEqual(sessionManager.defaultSite, currentSite)
    }

    func test_deauthenticating_invokes_ProductImageUploader_reset() {
        // Given
        let mockProductImageUploader = MockProductImageUploader()
        ServiceLocator.setProductImageUploader(mockProductImageUploader)
        XCTAssertFalse(mockProductImageUploader.resetWasCalled)

        // When
        ServiceLocator.stores.deauthenticate()

        // Then
        XCTAssertTrue(mockProductImageUploader.resetWasCalled)
    }

    func test_deauthenticate_invokes_delete_application_password() {
        // Given
        let mockSessionManager = MockSessionManager()
        let sut = DefaultStoresManager(sessionManager: mockSessionManager)

        // When
        sut.deauthenticate()

        // Then
        XCTAssertTrue(mockSessionManager.deleteApplicationPasswordInvoked)
        XCTAssertTrue(mockSessionManager.deleteApplicationPasswordLocally)
    }

    func test_removingDefaultStore_invokes_delete_application_password() {
        // Given
        let mockSessionManager = MockSessionManager()
        let sut = DefaultStoresManager(sessionManager: mockSessionManager)

        // When
        sut.removeDefaultStore()

        // Then
        XCTAssertTrue(mockSessionManager.deleteApplicationPasswordInvoked)
        XCTAssertTrue(mockSessionManager.deleteApplicationPasswordLocally)
    }

    func test_updating_default_storeID_sets_storePhoneNumber_to_nil() throws {
        // Given
        let uuid = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: uuid))
        let mockSessionManager = MockSessionManager()
        let sut = DefaultStoresManager(sessionManager: mockSessionManager, defaults: defaults)

        // When
        defaults[.storePhoneNumber] = "0123456789"

        // Then
        XCTAssertEqual(try XCTUnwrap(defaults[.storePhoneNumber] as? String), "0123456789")

        // When
        sut.updateDefaultStore(storeID: 0)

        // Then
        XCTAssertNil(defaults[.storePhoneNumber])
    }

    func test_updating_default_storeID_sets_completedAllStoreOnboardingTasks_to_nil() throws {
        // Given
        let uuid = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: uuid))
        let mockSessionManager = MockSessionManager()
        let sut = DefaultStoresManager(sessionManager: mockSessionManager, defaults: defaults)

        // When
        defaults[UserDefaults.Key.completedAllStoreOnboardingTasks] = true

        // Then
        XCTAssertTrue(try XCTUnwrap(defaults[UserDefaults.Key.completedAllStoreOnboardingTasks] as? Bool))

        // When
        sut.updateDefaultStore(storeID: 0)

        // Then
        XCTAssertNil(defaults[UserDefaults.Key.completedAllStoreOnboardingTasks])
    }

    func test_updating_default_storeID_sets_usedProductDescriptionAI_to_nil() throws {
        // Given
        let uuid = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: uuid))
        let mockSessionManager = MockSessionManager()
        let sut = DefaultStoresManager(sessionManager: mockSessionManager, defaults: defaults)

        // When
        defaults[UserDefaults.Key.usedProductDescriptionAI] = true

        // Then
        XCTAssertTrue(try XCTUnwrap(defaults[UserDefaults.Key.usedProductDescriptionAI] as? Bool))

        // When
        sut.updateDefaultStore(storeID: 0)

        // Then
        XCTAssertNil(defaults[UserDefaults.Key.usedProductDescriptionAI])
    }

    func test_updating_default_storeID_sets_hasDismissedWriteWithAITooltip_to_nil() throws {
        // Given
        let uuid = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: uuid))
        let mockSessionManager = MockSessionManager()
        let sut = DefaultStoresManager(sessionManager: mockSessionManager, defaults: defaults)

        // When
        defaults[UserDefaults.Key.hasDismissedWriteWithAITooltip] = true

        // Then
        XCTAssertTrue(try XCTUnwrap(defaults[UserDefaults.Key.hasDismissedWriteWithAITooltip] as? Bool))

        // When
        sut.updateDefaultStore(storeID: 0)

        // Then
        XCTAssertNil(defaults[UserDefaults.Key.hasDismissedWriteWithAITooltip])
    }

    func test_updating_default_storeID_sets_numberOfTimesWriteWithAITooltipIsShown_to_nil() throws {
        // Given
        let uuid = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: uuid))
        let mockSessionManager = MockSessionManager()
        let sut = DefaultStoresManager(sessionManager: mockSessionManager, defaults: defaults)

        // When
        defaults[UserDefaults.Key.numberOfTimesWriteWithAITooltipIsShown] = 3

        // Then
        XCTAssertEqual(try XCTUnwrap(defaults[UserDefaults.Key.numberOfTimesWriteWithAITooltipIsShown] as? Int), 3)

        // When
        sut.updateDefaultStore(storeID: 0)

        // Then
        XCTAssertNil(defaults[UserDefaults.Key.numberOfTimesWriteWithAITooltipIsShown])
    }

    /// Verifies that user is logged out when WPCOM token expires
    ///
    func test_it_deauthenticates_upon_receiving_invalid_token_error_notification() {
        // Given
        let manager = DefaultStoresManager.testingInstance
        var isLoggedInValues = [Bool]()
        cancellable = manager.isLoggedInPublisher.sink { isLoggedIn in
            isLoggedInValues.append(isLoggedIn)
        }
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)

        // When
        let error = DotcomError.invalidToken
        MockNotificationCenter.testingInstance.post(name: .RemoteDidReceiveInvalidTokenError, object: error, userInfo: nil)

        // Assert
        XCTAssertFalse(manager.isAuthenticated)
        XCTAssertEqual(isLoggedInValues, [false, true, false])
    }

    func test_it_deauthenticates_non_wpcom_session_upon_receiving_application_password_invalidated_notification() {
        // Given
        let notificationCenter = MockNotificationCenter()
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: notificationCenter)
        var isLoggedInValues = [Bool]()
        cancellable = manager.isLoggedInPublisher.sink { isLoggedIn in
            isLoggedInValues.append(isLoggedIn)
        }
        manager.authenticate(credentials: SessionSettings.applicationPasswordCredentials)

        // When
        notificationCenter.post(name: .ApplicationPasswordInvalidated,
                                object: NetworkError.unacceptableStatusCode(statusCode: 401),
                                userInfo: sessionUserInfo(for: SessionSettings.applicationPasswordCredentials))

        // Then
        XCTAssertFalse(manager.isAuthenticated)
        XCTAssertEqual(isLoggedInValues, [false, true, false])
    }

    func test_it_tracks_involuntary_logout_with_invalid_token_reason_upon_receiving_invalid_token_error_notification() {
        // Given
        let originalAnalytics = ServiceLocator.analytics
        defer { ServiceLocator.setAnalytics(originalAnalytics) }
        let analyticsProvider = MockAnalyticsProvider()
        ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
        let notificationCenter = MockNotificationCenter()
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: notificationCenter)
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)

        // When
        notificationCenter.post(name: .RemoteDidReceiveInvalidTokenError, object: DotcomError.invalidToken, userInfo: nil)

        // Then
        XCTAssertEqual(analyticsProvider.receivedEvents.last, "account_involuntary_logout")
        XCTAssertEqual(analyticsProvider.receivedProperties.last?["reason"] as? String, "invalid_token")
    }

    func test_it_tracks_involuntary_logout_once_when_invalid_token_notification_is_posted_multiple_times() {
        // Given
        let originalAnalytics = ServiceLocator.analytics
        defer { ServiceLocator.setAnalytics(originalAnalytics) }
        let analyticsProvider = MockAnalyticsProvider()
        ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
        let notificationCenter = MockNotificationCenter()
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: notificationCenter)
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)

        // When
        notificationCenter.post(name: .RemoteDidReceiveInvalidTokenError, object: DotcomError.invalidToken, userInfo: nil)
        notificationCenter.post(name: .RemoteDidReceiveInvalidTokenError, object: DotcomError.invalidToken, userInfo: nil)

        // Then
        XCTAssertFalse(manager.isAuthenticated)
        XCTAssertEqual(analyticsProvider.receivedEvents.filter { $0 == "account_involuntary_logout" }.count, 1)
    }

    func test_it_tracks_involuntary_logout_with_unauthorized_reason_when_non_wpcom_session_receives_application_password_invalidated_notification() {
        // Given
        let originalAnalytics = ServiceLocator.analytics
        defer { ServiceLocator.setAnalytics(originalAnalytics) }
        let analyticsProvider = MockAnalyticsProvider()
        ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
        let notificationCenter = MockNotificationCenter()
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: notificationCenter)
        manager.authenticate(credentials: SessionSettings.applicationPasswordCredentials)

        // When
        notificationCenter.post(name: .ApplicationPasswordInvalidated,
                                object: NetworkError.unacceptableStatusCode(statusCode: 401),
                                userInfo: sessionUserInfo(for: SessionSettings.applicationPasswordCredentials))

        // Then
        XCTAssertEqual(analyticsProvider.receivedEvents.last, "account_involuntary_logout")
        XCTAssertEqual(analyticsProvider.receivedProperties.last?["reason"] as? String, "application_password_unauthorized")
    }

    func test_it_logs_out_with_disabled_reason_when_the_site_disabled_application_passwords_for_the_user() {
        // Given
        let originalAnalytics = ServiceLocator.analytics
        defer { ServiceLocator.setAnalytics(originalAnalytics) }
        let analyticsProvider = MockAnalyticsProvider()
        ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
        let notificationCenter = MockNotificationCenter()
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: notificationCenter)
        manager.authenticate(credentials: SessionSettings.wporgCredentials)

        // When
        notificationCenter.post(name: .ApplicationPasswordInvalidated,
                                object: ApplicationPasswordUseCaseError.applicationPasswordsDisabled,
                                userInfo: sessionUserInfo(for: SessionSettings.wporgCredentials))

        // Then
        XCTAssertFalse(manager.isAuthenticated)
        XCTAssertEqual(analyticsProvider.receivedEvents.last, "account_involuntary_logout")
        XCTAssertEqual(analyticsProvider.receivedProperties.last?["reason"] as? String, "application_passwords_disabled")
    }

    func test_it_stays_logged_in_when_a_password_check_from_an_earlier_login_ends_late() {
        // Given
        let notificationCenter = MockNotificationCenter()
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: notificationCenter)
        manager.authenticate(credentials: SessionSettings.applicationPasswordCredentials)
        manager.authenticate(credentials: .applicationPassword(username: "username", password: "password", siteAddress: "otherSiteAddress"))

        // When
        notificationCenter.post(name: .ApplicationPasswordInvalidated,
                                object: NetworkError.unacceptableStatusCode(statusCode: 401),
                                userInfo: sessionUserInfo(for: SessionSettings.applicationPasswordCredentials))

        // Then
        XCTAssertTrue(manager.isAuthenticated)
    }

    func test_it_does_not_track_involuntary_logout_when_wpcom_session_receives_application_password_invalidated_notification() {
        // Given
        let originalAnalytics = ServiceLocator.analytics
        defer { ServiceLocator.setAnalytics(originalAnalytics) }
        let analyticsProvider = MockAnalyticsProvider()
        ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
        let notificationCenter = MockNotificationCenter()
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: notificationCenter)
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)

        // When
        notificationCenter.post(name: .ApplicationPasswordInvalidated,
                                object: NetworkError.unacceptableStatusCode(statusCode: 401),
                                userInfo: sessionUserInfo(for: SessionSettings.wpcomCredentials))

        // Then
        XCTAssertFalse(analyticsProvider.receivedEvents.contains("account_involuntary_logout"))
    }

    func test_it_does_not_deauthenticate_wpcom_session_upon_receiving_application_password_invalidated_notification() {
        // Given
        let notificationCenter = MockNotificationCenter()
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: notificationCenter)
        var isLoggedInValues = [Bool]()
        cancellable = manager.isLoggedInPublisher.sink { isLoggedIn in
            isLoggedInValues.append(isLoggedIn)
        }
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)

        // When
        notificationCenter.post(name: .ApplicationPasswordInvalidated,
                                object: NetworkError.unacceptableStatusCode(statusCode: 401),
                                userInfo: sessionUserInfo(for: SessionSettings.wpcomCredentials))

        // Then
        XCTAssertTrue(manager.isAuthenticated)
        XCTAssertEqual(isLoggedInValues, [false, true])
    }

    @MainActor
    func test_generationFailedNotification_when_site_rejects_saved_credentials_then_logs_out_with_site_credentials_rejected_reason() {
        // Given
        let originalAnalytics = ServiceLocator.analytics
        defer { ServiceLocator.setAnalytics(originalAnalytics) }
        let analyticsProvider = MockAnalyticsProvider()
        ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
        let notificationCenter = MockNotificationCenter()
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: notificationCenter)
        manager.authenticate(credentials: SessionSettings.wporgCredentials)

        // When
        notificationCenter.post(name: .ApplicationPasswordsGenerationFailed,
                                object: ApplicationPasswordUseCaseError.siteCredentialsRejected,
                                userInfo: sessionUserInfo(for: SessionSettings.wporgCredentials))

        // Then
        XCTAssertFalse(manager.isAuthenticated)
        XCTAssertEqual(analyticsProvider.receivedEvents.last, "account_involuntary_logout")
        XCTAssertEqual(analyticsProvider.receivedProperties.last?["reason"] as? String, "site_credentials_rejected")
    }

    @MainActor
    func test_generationFailedNotification_when_failure_is_not_a_credential_rejection_then_stays_logged_in() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let originalAnalytics = ServiceLocator.analytics
        defer { ServiceLocator.setAnalytics(originalAnalytics) }
        ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
        let notificationCenter = MockNotificationCenter()
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: notificationCenter)
        manager.authenticate(credentials: SessionSettings.wporgCredentials)

        // When
        notificationCenter.post(name: .ApplicationPasswordsGenerationFailed,
                                object: ApplicationPasswordUseCaseError.unauthorizedRequest,
                                userInfo: sessionUserInfo(for: SessionSettings.wporgCredentials))

        // Then
        XCTAssertTrue(manager.isAuthenticated)
        XCTAssertFalse(analyticsProvider.receivedEvents.contains("account_involuntary_logout"))
    }

    @MainActor
    func test_generationFailedNotification_when_rejected_credentials_belong_to_another_site_or_account_then_keeps_session() {
        // Given
        let originalAnalytics = ServiceLocator.analytics
        defer { ServiceLocator.setAnalytics(originalAnalytics) }
        let currentSessions: [(name: String, credentials: Credentials)] = [
            ("another site", .wporg(username: "username", password: "password", siteAddress: "otherSiteAddress")),
            ("same site, another username", .wporg(username: "otherUsername", password: "password", siteAddress: "siteAddress"))
        ]

        for currentSession in currentSessions {
            let analyticsProvider = MockAnalyticsProvider()
            ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
            let notificationCenter = MockNotificationCenter()
            let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                               notificationCenter: notificationCenter)
            manager.authenticate(credentials: SessionSettings.wporgCredentials)
            manager.authenticate(credentials: currentSession.credentials)

            // When
            notificationCenter.post(name: .ApplicationPasswordsGenerationFailed,
                                    object: ApplicationPasswordUseCaseError.siteCredentialsRejected,
                                    userInfo: sessionUserInfo(for: SessionSettings.wporgCredentials))

            // Then
            XCTAssertTrue(manager.isAuthenticated, currentSession.name)
            XCTAssertFalse(analyticsProvider.receivedEvents.contains("account_involuntary_logout"), currentSession.name)
        }
    }

    @MainActor
    func test_generationFailedNotification_when_callback_runs_after_switching_to_wpcom_then_keeps_wpcom_session() throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let originalAnalytics = ServiceLocator.analytics
        defer { ServiceLocator.setAnalytics(originalAnalytics) }
        ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
        let notificationCenter = MockNotificationCenter()
        let manager = DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                           notificationCenter: notificationCenter)
        manager.authenticate(credentials: SessionSettings.wporgCredentials)
        let generationFailureObserver = try XCTUnwrap(notificationCenter.generationFailureObserver)
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)

        // When
        generationFailureObserver(Notification(name: .ApplicationPasswordsGenerationFailed,
                                               object: ApplicationPasswordUseCaseError.siteCredentialsRejected,
                                               userInfo: sessionUserInfo(for: SessionSettings.wporgCredentials)))

        // Then
        XCTAssertTrue(manager.isAuthenticated)
        XCTAssertFalse(manager.isAuthenticatedWithoutWPCom)
        XCTAssertFalse(analyticsProvider.receivedEvents.contains("account_involuntary_logout"))
    }

    /// Verifies that the selected store is reset—while keeping the user authenticated—upon receiving an unknown blog error notification.
    ///
    func test_it_resets_selected_store_and_stays_authenticated_upon_receiving_unknown_blog_error_notification() {
        // Given
        let originalAnalytics = ServiceLocator.analytics
        defer { ServiceLocator.setAnalytics(originalAnalytics) }
        let analyticsProvider = MockAnalyticsProvider()
        ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
        let sessionManager = SessionManager.testingInstance
        let manager = DefaultStoresManager(sessionManager: sessionManager,
                                           notificationCenter: MockNotificationCenter.testingInstance)
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)
        manager.updateDefaultStore(storeID: 123)
        XCTAssertEqual(sessionManager.defaultStoreID, 123)

        // When
        let error = DotcomError.unknownBlog()
        MockNotificationCenter.testingInstance.post(name: .RemoteDidReceiveUnknownBlogError, object: error, userInfo: nil)

        // Then
        XCTAssertNil(sessionManager.defaultStoreID, "Selected store should be cleared")
        XCTAssertTrue(manager.isAuthenticated, "User should remain authenticated")
        XCTAssertTrue(manager.needsDefaultStore, "Should route to the store picker")
        XCTAssertEqual(analyticsProvider.receivedEvents.last, "selected_site_reset")
        XCTAssertEqual(analyticsProvider.receivedProperties.last?["reason"] as? String, "unknown_blog")
    }

    /// Verifies that default store is reset when initialized in an unexpected state: deauthenticated state with default store set.
    ///
    func test_it_resets_default_store_when_initialized_with_deauthenticated_state_and_default_store_set() {
        // Given
        let sessionManager = SessionManager.makeForTesting(defaultSite: Site.fake().copy(siteID: 123))
        let manager = DefaultStoresManager(sessionManager: sessionManager)
        manager.initializeAfterDependenciesAreInitialized()

        // Then
        XCTAssertFalse(manager.isAuthenticated)
        XCTAssertTrue(manager.needsDefaultStore)
    }

    private func makeCookieNonceAuthenticationEndpoints(
        siteAddress: String,
        pathPrefix: String = "hidden"
    ) throws -> CookieNonceAuthenticationEndpoints {
        let siteURL = try XCTUnwrap(URL(string: siteAddress))
        return try CookieNonceAuthenticationEndpoints(
            siteURL: siteURL,
            loginEntryURL: siteURL.appendingPathComponent("\(pathPrefix)-login"),
            adminBaseURL: siteURL.appendingPathComponent("\(pathPrefix)-admin", isDirectory: true)
        )
    }

    private func makeStoresManager(
        credentials: Credentials,
        endpoints: CookieNonceAuthenticationEndpoints?
    ) -> (DefaultStoresManager, MockSessionManager) {
        let sessionManager = MockSessionManager()
        sessionManager.defaultCredentials = credentials
        sessionManager.cookieNonceAuthenticationEndpointsToReturn = endpoints
        return (DefaultStoresManager(sessionManager: sessionManager), sessionManager)
    }

    func test_synchronizeSites_when_successful_response_omits_selected_site_then_resets_selection_and_persists_connected_site_ids() {
        let originalAnalytics = ServiceLocator.analytics
        defer { ServiceLocator.setAnalytics(originalAnalytics) }
        let analyticsProvider = MockAnalyticsProvider()
        ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
        for responseSiteIDs: [Int64] in [[456], []] {
            // Given
            let (manager, state, sessionManager) = makeSiteSynchronizationTestContext()

            // When
            let onCompletion = startSiteSynchronization(manager: manager, state: state)
            onCompletion(.success(.init(containsJetpackConnectionPackageSites: false, siteIDs: responseSiteIDs)))

            // Then
            XCTAssertNil(sessionManager.defaultStoreID)
            XCTAssertEqual(PushNotificationRegistrationState(defaults: pushNotificationDefaults).connectedSiteIDs, responseSiteIDs)
            XCTAssertEqual(analyticsProvider.receivedEvents.last, "selected_site_reset")
            XCTAssertEqual(analyticsProvider.receivedProperties.last?["reason"] as? String, "missing_from_sites_sync")
        }
    }

    func test_synchronizeEntities_when_preserving_selected_site_then_keeps_selection_and_notifications_enabled() {
        // Given
        let (manager, state, sessionManager) = makeSiteSynchronizationTestContext()

        // When
        manager.synchronizeEntities(preservingSelectedSite: true, onCompletion: nil)
        guard let action = state.receivedActions.last as? AccountAction,
              case let .synchronizeSites(preservingSiteID, onCompletion) = action else {
            return XCTFail("Expected synchronizeSites action")
        }
        onCompletion(.success(.init(containsJetpackConnectionPackageSites: false, siteIDs: [456])))

        // Then
        XCTAssertEqual(preservingSiteID, 123)
        XCTAssertEqual(sessionManager.defaultStoreID, 123)
        XCTAssertEqual(Set(PushNotificationRegistrationState(defaults: pushNotificationDefaults).connectedSiteIDs ?? []), [123, 456])
    }

    func test_synchronizeSites_when_request_fails_then_preserves_selected_store_and_connected_site_ids() {
        // Given
        pushNotificationDefaults.set("123", forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs)
        let (manager, state, sessionManager) = makeSiteSynchronizationTestContext()

        // When
        let onCompletion = startSiteSynchronization(manager: manager, state: state)
        onCompletion(.failure(NSError(domain: "test", code: 1)))

        // Then
        XCTAssertEqual(sessionManager.defaultStoreID, 123)
        XCTAssertEqual(pushNotificationDefaults.string(forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs), "123")
    }

    func test_synchronizeSites_when_session_changes_before_response_then_ignores_stale_connected_site_ids() {
        // Given
        pushNotificationDefaults.set("123", forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs)
        let (manager, state, sessionManager) = makeSiteSynchronizationTestContext()

        // When
        let onCompletion = startSiteSynchronization(manager: manager, state: state)
        sessionManager.defaultCredentials = .wpcom(username: "new-user", authToken: "new-token", siteAddress: "site")
        onCompletion(.success(.init(containsJetpackConnectionPackageSites: false, siteIDs: [456])))

        // Then
        XCTAssertEqual(sessionManager.defaultStoreID, 123)
        XCTAssertEqual(pushNotificationDefaults.string(forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs), "123")
    }

    @MainActor
    func test_loadAndSynchronizeSite_when_cancelled_off_main_then_delivers_cancellation_on_the_same_thread() async throws {
        // Given
        let (manager, state, _) = makeSiteSynchronizationTestContext()
        let cancellationThreadMarker = UUID().uuidString

        // When
        let deliveredOnCancellationThread: Bool = try await waitForCompletion { completion in
            manager.dispatch(AccountAction.loadAndSynchronizeSite(siteID: 123, forcedUpdate: true, shouldSynchronize: true) { result in
                let isCancellationThread = Thread.current.threadDictionary[cancellationThreadMarker] as? Bool == true
                completion(result.failure is CancellationError && isCancellationThread)
            })
            guard let action = state.receivedActions.first as? AccountAction,
                  case let .loadAndSynchronizeSite(_, _, _, onCompletion) = action else {
                XCTFail("Expected loadAndSynchronizeSite action")
                completion(false)
                return
            }
            DispatchQueue.global().async {
                let threadDictionary = Thread.current.threadDictionary
                threadDictionary[cancellationThreadMarker] = true
                defer { threadDictionary.removeObject(forKey: cancellationThreadMarker) }
                onCompletion(.failure(CancellationError()))
            }
        }

        // Then
        XCTAssertTrue(deliveredOnCancellationThread)
    }

    func test_synchronizeSites_when_authenticated_with_site_credentials_then_bypasses_wpcom_sync() {
        // Given
        let (manager, state, _) = makeSiteSynchronizationTestContext(credentials: SessionSettings.wporgCredentials)
        let completionError = Mutex<Error?>(nil)

        // When
        manager.dispatch(AccountAction.synchronizeSites { result in
            completionError.withLock { $0 = result.failure }
        })

        // Then
        XCTAssertNotNil(completionError.withLock { $0 })
        XCTAssertTrue(state.receivedActions.isEmpty)
    }

    func test_authenticate_when_session_changes_then_clears_connected_site_ids_but_preserves_same_wpcom_session() {
        // Given
        let sessionManager = MockSessionManager()
        sessionManager.defaultCredentials = SessionSettings.wpcomCredentials
        pushNotificationDefaults.set("123", forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs)
        let manager = DefaultStoresManager(sessionManager: sessionManager,
                                           pushNotificationDefaults: pushNotificationDefaults,
                                           stateFactory: { _ in MockStoresManagerState() })

        // When
        manager.authenticate(credentials: .wpcom(username: "renamed-user", authToken: "authToken", siteAddress: "site"))

        // Then
        XCTAssertEqual(pushNotificationDefaults.string(forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs), "123")

        // When
        manager.authenticate(credentials: .wpcom(username: "other-user", authToken: "other-token", siteAddress: "site"))

        // Then
        XCTAssertNil(pushNotificationDefaults.string(forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs))

        // When
        pushNotificationDefaults.set("123", forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs)
        manager.authenticate(credentials: SessionSettings.wporgCredentials)

        // Then
        XCTAssertNil(pushNotificationDefaults.string(forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs))
    }

    // MARK: - Cached WooCommerce version

    func test_initializeAfterDependenciesAreInitialized_when_woocommerce_plugin_is_in_storage_then_caches_woocommerce_version() {
        // Given
        let siteID: Int64 = 123
        insertWooCommercePlugin(siteID: siteID, version: "10.8.1")
        let sessionManager = SessionManager.testingInstance
        sessionManager.defaultCredentials = SessionSettings.wpcomCredentials
        sessionManager.defaultStoreID = siteID
        sessionManager.cachedWooCommerceVersion = nil
        let manager = DefaultStoresManager(sessionManager: sessionManager,
                                           notificationCenter: MockNotificationCenter.testingInstance)

        // When
        manager.initializeAfterDependenciesAreInitialized()

        // Then
        XCTAssertEqual(sessionManager.cachedWooCommerceVersion, "10.8.1")
    }

    func test_initializeAfterDependenciesAreInitialized_when_woocommerce_plugin_is_not_in_storage_then_cached_woocommerce_version_is_nil() {
        // Given
        let sessionManager = SessionManager.testingInstance
        sessionManager.defaultCredentials = SessionSettings.wpcomCredentials
        sessionManager.defaultStoreID = 123
        sessionManager.cachedWooCommerceVersion = "9.9.9"
        let manager = DefaultStoresManager(sessionManager: sessionManager,
                                           notificationCenter: MockNotificationCenter.testingInstance)

        // When
        manager.initializeAfterDependenciesAreInitialized()

        // Then
        XCTAssertNil(sessionManager.cachedWooCommerceVersion)
    }

    func test_updateDefaultStore_when_switching_store_then_caches_woocommerce_version_of_new_store() {
        // Given
        let firstSiteID: Int64 = 123
        let secondSiteID: Int64 = 456
        insertWooCommercePlugin(siteID: firstSiteID, version: "10.8.1")
        insertWooCommercePlugin(siteID: secondSiteID, version: "11.1.0")
        let sessionManager = SessionManager.testingInstance
        let manager = DefaultStoresManager(sessionManager: sessionManager,
                                           notificationCenter: MockNotificationCenter.testingInstance)
        manager.authenticate(credentials: SessionSettings.wpcomCredentials)
        manager.updateDefaultStore(storeID: firstSiteID)
        XCTAssertEqual(sessionManager.cachedWooCommerceVersion, "10.8.1")

        // When
        manager.updateDefaultStore(storeID: secondSiteID)

        // Then
        XCTAssertEqual(sessionManager.cachedWooCommerceVersion, "11.1.0")
    }

    func test_updateDefaultStore_when_previous_store_system_information_sync_completes_after_switch_then_keeps_new_store_version() {
        // Given
        let firstSiteID: Int64 = 123
        let secondSiteID: Int64 = 456
        insertWooCommercePlugin(siteID: firstSiteID, version: "10.8.1")
        insertWooCommercePlugin(siteID: secondSiteID, version: "11.1.0")
        let sessionManager = SessionManager.testingInstance
        let manager = CapturingSiteSyncStoresManager(sessionManager: sessionManager,
                                                     notificationCenter: MockNotificationCenter.testingInstance)
        manager.authenticate(credentials: SessionSettings.wporgCredentials)
        manager.updateDefaultStore(storeID: firstSiteID)
        XCTAssertEqual(sessionManager.cachedWooCommerceVersion, "10.8.1")
        manager.completeSettingsSync(siteID: firstSiteID)
        waitUntil {
            manager.systemInformationCompletion(siteID: firstSiteID) != nil
        }

        // When
        manager.updateDefaultStore(storeID: secondSiteID)
        XCTAssertEqual(sessionManager.cachedWooCommerceVersion, "11.1.0")
        manager.systemInformationCompletion(siteID: firstSiteID)?(.success(SystemInformation.fake()))
        manager.orderStatusesCompletion(siteID: firstSiteID)?(.success([]))
        waitUntil {
            manager.didStartNonEssentialSync(siteID: firstSiteID)
        }

        // Then
        XCTAssertEqual(sessionManager.cachedWooCommerceVersion, "11.1.0")
    }

    // MARK: - Woo Subscriptions settings

    func test_updateDefaultStore_when_woo_subscriptions_is_active_then_synchronizes_subscription_settings_after_system_information() {
        // Given
        let siteID: Int64 = 123
        insertPlugin(siteID: siteID, plugin: "woocommerce-subscriptions/woocommerce-subscriptions.php", active: true)
        let manager = CapturingSiteSyncStoresManager(sessionManager: SessionManager.testingInstance,
                                                     notificationCenter: MockNotificationCenter.testingInstance)
        manager.authenticate(credentials: SessionSettings.wporgCredentials)

        // When
        manager.updateDefaultStore(storeID: siteID)
        manager.completeSettingsSync(siteID: siteID)
        waitUntil {
            manager.systemInformationCompletion(siteID: siteID) != nil
        }
        XCTAssertFalse(manager.didSynchronizeSubscriptionSettings(siteID: siteID))
        manager.systemInformationCompletion(siteID: siteID)?(.success(SystemInformation.fake()))
        manager.orderStatusesCompletion(siteID: siteID)?(.success([]))
        waitUntil {
            manager.didStartNonEssentialSync(siteID: siteID)
        }

        // Then
        XCTAssertTrue(manager.didSynchronizeSubscriptionSettings(siteID: siteID))
    }

    func test_updateDefaultStore_when_woo_subscriptions_is_inactive_then_does_not_synchronize_subscription_settings() {
        // Given
        let siteID: Int64 = 123
        insertPlugin(siteID: siteID, plugin: "woocommerce-subscriptions/woocommerce-subscriptions.php", active: false)
        let manager = CapturingSiteSyncStoresManager(sessionManager: SessionManager.testingInstance,
                                                     notificationCenter: MockNotificationCenter.testingInstance)
        manager.authenticate(credentials: SessionSettings.wporgCredentials)

        // When
        manager.updateDefaultStore(storeID: siteID)
        manager.completeSettingsSync(siteID: siteID)
        waitUntil {
            manager.systemInformationCompletion(siteID: siteID) != nil
        }
        manager.systemInformationCompletion(siteID: siteID)?(.success(SystemInformation.fake()))
        manager.orderStatusesCompletion(siteID: siteID)?(.success([]))
        waitUntil {
            manager.didStartNonEssentialSync(siteID: siteID)
        }

        // Then
        XCTAssertFalse(manager.didSynchronizeSubscriptionSettings(siteID: siteID))
    }

    // MARK: - Telemetry

    func test_updateDefaultStore_when_site_credentials_and_telemetry_unavailable_then_sends_telemetry() throws {
        // Given
        let siteID: Int64 = 123
        let manager = makeManagerAwaitingTelemetryInfo(credentials: SessionSettings.applicationPasswordCredentials, siteID: siteID)
        let telemetryInfoCompletion = try XCTUnwrap(manager.telemetryInfoCompletion(siteID: siteID))

        // When
        telemetryInfoCompletion(false, nil)

        // Then
        XCTAssertEqual(manager.sentTelemetrySiteIDs, [siteID])
    }

    func test_updateDefaultStore_when_telemetry_send_fails_then_saves_last_reported_time() throws {
        // Given
        let siteID: Int64 = 123
        let manager = makeManagerAwaitingTelemetryInfo(credentials: SessionSettings.applicationPasswordCredentials, siteID: siteID)
        try XCTUnwrap(manager.telemetryInfoCompletion(siteID: siteID))(false, nil)
        let sendCompletion = try XCTUnwrap(manager.telemetrySendCompletion(siteID: siteID))

        // When
        sendCompletion(.failure(NetworkError.timeout()))

        // Then
        XCTAssertEqual(manager.savedTelemetryTimeSiteIDs, [siteID])
    }

    func test_updateDefaultStore_when_telemetry_send_is_throttled_then_does_not_save_last_reported_time() throws {
        // Given
        let siteID: Int64 = 123
        let manager = makeManagerAwaitingTelemetryInfo(credentials: SessionSettings.applicationPasswordCredentials, siteID: siteID)
        try XCTUnwrap(manager.telemetryInfoCompletion(siteID: siteID))(false, nil)
        let sendCompletion = try XCTUnwrap(manager.telemetrySendCompletion(siteID: siteID))

        // When
        sendCompletion(.failure(TelemetryError.requestThrottled))

        // Then
        XCTAssertTrue(manager.savedTelemetryTimeSiteIDs.isEmpty)
    }

    func test_updateDefaultStore_when_wpcom_credentials_and_telemetry_unavailable_then_does_not_send_telemetry() throws {
        // Given
        let siteID: Int64 = 123
        let manager = makeManagerAwaitingTelemetryInfo(credentials: SessionSettings.wpcomCredentials, siteID: siteID)
        let telemetryInfoCompletion = try XCTUnwrap(manager.telemetryInfoCompletion(siteID: siteID))

        // When
        telemetryInfoCompletion(false, nil)

        // Then
        XCTAssertTrue(manager.sentTelemetrySiteIDs.isEmpty)
    }
}

private extension StoresManagerTests {
    func makeManagerAwaitingTelemetryInfo(credentials: Credentials, siteID: Int64) -> CapturingSiteSyncStoresManager {
        let manager = CapturingSiteSyncStoresManager(sessionManager: SessionManager.testingInstance,
                                                     notificationCenter: MockNotificationCenter.testingInstance)
        manager.authenticate(credentials: credentials)
        manager.updateDefaultStore(storeID: siteID)
        manager.completeSettingsSync(siteID: siteID)
        waitUntil {
            manager.systemInformationCompletion(siteID: siteID) != nil
        }
        manager.systemInformationCompletion(siteID: siteID)?(.success(SystemInformation.fake()))
        manager.orderStatusesCompletion(siteID: siteID)?(.success([]))
        waitUntil {
            manager.telemetryInfoCompletion(siteID: siteID) != nil
        }
        return manager
    }

    func sessionUserInfo(for credentials: Credentials) -> [AnyHashable: Any] {
        [ApplicationPasswordGenerationUserInfoKey.siteAddress: credentials.siteAddress,
         ApplicationPasswordGenerationUserInfoKey.username: credentials.username]
    }

    func makeSiteSynchronizationTestContext(credentials: Credentials = SessionSettings.wpcomCredentials)
        -> (DefaultStoresManager, MockStoresManagerState, MockSessionManager) {
        let state = MockStoresManagerState()
        let sessionManager = MockSessionManager()
        sessionManager.defaultCredentials = credentials
        sessionManager.defaultStoreID = 123
        let manager = DefaultStoresManager(sessionManager: sessionManager,
                                           pushNotificationDefaults: pushNotificationDefaults,
                                           stateFactory: { _ in state })
        return (manager, state, sessionManager)
    }

    func insertWooCommercePlugin(siteID: Int64, version: String) {
        insertPlugin(siteID: siteID, plugin: "woocommerce/woocommerce.php", version: version, active: true)
    }

    func insertPlugin(siteID: Int64, plugin: String, version: String = "", active: Bool) {
        let plugin = SystemPlugin.fake().copy(siteID: siteID,
                                              plugin: plugin,
                                              version: version,
                                              active: active)
        waitFor { promise in
            ServiceLocator.storageManager.performAndSave({ storage in
                storage.insertNewObject(ofType: StorageSystemPlugin.self).update(with: plugin)
            }, completion: { promise(()) }, on: .main)
        }
    }

    func startSiteSynchronization(manager: DefaultStoresManager,
                                  state: MockStoresManagerState) -> (Result<SiteSynchronizationResult, Error>) -> Void {
        manager.dispatch(AccountAction.synchronizeSites { _ in })
        guard let action = state.receivedActions.first as? AccountAction,
              case let .synchronizeSites(_, onCompletion) = action else {
            XCTFail("Expected synchronizeSites action")
            return { _ in }
        }
        return onCompletion
    }
}


// MARK: - StoresManager: Testing Methods
//
extension DefaultStoresManager {

    /// Returns a StoresManager instance with testing Keychain/UserDefaults
    ///
    static var testingInstance: DefaultStoresManager {
        return DefaultStoresManager(sessionManager: SessionManager.testingInstance,
                                    notificationCenter: MockNotificationCenter.testingInstance)
    }
}

final class MockAuthenticationManager: AuthenticationManager {
    private(set) var authenticationUIInvoked: Bool = false

    @MainActor
    override func authenticationUI() -> UIViewController {
        authenticationUIInvoked = true
        return UIViewController()
    }
}

private final class MockGRDBManagerProvider: GRDBManagerProviding {
    private let grdbManager: GRDBManagerProtocol?
    private(set) var initializedGRDBManagerReadCount = 0

    init(grdbManager: GRDBManagerProtocol?) {
        self.grdbManager = grdbManager
    }

    var initializedGRDBManager: GRDBManagerProtocol? {
        initializedGRDBManagerReadCount += 1
        return grdbManager
    }
}

private final class MockGRDBManager: GRDBManagerProtocol {
    private let onReset: @Sendable () -> Void

    var databaseConnection: GRDBDatabaseConnection {
        fatalError("MockGRDBManager.databaseConnection should not be accessed by these tests.")
    }

    init(onReset: @escaping @Sendable () -> Void) {
        self.onReset = onReset
    }

    func reset() throws {
        onReset()
    }
}

private final class DeferredSiteAPIStoresManager: DefaultStoresManager {
    private var siteAPICompletion: ((Result<SiteAPI, Error>) -> Void)?

    override func dispatch(_ action: Action) {
        guard let action = action as? SettingAction,
              case let .retrieveSiteAPI(_, _, completion) = action else {
            return
        }
        siteAPICompletion = completion
    }

    func completeSiteAPI(with result: Result<SiteAPI, Error>) {
        siteAPICompletion?(result)
    }
}

/// Captures the default site restoration actions so tests can complete them after the selected store changes.
///
private final class CapturingSiteRestoreStoresManager: DefaultStoresManager {
    private var siteLoadCompletions: [Int64: [(Result<SiteLoadResult, Error>) -> Void]] = [:]
    private var siteAPICompletions: [Int64: [(Result<SiteAPI, Error>) -> Void]] = [:]

    override func dispatch(_ action: Action) {
        switch action {
        case let action as AccountAction:
            if case let .loadAndSynchronizeSite(siteID, _, _, completion) = action {
                siteLoadCompletions[siteID, default: []].append(completion)
            }
        case let action as SettingAction:
            if case let .retrieveSiteAPI(siteID, _, completion) = action {
                siteAPICompletions[siteID, default: []].append(completion)
            }
        default:
            break
        }
    }

    func completeSiteLoad(with site: Yosemite.Site) {
        siteLoadCompletions[site.siteID]?.forEach { $0(.success((site: site, synchronizationResult: nil))) }
    }

    func completeSiteAPI(with siteAPI: SiteAPI) {
        siteAPICompletions[siteAPI.siteID]?.forEach { $0(.success(siteAPI)) }
    }
}

/// Captures the site synchronization actions dispatched by `DefaultStoresManager` so tests can complete them in any order.
///
private final class CapturingSiteSyncStoresManager: DefaultStoresManager {
    private var generalSettingsCompletions: [Int64: (Error?) -> Void] = [:]
    private var productSettingsCompletions: [Int64: (Error?) -> Void] = [:]
    private var orderStatusesCompletions: [Int64: (Result<[Yosemite.OrderStatus], Error>) -> Void] = [:]
    private var systemInformationCompletions: [Int64: (Result<SystemInformation, Error>) -> Void] = [:]
    private var paymentGatewaySyncSiteIDs: Set<Int64> = []
    private var subscriptionSettingsSyncSiteIDs: Set<Int64> = []
    private var telemetryInfoCompletions: [Int64: (Bool, Date?) -> Void] = [:]
    private(set) var sentTelemetrySiteIDs: Set<Int64> = []
    private var telemetrySendCompletions: [Int64: (Result<Void, Error>) -> Void] = [:]
    private(set) var savedTelemetryTimeSiteIDs: Set<Int64> = []

    override func dispatch(_ action: Action) {
        switch action {
        case let action as AppSettingsAction:
            if case let .getTelemetryInfo(siteID, onCompletion) = action {
                telemetryInfoCompletions[siteID] = onCompletion
            } else if case let .setTelemetryLastReportedTime(siteID, _) = action {
                savedTelemetryTimeSiteIDs.insert(siteID)
            }
        case let action as TelemetryAction:
            if case let .sendTelemetry(siteID, _, _, _, onCompletion) = action {
                sentTelemetrySiteIDs.insert(siteID)
                telemetrySendCompletions[siteID] = onCompletion
            }
        case let action as AccountAction:
            if case let .synchronizeSitePlan(_, onCompletion) = action {
                MainActor.assumeIsolated { onCompletion(.success(())) }
            }
        case let action as SettingAction:
            switch action {
            case let .synchronizeGeneralSiteSettings(siteID, onCompletion):
                generalSettingsCompletions[siteID] = onCompletion
            case let .synchronizeProductSiteSettings(siteID, onCompletion):
                productSettingsCompletions[siteID] = onCompletion
            case let .synchronizeSubscriptionSiteSettings(siteID, _):
                subscriptionSettingsSyncSiteIDs.insert(siteID)
            default:
                break
            }
        case let action as OrderStatusAction:
            if case let .retrieveOrderStatuses(siteID, onCompletion) = action {
                orderStatusesCompletions[siteID] = onCompletion
            }
        case let action as SystemStatusAction:
            if case let .synchronizeSystemInformation(siteID, onCompletion) = action {
                systemInformationCompletions[siteID] = onCompletion
            }
        case let action as PaymentGatewayAction:
            if case let .synchronizePaymentGateways(siteID, _) = action {
                paymentGatewaySyncSiteIDs.insert(siteID)
            }
        default:
            break
        }
    }

    func completeSettingsSync(siteID: Int64) {
        generalSettingsCompletions[siteID]?(nil)
        productSettingsCompletions[siteID]?(nil)
    }

    func systemInformationCompletion(siteID: Int64) -> ((Result<SystemInformation, Error>) -> Void)? {
        systemInformationCompletions[siteID]
    }

    func orderStatusesCompletion(siteID: Int64) -> ((Result<[Yosemite.OrderStatus], Error>) -> Void)? {
        orderStatusesCompletions[siteID]
    }

    func didStartNonEssentialSync(siteID: Int64) -> Bool {
        paymentGatewaySyncSiteIDs.contains(siteID)
    }

    func didSynchronizeSubscriptionSettings(siteID: Int64) -> Bool {
        subscriptionSettingsSyncSiteIDs.contains(siteID)
    }

    func telemetryInfoCompletion(siteID: Int64) -> ((Bool, Date?) -> Void)? {
        telemetryInfoCompletions[siteID]
    }

    func telemetrySendCompletion(siteID: Int64) -> ((Result<Void, Error>) -> Void)? {
        telemetrySendCompletions[siteID]
    }
}

final class MockSessionManager: SessionManagerProtocol {

    private(set) var deleteApplicationPasswordInvoked: Bool = false
    private(set) var deleteApplicationPasswordLocally = false

    var defaultAccount: Yosemite.Account? = nil

    var defaultAccountID: Int64? = nil

    var defaultSite: Yosemite.Site? = nil

    let site = PassthroughSubject<Yosemite.Site?, Never>()

    var defaultSitePublisher: AnyPublisher<Yosemite.Site?, Never> {
        site.eraseToAnyPublisher()
    }

    var defaultStoreID: Int64? = nil

    var defaultStoreUUID: String? = nil

    var defaultStoreURL: String? = nil

    var defaultRoles: [Yosemite.User.Role] = []

    let storeID = PassthroughSubject<Int64?, Never>()

    var defaultStoreIDPublisher: AnyPublisher<Int64?, Never> {
        storeID.eraseToAnyPublisher()
    }

    var anonymousUserID: String? = nil

    var cachedWooCommerceVersion: String? = nil

    var defaultCredentials: Yosemite.Credentials? = nil

    var cookieNonceAuthenticationEndpointsToReturn: Yosemite.CookieNonceAuthenticationEndpoints?
    private(set) var cookieNonceAuthenticationEndpointCredentials: Yosemite.Credentials?

    func cookieNonceAuthenticationEndpoints(for credentials: Credentials) -> CookieNonceAuthenticationEndpoints? {
        cookieNonceAuthenticationEndpointCredentials = credentials
        return cookieNonceAuthenticationEndpointsToReturn
    }

    func resetCookieNonceAuthenticationEndpointCredentials() {
        cookieNonceAuthenticationEndpointCredentials = nil
    }

    func saveCookieNonceAuthenticationEndpoints(_ endpoints: CookieNonceAuthenticationEndpoints,
                                                for credentials: Credentials) { }

    func removeCookieNonceAuthenticationEndpoints(for credentials: Credentials) { }

    func reset() {
        // Do nothing
    }

    func deleteApplicationPassword(using credentials: Credentials?,
                                   cookieNonceAuthenticationEndpoints: CookieNonceAuthenticationEndpoints?,
                                   locally: Bool) {
        deleteApplicationPasswordInvoked = true
        deleteApplicationPasswordLocally = locally
    }
}

private class MockNotificationCenter: NotificationCenter, @unchecked Sendable {
    static var testingInstance = MockNotificationCenter()

    private(set) var generationFailureObserver: (@Sendable (Notification) -> Void)?

    override func addObserver(forName name: NSNotification.Name?,
                              object obj: Any?,
                              queue: OperationQueue?,
                              using block: @escaping @Sendable (Notification) -> Void) -> NSObjectProtocol {
        if name == .ApplicationPasswordsGenerationFailed {
            generationFailureObserver = block
        }
        return super.addObserver(forName: name, object: obj, queue: queue, using: block)
    }
}

private final class MockStoresManagerState: StoresManagerState {
    private(set) var receivedActions: [Action] = []

    func willLeave() { }

    func didEnter() { }

    func onAction(_ action: Action) {
        receivedActions.append(action)
    }
}

private final class MockAuthenticatedStoresManagerState: AuthenticatedState {
    private(set) var receivedActions: [Action] = []

    init(credentials: Credentials, sessionManager: SessionManagerProtocol) {
        super.init(
            credentials: credentials,
            sessionManager: sessionManager,
            networkFactory: { _, _, _, _ in
                AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil)
            }
        )
    }

    override func onAction(_ action: Action) {
        receivedActions.append(action)
    }
}

private struct FailingFeatureFlagRemote: FeatureFlagRemoteProtocol {
    func loadAllFeatureFlags() async throws -> [Networking.RemoteFeatureFlag: Bool] {
        throw URLError(.notConnectedToInternet)
    }

    func loadFeatureFlagValues() async throws -> [String: Bool] {
        throw URLError(.notConnectedToInternet)
    }
}
