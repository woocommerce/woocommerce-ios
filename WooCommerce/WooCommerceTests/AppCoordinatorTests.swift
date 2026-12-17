import Experiments
import TestKit
import Synchronization
@testable import PointOfSale
import WordPressAuthenticator
import XCTest
import YosemiteTestHelpers
@testable import WooCommerce
import Yosemite
import protocol Storage.StorageManagerType
import protocol WooFoundation.Analytics
import protocol WooFoundationCore.CrashLogger
import enum WooFoundationCore.SeverityLevel

final class AppCoordinatorTests: XCTestCase {
    private var sessionManager: SessionManager!
    private var stores: MockStoresManager!
    private var storageManager: MockStorageManager!
    private var authenticationManager: AuthenticationManager!
    private var coordinator: AppCoordinator?
    private var posCleanupDefaults: UserDefaults!
    private let posCleanupDefaultsSuiteName = "AppCoordinatorTests.posCleanup.\(UUID().uuidString)"

    private let window = UIWindow(frame: UIScreen.main.bounds)

    @MainActor
    override func setUp() async throws {
        try await super.setUp()

        window.makeKeyAndVisible()

        sessionManager = .makeForTesting(authenticated: false)
        stores = MockStoresManager(sessionManager: sessionManager)
        storageManager = MockStorageManager()
        authenticationManager = AuthenticationManager()
        authenticationManager.initialize()
        posCleanupDefaults = UserDefaults(suiteName: posCleanupDefaultsSuiteName)
        posCleanupDefaults.removePersistentDomain(forName: posCleanupDefaultsSuiteName)
    }

    override func tearDown() {
        posCleanupDefaults.removePersistentDomain(forName: posCleanupDefaultsSuiteName)
        posCleanupDefaults = nil
        authenticationManager = nil
        sessionManager.defaultStoreID = nil
        stores = nil
        storageManager = nil
        sessionManager = nil

        // If not resetting the window, `AsyncDictionaryTests.testAsyncUpdatesWhereTheFirstOperationFinishesLast` fails.
        window.resignKey()
        window.rootViewController = nil

        super.tearDown()
    }

    @MainActor
    func test_starting_logged_out_ui_when_data_available_then_cleans_pos_state_without_deauthenticating() async {
        // Given
        let session = MockSessionManager()
        let stores = MockStoresManager(sessionManager: session)
        let key = POSLockStateKey.key(for: 123)
        posCleanupDefaults.set(true, forKey: key)
        let deleted = expectation(description: "Background PIN deletion")
        let cleanup = POSRolesStartupCleanup(deletePINs: { shouldClear in
            if shouldClear() { deleted.fulfill() }
        })
        let appCoordinator = makeCoordinator(stores: stores,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true),
                                             startupPOSCleanup: cleanup)
        stores.initializeAfterDependenciesAreInitialized()
        XCTAssertTrue(posCleanupDefaults.bool(forKey: key))

        // When
        appCoordinator.start()
        session.storeID.send(nil)

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: LoginNavigationController.self)
        XCTAssertFalse(posCleanupDefaults.bool(forKey: key))
        XCTAssertFalse(stores.isAuthenticated)
        XCTAssertTrue(stores.needsDefaultStore)
        XCTAssertFalse(session.deleteApplicationPasswordInvoked)
        await fulfillment(of: [deleted], timeout: 5)
        withExtendedLifetime(appCoordinator) {}
    }

    @MainActor
    func test_starting_logged_out_ui_when_protected_data_unavailable_then_preserves_pos_state() {
        // Given
        let key = POSLockStateKey.key(for: 123)
        posCleanupDefaults.set(true, forKey: key)
        POSLockSettings(siteID: 123, userDefaults: posCleanupDefaults).update { $0.inactivityTimeout = .never }
        let cleanup = POSRolesStartupCleanup(deletePINs: { _ in XCTFail("Unavailable data must not authorize deletion") })
        let appCoordinator = makeCoordinator(startupPOSCleanup: cleanup, protectedDataAvailableProvider: { false })

        // When
        appCoordinator.start()

        // Then
        XCTAssertTrue(posCleanupDefaults.bool(forKey: key))
        XCTAssertEqual(POSLockSettings(siteID: 123, userDefaults: posCleanupDefaults).preferences.inactivityTimeout, .never)
    }

    @MainActor
    func test_starting_logged_out_ui_when_saved_login_becomes_readable_then_preserves_pos_state() {
        // Given an authentication state created before saved credentials were readable
        XCTAssertFalse(stores.isAuthenticated)
        let key = POSLockStateKey.key(for: 123)
        posCleanupDefaults.set(true, forKey: key)
        let cleanup = POSRolesStartupCleanup(deletePINs: { _ in XCTFail("Saved credentials must prevent deletion") })
        var protectedDataAvailable = false
        let appCoordinator = makeCoordinator(startupPOSCleanup: cleanup, protectedDataAvailableProvider: { protectedDataAvailable })

        // When the device unlocks before the coordinator selects the login UI
        sessionManager.defaultCredentials = SessionSettings.wpcomCredentials
        protectedDataAvailable = true
        appCoordinator.start()

        // Then the stale signed-out state does not authorize cleanup
        XCTAssertFalse(stores.isAuthenticated)
        XCTAssertNotNil(sessionManager.defaultCredentials)
        XCTAssertTrue(posCleanupDefaults.bool(forKey: key))
    }

    @MainActor
    func test_starting_authenticated_ui_without_selected_store_then_preserves_pos_state() {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        let key = POSLockStateKey.key(for: 123)
        posCleanupDefaults.set(true, forKey: key)
        let cleanup = POSRolesStartupCleanup(deletePINs: { _ in XCTFail("Authenticated startup must not clear PINs") })
        let appCoordinator = makeCoordinator(startupPOSCleanup: cleanup)

        // When
        appCoordinator.start()

        // Then
        XCTAssertTrue(stores.isAuthenticated)
        XCTAssertTrue(posCleanupDefaults.bool(forKey: key))
    }

    @MainActor
    func test_sign_in_when_startup_cleanup_queued_then_cancels_pin_deletion_and_preserves_new_settings() async {
        // Given
        let entered = expectation(description: "Queued deletion")
        let finished = expectation(description: "Skipped deletion")
        let proceed = DispatchSemaphore(value: 0)
        defer { proceed.signal() }
        let shouldDelete = Mutex<Bool?>(nil)
        let cleanup = POSRolesStartupCleanup(deletePINs: { shouldClear in
            entered.fulfill()
            _ = proceed.wait(timeout: .now() + 5)
            shouldDelete.withLock { $0 = shouldClear() }
            finished.fulfill()
        })
        let appCoordinator = makeCoordinator(startupPOSCleanup: cleanup)
        appCoordinator.start()
        await fulfillment(of: [entered], timeout: 5)

        // When
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        let key = POSLockStateKey.key(for: 123)
        posCleanupDefaults.set(true, forKey: key)
        POSLockSettings(siteID: 123, userDefaults: posCleanupDefaults).update { $0.inactivityTimeout = .never }
        proceed.signal()
        await fulfillment(of: [finished], timeout: 5)
        withExtendedLifetime(appCoordinator) {}

        // Then
        XCTAssertEqual(shouldDelete.withLock { $0 }, false)
        XCTAssertTrue(stores.isAuthenticated)
        XCTAssertTrue(posCleanupDefaults.bool(forKey: key))
        XCTAssertEqual(POSLockSettings(siteID: 123, userDefaults: posCleanupDefaults).preferences.inactivityTimeout, .never)
    }

    @MainActor
    func test_starting_logged_out_ui_again_then_does_not_repeat_startup_cleanup() async {
        // Given
        let deleted = expectation(description: "One background deletion")
        deleted.assertForOverFulfill = true
        let cleanup = POSRolesStartupCleanup(deletePINs: { shouldClear in
            if shouldClear() { deleted.fulfill() }
        })
        let appCoordinator = makeCoordinator(startupPOSCleanup: cleanup)
        appCoordinator.start()
        await fulfillment(of: [deleted], timeout: 5)
        let key = POSLockStateKey.key(for: 123)
        posCleanupDefaults.set(true, forKey: key)

        // When
        appCoordinator.start()

        // Then the repeated UI decision does not wipe later settings
        XCTAssertTrue(posCleanupDefaults.bool(forKey: key))
    }

    @MainActor
    func test_releasing_coordinator_when_startup_cleanup_queued_then_cancels_pin_deletion() async {
        // Given
        let entered = expectation(description: "Queued deletion")
        let finished = expectation(description: "Skipped deletion")
        let proceed = DispatchSemaphore(value: 0)
        defer { proceed.signal() }
        let shouldDelete = Mutex<Bool?>(nil)
        let cleanup = POSRolesStartupCleanup(deletePINs: { shouldClear in
            entered.fulfill()
            _ = proceed.wait(timeout: .now() + 5)
            shouldDelete.withLock { $0 = shouldClear() }
            finished.fulfill()
        })
        var appCoordinator: AppCoordinator? = makeCoordinator(startupPOSCleanup: cleanup)
        appCoordinator?.start()
        await fulfillment(of: [entered], timeout: 5)

        // When
        appCoordinator = nil
        proceed.signal()
        await fulfillment(of: [finished], timeout: 5)

        // Then
        XCTAssertEqual(shouldDelete.withLock { $0 }, false)
    }

    @MainActor
    func test_starting_app_logged_out_presents_authentication() throws {
        // Given
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true))

        // When
        appCoordinator.start()

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: LoginNavigationController.self)
    }

    @MainActor
    func test_starting_app_logged_in_without_selected_site_presents_store_picker_if_there_are_connected_stores() throws {
        // Given
        // Authenticates the app without selecting a site, so that the store picker is shown.
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        sessionManager.defaultStoreID = nil

        let site = Site.fake().copy(siteID: 123, isWooCommerceActive: true)
        storageManager.insertSampleSite(readOnlySite: site)
        let appCoordinator = makeCoordinator(window: window, stores: stores, authenticationManager: authenticationManager)

        // When
        appCoordinator.start()

        // Then
        let storePickerNavigationController = try XCTUnwrap(window.rootViewController?.presentedViewController as? UINavigationController)
        assertThat(storePickerNavigationController.topViewController, isAnInstanceOf: StorePickerViewController.self)
    }

    @MainActor
    func test_starting_app_logged_in_without_selected_site_presents_store_picker_if_there_are_no_connected_stores() throws {
        // Given
        // Authenticates the app without selecting a site, so that the store picker is shown.
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        sessionManager.defaultStoreID = nil

        let site = Site.fake().copy(siteID: 123, isWooCommerceActive: false)
        storageManager.insertSampleSite(readOnlySite: site)
        let appCoordinator = makeCoordinator(window: window, stores: stores, authenticationManager: authenticationManager)

        // When
        appCoordinator.start()

        // Then
        let storePickerNavigationController = try XCTUnwrap(window.rootViewController?.presentedViewController as? UINavigationController)
        assertThat(storePickerNavigationController.topViewController, isAnInstanceOf: StorePickerViewController.self)
    }

    @MainActor
    func test_starting_app_logged_in_with_wporg_credentials_but_no_selected_site_shows_prologue_screen() {
        // Given
        // Authenticates the app without selecting a site, so that the prologue screen is shown.
        stores.authenticate(credentials: SessionSettings.wporgCredentials)
        sessionManager.defaultStoreID = nil

        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true))

        // When
        appCoordinator.start()

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: LoginNavigationController.self)
    }

    @MainActor
    func test_starting_app_logged_in_with_applicationPassword_credentials_but_no_selected_site_shows_prologue_screen() {
        // Given
        // Authenticates the app without selecting a site, so that the prologue screen is shown.
        stores.authenticate(credentials: SessionSettings.applicationPasswordCredentials)
        sessionManager.defaultStoreID = nil

        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true))

        // When
        appCoordinator.start()

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: LoginNavigationController.self)
    }

    @MainActor
    func test_starting_app_logged_in_without_selected_site_presents_account_mismatched_if_there_is_no_store_matching_the_error_site_address() throws {
        // Given
        // Authenticates the app without selecting a site, so that the store picker is shown.
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        sessionManager.defaultStoreID = nil

        let site = Site.fake().copy(siteID: 123, url: "https://abc.com", isWooCommerceActive: true)
        storageManager.insertSampleSite(readOnlySite: site)

        let settings = MockLoggedOutAppSettings(errorLoginSiteAddress: "https://test.com")
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             loggedOutAppSettings: settings)

        // When
        appCoordinator.start()

        // Then
        let loginNavigationController = try XCTUnwrap(window.rootViewController as? LoginNavigationController)
        waitUntil {
            // it takes some time for `show()` to insert the controller to the stack
            // so we have to wait a bit
            loginNavigationController.viewControllers.count > 1
        }
        XCTAssertTrue(loginNavigationController.topViewController is ULAccountMismatchViewController)
    }

    @MainActor
    func test_starting_app_logged_in_without_selected_site_presents_error_if_the_error_site_address_does_not_have_woo() throws {
        // Given
        // Authenticates the app without selecting a site, so that the store picker is shown.
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        sessionManager.defaultStoreID = nil

        let siteURL = "https://test.com"
        let site = Site.fake().copy(siteID: 123, url: siteURL, isWooCommerceActive: false)
        storageManager.insertSampleSite(readOnlySite: site)

        let settings = MockLoggedOutAppSettings(errorLoginSiteAddress: siteURL)
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             loggedOutAppSettings: settings)

        // When
        appCoordinator.start()

        // Then
        let loginNavigationController = try XCTUnwrap(window.rootViewController as? LoginNavigationController)
        waitUntil {
            // it takes some time for `show()` to insert the controller to the stack
            // so we have to wait a bit
            loginNavigationController.viewControllers.count > 1
        }
        XCTAssertTrue(loginNavigationController.topViewController is ULErrorViewController)
    }

    @MainActor
    func test_starting_app_logged_in_with_selected_site_stays_on_tabbar() throws {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            guard case let AppSettingsAction.loadEligibilityErrorInfo(completion) = action else {
                return
            }
            // any failure except `.insufficientRole` will be treated as having an eligible status.
            completion(.failure(SampleError.first))
        }
        sessionManager.defaultStoreID = 134
        let appCoordinator = makeCoordinator(window: window, stores: stores, authenticationManager: authenticationManager)

        // When
        appCoordinator.start()

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: MainTabBarController.self)
    }

    @MainActor
    func test_resetting_selected_site_while_on_tabbar_presents_store_picker() throws {
        // Given
        // App is logged in with a selected site, so the root is the main tab bar.
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            guard case let AppSettingsAction.loadEligibilityErrorInfo(completion) = action else {
                return
            }
            // any failure except `.insufficientRole` will be treated as having an eligible status.
            completion(.failure(SampleError.first))
        }
        let site = Site.fake().copy(siteID: 134, isWooCommerceActive: true)
        storageManager.insertSampleSite(readOnlySite: site)
        sessionManager.defaultStoreID = 134
        let appCoordinator = makeCoordinator(window: window, stores: stores, authenticationManager: authenticationManager)
        appCoordinator.start()
        assertThat(window.rootViewController, isAnInstanceOf: MainTabBarController.self)

        // When
        // The selected site is reset while the app is running, e.g. after an `unknown_blog` response.
        sessionManager.defaultStoreID = nil

        // Then
        // The store picker is presented and the user stays logged in (not deauthenticated).
        let storePickerNavigationController = try XCTUnwrap(window.rootViewController?.presentedViewController as? UINavigationController)
        assertThat(storePickerNavigationController.topViewController, isAnInstanceOf: StorePickerViewController.self)
    }

    @MainActor
    func test_starting_app_logged_in_with_wporg_credentials_and_selected_site_stays_on_tabbar() throws {
        // Given
        stores.authenticate(credentials: SessionSettings.wporgCredentials)
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            guard case let AppSettingsAction.loadEligibilityErrorInfo(completion) = action else {
                return
            }
            // any failure except `.insufficientRole` will be treated as having an eligible status.
            completion(.failure(SampleError.first))
        }
        sessionManager.defaultStoreID = WooConstants.placeholderStoreID
        let appCoordinator = makeCoordinator(window: window, stores: stores, authenticationManager: authenticationManager)

        // When
        appCoordinator.start()

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: MainTabBarController.self)
    }

    @MainActor
    func test_starting_app_logged_in_with_application_password_credentials_and_selected_site_stays_on_tabbar() throws {
        // Given
        stores.authenticate(credentials: SessionSettings.applicationPasswordCredentials)
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            guard case let AppSettingsAction.loadEligibilityErrorInfo(completion) = action else {
                return
            }
            // any failure except `.insufficientRole` will be treated as having an eligible status.
            completion(.failure(SampleError.first))
        }
        sessionManager.defaultStoreID = WooConstants.placeholderStoreID
        let appCoordinator = makeCoordinator(window: window, stores: stores, authenticationManager: authenticationManager)

        // When
        appCoordinator.start()

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: MainTabBarController.self)
    }

    @MainActor
    func test_starting_app_logged_in_with_selected_site_and_ineligible_status_presents_role_error() throws {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            guard case let AppSettingsAction.loadEligibilityErrorInfo(completion) = action else {
                return
            }
            // returning an error info means that it will be treated as ineligible.
            let errorInfo = StorageEligibilityErrorInfo(name: "John Doe", roles: ["author", "editor"])
            completion(.success(errorInfo))
        }
        sessionManager.defaultStoreID = 134
        let useCase = RoleEligibilityUseCase(stores: stores)
        let appCoordinator = makeCoordinator(window: window, stores: stores, authenticationManager: authenticationManager, roleEligibilityUseCase: useCase)

        // When
        appCoordinator.start()

        // Then
        guard let navigationController = window.rootViewController as? UINavigationController else {
            XCTFail()
            return
        }
        assertThat(navigationController.visibleViewController, isAnInstanceOf: RoleErrorViewController.self)
    }

    @MainActor
    func test_starting_app_logged_in_then_logging_out_presents_authentication() throws {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        sessionManager.defaultStoreID = 134
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true))

        // When
        appCoordinator.start()
        stores.deauthenticate()

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: LoginNavigationController.self)
    }

    @MainActor
    func test_logging_out_when_QR_login_is_showing_then_keeps_the_login_UI() throws {
        // Given
        let mockAuthentication = MockAuthentication()
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: mockAuthentication,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true))
        appCoordinator.start()
        let loginUI = try XCTUnwrap(window.rootViewController)
        mockAuthentication.isShowingQRLogin = true

        // When
        stores.authenticate(credentials: SessionSettings.applicationPasswordCredentials)
        stores.deauthenticate()

        // Then
        XCTAssertTrue(window.rootViewController === loginUI)
    }

    @MainActor
    func test_logging_out_when_QR_login_is_not_showing_then_replaces_the_login_UI() throws {
        // Given
        let mockAuthentication = MockAuthentication()
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: mockAuthentication,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true))
        appCoordinator.start()
        let loginUI = try XCTUnwrap(window.rootViewController)

        // When
        stores.authenticate(credentials: SessionSettings.applicationPasswordCredentials)
        stores.deauthenticate()

        // Then
        XCTAssertFalse(window.rootViewController === loginUI)
    }

    // MARK: - Age verification timing

    @MainActor
    func test_age_verification_when_app_is_active_then_runs_on_session_start() {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stubEligibleRoleCheck()
        sessionManager.defaultStoreID = 134
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(decision: .allow, result: .ineligibleForAgeFeatures)
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator,
                                             applicationStateProvider: { .active })

        // When
        appCoordinator.start()

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: MainTabBarController.self)
        XCTAssertEqual(ageRangeVerificationCoordinator.triggers, [.sessionStart])
    }

    @MainActor
    func test_age_verification_when_app_is_not_active_then_waits_until_the_app_becomes_active() {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stubEligibleRoleCheck()
        sessionManager.defaultStoreID = 134
        let notificationCenter = NotificationCenter()
        var applicationState = UIApplication.State.background
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(decision: .allow, result: .ineligibleForAgeFeatures)
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator,
                                             notificationCenter: notificationCenter,
                                             applicationStateProvider: { applicationState })

        // When
        appCoordinator.start()

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: MainTabBarController.self)
        XCTAssertTrue(ageRangeVerificationCoordinator.triggers.isEmpty)

        // When
        applicationState = .active
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        // Then
        waitUntil { ageRangeVerificationCoordinator.triggers == [.sessionStart] }
    }

    @MainActor
    func test_deferred_age_verification_when_logged_out_before_the_app_becomes_active_then_is_skipped() {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stubEligibleRoleCheck()
        sessionManager.defaultStoreID = 134
        let notificationCenter = NotificationCenter()
        var applicationState = UIApplication.State.background
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(decision: .allow, result: .ineligibleForAgeFeatures)
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true),
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator,
                                             notificationCenter: notificationCenter,
                                             applicationStateProvider: { applicationState })

        // When
        appCoordinator.start()
        stores.deauthenticate()
        applicationState = .active
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: LoginNavigationController.self)
        XCTAssertTrue(ageRangeVerificationCoordinator.triggers.isEmpty)
    }

    @MainActor
    func test_age_verification_when_deferred_twice_before_the_app_becomes_active_then_runs_once() {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stubEligibleRoleCheck()
        sessionManager.defaultStoreID = 134
        let notificationCenter = NotificationCenter()
        var applicationState = UIApplication.State.background
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(decision: .allow, result: .ineligibleForAgeFeatures)
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator,
                                             notificationCenter: notificationCenter,
                                             applicationStateProvider: { applicationState })

        // When: a store switch while backgrounded starts a second session.
        appCoordinator.start()
        sessionManager.defaultStoreID = nil
        sessionManager.defaultStoreID = 135
        XCTAssertTrue(ageRangeVerificationCoordinator.triggers.isEmpty)
        applicationState = .active
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        // Then
        XCTAssertEqual(ageRangeVerificationCoordinator.triggers, [.sessionStart])
    }

    @MainActor
    func test_consent_response_listener_when_app_is_active_then_starts_on_launch() {
        // Given
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(decision: .allow, result: .ineligibleForAgeFeatures)
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator,
                                             applicationStateProvider: { .active })

        // When
        appCoordinator.start()

        // Then
        XCTAssertTrue(ageRangeVerificationCoordinator.isObservingConsentResponses)
    }

    @MainActor
    func test_consent_response_listener_when_app_is_not_active_then_starts_once_the_app_becomes_active() {
        // Given
        let notificationCenter = NotificationCenter()
        var applicationState = UIApplication.State.background
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(decision: .allow, result: .ineligibleForAgeFeatures)
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator,
                                             notificationCenter: notificationCenter,
                                             applicationStateProvider: { applicationState })

        // When
        appCoordinator.start()

        // Then
        XCTAssertFalse(ageRangeVerificationCoordinator.isObservingConsentResponses)

        // When
        applicationState = .active
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        // Then
        XCTAssertTrue(ageRangeVerificationCoordinator.isObservingConsentResponses)
    }

    // MARK: - Age verification walls

    @MainActor
    func test_contact_support_on_consent_blocker_presents_help_and_support_and_keeps_the_wall() throws {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stubEligibleRoleCheck()
        sessionManager.defaultStoreID = 134
        let mockAuthentication = MockAuthentication()
        let analytics = MockAnalyticsProvider()
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(
            decision: .restrictConsentRequired,
            result: .eligible(significantAppChangeApprovalRequired: true, isMinor: true)
        )
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: mockAuthentication,
                                             analytics: WooAnalytics(analyticsProvider: analytics),
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator)

        // When
        appCoordinator.start()
        waitUntil { self.window.rootViewController?.presentedViewController is SignificantChangeConsentBlockingHostingController }
        let blocker = try XCTUnwrap(window.rootViewController?.presentedViewController as? SignificantChangeConsentBlockingHostingController)
        blocker.rootView.onContactSupport()

        // Then
        XCTAssertTrue(mockAuthentication.presentSupportWithSourceTagInvoked)
        XCTAssertEqual(mockAuthentication.presentSupportSourceTag?.origin, "origin:age-restriction")
        XCTAssertTrue(mockAuthentication.presentSupportSourceViewController === blocker)
        // The wall stays up with the same context: closing support lands back on it.
        XCTAssertEqual(blocker.context, .approvalNeeded)
        XCTAssertNotNil(blocker.presentingViewController)
        XCTAssertTrue(stores.isAuthenticated)
        let eventIndex = try XCTUnwrap(analytics.receivedEvents.firstIndex(of: WooAnalyticsStat.accountAgeRestrictionContactSupportTapped.rawValue))
        XCTAssertEqual(analytics.receivedProperties[eventIndex]["screen"] as? String, "consent_needed")
    }

    @MainActor
    func test_contact_support_on_underage_alert_presents_help_and_support_over_the_logged_out_ui() throws {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stubEligibleRoleCheck()
        sessionManager.defaultStoreID = 134
        let mockAuthentication = MockAuthentication()
        let analytics = MockAnalyticsProvider()
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(decision: .denyAndLogout, result: .ineligible)
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: mockAuthentication,
                                             analytics: WooAnalytics(analyticsProvider: analytics),
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true),
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator)

        // When
        appCoordinator.start()
        waitUntil { self.window.topmostPresentedViewController is UIAlertController }
        let alert = try XCTUnwrap(window.topmostPresentedViewController as? UIAlertController)
        XCTAssertFalse(stores.isAuthenticated)
        XCTAssertEqual(alert.actions.map(\.title), ["Contact Support", "Got it"])
        XCTAssertEqual(alert.preferredAction?.title, "Got it")
        alert.tapButton(atIndex: 0)

        // Then
        XCTAssertTrue(mockAuthentication.presentSupportWithSourceTagInvoked)
        XCTAssertEqual(mockAuthentication.presentSupportSourceTag?.origin, "origin:age-restriction")
        // Support is anchored on the logged-out root the alert was shown on, not on store content.
        XCTAssertTrue(mockAuthentication.presentSupportSourceViewController === window.rootViewController)
        XCTAssertFalse(stores.isAuthenticated)
        let eventIndex = try XCTUnwrap(analytics.receivedEvents.firstIndex(of: WooAnalyticsStat.accountAgeRestrictionContactSupportTapped.rawValue))
        XCTAssertEqual(analytics.receivedProperties[eventIndex]["screen"] as? String, "underage_alert")
    }

    @MainActor
    func test_contact_support_on_consent_blocker_when_wall_already_presents_then_does_nothing() throws {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stubEligibleRoleCheck()
        sessionManager.defaultStoreID = 134
        let mockAuthentication = MockAuthentication()
        let analytics = MockAnalyticsProvider()
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(
            decision: .restrictConsentRequired,
            result: .eligible(significantAppChangeApprovalRequired: true, isMinor: true)
        )
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: mockAuthentication,
                                             analytics: WooAnalytics(analyticsProvider: analytics),
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator)
        appCoordinator.start()
        waitUntil { self.window.rootViewController?.presentedViewController is SignificantChangeConsentBlockingHostingController }
        let blocker = try XCTUnwrap(window.rootViewController?.presentedViewController as? SignificantChangeConsentBlockingHostingController)
        waitUntil { blocker.isBeingPresented == false }
        // Stands in for the system consent sheet (or an already open Help & Support).
        let sheet = UIViewController()
        blocker.present(sheet, animated: false)
        XCTAssertTrue(blocker.presentedViewController === sheet)

        // When
        blocker.rootView.onContactSupport()

        // Then
        XCTAssertFalse(mockAuthentication.presentSupportWithSourceTagInvoked)
        XCTAssertFalse(analytics.receivedEvents.contains(WooAnalyticsStat.accountAgeRestrictionContactSupportTapped.rawValue))
    }

    @MainActor
    func test_consent_blocker_when_topmost_controller_is_being_dismissed_then_presents_on_the_visible_controller() throws {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stubEligibleRoleCheck()
        sessionManager.defaultStoreID = 134
        let analytics = MockAnalyticsProvider()
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(
            decision: .restrictConsentRequired,
            result: .eligible(significantAppChangeApprovalRequired: true, isMinor: true)
        )
        // Stands in for the Declared Age Range host sheet, still going away when the decision lands.
        let systemSheet = UIViewController()
        ageRangeVerificationCoordinator.beforeResult = { window in
            window.topmostPresentedViewController?.present(systemSheet, animated: false)
            systemSheet.dismiss(animated: true)
        }
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: MockAuthentication(),
                                             analytics: WooAnalytics(analyticsProvider: analytics),
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator)

        // When
        appCoordinator.start()

        // Then the wall lands on a controller that is on screen, and is only reported as shown once it is.
        XCTAssertFalse(analytics.receivedEvents.contains(WooAnalyticsStat.accountAgeRestrictionDialogShown.rawValue))
        waitUntil { self.window.topmostPresentedViewController is SignificantChangeConsentBlockingHostingController }
        let blocker = try XCTUnwrap(window.topmostPresentedViewController as? SignificantChangeConsentBlockingHostingController)
        waitUntil { blocker.isBeingPresented == false }
        XCTAssertTrue(blocker.viewIfLoaded?.window === window)
        XCTAssertFalse(blocker.presentingViewController === systemSheet)
        XCTAssertNil(systemSheet.presentingViewController)
        waitUntil { analytics.receivedEvents.contains(WooAnalyticsStat.accountAgeRestrictionDialogShown.rawValue) }
        XCTAssertEqual(analytics.receivedEvents.filter { $0 == WooAnalyticsStat.accountAgeRestrictionDialogShown.rawValue }.count, 1)
    }

    @MainActor
    func test_consent_recheck_while_blocker_presentation_is_in_flight_then_updates_the_same_blocker() throws {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stubEligibleRoleCheck()
        sessionManager.defaultStoreID = 134
        let analytics = MockAnalyticsProvider()
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(
            decision: .restrictConsentRequired,
            result: .eligible(significantAppChangeApprovalRequired: true, isMinor: true)
        )
        let systemSheet = UIViewController()
        ageRangeVerificationCoordinator.beforeResult = { window in
            window.topmostPresentedViewController?.present(systemSheet, animated: false)
            systemSheet.dismiss(animated: true)
        }
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: MockAuthentication(),
                                             analytics: WooAnalytics(analyticsProvider: analytics),
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator)
        appCoordinator.start()

        // When a re-check lands before the wall made it on screen
        ageRangeVerificationCoordinator.beforeResult = nil
        ageRangeVerificationCoordinator.decision = .restrictPendingConsent
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)

        // Then a single wall shows the latest context, reported once
        waitUntil { self.window.topmostPresentedViewController is SignificantChangeConsentBlockingHostingController }
        let blocker = try XCTUnwrap(window.topmostPresentedViewController as? SignificantChangeConsentBlockingHostingController)
        waitUntil { blocker.isBeingPresented == false }
        XCTAssertEqual(blocker.context, .pendingApproval)
        XCTAssertNil(blocker.presentedViewController)
        XCTAssertFalse(blocker.presentingViewController is SignificantChangeConsentBlockingHostingController)
        waitUntil { analytics.receivedEvents.contains(WooAnalyticsStat.accountAgeRestrictionDialogShown.rawValue) }
        let dialogShownIndices = analytics.receivedEvents.indices.filter {
            analytics.receivedEvents[$0] == WooAnalyticsStat.accountAgeRestrictionDialogShown.rawValue
        }
        XCTAssertEqual(dialogShownIndices.count, 1)
        XCTAssertEqual(analytics.receivedProperties[try XCTUnwrap(dialogShownIndices.first)]["screen"] as? String, "consent_pending")
    }

    @MainActor
    func test_consent_blocker_when_presenter_stays_busy_past_the_retry_budget_then_presents_once_it_is_free() throws {
        // Given a system sheet whose dismissal outlasts every retry check
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stubEligibleRoleCheck()
        sessionManager.defaultStoreID = 134
        let analytics = MockAnalyticsProvider()
        let crashLogging = MockCrashLogger()
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(
            decision: .restrictConsentRequired,
            result: .eligible(significantAppChangeApprovalRequired: true, isMinor: true)
        )
        let slowDismissal = SlowDismissalTransitioningDelegate(duration: 0.5)
        let systemSheet = UIViewController()
        systemSheet.modalPresentationStyle = .custom
        systemSheet.transitioningDelegate = slowDismissal
        ageRangeVerificationCoordinator.beforeResult = { window in
            window.topmostPresentedViewController?.present(systemSheet, animated: false)
            systemSheet.dismiss(animated: true)
        }
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: MockAuthentication(),
                                             analytics: WooAnalytics(analyticsProvider: analytics),
                                             crashLogging: crashLogging,
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator,
                                             blockerPresentationRetryDelay: .milliseconds(20))

        // When
        appCoordinator.start()

        // Then the wall still lands once the sheet is gone, and waiting on it was not reported as failed attempts
        waitUntil { self.window.topmostPresentedViewController is SignificantChangeConsentBlockingHostingController }
        let blocker = try XCTUnwrap(window.topmostPresentedViewController as? SignificantChangeConsentBlockingHostingController)
        waitUntil { blocker.isBeingPresented == false }
        XCTAssertTrue(blocker.viewIfLoaded?.window === window)
        XCTAssertNil(systemSheet.presentingViewController)
        waitUntil { analytics.receivedEvents.contains(WooAnalyticsStat.accountAgeRestrictionDialogShown.rawValue) }
        XCTAssertEqual(analytics.receivedEvents.filter { $0 == WooAnalyticsStat.accountAgeRestrictionDialogShown.rawValue }.count, 1)
        XCTAssertTrue(crashLogging.loggedMessages.isEmpty)
    }

    @MainActor
    func test_consent_blocker_dismissal_when_help_and_support_is_on_top_then_dismisses_the_whole_chain() throws {
        // Given
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stubEligibleRoleCheck()
        sessionManager.defaultStoreID = 134
        let ageRangeVerificationCoordinator = MockAgeRangeVerificationCoordinator(
            decision: .restrictConsentRequired,
            result: .eligible(significantAppChangeApprovalRequired: true, isMinor: true)
        )
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: MockAuthentication(),
                                             ageRangeVerificationCoordinator: ageRangeVerificationCoordinator)
        appCoordinator.start()
        waitUntil { self.window.rootViewController?.presentedViewController is SignificantChangeConsentBlockingHostingController }
        let blocker = try XCTUnwrap(window.rootViewController?.presentedViewController as? SignificantChangeConsentBlockingHostingController)
        waitUntil { blocker.isBeingPresented == false }
        // Stands in for Help & Support opened from the wall.
        let support = UIViewController()
        blocker.present(support, animated: false)
        XCTAssertTrue(blocker.presentedViewController === support)

        // When the gate stops applying (e.g. Age Assurance turned off) and the app comes back to the foreground
        ageRangeVerificationCoordinator.decision = .allow
        ageRangeVerificationCoordinator.result = .ineligibleForAgeFeatures
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)

        // Then both the wall and what it presented are gone, and the store UI is reachable again.
        waitUntil { self.window.rootViewController?.presentedViewController == nil }
        XCTAssertNil(blocker.presentingViewController)
        XCTAssertNil(support.presentingViewController)
        XCTAssertTrue(stores.isAuthenticated)
    }

    // MARK: - Login onboarding

    @MainActor
    func test_starting_app_logged_out_without_interacting_with_onboarding_presents_onboarding_over_authentication() throws {
        // Given
        stores.deauthenticate()
        sessionManager.defaultStoreID = 134
        let loggedOutAppSettings = MockLoggedOutAppSettings(hasFinishedOnboarding: false)
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             loggedOutAppSettings: loggedOutAppSettings)

        // When
        appCoordinator.start()

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: UIViewController.self)
        assertThat(window.rootViewController?.presentedViewController, isAnInstanceOf: LoginOnboardingViewController.self)
    }

    @MainActor
    func test_starting_app_logged_out_after_interacting_with_onboarding_does_not_present_onboarding() throws {
        // Given
        stores.deauthenticate()
        sessionManager.defaultStoreID = 134
        let loggedOutAppSettings = MockLoggedOutAppSettings(hasFinishedOnboarding: true)
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             loggedOutAppSettings: loggedOutAppSettings)

        // When
        appCoordinator.start()

        // Then
        assertThat(window.rootViewController, isAnInstanceOf: LoginNavigationController.self)
        XCTAssertNil(window.rootViewController?.presentedViewController)
    }

    // MARK: - Login onboarding analytics

    @MainActor
    func test_loginOnboardingShown_is_tracked_after_presenting_onboarding() throws {
        // Given
        stores.deauthenticate()
        let analytics = MockAnalyticsProvider()
        let appCoordinator = makeCoordinator(window: window,
                                             stores: stores,
                                             authenticationManager: authenticationManager,
                                             analytics: WooAnalytics(analyticsProvider: analytics),
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: false))

        // When
        appCoordinator.start()

        // Then
        _ = try XCTUnwrap(analytics.receivedEvents.firstIndex(where: { $0 == WooAnalyticsStat.loginOnboardingShown.rawValue}))
    }

    @MainActor
    func test_authenticationManager_handleAuthenticationUrl_with_login_url_updates_root_to_LoginNavigationController_when_onboarding_is_shown() throws {
        // Given
        let appCoordinator = makeCoordinator(authenticationManager: authenticationManager,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: false))
        coordinator = appCoordinator
        let url = try XCTUnwrap(URL(string: "woocommerce://app-login?siteUrl=http%3A%2F%2Fwcdev.local&username=user"))

        appCoordinator.start()
        XCTAssertFalse(window.rootViewController is LoginNavigationController)
        assertThat(window.rootViewController?.topmostPresentedViewController, isAnInstanceOf: LoginOnboardingViewController.self)

        // When
        let rootViewController = try XCTUnwrap(window.rootViewController)
        Task { @MainActor in
            let result = await self.authenticationManager.handleAuthenticationUrl(url, options: [:], rootViewController: rootViewController)
            XCTAssertTrue(result)
        }

        // Then
        waitUntil {
            self.window.rootViewController is UINavigationController
        }
        let loginNavigationController = try XCTUnwrap(window.rootViewController as? LoginNavigationController)
        XCTAssertEqual(loginNavigationController.viewControllers.count, 2)
    }

    @MainActor
    func test_authenticationManager_handleAuthenticationUrl_with_login_url_pushes_a_view_controller_when_onboarding_is_not_shown() throws {
        // Given
        let appCoordinator = makeCoordinator(authenticationManager: authenticationManager,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true))
        coordinator = appCoordinator
        let url = try XCTUnwrap(URL(string: "woocommerce://app-login?siteUrl=http%3A%2F%2Fwcdev.local&username=user"))

        appCoordinator.start()
        waitUntil {
            self.window.rootViewController is UINavigationController
        }
        let loginNavigationController = try XCTUnwrap(window.rootViewController as? LoginNavigationController)
        XCTAssertEqual(loginNavigationController.viewControllers.count, 1)

        // When
        Task { @MainActor in
            let result = await self.authenticationManager.handleAuthenticationUrl(url, options: [:], rootViewController: loginNavigationController)
            XCTAssertTrue(result)
        }

        // Then
        waitUntil {
            loginNavigationController.viewControllers.count == 2
        }
        XCTAssertEqual(window.rootViewController, loginNavigationController)
    }

    @MainActor
    func test_authenticationManager_handleAuthenticationUrl_with_login_url_dismisses_modal_and_pushes_view_controller_when_modal_is_shown() throws {
        // Given
        let appCoordinator = makeCoordinator(authenticationManager: authenticationManager,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true))
        coordinator = appCoordinator
        let url = try XCTUnwrap(URL(string: "woocommerce://app-login?siteUrl=http%3A%2F%2Fwcdev.local&username=user"))

        appCoordinator.start()
        waitUntil {
            self.window.rootViewController is UINavigationController
        }
        let loginNavigationController = try XCTUnwrap(window.rootViewController as? LoginNavigationController)
        XCTAssertEqual(loginNavigationController.viewControllers.count, 1)
        XCTAssertNil(loginNavigationController.presentedViewController)

        // When
        loginNavigationController.present(.init(), animated: false)
        waitUntil {
            loginNavigationController.presentedViewController != nil
        }
        Task { @MainActor in
            let result = await self.authenticationManager.handleAuthenticationUrl(url, options: [:], rootViewController: loginNavigationController)
            XCTAssertTrue(result)
        }

        // Then
        XCTAssertEqual(window.rootViewController, loginNavigationController)
        waitUntil {
            loginNavigationController.viewControllers.count == 2 &&
            loginNavigationController.presentedViewController == nil
        }
    }

    @MainActor
    func test_appCoordinator_start_resets_default_store_and_proceeds_to_login_when_isAuthenticated_and_needsDefaultStore_are_false() {
        // Given
        stores.updateDefaultStore(storeID: 123)
        XCTAssertFalse(stores.isAuthenticated)
        XCTAssertFalse(stores.needsDefaultStore)

        let appCoordinator = makeCoordinator(authenticationManager: authenticationManager,
                                             loggedOutAppSettings: MockLoggedOutAppSettings(hasFinishedOnboarding: true))

        // When
        appCoordinator.start()

        // Then
        waitUntil {
            self.window.rootViewController is LoginNavigationController
        }
        XCTAssertTrue(stores.needsDefaultStore)
    }

    @MainActor
    func test_local_notification_dismissal_is_tracked() throws {
        // Given
        let pushNotesManager = MockPushNotificationsManager()
        let analytics = MockAnalyticsProvider()
        let appCoordinator = makeCoordinator(window: window,
                                             analytics: WooAnalytics(analyticsProvider: analytics),
                                             pushNotesManager: pushNotesManager)

        // When
        appCoordinator.start()
        let response = try XCTUnwrap(MockNotificationResponse(
            actionIdentifier: UNNotificationDismissActionIdentifier,
            requestIdentifier: LocalNotification.Scenario.blazeNoCampaignReminder.identifier)
        )
        pushNotesManager.sendLocalNotificationResponse(response)

        // Then
        let indexOfEvent = try XCTUnwrap(analytics.receivedEvents.firstIndex(where: { $0 == WooAnalyticsStat.localNotificationDismissed.rawValue }))
        let eventProperties = try XCTUnwrap(analytics.receivedProperties[indexOfEvent])
        assertEqual(LocalNotification.Scenario.blazeNoCampaignReminder.identifier, eventProperties["type"] as? String)
    }

    @MainActor
    func test_local_notification_tap_is_tracked() throws {
        // Given
        let pushNotesManager = MockPushNotificationsManager()
        let analytics = MockAnalyticsProvider()
        let appCoordinator = makeCoordinator(window: window,
                                             analytics: WooAnalytics(analyticsProvider: analytics),
                                             pushNotesManager: pushNotesManager)

        // When
        appCoordinator.start()
        let response = try XCTUnwrap(MockNotificationResponse(
            actionIdentifier: UNNotificationDefaultActionIdentifier,
            requestIdentifier: LocalNotification.Scenario.blazeNoCampaignReminder.identifier,
            notificationUserInfo: [LocalNotification.UserInfoKey.isIAPAvailable: true])
        )
        pushNotesManager.sendLocalNotificationResponse(response)

        // Then
        let indexOfEvent = try XCTUnwrap(analytics.receivedEvents.firstIndex(where: { $0 == WooAnalyticsStat.localNotificationTapped.rawValue }))
        let eventProperties = try XCTUnwrap(analytics.receivedProperties[indexOfEvent])
        assertEqual(LocalNotification.Scenario.blazeNoCampaignReminder.identifier, eventProperties["type"] as? String)
    }
}

private extension AppCoordinatorTests {
    /// Convenience method to make AppCoordinator instances.
    @MainActor
    func makeCoordinator(window: UIWindow? = nil,
                         stores: StoresManager? = nil,
                         authenticationManager: Authentication? = nil,
                         roleEligibilityUseCase: RoleEligibilityUseCaseProtocol? = nil,
                         analytics: Analytics = ServiceLocator.analytics,
                         crashLogging: CrashLogger = ServiceLocator.crashLogging,
                         loggedOutAppSettings: LoggedOutAppSettingsProtocol = MockLoggedOutAppSettings(),
                         pushNotesManager: PushNotesManager = ServiceLocator.pushNotesManager,
                         featureFlagService: FeatureFlagService = MockFeatureFlagService(),
                         switchStoreUseCase: SwitchStoreUseCaseProtocol? = nil,
                         themeInstaller: ThemeInstaller = DefaultThemeInstaller(),
                         ageRangeVerificationCoordinator: AgeRangeVerificationCoordinatorProtocol = MockAgeRangeVerificationCoordinator(
                            decision: .allow,
                            result: .ineligibleForAgeFeatures
                         ),
                         notificationCenter: NotificationCenter = .default,
                         applicationStateProvider: @escaping () -> UIApplication.State = { .active },
                         startupPOSCleanup: POSRolesStartupCleanup = POSRolesStartupCleanup(deletePINs: { _ in }),
                         protectedDataAvailableProvider: @escaping @MainActor () -> Bool = { true },
                         blockerPresentationRetryDelay: Duration = .seconds(1)
    ) -> AppCoordinator {
        return AppCoordinator(window: window ?? self.window,
                              stores: stores ?? self.stores,
                              storageManager: storageManager ?? self.storageManager,
                              authenticationManager: authenticationManager ?? self.authenticationManager,
                              roleEligibilityUseCase: roleEligibilityUseCase ?? MockRoleEligibilityUseCase(),
                              analytics: analytics,
                              crashLogging: crashLogging,
                              loggedOutAppSettings: loggedOutAppSettings,
                              pushNotesManager: pushNotesManager,
                              featureFlagService: featureFlagService,
                              switchStoreUseCase: switchStoreUseCase,
                              themeInstaller: themeInstaller,
                              ageRangeVerificationCoordinator: ageRangeVerificationCoordinator,
                              notificationCenter: notificationCenter,
                              applicationStateProvider: applicationStateProvider,
                              posRolesCleanup: POSRolesLoginCleanup(stores: stores ?? self.stores,
                                                                   cleanup: startupPOSCleanup,
                                                                   userDefaults: posCleanupDefaults,
                                                                   protectedDataAvailableProvider: protectedDataAvailableProvider),
                              blockerPresentationRetryDelay: blockerPresentationRetryDelay)
    }

    /// Makes the previous role check pass so the logged-in UI is shown right away.
    func stubEligibleRoleCheck() {
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            guard case let AppSettingsAction.loadEligibilityErrorInfo(completion) = action else {
                return
            }
            // any failure except `.insufficientRole` will be treated as having an eligible status.
            completion(.failure(SampleError.first))
        }
    }
}

private final class MockCrashLogger: CrashLogger {
    private(set) var loggedMessages: [(message: String, properties: [String: Any]?, level: SeverityLevel)] = []

    func logError(_ error: Error, userInfo: [String: Any]?, level: SeverityLevel) {}

    func logMessage(_ message: String, properties: [String: Any]?, level: SeverityLevel) {
        loggedMessages.append((message, properties, level))
    }

    func logFatalErrorAndExit(_ error: Error, userInfo: [String: Any]?) -> Never {
        fatalError(error.localizedDescription)
    }
}

/// Dismisses with a custom animation of the given duration, so a presenter stays busy for that long.
@MainActor
private final class SlowDismissalTransitioningDelegate: NSObject, UIViewControllerTransitioningDelegate, UIViewControllerAnimatedTransitioning {
    private let duration: TimeInterval

    init(duration: TimeInterval) {
        self.duration = duration
    }

    func animationController(forDismissed dismissed: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        self
    }

    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
        duration
    }

    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            transitionContext.completeTransition(true)
        }
    }
}
