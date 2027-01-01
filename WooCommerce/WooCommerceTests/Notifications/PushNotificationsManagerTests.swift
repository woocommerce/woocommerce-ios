import Combine
import Experiments
import TestKit
import XCTest
import Yosemite
import YosemiteTestHelpers
import enum NetworkingCore.DotcomError
import enum NetworkingCore.NetworkError
import protocol WooFoundation.Analytics
@testable import WooCommerce
import class Storage.Site

/// PushNotificationsManager Tests
///
@MainActor
final class PushNotificationsManagerTests: XCTestCase {

    /// PushNotifications Manager
    ///
    private var manager: PushNotificationsManager!

    /// Mock: UIApplication
    ///
    private var application: MockApplicationAdapter!

    /// UserDefaults: Testing Suite
    ///
    private var defaults: UserDefaults!

    /// Mock: Stores Manager
    ///
    private var storesManager: MockStoresManager!
    private var sessionManager: SessionManager!

    /// Mock: UserNotificationCenter
    ///
    private var userNotificationCenter: MockUserNotificationsCenterAdapter!

    /// Mock: PushNotificationBackgroundSynchronizerFactory
    ///
    private var backgroundSynchronizerFactory: MockPushNotificationBackgroundSynchronizerFactory!

    /// Mock: Storage Manager
    ///
    private var storageManager: MockStorageManager!

    /// Mock: Analytics Provider
    ///
    private var analyticsProvider: MockAnalyticsProvider!
    private var now = Date(timeIntervalSince1970: 1_750_000_000)

    private var subscriptions = Set<AnyCancellable>()

    // MARK: - Overridden Methods

    override func setUp() async throws {
        try await super.setUp()

        subscriptions = []
        now = Date(timeIntervalSince1970: 1_750_000_000)

        application = MockApplicationAdapter()

        defaults = UserDefaults(suiteName: Sample.defaultSuiteName)
        defaults.removePersistentDomain(forName: Sample.defaultSuiteName)

        // Most of the test cases expect a nil site ID, otherwise the dispatched actions would not match.
        sessionManager = .testingInstance
        storesManager = MockStoresManager(sessionManager: sessionManager)
        storesManager.sessionManager.setStoreId(nil)
        mockSynchronizeNotificationsAction()

        userNotificationCenter = MockUserNotificationsCenterAdapter()
        backgroundSynchronizerFactory = MockPushNotificationBackgroundSynchronizerFactory()
        storageManager = MockStorageManager()
        analyticsProvider = MockAnalyticsProvider()

        manager = makeManager()
    }

    override func tearDown() async throws {
        manager.resetBadgeCountForAllStores {}
        sessionManager?.defaultCredentials = SessionSettings.wpcomCredentials
        sessionManager?.setStoreId(nil)
        manager = nil
        userNotificationCenter = nil
        backgroundSynchronizerFactory = nil
        storageManager = nil
        storesManager = nil
        sessionManager = nil
        analyticsProvider = nil

        defaults.removePersistentDomain(forName: Sample.defaultSuiteName)
        defaults = nil

        application = nil
        UserDefaults.standard.saveHiddenStoreIDs([])
        try await super.tearDown()
    }

    /// Verifies that the PushNotificationsManager calls `registerForRemoteNotifications` in the UIApplication's Wrapper.
    ///
    func testRegisterForRemoteNotificationRelaysRegistrationMessageToUIKitApplication() {
        XCTAssertFalse(application.registerWasCalled)
        manager.registerForRemoteNotifications()
        XCTAssertTrue(application.registerWasCalled)
    }

    /// Verifies that `ensureAuthorizationIsRequested` effectively requests Push Notes Auth via UNUserNotificationsCenter,
    /// whenever the initial status is `.notDetermined`. This specific tests verifies the `Non Authorized` flow.
    ///
    func testEnsureAuthorizationIsRequestedEffectivelyRequestsAuthorizationWheneverInitialStatusIsUndeterminedAndUltimatelyFails() {
        userNotificationCenter.authorizationStatus = .notDetermined
        userNotificationCenter.requestAuthorizationIsSuccessful = false

        var results: [Bool] = []
        manager.ensureAuthorizationIsRequested { results.append($0) }
        XCTAssertEqual(results, [false])
    }


    /// Verifies that `ensureAuthorizationIsRequested` effectively requests Push Notes Auth via UNUserNotificationsCenter,
    /// whenever the initial status is `.notDetermined`. This specific tests verifies the `Authorized` flow.
    ///
    func testEnsureAuthorizationIsRequestedEffectivelyRequestsAuthorizationWheneverInitialStatusIsUndeterminedAndUltimatelySucceeds() {
        userNotificationCenter.authorizationStatus = .notDetermined
        userNotificationCenter.requestAuthorizationIsSuccessful = true

        var results: [Bool] = []
        manager.ensureAuthorizationIsRequested { results.append($0) }
        XCTAssertEqual(results, [true])
    }


    /// Verifies that whenever the Push Notifications Authorization status is anything other than `notDetermined`, we will
    /// *not* proceed to request auth, yet again.
    ///
    func testEnsureAuthorizationIsRequestedDoesntRequestAuthorizationOnceTheInitialStatusIsDetermined() {
        let determinedStatuses: [UNAuthorizationStatus] = [.authorized, .denied]

        for determinedStatus in determinedStatuses {
            userNotificationCenter.authorizationStatus = determinedStatus
            var results: [Bool] = []
            manager.ensureAuthorizationIsRequested { results.append($0) }
            XCTAssertEqual(results, [determinedStatus == .authorized])
            XCTAssertFalse(userNotificationCenter.requestAuthorizationWasCalled)
        }
    }


    /// Verifies that `unregisterForRemoteNotifications` does not dispatch any NotificationAction, whenever the DeviceID is unknown.
    ///
    func testUnregisterForRemoteNotificationsDoesNothingWhenThereIsNoDeviceIdStored() {
        let notificationActionsBefore = storesManager.receivedActions.compactMap { $0 as? NotificationAction }
        XCTAssert(notificationActionsBefore.isEmpty)
        manager.unregisterForRemoteNotifications {}
        let notificationActionsAfter = storesManager.receivedActions.compactMap { $0 as? NotificationAction }
        XCTAssert(notificationActionsAfter.isEmpty)
    }

    /// Verifies that `unregisterForRemoteNotifications` does dispatch `.unregisterDevice` Action, whenever the
    /// deviceID is known.
    ///
    func testUnregisterForRemoteNotificationsEffectivelyDispatchesUnregisterDeviceAction() {
        defaults.set(Sample.deviceID, forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceID)
        manager = makeManager()
        manager.unregisterForRemoteNotifications {}

        let notificationActions = storesManager.receivedActions.compactMap { $0 as? NotificationAction }
        guard case let .unregisterDevice(deviceID, _) = notificationActions.first else {
            XCTFail()
            return
        }

        XCTAssertEqual(deviceID, Sample.deviceID)
    }


    /// Verifies that `unregisterForRemoteNotifications` does nuke the DeviceID and DeviceToken, whenever the `unregisterDevice`
    /// Action is successful.
    ///
    func testUnregisterForRemoteNotificationsEffectivelyNukesDeviceIdentifierAndTokenOnSuccess() {
        defaults.set(Sample.deviceID, forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceID)
        defaults.set(Sample.deviceToken, forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceToken)
        manager = makeManager()

        manager.unregisterForRemoteNotifications {}

        let notificationActions = storesManager.receivedActions.compactMap { $0 as? NotificationAction }
        guard case let .unregisterDevice(_, onCompletion) = notificationActions.first else {
            XCTFail()
            return
        }

        onCompletion(nil)

        XCTAssertNil(defaults.value(forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceID))
        XCTAssertNil(defaults.value(forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceToken))
    }


    /// Verifies that `registerDeviceToken` effectively stores the Device Token.
    ///
    func testRegisterForRemoteNotificationsStoresDeviceTokenInUserDefaults() async {
        // Given
        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: false, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        manager = makeManager()

        // Wait for eligibility check to complete
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            XCTFail()
            return
        }

        // When
        XCTAssertNil(defaults.value(forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceToken))
        manager.registerDeviceToken(with: tokenAsData)

        // Then
        XCTAssertNotNil(defaults.value(forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceToken))
    }

    /// Verifies that `registrationDidFail` enqueues a `unregisterDevice` NotificationAction.
    ///
    func testRegistrationDidFailDispatchesUnregisterDeviceAction() {
        defaults.set(Sample.deviceID, forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceID)
        manager = makeManager()

        manager.registrationDidFail(with: SampleError.first)

        let notificationActions = storesManager.receivedActions.compactMap { $0 as? NotificationAction }
        XCTAssertEqual(notificationActions.count, 1)

        switch notificationActions.first {
        case .unregisterDevice:
            break
        default:
            XCTFail()
        }
    }

    /// Verifies that `handleNotification` dispatches a `synchronizeNotifications` Action, which, in turn, signals that there's
    /// new data available in the app, on success.
    ///
    func testHandleNotificationResultsInSynchronizeNotificationsActionWhichSignalsThatThereIsNewDataOnSuccessWhenAppStateIsBackground() async {
        // Given
        let payload = notificationPayload()

        // When
        application.applicationState = .background
        backgroundSynchronizerFactory.synchronizer.backgroundFetchResult = .newData
        let result = await manager.handleRemoteNotificationInTheBackground(userInfo: payload)

        // Then
        XCTAssertEqual(result, .newData)

        guard case .synchronizeNotifications =
                storesManager.receivedActions.compactMap({ $0 as? NotificationAction }).first else {
            return
        }
    }


    /// Verifies that `handleNotification` dispatches a `synchronizeNotifications` Action, which, in turn, signals that there's
    /// NO New Data available in the app, on error.
    ///
    func testHandleNotificationResultsInSynchronizeNotificationsActionWhichSignalsThatThereIsNoNewDataOnErrorWhenAppStateIsBackground() async {
        // Given
        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: self.storesManager,
                                                               userNotificationsCenter: self.userNotificationCenter)

            return PushNotificationsManager(configuration: configuration)
        }()
        let payload = notificationPayload()
        mockSynchronizeNotificationsAction(error: NSError(domain: "", code: 0))

        // When
        application.applicationState = .background
        let result = await manager.handleRemoteNotificationInTheBackground(userInfo: payload)

        // Then
        XCTAssertEqual(result, .noData)

        guard case .synchronizeNotifications =
                storesManager.receivedActions.compactMap({ $0 as? NotificationAction }).first else {
            XCTFail()
            return
        }
    }

    /// Verifies that `handleNotification` opens the Notification Details for the newly received note, whenever the application
    /// state is inactive.
    ///
    func test_handleNotification_displays_details_for_the_new_notification_whenever_the_app_state_is_inactive() async throws {
        // Given
        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: self.storesManager,
                                                               userNotificationsCenter: self.userNotificationCenter)

            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()
        let payload = notificationPayload(type: .storeOrder)
        let response = try XCTUnwrap(MockNotificationResponse(notificationUserInfo: payload))

        // When
        application.applicationState = .inactive
        await manager.handleUserResponseToNotification(response)

        // Then
        XCTAssertEqual(application.presentDetailsNoteIDs.first, 1234)
    }

    /// Verifies that `handleNotification` displays an InApp Notification with title and message whenever the app is in active state and both title
    /// and message are present in the payload.
    ///
    func test_handleNotification_displays_inApp_notice_with_title_and_message_when_app_state_is_active() async throws {
        // Given
        let payload = notificationPayload(title: Sample.defaultTitle,
                                          subtitle: Sample.defaultSubtitle,
                                          message: Sample.defaultMessage)
        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: self.storesManager,
                                                               userNotificationsCenter: self.userNotificationCenter)

            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()

        // When
        application.applicationState = .active
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        XCTAssertEqual(application.presentInAppMessages.first?.title, Sample.defaultTitle)
        XCTAssertEqual(application.presentInAppMessages.first?.subtitle, Sample.defaultSubtitle)
        XCTAssertEqual(application.presentInAppMessages.first?.message, Sample.defaultMessage)
    }

    /// Verifies that `handleNotification` displays an InApp Notification with title only whenever the app is in active state and only title
    /// is present in the payload.
    ///
    func test_handleNotification_displays_inApp_notice_with_title_only_when_app_state_is_active_and_only_title_in_payload() async throws {
        // Given
        let payload = notificationPayload(title: Sample.defaultTitle, message: nil)
        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: self.storesManager,
                                                               userNotificationsCenter: self.userNotificationCenter)

            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()

        // When
        application.applicationState = .active
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        XCTAssertEqual(application.presentInAppMessages.first?.title, Sample.defaultTitle)
        XCTAssertNil(application.presentInAppMessages.first?.subtitle)
        XCTAssertNil(application.presentInAppMessages.first?.message)
    }

    func test_handleNotificationInTheForeground_when_connected_wpcom_notification_duplicates_woo_push_then_tracks_and_updates_badge_without_banner() async throws {
        // Given
        let siteID: Int64 = 132
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        let payload = notificationPayload(noteID: 1234, type: .storeOrder, siteID: siteID, title: Sample.defaultTitle, message: nil)
        defaults.set("\(siteID)", forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications)
        defaults.set("\(siteID)", forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs)
        storesManager.sessionManager.setStoreId(siteID)
        storesManager.whenReceivingAction(ofType: NotificationCountAction.self) { action in
            switch action {
            case let .increment(_, _, _, onCompletion):
                onCompletion()
            case let .load(_, _, onCompletion):
                onCompletion(1)
            default:
                break
            }
        }
        manager = makeManager(analytics: analytics)

        var emittedNotifications: [WooCommerce.PushNotification] = []
        manager.foregroundNotifications.sink { emittedNotifications.append($0) }.store(in: &subscriptions)

        // When
        application.applicationState = .active
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        XCTAssertNil(application.presentInAppMessages.first)
        XCTAssertTrue(emittedNotifications.isEmpty)
        XCTAssertEqual(application.applicationIconBadgeNumber, AppIconBadgeNumber.hasUnreadPushNotifications)
        analyticsProvider.assertReceived(
            event: "push_notification_received",
            with: [
                "push_notification_source": "wpcom",
                "push_notification_note_id": "1234",
                "push_notification_type": "store_order"
            ]
        )
    }

    // MARK: - Foreground Notification Observable

    func test_foreground_order_push_when_payment_was_collected_then_skips_notice_and_keeps_refresh_event() async throws {
        // Given
        let siteID: Int64 = 132
        let orderID: Int64 = 306
        application.applicationState = .active
        storesManager.sessionManager.setStoreId(siteID)
        let order = Order.fake().copy(siteID: siteID, orderID: orderID, currency: "USD")
        let intent = PaymentIntent.fake().copy(status: .succeeded,
                                               charges: [],
                                               collectedPaymentMethod: .cardPresent(details: .fake()))
        var completeCapture: ((Result<PaymentIntent, Error>) -> Void)?
        storesManager.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            if case let .collectPayment(_, _, _, _, _, _, onProcessingCompletion, onCompletion) = action {
                onProcessingCompletion(intent)
                completeCapture = onCompletion
            }
        }
        let orchestrator = PaymentCaptureOrchestrator(stores: storesManager,
                                                     paymentReceiptEmailParameterDeterminer: MockReceiptEmailParameterDeterminer(),
                                                     celebration: MockPaymentCaptureCelebration(),
                                                     pushNotesManager: manager)
        var paymentCompleted = false
        var refreshCount = 0
        manager.foregroundNotifications.sink { _ in refreshCount += 1 }.store(in: &subscriptions)

        // When
        orchestrator.collectPayment(for: order,
                                    orderTotal: 2,
                                    paymentGatewayAccount: .fake(),
                                    readerType: .stripeM2,
                                    paymentMethodTypes: [.cardPresent],
                                    stripeSmallestCurrencyUnitMultiplier: 100,
                                    countryCode: .US,
                                    terminalPaymentPreparationEnabled: false,
                                    channel: .storeManagement,
                                    onPreparingReader: {},
                                    onWaitingForInput: { _ in },
                                    onCardInserted: {},
                                    onProcessingMessage: {},
                                    onDisplayMessage: { _ in },
                                    onProcessingCompletion: { _ in },
                                    onCompletion: { result in
            if case .success = result {
                paymentCompleted = true
            }
        })
        let payload = try wooDrivenNotificationPayload(siteID: siteID, orderID: Int(orderID), title: "You have a new order!")
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        XCTAssertFalse(paymentCompleted)
        _ = await manager.handleNotificationInTheForeground(notification)
        XCTAssertTrue(application.presentInAppMessages.isEmpty)
        completeCapture?(.success(intent))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        XCTAssertTrue(paymentCompleted)
        XCTAssertTrue(application.presentInAppMessages.isEmpty)
        XCTAssertEqual(refreshCount, 2)
    }

    func test_foreground_order_push_when_paid_locally_then_keeps_badge_and_analytics() async throws {
        // Given
        storesManager.sessionManager.setStoreId(132)
        storesManager.whenReceivingAction(ofType: NotificationCountAction.self) { action in
            switch action {
            case let .increment(_, _, _, onCompletion):
                onCompletion()
            case let .load(_, _, onCompletion):
                onCompletion(1)
            default:
                break
            }
        }
        manager = makeManager(analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        application.applicationState = .active
        manager.suppressNewOrderNotice(for: .fake().copy(siteID: 132, orderID: 306))
        let payload = try wooDrivenNotificationPayload(siteID: 132, orderID: 306, title: Sample.defaultTitle)

        // When
        _ = await manager.handleNotificationInTheForeground(try XCTUnwrap(MockNotification(userInfo: payload)))

        // Then
        XCTAssertTrue(application.presentInAppMessages.isEmpty)
        XCTAssertEqual(application.applicationIconBadgeNumber, AppIconBadgeNumber.hasUnreadPushNotifications)
        analyticsProvider.assertReceived(event: "push_notification_received",
                                         with: ["push_notification_source": "woo_driven", "push_notification_type": "store_order"])
    }

    func test_foreground_order_push_when_clean_site_credentials_match_paid_order_then_hides_only_matching_notice() async throws {
        // Given
        application.applicationState = .active
        sessionManager.setStoreId(WooConstants.placeholderStoreID)
        sessionManager.defaultSite = .fake().copy(siteID: WooConstants.placeholderStoreID, url: "https://first.example")
        XCTAssertNil(storageManager.viewStorage.loadSite(siteID: 132))
        manager.suppressNewOrderNotice(for: .fake().copy(siteID: WooConstants.placeholderStoreID, orderID: 306))
        var refreshCount = 0
        manager.foregroundNotifications.sink { _ in refreshCount += 1 }.store(in: &subscriptions)

        // When
        let matchingPayload = try wooDrivenNotificationPayload(siteID: 132, orderID: 306, title: Sample.defaultTitle)
        _ = await manager.handleNotificationInTheForeground(try XCTUnwrap(MockNotification(userInfo: matchingPayload)))
        let matchingNoticeCount = application.presentInAppMessages.count
        let otherOrderPayload = try wooDrivenNotificationPayload(siteID: 132, orderID: 307, title: Sample.defaultTitle)
        _ = await manager.handleNotificationInTheForeground(try XCTUnwrap(MockNotification(userInfo: otherOrderPayload)))

        // Then
        XCTAssertEqual(matchingNoticeCount, 0)
        XCTAssertEqual(application.presentInAppMessages.count, 1)
        XCTAssertEqual(refreshCount, 2)
        XCTAssertFalse(storesManager.receivedActions.contains { $0 is JetpackConnectionAction || $0 is SiteAction })
    }

    func test_foreground_order_push_when_wpcom_store_differs_then_shows_notice_for_same_order_id() async throws {
        // Given
        application.applicationState = .active
        sessionManager.setStoreId(132)
        manager.suppressNewOrderNotice(for: .fake().copy(siteID: 132, orderID: 306))
        let payload = try wooDrivenNotificationPayload(siteID: 133, orderID: 306, title: Sample.defaultTitle)

        // When
        _ = await manager.handleNotificationInTheForeground(try XCTUnwrap(MockNotification(userInfo: payload)))

        // Then
        XCTAssertEqual(application.presentInAppMessages.count, 1)
    }

    func test_it_emits_foreground_notifications_when_it_receives_a_notification_while_app_is_active() async throws {
        // Given
        application.applicationState = .active

        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: self.storesManager,
                                                               userNotificationsCenter: self.userNotificationCenter)

            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()

        var emittedNotifications = [WooCommerce.PushNotification]()
        manager.foregroundNotifications.sink { notification in
            emittedNotifications.append(notification)
        }.store(in: &subscriptions)

        let userinfo = notificationPayload(noteID: 9_981,
                                           type: .storeOrder,
                                           title: Sample.defaultTitle,
                                           subtitle: Sample.defaultSubtitle,
                                           message: Sample.defaultMessage)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: userinfo))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        XCTAssertEqual(emittedNotifications.count, 1)

        let emittedNotification = try XCTUnwrap(emittedNotifications.first)
        XCTAssertEqual(emittedNotification.kind, .storeOrder)
        XCTAssertEqual(emittedNotification.noteID, 9_981)
        XCTAssertEqual(emittedNotification.title, Sample.defaultTitle)
        XCTAssertEqual(emittedNotification.subtitle, Sample.defaultSubtitle)
        XCTAssertEqual(emittedNotification.message, Sample.defaultMessage)
    }

    func test_it_does_not_emit_foreground_notifications_when_it_receives_a_notification_while_app_is_not_active() async {
        // Given
        application.applicationState = .background

        var emittedNotifications = [WooCommerce.PushNotification]()
        _ = manager.foregroundNotifications.sink { notification in
            emittedNotifications.append(notification)
        }

        let userinfo = notificationPayload(noteID: 9_981, type: .storeOrder)

        // When
        _ = await manager.handleRemoteNotificationInTheBackground(userInfo: userinfo)

        // Then
        XCTAssertTrue(emittedNotifications.isEmpty)
    }

    func test_it_emits_inactive_notifications_with_title_only_given_a_notification_while_the_app_is_inactive_and_only_title_in_payload() async throws {
        // Given
        application.applicationState = .inactive
        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: self.storesManager,
                                                               userNotificationsCenter: self.userNotificationCenter)

            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()

        var emittedNotifications = [WooCommerce.PushNotification]()
        manager.inactiveNotifications.sink { notification in
            emittedNotifications.append(notification)
        }.store(in: &subscriptions)

        let userinfo = notificationPayload(noteID: 9_981, type: .storeOrder, title: Sample.defaultTitle)
        let response = try XCTUnwrap(MockNotificationResponse(notificationUserInfo: userinfo))

        // When
        _ = await manager.handleUserResponseToNotification(response)

        // Then
        XCTAssertEqual(emittedNotifications.count, 1)

        let emittedNotification = try XCTUnwrap(emittedNotifications.first)
        XCTAssertEqual(emittedNotification.kind, .storeOrder)
        XCTAssertEqual(emittedNotification.noteID, 9_981)
        XCTAssertEqual(emittedNotification.title, Sample.defaultTitle)
        XCTAssertNil(emittedNotification.subtitle)
        XCTAssertNil(emittedNotification.message)
    }

    // MARK: - Background Notification Observable

    func test_it_emits_background_notifications_when_it_receives_a_notification_while_app_is_in_the_background() async throws {
        // Given
        application.applicationState = .background

        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: self.storesManager,
                                                               userNotificationsCenter: self.userNotificationCenter)
            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()

        var emittedNotifications = [WooCommerce.PushNotification]()
        manager.backgroundNotifications.sink { notification in
            emittedNotifications.append(notification)
        }.store(in: &subscriptions)

        let userinfo = notificationPayload(noteID: 9_981,
                                           type: .storeOrder,
                                           siteID: 606,
                                           title: Sample.defaultTitle,
                                           subtitle: Sample.defaultSubtitle,
                                           message: Sample.defaultMessage)

        // When
        _ = await manager.handleRemoteNotificationInTheBackground(userInfo: userinfo)

        // Then
        XCTAssertEqual(emittedNotifications.count, 1)

        let emittedNotification = try XCTUnwrap(emittedNotifications.first)
        XCTAssertEqual(emittedNotification.kind, .storeOrder)
        XCTAssertEqual(emittedNotification.noteID, 9_981)
        XCTAssertEqual(emittedNotification.siteID, 606)
        XCTAssertEqual(emittedNotification.title, Sample.defaultTitle)
        XCTAssertEqual(emittedNotification.subtitle, Sample.defaultSubtitle)
        XCTAssertEqual(emittedNotification.message, Sample.defaultMessage)
    }

    // MARK: - App Badge Number

    /// Verifies that `handleNotification` updates app badge number to 1 when the notification is from the same site.
    func test_receiving_notification_from_the_same_site_updates_app_badge_number() async {
        // Arrange
        application.applicationState = .background
        // A site ID and the default stores are required to update the application badge number.
        let stores = DefaultStoresManager.testingInstance
        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: stores,
                                                               userNotificationsCenter: self.userNotificationCenter)
            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        let siteID = Int64(123)
        stores.updateDefaultStore(storeID: siteID)
        XCTAssertEqual(application.applicationIconBadgeNumber, .min)

        // Action
        let userInfo = notificationPayload(badgeCount: 10, type: .comment, siteID: siteID)
        _ = await manager.handleRemoteNotificationInTheBackground(userInfo: userInfo)

        // Assert
        XCTAssertEqual(application.applicationIconBadgeNumber, AppIconBadgeNumber.hasUnreadPushNotifications)
        XCTAssertFalse(userNotificationCenter.removeAllNotificationsWasCalled)
    }

    /// Verifies that `handleNotification` twice does not change app badge number from 1 when both notifications are from the same site.
    func test_receiving_two_notifications_from_the_same_site_does_not_change_app_badge_number() async {
        // Arrange
        application.applicationState = .background
        // A site ID and the default stores are required to update the application badge number.
        let stores = DefaultStoresManager.testingInstance
        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: stores,
                                                               userNotificationsCenter: self.userNotificationCenter)
            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        let siteID = Int64(123)
        stores.updateDefaultStore(storeID: siteID)
        XCTAssertEqual(application.applicationIconBadgeNumber, .min)

        // Action
        let userInfoForTheFirstNotification = notificationPayload(badgeCount: 10, type: .comment, siteID: siteID)
        let userInfoForTheSecondNotification = notificationPayload(badgeCount: 2, type: .storeOrder, siteID: siteID)
        _ = await manager.handleRemoteNotificationInTheBackground(userInfo: userInfoForTheFirstNotification)
        _ = await manager.handleRemoteNotificationInTheBackground(userInfo: userInfoForTheSecondNotification)

        // Assert
        XCTAssertEqual(application.applicationIconBadgeNumber, AppIconBadgeNumber.hasUnreadPushNotifications)
        XCTAssertFalse(userNotificationCenter.removeAllNotificationsWasCalled)
    }

    /// Verifies that `handleNotification` clears app badge number without clearing push notifications when the notification is from a different site.
    func test_receiving_notification_from_a_different_site_clears_app_badge_number_only() async {
        // Arrange
        application.applicationState = .background
        // A site ID and the default stores are required to update the application badge number.
        let stores = DefaultStoresManager.testingInstance
        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: stores,
                                                               userNotificationsCenter: self.userNotificationCenter)
            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()
        stores.authenticate(credentials: SessionSettings.wpcomCredentials)
        stores.updateDefaultStore(storeID: 123)
        XCTAssertEqual(application.applicationIconBadgeNumber, .min)

        // Action
        let userInfo = notificationPayload(badgeCount: 10, type: .comment, siteID: 556)
        _ = await manager.handleRemoteNotificationInTheBackground(userInfo: userInfo)

        // Assert
        XCTAssertEqual(application.applicationIconBadgeNumber, AppIconBadgeNumber.clearsBadgeOnly)
        XCTAssertFalse(userNotificationCenter.removeAllNotificationsWasCalled)
    }

    /// Verifies that `resetBadgeCountForAllStores` clears app badge number and push notifications.
    func test_resetBadgeCountForAllStores_clears_app_badge_number_and_push_notifications() {
        // Arrange
        // The default stores are required to update the application badge number.
        let stores = DefaultStoresManager.testingInstance
        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: stores,
                                                               userNotificationsCenter: self.userNotificationCenter)
            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()
        application.applicationIconBadgeNumber = 90

        // Action
        waitFor { promise in
            self.manager.resetBadgeCountForAllStores {
                promise(())
            }
        }

        // Assert
        XCTAssertEqual(application.applicationIconBadgeNumber, AppIconBadgeNumber.clearsBadgeAndPotentiallyAllPushNotifications)
        XCTAssertTrue(userNotificationCenter.removeAllNotificationsWasCalled)
    }

    func test_handleNotification_displays_inApp_notice_when_enableInAppNotifications() async throws {
        // Given
        let payload = notificationPayload(title: Sample.defaultTitle,
                                          subtitle: Sample.defaultSubtitle,
                                          message: Sample.defaultMessage)
        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: self.storesManager,
                                                               userNotificationsCenter: self.userNotificationCenter)

            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()

        application.applicationState = .active
        manager.disableInAppNotifications()

        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        XCTAssertTrue(application.presentInAppMessages.isEmpty, "Initial state: No in-app notification is received while disableInAppNotifications")

        // When
        manager.enableInAppNotifications()

        let newNotification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(newNotification)

        // Then
        XCTAssertEqual(application.presentInAppMessages.first?.title, Sample.defaultTitle)
        XCTAssertEqual(application.presentInAppMessages.first?.subtitle, Sample.defaultSubtitle)
        XCTAssertEqual(application.presentInAppMessages.first?.message, Sample.defaultMessage)
    }

    func test_handleNotification_does_not_display_inApp_notice_when_disableInAppNotifications() async throws {
        let payload = notificationPayload(title: Sample.defaultTitle,
                                          subtitle: Sample.defaultSubtitle,
                                          message: Sample.defaultMessage)
        manager = {
            let configuration = PushNotificationsConfiguration(application: self.application,
                                                               defaults: self.defaults,
                                                               storesManager: self.storesManager,
                                                               userNotificationsCenter: self.userNotificationCenter)

            return PushNotificationsManager(configuration: configuration, backgroundSynchronizerFactory: backgroundSynchronizerFactory)
        }()

        // When
        application.applicationState = .active
        manager.disableInAppNotifications()

        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        XCTAssertTrue(application.presentInAppMessages.isEmpty)
    }

    func test_registerDeviceToken_when_self_driven_gate_enabled_registers_self_driven_token_and_disables_WPCom_notifications() async {
        // Given
        defaults.set("456", forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceID)
        mockSelfDrivenRegistrationActions(token: 123)
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(99)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        manager = makeManager(featureFlagService: featureFlagService)

        // Wait for eligibility check to complete
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            XCTFail("Invalid sample token")
            return
        }

        let registrationExpectation = expectation(description: "Registration completed")
        registrationExpectation.assertForOverFulfill = false
        storesManager.whenReceivingAction(ofType: AccountAction.self) { _ in
            registrationExpectation.fulfill()
        }

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [registrationExpectation], timeout: 1.0)

        // Then
        // It dispatches the self-driven registration action
        let notificationActions = storesManager.receivedActions.compactMap { $0 as? NotificationAction }
        XCTAssertTrue(notificationActions.contains(where: {
            if case .registerDeviceForSelfDrivenPushNotifications = $0 { return true }
            return false
        }))

        // It does not clear WPcom token
        XCTAssertNotNil(defaults.value(forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceToken))

        // It persists Woo token and registered site ID
        XCTAssertNotNil(defaults.value(forKey: PushNotificationSharedConstants.UserDefaultsKeys.wooPushNotificationToken))
        XCTAssertNotNil(defaults.value(forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications))

        // It dispatches the WPCom PN setting update to disable mobile PNs from WPCom for the current siteID and deviceID
        let accountActions = storesManager.receivedActions.compactMap { $0 as? AccountAction }
        XCTAssertTrue(accountActions.contains(where: {
            if case let .updateNotificationSettings(settings, _) = $0,
               let blog = settings.blogs.first(where: { $0.blogID == 99 }),
               let device = blog.devices.first(where: { $0.deviceID == 456 }),
               device.newComment == false,
               device.storeOrder == false {
                return true
            }
            return false
        }))
    }

    // MARK: - Self-driven OFF: migrate Woo push registrations back to WPCom
    //
    // Sites with a WPCom fallback (visible + full Jetpack) are re-enabled on WPCom first and
    // unregistered from their store only once that succeeds; sites without one (hidden,
    // Jetpack CP, site-credentials) are unregistered unconditionally. The store-side record ID
    // is recovered by re-registering (the create endpoint upserts) before deleting.

    private func waitForMigration(file: StaticString = #filePath, line: UInt = #line, until condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                return XCTFail("Push registration migration timed out", file: file, line: line)
            }
            await Task.yield()
        }
    }

    func test_registerDeviceToken_when_FF_off_with_prior_woo_registration_then_reenables_wpcom_and_deletes_woo_registration() async {
        // Given — a fallback-capable site registered while the FF was ON; the device token is
        // unchanged, so the migration must not wait for a rotation.
        manager = await makeMigrationScenario(analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        seedStoredDeviceToken(sampleTokenData.hexString)
        stubUpdateNotificationSettings(result: .success(()))
        stubFallbackWooActions()

        // When
        manager.registerDeviceToken(with: sampleTokenData)
        await waitForMigration { self.manager.siteIDsRegisteredForWooPNs.isEmpty }

        // Then — WPCom re-enabled first, then the Woo record deleted and the local state cleared.
        assertReenabledWPComPushNotifications()
        assertDeletedWooPushToken(siteID: 99)
        assertWooRegistrationCleared()
        XCTAssertTrue(analyticsProvider.receivedEvents.contains("wpcom_device_enable_push_notifications_success"))
        XCTAssertTrue(analyticsProvider.receivedEvents.contains("woo_push_token_delete_success"))
    }

    func test_registerDeviceToken_when_FF_off_and_reenable_fails_then_keeps_fallback_site_on_woo_push() async {
        // Given
        manager = await makeMigrationScenario(analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        stubUpdateNotificationSettings(result: .failure(NSError(domain: "test", code: 1)))
        stubFallbackWooActions()

        // When
        manager.registerDeviceToken(with: sampleTokenData)

        // Then — WPCom did not take over: the site stays on Woo push (which still delivers) and
        // its store-side record is kept, so the next launch retries the migration.
        XCTAssertFalse(dispatchedUnregisterWooPushToken)
        XCTAssertEqual(manager.siteIDsRegisteredForWooPNs, [99])
        XCTAssertEqual(manager.wooPushNotificationToken, "555")
        XCTAssertTrue(analyticsProvider.receivedEvents.contains("wpcom_device_enable_push_notifications_error"))
    }

    func test_registerDeviceToken_when_FF_off_with_no_prior_woo_registration_then_registers_wpcom_without_settings_changes() async {
        // Given — never used Woo-driven PNs.
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(99)
        manager = await makeFallbackManagerWithFFOff()
        stubFallbackWooActions()

        // When
        manager.registerDeviceToken(with: sampleTokenData)

        // Then — plain WPCom registration, no settings writes, no Woo deletes.
        XCTAssertTrue(dispatchedRegisterDotcomDevice)
        XCTAssertTrue(blogIDsWithWPComSettingsWrites.isEmpty)
        XCTAssertFalse(dispatchedUnregisterWooPushToken)
    }

    func test_registerDeviceToken_when_FF_off_and_site_credentials_user_then_deletes_woo_registration_without_wpcom_calls() async {
        // Given
        manager = await makeMigrationScenario(credentials: SessionSettings.applicationPasswordCredentials)
        stubFallbackWooActions()

        // When
        manager.registerDeviceToken(with: sampleTokenData)
        await waitForMigration { self.manager.siteIDsRegisteredForWooPNs.isEmpty }

        // Then — no WPCom fallback exists: the Woo registration is deleted unconditionally and
        // no WPCom call is made.
        assertDeletedWooPushToken(siteID: 99)
        assertWooRegistrationCleared()
        XCTAssertFalse(dispatchedRegisterDotcomDevice)
        XCTAssertTrue(blogIDsWithWPComSettingsWrites.isEmpty)
    }

    func test_registerDeviceToken_when_FF_off_then_hidden_and_jetpack_cp_sites_are_deleted_without_wpcom_reenable() async {
        // Given — 99 is fallback-capable, 100 is hidden, 101 is Jetpack CP (no Jetpack plugin,
        // WPCom can't deliver to it).
        manager = await makeMigrationScenario(registeredSiteIDs: "99,100,101", sites: [
            (99, "https://example.com", true, true, true),
            (100, "https://hidden.example.com", true, true, true),
            (101, "https://jcp.example.com", false, false, true)
        ])
        UserDefaults.standard.saveHiddenStoreIDs([100])
        addTeardownBlock {
            UserDefaults.standard.saveHiddenStoreIDs([])
        }
        stubUpdateNotificationSettings(result: .success(()))
        stubFallbackWooActions()

        // When
        manager.registerDeviceToken(with: sampleTokenData)
        await waitForMigration { self.manager.siteIDsRegisteredForWooPNs.isEmpty }

        // Then — only the fallback-capable site gets a WPCom settings write; all three Woo
        // records are deleted and the local state is cleared.
        assertReenabledWPComPushNotifications(blogID: 99)
        XCTAssertEqual(blogIDsWithWPComSettingsWrites, [99])
        [Int64(99), 100, 101].forEach { assertDeletedWooPushToken(siteID: $0) }
        assertWooRegistrationCleared()
    }

    func test_registerDeviceToken_when_FF_off_and_woo_delete_fails_then_keeps_site_marked_for_retry() async {
        // Given
        manager = await makeMigrationScenario(analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        stubUpdateNotificationSettings(result: .success(()))
        stubFallbackWooActions(unregisterResult: .failure(NSError(domain: "test", code: 1)))

        // When
        manager.registerDeviceToken(with: sampleTokenData)
        await waitForMigration { self.dispatchedUnregisterWooPushToken }

        // Then — the store still holds a live registration: the site stays marked so the delete
        // retries on the next launch, and the failure is visible in Tracks.
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(manager.siteIDsRegisteredForWooPNs, [99])
        XCTAssertEqual(manager.wooPushNotificationToken, "555")
        XCTAssertTrue(analyticsProvider.receivedEvents.contains("woo_push_token_delete_error"))
    }

    func test_registerDeviceToken_when_wpcom_device_is_missing_then_registers_wpcom_device() async {
        // Given
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(99)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        manager = makeManager(featureFlagService: featureFlagService)

        // Wait for eligibility check to complete
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            XCTFail("Invalid sample token")
            return
        }

        let fallbackExpectation = expectation(description: "WPCom device registration attempted")
        fallbackExpectation.assertForOverFulfill = false
        let registrationExpectation = expectation(description: "Woo registration attempted")
        registrationExpectation.assertForOverFulfill = false
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            switch action {
            case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion):
                onCompletion(.failure(NSError(domain: "Failure", code: 404)))
                registrationExpectation.fulfill()
            case .registerDevice:
                fallbackExpectation.fulfill()
            default:
                break
            }
        }

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [fallbackExpectation, registrationExpectation], timeout: 1.0)

        // Then
        // It dispatches the WPCom device registration request
        let notificationActions = storesManager.receivedActions.compactMap { $0 as? NotificationAction }
        XCTAssertTrue(notificationActions.contains(where: {
            if case .registerDevice = $0 { return true }
            return false
        }))
    }

    func test_registerDeviceToken_when_rest_returns_rest_no_route_then_unmarks_site_and_saves_next_check() async {
        // Given
        let siteID: Int64 = 99
        seedPriorWooRegistration(siteIDs: "99")
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(siteID)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        manager = makeManager(featureFlagService: featureFlagService)

        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        let registrationExpectation = expectation(description: "Registration attempted")
        registrationExpectation.assertForOverFulfill = false
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion) = action {
                onCompletion(.failure(NetworkError.notFound(response: Data(#"{"code":"rest_no_route"}"#.utf8))))
                registrationExpectation.fulfill()
            }
        }

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [registrationExpectation], timeout: 1.0)

        // Then
        let storedSiteIDs = defaults.string(
            forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications
        ) ?? ""
        XCTAssertFalse(storedSiteIDs.contains("\(siteID)"), "Site ID should be unmarked after 404 error")
        XCTAssertEqual(nextCheck(for: siteID), now.addingTimeInterval(24 * 60 * 60))
    }

    func test_registerDeviceToken_when_plugin_version_is_compatible_then_proceeds_with_registration() async {
        // Given
        let siteID: Int64 = 99
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(siteID)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        // Set up mock plugin version checker to return compatible version
        let mockChecker = MockPluginVersionChecker()
        mockChecker.result = .success(.compatible)
        let mockCheckerFactory = MockPluginVersionCheckerFactory(checker: mockChecker)

        manager = makeManager(featureFlagService: featureFlagService, pluginVersionCheckerFactory: mockCheckerFactory)

        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        let registrationExpectation = expectation(description: "Registration attempted")
        registrationExpectation.assertForOverFulfill = false
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion) = action {
                onCompletion(.success(.init(tokenID: 42, blogID: nil)))
                registrationExpectation.fulfill()
            }
        }

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [registrationExpectation], timeout: 1.0)

        // Then
        let storedSiteIDs = defaults.string(
            forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications
        ) ?? ""
        XCTAssertTrue(storedSiteIDs.contains("\(siteID)"), "Site ID should be marked as registered when plugin version is compatible")
    }

    func test_registerSelfDrivenPushNotificationFlow_when_remote_config_raises_min_Woo_version_then_checks_and_reports_that_version() async {
        // Given
        let siteID: Int64 = 99
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(siteID)
        let checker = MockPluginVersionChecker()
        checker.result = .success(.incompatible(currentVersion: "10.9.2", requiredVersion: "11.0"))
        let factory = MockPluginVersionCheckerFactory(checker: checker)
        var remoteConfig = MockRemoteConfig()
        remoteConfig.values["push_notifications_min_woo_version"] = .string("11.0")
        manager = makeManager(pluginVersionCheckerFactory: factory, remoteConfig: remoteConfig)

        // When
        let result = await withCheckedContinuation { continuation in
            manager.registerSelfDrivenPushNotificationFlow(with: Sample.deviceToken, siteID: siteID) { continuation.resume(returning: $0) }
        }

        // Then
        XCTAssertEqual(factory.minimumVersions, ["11.0"])
        guard case .failure(let error) = result else {
            return XCTFail("Expected an incompatible plugin failure, got \(result)")
        }
        XCTAssertTrue(String(describing: error).contains(#"requiredVersion: "11.0""#))
    }

    func test_registerDeviceToken_when_plugin_version_check_fails_then_proceeds_with_registration() async {
        // Given
        let siteID: Int64 = 99
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(siteID)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        // Set up mock plugin version checker to throw an error
        let mockChecker = MockPluginVersionChecker()
        mockChecker.result = .failure(NSError(domain: "test", code: -1))
        let mockCheckerFactory = MockPluginVersionCheckerFactory(checker: mockChecker)

        manager = makeManager(featureFlagService: featureFlagService, pluginVersionCheckerFactory: mockCheckerFactory)

        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        // Registration should still proceed even when version check fails
        let registrationExpectation = expectation(description: "Registration attempted")
        registrationExpectation.assertForOverFulfill = false
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion) = action {
                onCompletion(.success(.init(tokenID: 42, blogID: nil)))
                registrationExpectation.fulfill()
            }
        }

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [registrationExpectation], timeout: 1.0)

        // Then - registration should have proceeded despite version check failure
        let storedSiteIDs = defaults.string(
            forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications
        ) ?? ""
        XCTAssertTrue(storedSiteIDs.contains("\(siteID)"), "Site ID should be registered even when version check fails")
    }

    func test_registerDeviceToken_when_token_changes_then_clears_registered_sites_before_reregistration() async {
        // Given — site is registered with an old token
        let siteID: Int64 = 99
        defaults.set("\(siteID)", forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications)
        defaults.set("old-token", forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceToken)
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(siteID)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        manager = makeManager(featureFlagService: featureFlagService)

        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        // Wait for both the WPCom device registration and the automatic Woo refresh to complete.
        let fallbackExpectation = expectation(description: "WPCom device registration attempted")
        fallbackExpectation.assertForOverFulfill = false
        let registrationExpectation = expectation(description: "Woo registration attempted")
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            switch action {
            case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion):
                onCompletion(.failure(NetworkError.unacceptableStatusCode(statusCode: 500)))
                registrationExpectation.fulfill()
            case .registerDevice:
                fallbackExpectation.fulfill()
            default:
                break
            }
        }

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When — new token arrives, clearing previously registered sites
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [fallbackExpectation, registrationExpectation], timeout: 1.0)

        // Then — site was cleared from registered list due to token change, and re-registration failed
        let storedSiteIDs = defaults.string(
            forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications
        ) ?? ""
        XCTAssertFalse(storedSiteIDs.contains("\(siteID)"),
                       "Site should be cleared from registered list when token changes")
    }

    // MARK: - Multi-site registration tests

    func test_registerDeviceToken_when_self_driven_enabled_then_registers_all_sites() async {
        // Given
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        await insertSitesIntoStorage(siteIDs: [100, 200, 300])

        manager = makeManager(featureFlagService: featureFlagService)
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        var registeredSiteIDs = Set<Int64>()
        let allRegisteredExpectation = expectation(description: "All sites registered")
        allRegisteredExpectation.expectedFulfillmentCount = 3
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, _, onCompletion) = action {
                registeredSiteIDs.insert(siteID)
                onCompletion(.success(.init(tokenID: Int64(siteID + 1000), blogID: nil)))
                allRegisteredExpectation.fulfill()
            }
        }

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [allRegisteredExpectation], timeout: 2.0)

        // Then
        XCTAssertEqual(registeredSiteIDs, [100, 200, 300])

        let storedSiteIDs = defaults.string(
            forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications
        ) ?? ""
        XCTAssertTrue(storedSiteIDs.contains("100"))
        XCTAssertTrue(storedSiteIDs.contains("200"))
        XCTAssertTrue(storedSiteIDs.contains("300"))
    }

    func test_registerDeviceToken_when_some_sites_fail_then_other_sites_still_registered() async {
        // Given
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        await insertSitesIntoStorage(siteIDs: [100, 200, 300])

        manager = makeManager(featureFlagService: featureFlagService)
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        let allAttemptedExpectation = expectation(description: "All sites attempted")
        allAttemptedExpectation.expectedFulfillmentCount = 3
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, _, onCompletion) = action {
                if siteID == 200 {
                    onCompletion(.failure(NSError(domain: "test", code: 500)))
                } else {
                    onCompletion(.success(.init(tokenID: Int64(siteID + 1000), blogID: nil)))
                }
                allAttemptedExpectation.fulfill()
            }
        }

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [allAttemptedExpectation], timeout: 2.0)

        // Then
        let storedSiteIDs = defaults.string(
            forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications
        ) ?? ""
        XCTAssertTrue(storedSiteIDs.contains("100"), "Site 100 should be registered")
        XCTAssertTrue(storedSiteIDs.contains("300"), "Site 300 should be registered")
    }

    func test_registerDeviceToken_when_registered_sites_have_no_next_check_then_registers_them_again() async {
        // Given
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        defaults.set("100,200", forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        await insertSitesIntoStorage(siteIDs: [100, 200, 300])

        manager = makeManager(featureFlagService: featureFlagService)
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        var registeredSiteIDs = Set<Int64>()
        let registrationExpectation = expectation(description: "All visible sites attempted")
        registrationExpectation.expectedFulfillmentCount = 3
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, _, onCompletion) = action {
                registeredSiteIDs.insert(siteID)
                onCompletion(.success(.init(tokenID: Int64(siteID + 1000), blogID: nil)))
                registrationExpectation.fulfill()
            }
        }

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [registrationExpectation], timeout: 1.0)

        // Then — every visible Woo site is refreshed, including sites already registered.
        XCTAssertEqual(registeredSiteIDs, [100, 200, 300])
        [100, 200, 300].forEach { XCTAssertEqual(nextCheck(for: $0), now.addingTimeInterval(24 * 60 * 60)) }
    }

    func test_registerDeviceToken_when_multiple_sites_then_token_register_events_carry_target_site_properties() async throws {
        // Given — two stored sites with distinct URLs and capability flags; selected site is site 100.
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        await insertSitesIntoStorageWithCapabilities([
            (siteID: 100, url: "https://alpha.example", isWPCom: true, isJetpackInstalled: true, isJetpackConnected: true),
            (siteID: 200, url: "https://beta.example", isWPCom: false, isJetpackInstalled: false, isJetpackConnected: false)
        ])

        manager = makeManager(featureFlagService: featureFlagService, analytics: analytics)
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        // Site 100 succeeds and site 200 fails; the shared action stub handles both results.
        let fallbackExpectation = expectation(description: "WPCom device registration attempted")
        fallbackExpectation.assertForOverFulfill = false
        let registrationExpectation = expectation(description: "Woo registrations completed")
        registrationExpectation.expectedFulfillmentCount = 2
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            switch action {
            case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, _, onCompletion):
                if siteID == 200 {
                    onCompletion(.failure(NSError(domain: "test", code: 500)))
                } else {
                    onCompletion(.success(.init(tokenID: Int64(siteID + 1000), blogID: nil)))
                }
                registrationExpectation.fulfill()
            case .registerDevice:
                fallbackExpectation.fulfill()
            default:
                break
            }
        }

        let tokenAsData = try XCTUnwrap(Sample.deviceToken.data(using: .utf8))

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [fallbackExpectation, registrationExpectation], timeout: 2.0)

        // Then — each event carries the target site's identifiers and capability flags, not the selected site's.
        let successIndex = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: "woo_push_token_register_success"),
                                         "Expected a woo_push_token_register_success event for the site that succeeded")
        let successProperties = analyticsProvider.receivedProperties[successIndex]
        XCTAssertEqual(successProperties["blog_id"] as? Int64, 100)
        XCTAssertEqual(successProperties["site_url"] as? String, "https://alpha.example")
        XCTAssertEqual(successProperties["is_wpcom_store"] as? Bool, true)
        XCTAssertEqual(successProperties["is_jetpack_installed"] as? Bool, true)
        XCTAssertEqual(successProperties["is_jetpack_connected"] as? Bool, true)

        let errorIndex = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: "woo_push_token_register_error"),
                                       "Expected a woo_push_token_register_error event for the site that failed")
        let errorProperties = analyticsProvider.receivedProperties[errorIndex]
        XCTAssertEqual(errorProperties["blog_id"] as? Int64, 200)
        XCTAssertEqual(errorProperties["site_url"] as? String, "https://beta.example")
        XCTAssertEqual(errorProperties["is_wpcom_store"] as? Bool, false)
        XCTAssertEqual(errorProperties["is_jetpack_installed"] as? Bool, false)
        XCTAssertEqual(errorProperties["is_jetpack_connected"] as? Bool, false)
    }

    func test_registerDeviceToken_when_target_site_is_not_the_selected_site_then_forces_jetpack_tunnel() async throws {
        // Given — selected site is 100, storage has two WC-active sites.
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        await insertSitesIntoStorage(siteIDs: [100, 200])

        manager = makeManager(featureFlagService: featureFlagService)
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        // Capture the REST-fallback flag per target site.
        var restFallbackBySite: [Int64: Bool] = [:]
        let bothAttempted = expectation(description: "Both sites attempted")
        bothAttempted.expectedFulfillmentCount = 2
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, availableAsRESTRequest, onCompletion) = action {
                restFallbackBySite[siteID] = availableAsRESTRequest
                onCompletion(.success(.init(tokenID: Int64(siteID + 1000), blogID: nil)))
                bothAttempted.fulfill()
            }
        }

        let tokenAsData = try XCTUnwrap(Sample.deviceToken.data(using: .utf8))

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [bothAttempted], timeout: 2.0)

        // Then — selected site may use REST fastpath; non-selected site must force the Jetpack tunnel.
        XCTAssertEqual(restFallbackBySite[100], true, "Selected site should allow REST fallback")
        XCTAssertEqual(restFallbackBySite[200], false, "Non-selected site must force Jetpack tunnel to avoid mis-routing")
    }

    func test_registerDeviceToken_when_site_credentials_login_then_token_register_event_uses_session_default_site() async throws {
        // Given — site-credentials style login: the session holds the site, but storage doesn't.
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        storesManager.authenticate(credentials: SessionSettings.wporgCredentials)
        storesManager.sessionManager.setStoreId(500)
        storesManager.updateDefaultStore(Yosemite.Site.fake().copy(
            siteID: 500,
            url: "https://gamma.example",
            isJetpackThePluginInstalled: true,
            isJetpackConnected: false,
            isWordPressComStore: false
        ))
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        // Deliberately do NOT insert any sites into storage — this mirrors the site-creds path
        // where `restoreWordPressSite` writes only to `sessionManager.defaultSite`.

        manager = makeManager(featureFlagService: featureFlagService, analytics: analytics)
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        let registrationExpectation = expectation(description: "Site registered")
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, _, onCompletion) = action {
                onCompletion(.success(.init(tokenID: Int64(siteID + 1000), blogID: nil)))
                registrationExpectation.fulfill()
            }
        }

        let tokenAsData = try XCTUnwrap(Sample.deviceToken.data(using: .utf8))

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [registrationExpectation], timeout: 2.0)

        // Then — the event picks up the session's default site even though storage is empty.
        let successIndex = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: "woo_push_token_register_success"),
                                         "Expected a woo_push_token_register_success event")
        let successProperties = analyticsProvider.receivedProperties[successIndex]
        XCTAssertEqual(successProperties["blog_id"] as? Int64, 500)
        XCTAssertEqual(successProperties["site_url"] as? String, "https://gamma.example")
        XCTAssertEqual(successProperties["is_wpcom_store"] as? Bool, false)
        XCTAssertEqual(successProperties["is_jetpack_installed"] as? Bool, true)
        XCTAssertEqual(successProperties["is_jetpack_connected"] as? Bool, false)
    }

    // MARK: - Self-driven push token deletion analytics

    func test_unregisterFromWooPushNotificationsIfPossible_when_unregistration_succeeds_then_tracks_delete_success_with_target_site_properties() async throws {
        // Given — selected site 100 is stored with distinct properties and a Woo push token is registered.
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        defaults.set("1100", forKey: PushNotificationSharedConstants.UserDefaultsKeys.wooPushNotificationToken)

        await insertSitesIntoStorageWithCapabilities([
            (siteID: 100, url: "https://alpha.example", isWPCom: true, isJetpackInstalled: true, isJetpackConnected: true)
        ])

        manager = makeManager(analytics: analytics)

        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .unregisterFromSelfDrivenPushNotifications(_, _, _, onCompletion) = action {
                onCompletion(.success(()))
            }
        }

        // When
        let completionExpectation = expectation(description: "Unregistration completed")
        manager.unregisterFromWooPushNotificationsIfPossible(siteID: 100) { _ in
            completionExpectation.fulfill()
        }
        await fulfillment(of: [completionExpectation], timeout: 1.0)

        // Then — the event carries the target site's identifiers and capability flags.
        let successIndex = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: "woo_push_token_delete_success"),
                                         "Expected a woo_push_token_delete_success event")
        let successProperties = analyticsProvider.receivedProperties[successIndex]
        XCTAssertEqual(successProperties["blog_id"] as? Int64, 100)
        XCTAssertEqual(successProperties["site_url"] as? String, "https://alpha.example")
        XCTAssertEqual(successProperties["is_wpcom_store"] as? Bool, true)
        XCTAssertFalse(analyticsProvider.receivedEvents.contains("woo_push_token_delete_error"))
    }

    func test_unregisterFromWooPushNotificationsIfPossible_when_unregistration_fails_then_tracks_delete_error_with_error_properties() async throws {
        // Given — same setup as the success case, but the unregistration action fails.
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        defaults.set("1100", forKey: PushNotificationSharedConstants.UserDefaultsKeys.wooPushNotificationToken)

        await insertSitesIntoStorageWithCapabilities([
            (siteID: 100, url: "https://alpha.example", isWPCom: true, isJetpackInstalled: true, isJetpackConnected: true)
        ])

        manager = makeManager(analytics: analytics)

        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .unregisterFromSelfDrivenPushNotifications(_, _, _, onCompletion) = action {
                onCompletion(.failure(NSError(domain: "test", code: 500)))
            }
        }

        // When
        let completionExpectation = expectation(description: "Unregistration completed")
        manager.unregisterFromWooPushNotificationsIfPossible(siteID: 100) { _ in
            completionExpectation.fulfill()
        }
        await fulfillment(of: [completionExpectation], timeout: 1.0)

        // Then — the event carries the target site's identifiers plus the generic error fields.
        let errorIndex = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: "woo_push_token_delete_error"),
                                       "Expected a woo_push_token_delete_error event")
        let errorProperties = analyticsProvider.receivedProperties[errorIndex]
        XCTAssertEqual(errorProperties["blog_id"] as? Int64, 100)
        XCTAssertEqual(errorProperties["site_url"] as? String, "https://alpha.example")
        XCTAssertEqual(errorProperties["error_domain"] as? String, "test")
        XCTAssertEqual(errorProperties["error_code"] as? String, "500")
        XCTAssertFalse(analyticsProvider.receivedEvents.contains("woo_push_token_delete_success"))
    }

    func test_unregisterFromWooPushNotificationsIfPossible_when_no_token_is_stored_then_completes_without_tracking() async {
        // Given — a selected site but no Woo push token, so there is nothing to delete.
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)

        manager = makeManager(analytics: analytics)

        // When
        let completionExpectation = expectation(description: "Unregistration completed")
        manager.unregisterFromWooPushNotificationsIfPossible(siteID: 100) { result in
            if case .failure = result {
                XCTFail("Expected success when there is no token to delete")
            }
            completionExpectation.fulfill()
        }
        await fulfillment(of: [completionExpectation], timeout: 1.0)

        // Then — no deletion happened, so no delete events should be tracked.
        XCTAssertFalse(analyticsProvider.receivedEvents.contains("woo_push_token_delete_success"))
        XCTAssertFalse(analyticsProvider.receivedEvents.contains("woo_push_token_delete_error"))
    }

    func test_registerDeviceToken_when_storage_is_empty_then_falls_back_to_current_siteID() async {
        // Given — no sites in storage, but defaultStoreID is set
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(99)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        // No insertSitesIntoStorage — storage is empty
        manager = makeManager(featureFlagService: featureFlagService)
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        var registeredSiteIDs = Set<Int64>()
        let registrationExpectation = expectation(description: "Registration attempted")
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, _, onCompletion) = action {
                registeredSiteIDs.insert(siteID)
                onCompletion(.success(.init(tokenID: Int64(siteID + 1000), blogID: nil)))
                registrationExpectation.fulfill()
            }
        }

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [registrationExpectation], timeout: 1.0)

        // Then — falls back to current siteID (99)
        XCTAssertEqual(registeredSiteIDs, [99])
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_all_stores_have_future_next_checks_then_makes_no_network_calls() async {
        // Given
        let checker = MockPluginVersionChecker()
        var checkerCalls = 0
        checker.onCheckCompatibility = { checkerCalls += 1 }
        manager = await makeSelfDrivenManager(
            siteIDs: [100, 200],
            pluginVersionCheckerFactory: MockPluginVersionCheckerFactory(checker: checker)
        )
        seedNextCheck(now.addingTimeInterval(60 * 60), siteID: 100)
        seedNextCheck(now.addingTimeInterval(60 * 60), siteID: 200)
        stubWooPushActions()
        let actionCount = pushNetworkActionCount

        // When
        manager.registerDeviceToken(with: sampleTokenData)
        await manager.refreshWooPushRegistrationsIfNeeded()

        // Then
        XCTAssertEqual(pushNetworkActionCount, actionCount)
        XCTAssertEqual(checkerCalls, 0)
        XCTAssertTrue(registrationAttempts.isEmpty)
        XCTAssertFalse(dispatchedRegisterDotcomDevice)
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_next_check_is_due_or_too_far_ahead_then_registers_store_again() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100, 200, 300, 400], registeredSiteIDs: "100")
        seedNextCheck(now, siteID: 100)
        seedNextCheck(now.addingTimeInterval(25 * 60 * 60), siteID: 200)
        seedNextCheck(now.addingTimeInterval(23 * 60 * 60), siteID: 300)
        stubWooPushActions()

        // When
        await manager.refreshWooPushRegistrationsIfNeeded()

        // Then
        XCTAssertEqual(Set(registrationAttempts), Set([100, 200, 400]))
        XCTAssertEqual(nextCheck(for: 100), now.addingTimeInterval(24 * 60 * 60))
        XCTAssertEqual(nextCheck(for: 200), now.addingTimeInterval(24 * 60 * 60))
        XCTAssertEqual(nextCheck(for: 300), now.addingTimeInterval(23 * 60 * 60))
        XCTAssertEqual(nextCheck(for: 400), now.addingTimeInterval(24 * 60 * 60))
        XCTAssertFalse(blogIDsWithWPComSettingsWrites.contains(100))
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_a_store_fails_then_retries_after_four_hours() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100, 200])
        let firstPassExpectation = expectation(description: "APNs refresh attempted both stores")
        firstPassExpectation.expectedFulfillmentCount = 2
        firstPassExpectation.assertForOverFulfill = false
        var firstPassAttempts = 0
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            switch action {
            case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, _, onCompletion):
                firstPassAttempts += 1
                if siteID == 200 {
                    onCompletion(.failure(NetworkError.unacceptableStatusCode(statusCode: 500)))
                } else {
                    onCompletion(.success(.init(tokenID: siteID + 1000, blogID: nil)))
                }
                if firstPassAttempts <= 2 {
                    firstPassExpectation.fulfill()
                }
            case .registerDevice:
                XCTFail("The existing WPCom device should not be registered again")
            default:
                break
            }
        }

        // When
        manager.registerDeviceToken(with: sampleTokenData)
        await fulfillment(of: [firstPassExpectation], timeout: 2.0)
        let firstCheck = now
        await manager.refreshWooPushRegistrationsIfNeeded()

        // The failed store is not retried before the retry interval.
        now.addTimeInterval(60 * 60)
        await manager.refreshWooPushRegistrationsIfNeeded()
        XCTAssertEqual(registrationAttempts.filter { $0 == 100 }.count, 1)
        XCTAssertEqual(registrationAttempts.filter { $0 == 200 }.count, 1)

        // The failed store is retried after the retry interval.
        now.addTimeInterval(3 * 60 * 60)
        await manager.refreshWooPushRegistrationsIfNeeded()

        // Then
        XCTAssertEqual(registrationAttempts.filter { $0 == 100 }.count, 1)
        XCTAssertEqual(registrationAttempts.filter { $0 == 200 }.count, 2)
        XCTAssertTrue(manager.siteIDsRegisteredForWooPNs.contains(100))
        XCTAssertFalse(manager.siteIDsRegisteredForWooPNs.contains(200))
        XCTAssertEqual(nextCheck(for: 100), firstCheck.addingTimeInterval(24 * 60 * 60))
        XCTAssertEqual(nextCheck(for: 200), firstCheck.addingTimeInterval(8 * 60 * 60))
        XCTAssertFalse(dispatchedRegisterDotcomDevice)
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_stores_are_hidden_or_not_woo_then_registers_only_visible_woo_stores() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100, 200, 300], inactiveSiteIDs: [300])
        UserDefaults.standard.saveHiddenStoreIDs([200])
        stubWooPushActions()

        // When
        await manager.refreshWooPushRegistrationsIfNeeded()

        // Then
        XCTAssertEqual(registrationAttempts, [100])
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_store_returns_noRestRoute_then_restores_wpcom_and_skips_store_until_next_check() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100, 200], registeredSiteIDs: "100,200", jetpackCPSiteIDs: [200])
        stubWooPushActions(results: [
            100: .failure(DotcomError.noRestRoute()),
            200: .failure(DotcomError.noRestRoute())
        ])
        stubUpdateNotificationSettings(result: .success(()))

        // When
        let firstCheck = now
        await manager.refreshWooPushRegistrationsIfNeeded()
        now.addTimeInterval(60 * 60)
        await manager.refreshWooPushRegistrationsIfNeeded()

        // Then
        XCTAssertFalse(manager.siteIDsRegisteredForWooPNs.contains(100))
        XCTAssertFalse(manager.siteIDsRegisteredForWooPNs.contains(200))
        XCTAssertEqual(nextCheck(for: 100), firstCheck.addingTimeInterval(24 * 60 * 60))
        XCTAssertEqual(nextCheck(for: 200), firstCheck.addingTimeInterval(24 * 60 * 60))
        assertReenabledWPComPushNotifications(blogID: 100, deviceID: 456)
        XCTAssertEqual(Set(registrationAttempts), Set([100, 200]))
        XCTAssertEqual(blogIDsWithWPComSettingsWrites, [100])
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_store_returns_other_404_then_keeps_registration_and_retries_after_four_hours() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100], registeredSiteIDs: "100")
        stubWooPushActions(results: [100: .failure(NetworkError.notFound())])

        // When
        await manager.refreshWooPushRegistrationsIfNeeded()
        now.addTimeInterval(4 * 60 * 60)
        await manager.refreshWooPushRegistrationsIfNeeded()

        // Then
        XCTAssertTrue(manager.siteIDsRegisteredForWooPNs.contains(100))
        XCTAssertEqual(nextCheck(for: 100), now.addingTimeInterval(4 * 60 * 60))
        XCTAssertEqual(registrationAttempts, [100, 100])
        XCTAssertTrue(blogIDsWithWPComSettingsWrites.isEmpty)
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_wpcom_enable_fails_then_retries_after_four_hours_and_upgrades_after_success() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100], registeredSiteIDs: "100")
        stubUpdateNotificationSettings(result: .failure(NSError(domain: "test", code: 1)))
        stubWooPushActions(results: [100: .failure(DotcomError.noRestRoute())])

        // When
        let firstCheck = now
        await manager.refreshWooPushRegistrationsIfNeeded()
        XCTAssertEqual(nextCheck(for: 100), firstCheck.addingTimeInterval(4 * 60 * 60))

        now.addTimeInterval(4 * 60 * 60)
        stubUpdateNotificationSettings(result: .success(()))
        await manager.refreshWooPushRegistrationsIfNeeded()

        // Then
        XCTAssertEqual(registrationAttempts, [100, 100])
        XCTAssertEqual(blogIDsWithWPComSettingsWrites.filter { $0 == 100 }.count, 2)
        XCTAssertEqual(nextCheck(for: 100), firstCheck.addingTimeInterval(4 * 60 * 60 + 24 * 60 * 60))
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_unavailable_store_is_available_again_then_registers_and_disables_wpcom() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100])
        seedNextCheck(now.addingTimeInterval(-25 * 60 * 60), siteID: 100)
        stubWooPushActions()
        stubUpdateNotificationSettings(result: .failure(NSError(domain: "test", code: 1)))

        // When
        await manager.refreshWooPushRegistrationsIfNeeded()

        // Then
        XCTAssertTrue(manager.siteIDsRegisteredForWooPNs.contains(100))
        XCTAssertEqual(nextCheck(for: 100), now.addingTimeInterval(24 * 60 * 60))
        let settingsWrites = storesManager.receivedActions.compactMap { $0 as? AccountAction }.compactMap { action -> NotificationSettings? in
            guard case let .updateNotificationSettings(settings, _) = action else { return nil }
            return settings
        }
        guard let lastSettings = settingsWrites.last,
              let device = lastSettings.blogs.first?.devices.first else {
            return XCTFail("Expected a WPCom settings write")
        }
        XCTAssertEqual(device.newComment, false)
        XCTAssertEqual(device.storeOrder, false)
        XCTAssertEqual(device.deviceID, 456)
    }

    func test_registerSiteForSelfDrivenPushNotifications_when_logged_out_then_skips_plugin_check_and_registration() async throws {
        // Given
        let checker = MockPluginVersionChecker()
        var checkerCalls = 0
        checker.onCheckCompatibility = { checkerCalls += 1 }
        manager = await makeSelfDrivenManager(
            siteIDs: [100, 200],
            pluginVersionCheckerFactory: MockPluginVersionCheckerFactory(checker: checker)
        )
        storesManager.deauthenticate()

        // When
        try await manager.registerSiteForSelfDrivenPushNotifications(200)

        // Then
        XCTAssertEqual(checkerCalls, 0)
        XCTAssertTrue(registrationAttempts.isEmpty)
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_plugin_is_incompatible_then_restores_wpcom_and_checks_again_next_day() async {
        // Given
        let checker = MockPluginVersionChecker()
        checker.result = .success(.incompatible(currentVersion: "10.5.0", requiredVersion: "10.9.2"))
        var checkerCalls = 0
        checker.onCheckCompatibility = { checkerCalls += 1 }
        manager = await makeSelfDrivenManager(
            siteIDs: [100],
            registeredSiteIDs: "100",
            pluginVersionCheckerFactory: MockPluginVersionCheckerFactory(checker: checker)
        )
        stubWooPushActions()
        stubUpdateNotificationSettings(result: .success(()))

        // When
        let firstCheck = now
        await manager.refreshWooPushRegistrationsIfNeeded()
        now.addTimeInterval(60 * 60)
        await manager.refreshWooPushRegistrationsIfNeeded()
        XCTAssertEqual(checkerCalls, 1)
        now.addTimeInterval(24 * 60 * 60)
        await manager.refreshWooPushRegistrationsIfNeeded()

        // Then
        XCTAssertTrue(registrationAttempts.isEmpty)
        XCTAssertEqual(checkerCalls, 2)
        XCTAssertFalse(manager.siteIDsRegisteredForWooPNs.contains(100))
        XCTAssertEqual(nextCheck(for: 100), firstCheck.addingTimeInterval(25 * 60 * 60 + 24 * 60 * 60))
        assertReenabledWPComPushNotifications(blogID: 100, deviceID: 456)
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_called_during_a_refresh_then_registers_each_store_once() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100])
        var heldCompletions: [(Result<SelfDrivenPushRegistration, Error>) -> Void] = []
        let firstRegistrationStarted = expectation(description: "First registration started")
        firstRegistrationStarted.assertForOverFulfill = false
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion) = action {
                if heldCompletions.isEmpty {
                    heldCompletions.append(onCompletion)
                    firstRegistrationStarted.fulfill()
                } else {
                    onCompletion(.failure(NSError(domain: "test", code: 1)))
                }
            }
        }
        let first = Task { await self.manager.refreshWooPushRegistrationsIfNeeded() }
        await fulfillment(of: [firstRegistrationStarted], timeout: 1.0)

        // When
        let secondRefreshStarted = expectation(description: "Second refresh started")
        let secondRefreshCompleted = expectation(description: "Second refresh completed")
        secondRefreshCompleted.isInverted = true
        let second = Task {
            secondRefreshStarted.fulfill()
            await self.manager.refreshWooPushRegistrationsIfNeeded()
            secondRefreshCompleted.fulfill()
        }
        await fulfillment(of: [secondRefreshStarted], timeout: 1.0)
        await fulfillment(of: [secondRefreshCompleted], timeout: 0.25)
        guard let firstCompletion = heldCompletions.first else {
            XCTFail("Expected one held registration completion")
            heldCompletions.forEach { $0(.failure(NSError(domain: "test", code: 1))) }
            first.cancel()
            second.cancel()
            return
        }
        firstCompletion(.success(.init(tokenID: 1100, blogID: nil)))
        await first.value
        await second.value

        // Then
        XCTAssertEqual(registrationAttempts, [100])
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_logout_clears_previous_refresh_then_registers_after_login() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100])
        seedNextCheck(now, siteID: 100)
        var heldCompletions: [(Result<SelfDrivenPushRegistration, Error>) -> Void] = []
        let previousRegistrationStarted = expectation(description: "Previous registration started")
        previousRegistrationStarted.assertForOverFulfill = false
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion) = action {
                heldCompletions.append(onCompletion)
                previousRegistrationStarted.fulfill()
            }
        }
        let previousRefresh = Task { await self.manager.refreshWooPushRegistrationsIfNeeded() }
        await fulfillment(of: [previousRegistrationStarted], timeout: 1.0)

        guard heldCompletions.count == 1 else {
            XCTFail("Expected one held registration completion")
            heldCompletions.forEach { $0(.failure(NSError(domain: "test", code: 1))) }
            previousRefresh.cancel()
            return
        }
        let previousCompletion = heldCompletions.removeFirst()

        // When
        manager.unregisterForRemoteNotifications {}
        XCTAssertNil(nextCheck(for: 100))
        storesManager.deauthenticate()
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        var currentCompletions: [(Result<SelfDrivenPushRegistration, Error>) -> Void] = []
        let currentRegistrationStarted = expectation(description: "Current registration started")
        currentRegistrationStarted.assertForOverFulfill = false
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion) = action {
                currentCompletions.append(onCompletion)
                currentRegistrationStarted.fulfill()
            }
        }
        let nextRefresh = Task { @MainActor in await self.manager.refreshWooPushRegistrationsIfNeeded() }
        await fulfillment(of: [currentRegistrationStarted], timeout: 1.0)

        previousCompletion(.success(.init(tokenID: 1100, blogID: nil)))
        guard let currentCompletion = currentCompletions.first else {
            XCTFail("Expected the new session registration to be held")
            nextRefresh.cancel()
            await nextRefresh.value
            return
        }
        currentCompletion(.success(.init(tokenID: 2200, blogID: nil)))
        currentCompletions.dropFirst().forEach { $0(.failure(NSError(domain: "test", code: 1))) }
        await previousRefresh.value
        await nextRefresh.value

        // Then
        XCTAssertEqual(registrationAttempts, [100, 100])
        XCTAssertEqual(manager.wooPushNotificationToken, "2200")
        XCTAssertTrue(manager.siteIDsRegisteredForWooPNs.contains(100))
        XCTAssertEqual(nextCheck(for: 100), now.addingTimeInterval(24 * 60 * 60))
    }

    func test_refreshWooPushRegistrationsIfNeeded_when_results_arrive_after_logout_then_does_not_update_push_state() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100, 200], registeredSiteIDs: "100,200")
        defaults.set("777", forKey: PushNotificationSharedConstants.UserDefaultsKeys.wooPushNotificationToken)
        let originalNextCheck = now.addingTimeInterval(-60 * 60)
        seedNextCheck(originalNextCheck, siteID: 100)
        seedNextCheck(originalNextCheck, siteID: 200)
        var heldCompletions: [(siteID: Int64, completion: (Result<SelfDrivenPushRegistration, Error>) -> Void)] = []
        let registrationsStarted = expectation(description: "Both registrations started")
        registrationsStarted.expectedFulfillmentCount = 2
        registrationsStarted.assertForOverFulfill = false
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, _, onCompletion) = action {
                heldCompletions.append((siteID: siteID, completion: onCompletion))
                registrationsStarted.fulfill()
            }
        }
        let refresh = Task { await self.manager.refreshWooPushRegistrationsIfNeeded() }
        await fulfillment(of: [registrationsStarted], timeout: 1.0)

        guard heldCompletions.count >= 2 else {
            XCTFail("Expected held registrations for both stores")
            heldCompletions.forEach { $0.completion(.failure(NSError(domain: "test", code: 1))) }
            refresh.cancel()
            await refresh.value
            return
        }

        // When
        storesManager.deauthenticate()
        heldCompletions.forEach { held in
            if held.siteID == 100 {
                held.completion(.success(.init(tokenID: 1100, blogID: nil)))
            } else {
                held.completion(.failure(DotcomError.noRestRoute()))
            }
        }
        await refresh.value

        // Then
        XCTAssertEqual(Set(registrationAttempts), Set([100, 200]))
        XCTAssertEqual(manager.wooPushNotificationToken, "777")
        XCTAssertTrue(manager.siteIDsRegisteredForWooPNs.contains(100))
        XCTAssertTrue(manager.siteIDsRegisteredForWooPNs.contains(200))
        XCTAssertEqual(nextCheck(for: 100), originalNextCheck)
        XCTAssertEqual(nextCheck(for: 200), originalNextCheck)
        XCTAssertTrue(blogIDsWithWPComSettingsWrites.isEmpty)
    }

    func test_registerDeviceToken_when_token_changes_during_registration_then_ignores_old_failure_and_schedules_current_failure() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100])
        seedStoredDeviceToken("old-token")
        var heldCompletions: [(Result<SelfDrivenPushRegistration, Error>) -> Void] = []
        var tokens: [String] = []
        let firstRegistrationStarted = expectation(description: "First token registration started")
        firstRegistrationStarted.assertForOverFulfill = false
        let secondRegistrationStarted = expectation(description: "Second token registration started")
        secondRegistrationStarted.assertForOverFulfill = false
        let secondRegistrationCompleted = expectation(description: "Second token registration completed")
        secondRegistrationCompleted.assertForOverFulfill = false
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            switch action {
            case let .registerDeviceForSelfDrivenPushNotifications(_, device, _, _, _, _, onCompletion):
                tokens.append(device.token)
                let isSecondRegistration = tokens.count == 2
                heldCompletions.append { result in
                    onCompletion(result)
                    if isSecondRegistration {
                        secondRegistrationCompleted.fulfill()
                    }
                }
                if isSecondRegistration {
                    secondRegistrationStarted.fulfill()
                } else {
                    firstRegistrationStarted.fulfill()
                }
            case let .registerDevice(_, _, _, onCompletion):
                onCompletion(nil, nil)
            default:
                break
            }
        }
        let first = Task { await self.manager.refreshWooPushRegistrationsIfNeeded() }
        await fulfillment(of: [firstRegistrationStarted], timeout: 1.0)

        // When
        manager.registerDeviceToken(with: sampleTokenData)
        guard let firstCompletion = heldCompletions.first else {
            XCTFail("Expected one held registration completion")
            heldCompletions.forEach { $0(.failure(NSError(domain: "test", code: 1))) }
            first.cancel()
            return
        }
        firstCompletion(.failure(NetworkError.unacceptableStatusCode(statusCode: 500)))
        await fulfillment(of: [secondRegistrationStarted], timeout: 1.0)
        guard heldCompletions.count >= 2 else {
            XCTFail("Expected a second registration completion after the token changed")
            heldCompletions.dropFirst().forEach { $0(.failure(NSError(domain: "test", code: 1))) }
            await fulfillment(of: [secondRegistrationCompleted], timeout: 1.0)
            return
        }
        XCTAssertNil(manager.wooPushNotificationToken)
        XCTAssertFalse(manager.siteIDsRegisteredForWooPNs.contains(100))
        XCTAssertTrue(blogIDsWithWPComSettingsWrites.isEmpty)
        XCTAssertNil(nextCheck(for: 100))

        heldCompletions[1](.failure(NetworkError.unacceptableStatusCode(statusCode: 500)))
        await fulfillment(of: [secondRegistrationCompleted], timeout: 1.0)
        await first.value

        // Then
        XCTAssertEqual(tokens, ["old-token", sampleTokenData.hexString])
        XCTAssertNil(manager.wooPushNotificationToken)
        XCTAssertFalse(manager.siteIDsRegisteredForWooPNs.contains(100))
        XCTAssertEqual(nextCheck(for: 100), now.addingTimeInterval(4 * 60 * 60))
        XCTAssertTrue(blogIDsWithWPComSettingsWrites.isEmpty)
    }

    func test_registerDeviceToken_when_token_changes_then_registers_every_store_and_wpcom_device_again() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100, 200], registeredSiteIDs: "100")
        seedStoredDeviceToken("old-token")
        seedNextCheck(now.addingTimeInterval(-60 * 60), siteID: 100)
        seedNextCheck(now.addingTimeInterval(-60 * 60), siteID: 200)
        let registrationsStarted = expectation(description: "Both token registrations started")
        registrationsStarted.expectedFulfillmentCount = 2
        registrationsStarted.assertForOverFulfill = false
        stubWooPushActions(onRegistration: { registrationsStarted.fulfill() })

        // When
        manager.registerDeviceToken(with: sampleTokenData)
        await fulfillment(of: [registrationsStarted], timeout: 1.0)

        // Then
        XCTAssertEqual(Set(registrationAttempts), Set([100, 200]))
        XCTAssertTrue(dispatchedRegisterDotcomDevice)
    }

    func test_registerDeviceAndWaitForTokenAcceptance_when_store_has_a_future_next_check_then_still_registers_selected_store() async throws {
        // Given
        await insertSitesIntoStorageWithCapabilities([
            (siteID: 100, url: "https://example.com/100", isWPCom: true, isJetpackInstalled: true, isJetpackConnected: true)
        ])
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        manager = makeManager()
        seedNextCheck(now.addingTimeInterval(2 * 60 * 60), siteID: 100)
        now.addTimeInterval(60 * 60)
        userNotificationCenter.authorizationStatus = .authorized
        let applicationRegistrationExpectation = expectation(description: "Remote notification registration requested")
        application.onRegisterForRemoteNotifications = { applicationRegistrationExpectation.fulfill() }
        let registrationExpectation = expectation(description: "Registration completed")
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion) = action {
                onCompletion(.success(.init(tokenID: 1100, blogID: nil)))
                registrationExpectation.fulfill()
            }
        }
        let task = Task { try await self.manager.registerDeviceAndWaitForTokenAcceptance() }
        await fulfillment(of: [applicationRegistrationExpectation], timeout: 1.0)

        // When
        manager.registerDeviceToken(with: sampleTokenData)
        let tokenID = try await task.value
        await fulfillment(of: [registrationExpectation], timeout: 1.0)

        // Then
        XCTAssertEqual(tokenID, 1100)
        XCTAssertEqual(registrationAttempts, [100])
        XCTAssertEqual(nextCheck(for: 100), now.addingTimeInterval(24 * 60 * 60))
    }

    func test_registerSiteForSelfDrivenPushNotifications_when_next_check_is_in_the_future_then_skips_until_it_expires() async throws {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100, 200], registeredSiteIDs: "100")
        seedNextCheck(now.addingTimeInterval(60 * 60), siteID: 200)
        stubWooPushActions()

        // When
        try await manager.registerSiteForSelfDrivenPushNotifications(200)

        // Then
        XCTAssertTrue(registrationAttempts.isEmpty)

        // When
        now.addTimeInterval(2 * 60 * 60)
        try await manager.registerSiteForSelfDrivenPushNotifications(200)

        // Then
        XCTAssertEqual(registrationAttempts, [200])
        XCTAssertEqual(nextCheck(for: 200), now.addingTimeInterval(24 * 60 * 60))
    }

    // MARK: - Notification Tracking Tests

    func test_handleNotificationInTheForeground_when_wpcom_notification_then_tracks_with_wpcom_source() async throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .active
        let noteID: Int64 = 9981
        let payload = notificationPayload(noteID: noteID, type: .storeOrder, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        analyticsProvider.assertReceived(
            event: "push_notification_received",
            with: [
                "push_notification_source": "wpcom",
                "push_notification_note_id": "\(noteID)",
                "push_notification_type": "store_order"
            ]
        )
    }

    func test_handleNotificationInTheForeground_when_woo_driven_notification_then_tracks_with_woo_driven_source() async throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .active
        let payload = notificationPayload(noteID: nil, type: .storeOrder, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        analyticsProvider.assertReceived(
            event: "push_notification_received",
            with: [
                "push_notification_source": "woo_driven",
                "push_notification_type": "store_order"
            ]
        )
    }

    func test_handleNotificationInTheForeground_when_note_id_is_NSNull_then_tracks_with_woo_driven_source() async throws {
        // Given — the backend sends `note_id` as NSNull (not omitted) for Woo-driven notifications,
        // which must still be classified as woo_driven rather than wpcom.
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .active
        let payload = notificationPayload(nullNoteID: true, type: .storeOrder, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        analyticsProvider.assertReceived(
            event: "push_notification_received",
            with: [
                "push_notification_source": "woo_driven",
                "push_notification_type": "store_order"
            ]
        )
    }

    func test_handleNotificationInTheForeground_when_notification_from_same_site_then_tracks_fromSelectedSite_true() async throws {
        // Given
        let siteID: Int64 = 134
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(siteID)
        application.applicationState = .active
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        let payload = notificationPayload(noteID: 1234, type: .storeOrder, siteID: siteID, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        analyticsProvider.assertReceived(
            event: "push_notification_received",
            with: [
                "is_from_selected_site": true
            ]
        )
    }

    func test_handleNotificationInTheForeground_when_notification_from_different_site_then_tracks_fromSelectedSite_false() async throws {
        // Given
        let selectedSiteID: Int64 = 100
        let notificationSiteID: Int64 = 200
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(selectedSiteID)
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .active
        let payload = notificationPayload(noteID: 1234, type: .storeOrder, siteID: notificationSiteID, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        analyticsProvider.assertReceived(
            event: "push_notification_received",
            with: [
                "is_from_selected_site": false
            ]
        )
    }

    func test_handleNotificationInTheForeground_when_authenticated_without_wpcom_then_tracks_fromSelectedSite_true() async throws {
        // Given
        storesManager.authenticate(credentials: SessionSettings.applicationPasswordCredentials)
        storesManager.sessionManager.setStoreId(100)
        application.applicationState = .active
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        let payload = notificationPayload(noteID: 1234, type: .storeOrder, siteID: 200, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        analyticsProvider.assertReceived(
            event: "push_notification_received",
            with: [
                "is_from_selected_site": true
            ]
        )
    }

    func test_handleNotificationInTheForeground_when_woo_driven_notification_with_meta_then_tracks_local_identifier() async throws {
        // Given
        application.applicationState = .active
        let siteID: Int64 = 205617935
        let orderID = 306
        let payload = try wooDrivenNotificationPayload(siteID: siteID, orderID: orderID, title: Sample.defaultTitle)
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        let expectedLocalIdentifier = "\(siteID):store_order:\(orderID)"
        analyticsProvider.assertReceived(
            event: "push_notification_received",
            with: [
                "push_notification_source": "woo_driven",
                "push_notification_note_id": expectedLocalIdentifier
            ]
        )
    }

    func test_handleNotificationInTheForeground_when_notification_from_different_site_then_tracks_origin_site_properties() async throws {
        // Given — selected site is 100; the notification comes from stored site 200.
        let selectedSiteID: Int64 = 100
        let originSiteID: Int64 = 200
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(selectedSiteID)
        await insertSitesIntoStorageWithCapabilities([
            (siteID: selectedSiteID, url: "https://alpha.example", isWPCom: true, isJetpackInstalled: true, isJetpackConnected: true),
            (siteID: originSiteID, url: "https://beta.example", isWPCom: false, isJetpackInstalled: false, isJetpackConnected: false)
        ])
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .active
        let payload = notificationPayload(noteID: 1234, type: .storeOrder, siteID: originSiteID, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then — the event carries the origin site's identifiers, not the selected site's.
        analyticsProvider.assertReceived(
            event: "push_notification_received",
            with: [
                "blog_id": originSiteID,
                "site_url": "https://beta.example",
                "is_wpcom_store": false,
                "is_from_selected_site": false
            ]
        )
    }

    func test_handleNotificationInTheForeground_when_origin_site_not_in_storage_then_tracks_origin_blog_id_from_payload() async throws {
        // Given — selected site 100 is stored; the notification comes from site 300, which is not stored.
        let selectedSiteID: Int64 = 100
        let originSiteID: Int64 = 300
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(selectedSiteID)
        await insertSitesIntoStorageWithCapabilities([
            (siteID: selectedSiteID, url: "https://alpha.example", isWPCom: true, isJetpackInstalled: true, isJetpackConnected: true)
        ])
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .active
        let payload = notificationPayload(noteID: 1234, type: .storeOrder, siteID: originSiteID, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then — `blog_id` still identifies the origin; no selected-site URL leaks in.
        let index = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: "push_notification_received"))
        let properties = analyticsProvider.receivedProperties[index]
        XCTAssertEqual(properties["blog_id"] as? Int64, originSiteID)
        XCTAssertNil(properties["site_url"])
        XCTAssertEqual(properties["is_from_selected_site"] as? Bool, false)
    }

    func test_handleNotificationInTheForeground_when_blog_is_a_string_then_tracks_origin_blog_id_from_payload() async throws {
        // Given — the payload encodes `blog` as a string rather than a number.
        let selectedSiteID: Int64 = 100
        let originSiteID: Int64 = 300
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(selectedSiteID)
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .active
        var payload = notificationPayload(noteID: 1234, type: .storeOrder, siteID: originSiteID, title: Sample.defaultTitle)
        payload["blog"] = "\(originSiteID)"
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        let index = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: "push_notification_received"))
        let properties = analyticsProvider.receivedProperties[index]
        XCTAssertEqual(properties["blog_id"] as? Int64, originSiteID)
        XCTAssertEqual(properties["is_from_selected_site"] as? Bool, false)
    }

    func test_handleNotificationInTheForeground_when_woo_driven_store_stock_notification_then_tracks_origin_blog_id() async throws {
        // Given — `store_stock` has no local identifier, so the origin must come from the site properties.
        let selectedSiteID: Int64 = 100
        let originSiteID: Int64 = 200
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(selectedSiteID)
        await insertSitesIntoStorageWithCapabilities([
            (siteID: selectedSiteID, url: "https://alpha.example", isWPCom: true, isJetpackInstalled: true, isJetpackConnected: true),
            (siteID: originSiteID, url: "https://beta.example", isWPCom: false, isJetpackInstalled: false, isJetpackConnected: false)
        ])
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .active
        let payload = notificationPayload(noteID: nil, type: .storeStock, siteID: originSiteID, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        let index = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: "push_notification_received"))
        let properties = analyticsProvider.receivedProperties[index]
        XCTAssertEqual(properties["blog_id"] as? Int64, originSiteID)
        XCTAssertEqual(properties["site_url"] as? String, "https://beta.example")
        XCTAssertEqual(properties["push_notification_type"] as? String, "store_stock")
        XCTAssertEqual(properties["push_notification_source"] as? String, "woo_driven")
        XCTAssertNil(properties["push_notification_note_id"])
    }

    func test_handleNotificationInTheForeground_when_authenticated_without_wpcom_then_tracks_session_default_site_properties() async throws {
        // Given — application-password login: the payload site ID is unreliable, so the selected site is the origin.
        storesManager.authenticate(credentials: SessionSettings.applicationPasswordCredentials)
        storesManager.sessionManager.setStoreId(500)
        storesManager.updateDefaultStore(Yosemite.Site.fake().copy(
            siteID: 500,
            url: "https://gamma.example",
            isJetpackThePluginInstalled: true,
            isJetpackConnected: false,
            isWordPressComStore: false
        ))
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .active
        let payload = notificationPayload(noteID: nil, type: .storeOrder, siteID: 999, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        analyticsProvider.assertReceived(
            event: "push_notification_received",
            with: [
                "blog_id": Int64(500),
                "site_url": "https://gamma.example",
                "is_jetpack_installed": true,
                "is_jetpack_connected": false,
                "is_from_selected_site": true
            ]
        )
    }

    func test_handleNotificationInTheForeground_when_authenticated_without_wpcom_and_no_default_site_then_tracks_selected_site_id() async throws {
        // Given — application-password login before the site is synced: no `defaultSite`, only the selected store ID.
        storesManager.authenticate(credentials: SessionSettings.applicationPasswordCredentials)
        storesManager.sessionManager.setStoreId(500)
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .active
        let payload = notificationPayload(noteID: nil, type: .storeOrder, siteID: 999, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then — the unreliable payload site ID must not leak into `blog_id`.
        let index = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: "push_notification_received"))
        let properties = analyticsProvider.receivedProperties[index]
        XCTAssertEqual(properties["blog_id"] as? Int64, 500)
        XCTAssertEqual(properties["is_from_selected_site"] as? Bool, true)
    }

    func test_handleNotificationInTheForeground_when_payload_has_no_site_id_then_tracks_without_site_properties() async throws {
        // Given — WPCom session; the payload carries no `blog` key.
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        await insertSitesIntoStorageWithCapabilities([
            (siteID: 100, url: "https://alpha.example", isWPCom: true, isJetpackInstalled: true, isJetpackConnected: true)
        ])
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .active
        var payload = notificationPayload(noteID: 1234, type: .storeOrder, title: Sample.defaultTitle)
        payload.removeValue(forKey: "blog")
        manager = makeManager(analytics: analytics)

        // When
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then — no site attribution at all, rather than the selected site's.
        let index = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: "push_notification_received"))
        let properties = analyticsProvider.receivedProperties[index]
        XCTAssertEqual(properties["push_notification_type"] as? String, "store_order")
        XCTAssertNil(properties["blog_id"])
        XCTAssertNil(properties["site_url"])
        XCTAssertNil(properties["is_from_selected_site"])
    }

    func test_handleUserResponseToNotification_when_app_is_inactive_then_alert_pressed_event_carries_origin_site_properties() async throws {
        // Given — selected site is 100; the tapped notification comes from stored site 200.
        let selectedSiteID: Int64 = 100
        let originSiteID: Int64 = 200
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(selectedSiteID)
        await insertSitesIntoStorageWithCapabilities([
            (siteID: selectedSiteID, url: "https://alpha.example", isWPCom: true, isJetpackInstalled: true, isJetpackConnected: true),
            (siteID: originSiteID, url: "https://beta.example", isWPCom: false, isJetpackInstalled: false, isJetpackConnected: false)
        ])
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        application.applicationState = .inactive
        let payload = notificationPayload(noteID: 1234, type: .storeOrder, siteID: originSiteID, title: Sample.defaultTitle)
        manager = makeManager(analytics: analytics)

        // When
        let response = try XCTUnwrap(MockNotificationResponse(notificationUserInfo: payload))
        await manager.handleUserResponseToNotification(response)

        // Then
        analyticsProvider.assertReceived(
            event: "push_notification_alert_pressed",
            with: [
                "blog_id": originSiteID,
                "site_url": "https://beta.example",
                "is_from_selected_site": false
            ]
        )
    }

    func test_handleUserResponseToNotification_when_app_is_inactive_and_storeStock_push_then_resets_storeStock_count_and_clears_badge() async throws {
        // Given
        let siteID: Int64 = 606
        application.applicationState = .inactive
        application.applicationIconBadgeNumber = AppIconBadgeNumber.hasUnreadPushNotifications
        storesManager.sessionManager.setStoreId(siteID)
        var resetCalls: [(siteID: Int64, type: Note.Kind)] = []
        storesManager.whenReceivingAction(ofType: NotificationCountAction.self) { action in
            switch action {
            case let .reset(siteID, type, onCompletion):
                resetCalls.append((siteID, type))
                onCompletion()
            case let .load(_, _, onCompletion):
                onCompletion(0)
            default:
                break
            }
        }
        manager = makeManager()
        let payload = notificationPayload(noteID: 1234, type: .storeStock, siteID: siteID)
        let response = try XCTUnwrap(MockNotificationResponse(notificationUserInfo: payload))

        // When
        await manager.handleUserResponseToNotification(response)

        // Then
        XCTAssertEqual(resetCalls.count, 1)
        XCTAssertEqual(resetCalls.first?.siteID, siteID)
        XCTAssertEqual(resetCalls.first?.type, .storeStock)
        XCTAssertEqual(application.applicationIconBadgeNumber, AppIconBadgeNumber.clearsBadgeOnly)
    }

    func test_handleUserResponseToNotification_when_storeStock_push_is_from_another_site_then_reloads_badge_for_current_site() async throws {
        // Given
        let currentSiteID: Int64 = 100
        let pushSiteID: Int64 = 606
        application.applicationState = .inactive
        storesManager.sessionManager.setStoreId(currentSiteID)
        var resetSiteIDs: [Int64] = []
        var loadSiteIDs: [Int64] = []
        storesManager.whenReceivingAction(ofType: NotificationCountAction.self) { action in
            switch action {
            case let .reset(siteID, _, onCompletion):
                resetSiteIDs.append(siteID)
                onCompletion()
            case let .load(siteID, _, onCompletion):
                loadSiteIDs.append(siteID)
                onCompletion(0)
            default:
                break
            }
        }
        manager = makeManager()
        let payload = notificationPayload(noteID: 1234, type: .storeStock, siteID: pushSiteID)
        let response = try XCTUnwrap(MockNotificationResponse(notificationUserInfo: payload))

        // When
        await manager.handleUserResponseToNotification(response)

        // Then
        XCTAssertEqual(resetSiteIDs, [pushSiteID])
        XCTAssertEqual(loadSiteIDs, [currentSiteID])
    }

    func test_handleUserResponseToNotification_when_site_credential_session_and_storeStock_push_then_resets_count_for_placeholder_site() async throws {
        // Given
        let pushSiteID: Int64 = 606
        application.applicationState = .inactive
        storesManager.sessionManager.setStoreId(WooConstants.placeholderStoreID)
        var resetSiteIDs: [Int64] = []
        storesManager.whenReceivingAction(ofType: NotificationCountAction.self) { action in
            switch action {
            case let .reset(siteID, _, onCompletion):
                resetSiteIDs.append(siteID)
                onCompletion()
            case let .load(_, _, onCompletion):
                onCompletion(0)
            default:
                break
            }
        }
        manager = makeManager()
        let payload = notificationPayload(noteID: 1234, type: .storeStock, siteID: pushSiteID)
        let response = try XCTUnwrap(MockNotificationResponse(notificationUserInfo: payload))

        // When
        await manager.handleUserResponseToNotification(response)

        // Then
        XCTAssertEqual(resetSiteIDs, [WooConstants.placeholderStoreID])
    }

    func test_handleRemoteNotificationInTheBackground_when_site_credential_session_and_storeStock_push_then_increments_count_for_placeholder_site() async throws {
        // Given
        let pushSiteID: Int64 = 606
        application.applicationState = .background
        storesManager.sessionManager.setStoreId(WooConstants.placeholderStoreID)
        var incrementSiteIDs: [Int64] = []
        var loadSiteIDs: [Int64] = []
        storesManager.whenReceivingAction(ofType: NotificationCountAction.self) { action in
            switch action {
            case let .increment(siteID, _, _, onCompletion):
                incrementSiteIDs.append(siteID)
                onCompletion()
            case let .load(siteID, _, onCompletion):
                loadSiteIDs.append(siteID)
                onCompletion(1)
            default:
                break
            }
        }
        manager = makeManager()
        let payload = notificationPayload(noteID: 1234, type: .storeStock, siteID: pushSiteID)

        // When
        _ = await manager.handleRemoteNotificationInTheBackground(userInfo: payload)

        // Then
        XCTAssertEqual(incrementSiteIDs, [WooConstants.placeholderStoreID])
        XCTAssertEqual(loadSiteIDs, [WooConstants.placeholderStoreID])
        XCTAssertEqual(application.applicationIconBadgeNumber, AppIconBadgeNumber.hasUnreadPushNotifications)
    }

    func test_handleRemoteNotificationInTheBackground_when_wpcom_session_and_storeStock_push_then_increments_count_for_push_site() async throws {
        // Given
        let pushSiteID: Int64 = 606
        application.applicationState = .background
        storesManager.sessionManager.setStoreId(pushSiteID)
        var incrementSiteIDs: [Int64] = []
        storesManager.whenReceivingAction(ofType: NotificationCountAction.self) { action in
            switch action {
            case let .increment(siteID, _, _, onCompletion):
                incrementSiteIDs.append(siteID)
                onCompletion()
            case let .load(_, _, onCompletion):
                onCompletion(1)
            default:
                break
            }
        }
        manager = makeManager()
        let payload = notificationPayload(noteID: 1234, type: .storeStock, siteID: pushSiteID)

        // When
        _ = await manager.handleRemoteNotificationInTheBackground(userInfo: payload)

        // Then
        XCTAssertEqual(incrementSiteIDs, [pushSiteID])
        XCTAssertEqual(application.applicationIconBadgeNumber, AppIconBadgeNumber.hasUnreadPushNotifications)
    }

    func test_handleNotificationInTheForeground_when_storeStock_in_app_notice_is_tapped_then_resets_storeStock_count() async throws {
        // Given
        let siteID: Int64 = 606
        application.applicationState = .active
        var resetCalls: [(siteID: Int64, type: Note.Kind)] = []
        storesManager.whenReceivingAction(ofType: NotificationCountAction.self) { action in
            switch action {
            case let .reset(siteID, type, onCompletion):
                resetCalls.append((siteID, type))
                onCompletion()
            case let .load(_, _, onCompletion):
                onCompletion(0)
            default:
                break
            }
        }
        manager = makeManager()
        let payload = notificationPayload(noteID: 1234, type: .storeStock, siteID: siteID)
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))
        _ = await manager.handleNotificationInTheForeground(notification)
        let tapInAppNotice = try XCTUnwrap(application.presentInAppActionHandlers.first)

        // When
        tapInAppNotice()

        // Then
        XCTAssertEqual(resetCalls.count, 1)
        XCTAssertEqual(resetCalls.first?.siteID, siteID)
        XCTAssertEqual(resetCalls.first?.type, .storeStock)
    }

    func test_handleUserResponseToNotification_when_app_is_inactive_and_storeOrder_push_then_does_not_reset_count() async throws {
        // Given
        application.applicationState = .inactive
        var resetCalls: [(siteID: Int64, type: Note.Kind)] = []
        storesManager.whenReceivingAction(ofType: NotificationCountAction.self) { action in
            switch action {
            case let .reset(siteID, type, onCompletion):
                resetCalls.append((siteID, type))
                onCompletion()
            case let .load(_, _, onCompletion):
                onCompletion(0)
            default:
                break
            }
        }
        manager = makeManager()
        let payload = notificationPayload(noteID: 1234, type: .storeOrder, siteID: 606)
        let response = try XCTUnwrap(MockNotificationResponse(notificationUserInfo: payload))

        // When
        await manager.handleUserResponseToNotification(response)

        // Then
        XCTAssertTrue(resetCalls.isEmpty)
    }

    func test_registerDeviceToken_when_eligibility_unknown_then_retries_eligibility_check() async {
        // Given — eligibility check does not complete during init
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(99)

        // Do NOT set up mockRemoteFeatureFlagAction yet — eligibility stays nil
        manager = makeManager()

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When — first call stores pending token since eligibility is nil
        manager.registerDeviceToken(with: tokenAsData)

        // Then — set up the mock so the re-triggered check can complete
        let registrationExpectation = expectation(description: "Registration completed after eligibility resolved")
        registrationExpectation.assertForOverFulfill = false
        mockRemoteFeatureFlagAction(isEnabled: true)
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion) = action {
                onCompletion(.success(.init(tokenID: 42, blogID: nil)))
                registrationExpectation.fulfill()
            }
        }

        // The re-triggered eligibility check should complete and process the pending token
        await fulfillment(of: [registrationExpectation], timeout: 2.0)

        // Then — registration was dispatched after eligibility resolved
        let notificationActions = storesManager.receivedActions.compactMap { $0 as? NotificationAction }
        XCTAssertTrue(notificationActions.contains(where: {
            if case .registerDeviceForSelfDrivenPushNotifications = $0 { return true }
            return false
        }))
    }

    func test_registerDeviceToken_when_token_arrives_after_login_before_eligibility_check_then_registers_for_self_driven_push() async {
        // Given — self-driven push is off for the account logged in at launch, which then logs out
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(99)
        let launchCheckExpectation = expectation(description: "Eligibility check at launch completed")
        mockRemoteFeatureFlagAction(isEnabled: false, onCompletion: {
            launchCheckExpectation.fulfill()
        })
        manager = makeManager()
        await fulfillment(of: [launchCheckExpectation], timeout: 1.0)
        storesManager.deauthenticate()

        // Checks in the next session find self-driven push on, once the test lets them complete.
        var completesEligibilityChecks = false
        var pendingEligibilityChecks: [(Bool) -> Void] = []
        storesManager.whenReceivingAction(ofType: FeatureFlagAction.self) { action in
            guard case let .isRemoteFeatureFlagEnabled(_, _, _, completion) = action else { return }
            if completesEligibilityChecks {
                completion(true)
            } else {
                pendingEligibilityChecks.append(completion)
            }
        }
        let registrationExpectation = expectation(description: "Self-driven push registration dispatched")
        registrationExpectation.assertForOverFulfill = false
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion) = action {
                onCompletion(.success(.init(tokenID: 42, blogID: nil)))
                registrationExpectation.fulfill()
            }
        }
        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When — the user logs in and the token arrives before the eligibility check completes
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(99)
        manager.registerDeviceToken(with: tokenAsData)
        completesEligibilityChecks = true
        pendingEligibilityChecks.forEach { $0(true) }

        // Then
        await fulfillment(of: [registrationExpectation], timeout: 2.0)
    }

    func test_registerDeviceToken_when_self_driven_succeeds_and_deviceID_is_nil_then_registers_dotcom_and_disables_WPCom() async throws {
        // Given
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        await insertSitesIntoStorage(siteIDs: [100])

        manager = makeManager(featureFlagService: featureFlagService)
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        // Decode a DotcomDevice with a fresh deviceID to return from Dotcom registration
        let dotcomDeviceJSON = #"{"ID": "789"}"#.data(using: .utf8)!
        let freshDotcomDevice = try JSONDecoder().decode(DotcomDevice.self, from: dotcomDeviceJSON)

        let dotcomExpectation = expectation(description: "Dotcom registerDevice dispatched")
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            switch action {
            case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, onCompletion):
                onCompletion(.success(.init(tokenID: 123, blogID: nil)))
            case let .registerDevice(_, _, _, onCompletion):
                dotcomExpectation.fulfill()
                onCompletion(freshDotcomDevice, nil)
            default:
                break
            }
        }

        let disableExpectation = expectation(description: "WPCom disable dispatched")
        storesManager.whenReceivingAction(ofType: AccountAction.self) { _ in
            disableExpectation.fulfill()
        }

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [dotcomExpectation, disableExpectation], timeout: 2.0)

        // Then
        // It registers with Dotcom to obtain a deviceID
        let notificationActions = storesManager.receivedActions.compactMap { $0 as? NotificationAction }
        XCTAssertTrue(notificationActions.contains(where: {
            if case .registerDevice = $0 { return true }
            return false
        }))

        // It disables WPCom PNs for the Woo-registered site using the fresh deviceID (789)
        let accountActions = storesManager.receivedActions.compactMap { $0 as? AccountAction }
        XCTAssertTrue(accountActions.contains(where: {
            if case let .updateNotificationSettings(settings, _) = $0,
               let blog = settings.blogs.first(where: { $0.blogID == 100 }),
               let device = blog.devices.first(where: { $0.deviceID == 789 }),
               device.newComment == false,
               device.storeOrder == false {
                return true
            }
            return false
        }))
    }

    func test_registerDeviceToken_when_self_driven_succeeds_and_deviceID_is_set_then_disables_WPCom_without_dotcom_registration() async {
        // Given
        defaults.set("456", forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceID)
        mockSelfDrivenRegistrationActions(token: 123)
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        let featureFlagService = MockFeatureFlagService(selfDrivenPushToken: true)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: true, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        await insertSitesIntoStorage(siteIDs: [100])

        manager = makeManager(featureFlagService: featureFlagService)
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        let disableExpectation = expectation(description: "WPCom disable dispatched")
        storesManager.whenReceivingAction(ofType: AccountAction.self) { _ in
            disableExpectation.fulfill()
        }

        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }

        // When
        manager.registerDeviceToken(with: tokenAsData)
        await fulfillment(of: [disableExpectation], timeout: 2.0)

        // Then
        // It disables WPCom PNs using the existing deviceID (456)
        let accountActions = storesManager.receivedActions.compactMap { $0 as? AccountAction }
        XCTAssertTrue(accountActions.contains(where: {
            if case let .updateNotificationSettings(settings, _) = $0,
               let blog = settings.blogs.first(where: { $0.blogID == 100 }),
               let device = blog.devices.first(where: { $0.deviceID == 456 }),
               device.newComment == false,
               device.storeOrder == false {
                return true
            }
            return false
        }))

        // It does NOT re-register with Dotcom since deviceID was already present
        let notificationActions = storesManager.receivedActions.compactMap { $0 as? NotificationAction }
        XCTAssertFalse(notificationActions.contains(where: {
            if case .registerDevice = $0 { return true }
            return false
        }))
    }

    func test_registerSiteForSelfDrivenPushNotifications_when_feature_disabled_then_skips_registration() async {
        // Given
        let siteID: Int64 = 99
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(siteID)

        let eligibilityCheckExpectation = expectation(description: "Eligibility check completed")
        mockRemoteFeatureFlagAction(isEnabled: false, onCompletion: {
            eligibilityCheckExpectation.fulfill()
        })

        manager = makeManager()
        await fulfillment(of: [eligibilityCheckExpectation], timeout: 1.0)

        // Provide a device token so the manager has one
        guard let tokenAsData = Sample.deviceToken.data(using: .utf8) else {
            return XCTFail("Invalid sample token")
        }
        manager.registerDeviceToken(with: tokenAsData)

        var registrationAttempted = false
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case .registerDeviceForSelfDrivenPushNotifications = action {
                registrationAttempted = true
            }
        }

        // When
        try? await manager.registerSiteForSelfDrivenPushNotifications(siteID)

        // Then
        XCTAssertFalse(registrationAttempted, "Should not attempt registration when feature is disabled")
    }

    // MARK: - Unknown Notification Type Gate (RSM-3048)

    func test_handleRemoteNotificationInTheBackground_when_type_is_unknown_then_returns_noData_and_emits_nothing() async {
        // Given
        application.applicationState = .background
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        manager = makeManager(analytics: analytics)

        var emittedBackgroundNotifications: [WooCommerce.PushNotification] = []
        manager.backgroundNotifications.sink { emittedBackgroundNotifications.append($0) }.store(in: &subscriptions)

        let payload = unknownTypeNotificationPayload()

        // When
        let result = await manager.handleRemoteNotificationInTheBackground(userInfo: payload)

        // Then
        XCTAssertEqual(result, .noData)
        XCTAssertTrue(emittedBackgroundNotifications.isEmpty)
        XCTAssertFalse(analyticsProvider.receivedEvents.contains("push_notification_received"))
    }

    func test_handleNotificationInTheForeground_when_type_is_unknown_then_does_not_display_inApp_and_emits_nothing() async throws {
        // Given
        application.applicationState = .active
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        manager = makeManager(analytics: analytics)

        var emittedForegroundNotifications: [WooCommerce.PushNotification] = []
        manager.foregroundNotifications.sink { emittedForegroundNotifications.append($0) }.store(in: &subscriptions)

        let payload = unknownTypeNotificationPayload()
        let notification = try XCTUnwrap(MockNotification(userInfo: payload))

        // When
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        XCTAssertTrue(application.presentInAppMessages.isEmpty)
        XCTAssertTrue(emittedForegroundNotifications.isEmpty)
        XCTAssertFalse(analyticsProvider.receivedEvents.contains("push_notification_received"))
    }

    func test_handleUserResponseToNotification_when_type_is_unknown_then_does_not_present_details_or_emit_inactive() async throws {
        // Given
        application.applicationState = .inactive
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        manager = makeManager(analytics: analytics)

        var emittedInactiveNotifications: [WooCommerce.PushNotification] = []
        manager.inactiveNotifications.sink { emittedInactiveNotifications.append($0) }.store(in: &subscriptions)

        var emittedLocalResponses: [UNNotificationResponse] = []
        manager.localNotificationUserResponses.sink { emittedLocalResponses.append($0) }.store(in: &subscriptions)

        let payload = unknownTypeNotificationPayload()
        let response = try XCTUnwrap(MockNotificationResponse(notificationUserInfo: payload))

        // When
        await manager.handleUserResponseToNotification(response)

        // Then
        XCTAssertTrue(application.presentDetailsNoteIDs.isEmpty)
        XCTAssertTrue(emittedInactiveNotifications.isEmpty)
        XCTAssertTrue(emittedLocalResponses.isEmpty,
                      "Unknown remote types must not leak into the local-notification response stream")
        XCTAssertFalse(analyticsProvider.receivedEvents.contains("pushNotificationAlertPressed"))
    }

    func test_handleRemoteNotificationInTheBackground_when_type_is_known_then_emits_notification() async throws {
        // Given
        application.applicationState = .background
        manager = makeManager()

        var emittedBackgroundNotifications: [WooCommerce.PushNotification] = []
        manager.backgroundNotifications.sink { emittedBackgroundNotifications.append($0) }.store(in: &subscriptions)

        let payload = notificationPayload(noteID: 9_981, type: .storeOrder, title: Sample.defaultTitle)

        // When
        _ = await manager.handleRemoteNotificationInTheBackground(userInfo: payload)

        // Then
        XCTAssertEqual(emittedBackgroundNotifications.count, 1)
        XCTAssertEqual(emittedBackgroundNotifications.first?.kind, .storeOrder)
    }

    func test_handleRemoteNotificationInTheBackground_when_woo_driven_notification_without_note_id_then_emits_notification() async throws {
        // Given — the background handler must classify a notification as remote from its `type` key,
        // not the presence of `note_id`. A Woo-driven notification whose `note_id` is missing must
        // still be processed, not dropped.
        application.applicationState = .background
        manager = makeManager()

        var emittedBackgroundNotifications: [WooCommerce.PushNotification] = []
        manager.backgroundNotifications.sink { emittedBackgroundNotifications.append($0) }.store(in: &subscriptions)

        let payload = notificationPayload(noteID: nil, type: .storeOrder, title: Sample.defaultTitle)

        // When
        _ = await manager.handleRemoteNotificationInTheBackground(userInfo: payload)

        // Then
        XCTAssertEqual(emittedBackgroundNotifications.count, 1)
        XCTAssertEqual(emittedBackgroundNotifications.first?.kind, .storeOrder)
    }

    func test_handleNotificationInTheForeground_when_site_is_disconnected_then_does_not_emit_or_present() async throws {
        // Given
        defaults.set("", forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs)
        manager = makeManager()
        application.applicationState = .active
        var emittedNotifications: [WooCommerce.PushNotification] = []
        manager.foregroundNotifications.sink { emittedNotifications.append($0) }.store(in: &subscriptions)
        let notification = try XCTUnwrap(MockNotification(userInfo: notificationPayload(type: .storeOrder, siteID: 42)))

        // When
        _ = await manager.handleNotificationInTheForeground(notification)

        // Then
        XCTAssertTrue(emittedNotifications.isEmpty)
        XCTAssertTrue(application.presentInAppMessages.isEmpty)
    }

    func test_handleRemoteNotificationInTheBackground_when_site_is_disconnected_then_returns_no_data_and_does_not_emit() async {
        // Given
        defaults.set("1", forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs)
        manager = makeManager()
        application.applicationState = .background
        var emittedNotifications: [WooCommerce.PushNotification] = []
        manager.backgroundNotifications.sink { emittedNotifications.append($0) }.store(in: &subscriptions)

        // When
        let result = await manager.handleRemoteNotificationInTheBackground(userInfo: notificationPayload(type: .storeOrder, siteID: 42))

        // Then
        XCTAssertEqual(result, .noData)
        XCTAssertTrue(emittedNotifications.isEmpty)
    }

    func test_handleUserResponseToNotification_when_site_is_disconnected_then_does_not_present_details() async throws {
        // Given
        defaults.set("1", forKey: PushNotificationSharedConstants.UserDefaultsKeys.connectedSiteIDs)
        manager = makeManager()
        application.applicationState = .inactive
        var emittedNotifications: [WooCommerce.PushNotification] = []
        manager.inactiveNotifications.sink { emittedNotifications.append($0) }.store(in: &subscriptions)
        let response = try XCTUnwrap(MockNotificationResponse(notificationUserInfo: notificationPayload(type: .storeOrder, siteID: 42)))

        // When
        await manager.handleUserResponseToNotification(response)

        // Then
        XCTAssertTrue(application.presentDetailsNoteIDs.isEmpty)
        XCTAssertTrue(emittedNotifications.isEmpty)
    }

    func test_placeholder_registration_saves_blogID_and_keeps_it_when_refresh_omits_blogID() async {
        // Given
        configureSiteCredentialsSession()
        let state = PushNotificationRegistrationState(defaults: defaults)
        state.markSiteAsRegisteredForWooPNs(-1)
        let registrationExpectation = expectation(description: "Placeholder registration completed")
        var nextRegistration = SelfDrivenPushRegistration(tokenID: 70, blogID: 42)
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, completion) = action {
                completion(.success(nextRegistration))
            }
        }

        // When
        manager.registerSelfDrivenPushNotificationFlow(with: sampleTokenData.hexString, siteID: -1) { result in
            XCTAssertEqual(try? result.get(), 70)
            registrationExpectation.fulfill()
        }
        await fulfillment(of: [registrationExpectation], timeout: 1.0)

        // Then
        XCTAssertEqual(state.siteCredentialsBlogID, 42)

        // When
        nextRegistration = SelfDrivenPushRegistration(tokenID: 71, blogID: nil)
        let refreshExpectation = expectation(description: "Placeholder refresh completed")
        manager.registerSelfDrivenPushNotificationFlow(with: sampleTokenData.hexString, siteID: -1) { _ in
            refreshExpectation.fulfill()
        }
        await fulfillment(of: [refreshExpectation], timeout: 1.0)

        // Then
        XCTAssertEqual(state.siteCredentialsBlogID, 42)
    }

    func test_real_site_registration_result_after_second_wpcom_authentication_is_saved() async {
        // Given
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(100)
        seedStoredDeviceToken(sampleTokenData.hexString)
        let registrationExpectation = expectation(description: "Registration dispatched")
        var registrationCompletion: ((Result<SelfDrivenPushRegistration, Error>) -> Void)?
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, completion) = action {
                registrationCompletion = completion
                registrationExpectation.fulfill()
            }
        }
        let completionExpectation = expectation(description: "Second-session registration result saved")

        // When
        manager.registerSelfDrivenPushNotificationFlow(with: sampleTokenData.hexString, siteID: 100) { result in
            XCTAssertEqual(try? result.get(), 70)
            completionExpectation.fulfill()
        }
        await fulfillment(of: [registrationExpectation], timeout: 1.0)

        storesManager.authenticate(credentials: .wpcom(username: "user", authToken: "token", siteAddress: "https://new-login.example"))
        registrationCompletion?(.success(.init(tokenID: 70, blogID: 42)))
        await fulfillment(of: [completionExpectation], timeout: 1.0)

        // Then
        XCTAssertEqual(manager.wooPushNotificationToken, "70")
        XCTAssertTrue(manager.siteIDsRegisteredForWooPNs.contains(100))
        XCTAssertNil(PushNotificationRegistrationState(defaults: defaults).siteCredentialsBlogID)
    }

    func test_placeholder_registration_result_after_switching_site_credentials_does_not_change_state() async {
        // Given
        configureSiteCredentialsSession()
        let state = PushNotificationRegistrationState(defaults: defaults)
        state.markSiteAsRegisteredForWooPNs(-1)
        state.wooPushNotificationToken = "old-token"
        state.siteCredentialsBlogID = 42
        var registrationCompletion: ((Result<SelfDrivenPushRegistration, Error>) -> Void)?
        let registrationExpectation = expectation(description: "Registration dispatched")
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, completion) = action {
                registrationCompletion = completion
                registrationExpectation.fulfill()
            }
        }
        let completionExpectation = expectation(description: "Stale result completed")

        // When
        manager.registerSelfDrivenPushNotificationFlow(with: sampleTokenData.hexString, siteID: -1) { result in
            XCTAssertEqual(try? result.get(), 70)
            completionExpectation.fulfill()
        }
        await fulfillment(of: [registrationExpectation], timeout: 1.0)
        storesManager.authenticate(credentials: .applicationPassword(username: "other", password: "password", siteAddress: "https://other.example"))
        registrationCompletion?(.success(.init(tokenID: 70, blogID: 99)))
        await fulfillment(of: [completionExpectation], timeout: 1.0)

        // Then
        XCTAssertEqual(state.wooPushNotificationToken, "old-token")
        XCTAssertEqual(state.siteCredentialsBlogID, 42)
        XCTAssertTrue(PushNotificationRegistrationState(defaults: defaults).isSiteRegisteredForWooPNs(-1))
    }

    func test_placeholder_version_check_after_store_switch_dispatches_no_registration() async {
        // Given
        configureSiteCredentialsSession()
        let state = PushNotificationRegistrationState(defaults: defaults)
        state.markSiteAsRegisteredForWooPNs(-1)
        state.siteCredentialsBlogID = 42
        let checker = MockPluginVersionChecker()
        let checkExpectation = expectation(description: "Plugin compatibility checked")
        checker.onCheckCompatibility = {
            self.storesManager.authenticate(credentials: .applicationPassword(username: "other", password: "password", siteAddress: "https://other.example"))
            checkExpectation.fulfill()
        }
        manager = makeManager(pluginVersionCheckerFactory: MockPluginVersionCheckerFactory(checker: checker))
        let completionExpectation = expectation(description: "Registration flow completed")

        // When
        manager.registerSelfDrivenPushNotificationFlow(with: sampleTokenData.hexString, siteID: -1) { _ in completionExpectation.fulfill() }
        await fulfillment(of: [checkExpectation, completionExpectation], timeout: 1.0)

        // Then
        XCTAssertTrue(registrationAttempts.isEmpty)
        XCTAssertTrue(PushNotificationRegistrationState(defaults: defaults).isSiteRegisteredForWooPNs(-1))
        XCTAssertEqual(state.siteCredentialsBlogID, 42)
    }

    func test_unregister_clears_woo_registration_before_delete_completes_and_late_delete_keeps_new_registration() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100], registeredSiteIDs: "100")
        defaults.set("555", forKey: PushNotificationSharedConstants.UserDefaultsKeys.wooPushNotificationToken)
        defaults.set(42, forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteCredentialsBlogID)
        var deleteCompletion: ((Result<Void, Error>) -> Void)?
        let deleteExpectation = expectation(description: "Delete dispatched")
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case let .unregisterFromSelfDrivenPushNotifications(_, _, _, completion) = action {
                deleteCompletion = completion
                deleteExpectation.fulfill()
            }
        }

        // When
        manager.unregisterForRemoteNotifications {}
        await fulfillment(of: [deleteExpectation], timeout: 1.0)

        // Then
        XCTAssertNil(manager.wooPushNotificationToken)
        XCTAssertTrue(manager.siteIDsRegisteredForWooPNs.isEmpty)
        XCTAssertNil(PushNotificationRegistrationState(defaults: defaults).siteCredentialsBlogID)
        defaults.set("777", forKey: PushNotificationSharedConstants.UserDefaultsKeys.wooPushNotificationToken)
        defaults.set("100", forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications)
        defaults.set(42, forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteCredentialsBlogID)

        // When
        deleteCompletion?(.success(()))

        // Then
        XCTAssertEqual(manager.wooPushNotificationToken, "777")
        let currentState = PushNotificationRegistrationState(defaults: defaults)
        XCTAssertEqual(currentState.siteIDsRegisteredForWooPNs, [100])
        XCTAssertEqual(currentState.siteCredentialsBlogID, 42)
    }

    func test_unregister_deletes_the_push_token_of_every_registered_store() async {
        // Given
        manager = await makeSelfDrivenManager(siteIDs: [100, 200, 300])
        stubWooPushActions()
        await manager.refreshWooPushRegistrationsIfNeeded()
        XCTAssertEqual(Set(manager.siteIDsRegisteredForWooPNs), [100, 200, 300])

        // When
        manager.unregisterForRemoteNotifications {}

        // Then
        let deletedTokenIDs = storesManager.receivedActions.reduce(into: [Int64: Int64]()) { result, action in
            if case let .unregisterFromSelfDrivenPushNotifications(siteID, tokenID, _, _) = action as? NotificationAction {
                result[siteID] = tokenID
            }
        }
        XCTAssertEqual(deletedTokenIDs, [100: 1100, 200: 1200, 300: 1300])
    }

    func test_site_credentials_logout_clears_woo_registration_when_feature_flag_is_off() async {
        // Given
        configureSiteCredentialsSession()
        manager = await makeFallbackManagerWithFFOff()
        let state = PushNotificationRegistrationState(defaults: defaults)
        state.setWooPushNotificationTokenID(555, for: -1)
        state.markSiteAsRegisteredForWooPNs(-1)
        state.siteCredentialsBlogID = 42

        // When
        manager.unregisterForRemoteNotifications {}

        // Then
        XCTAssertNil(manager.wooPushNotificationToken)
        let clearedState = PushNotificationRegistrationState(defaults: defaults)
        XCTAssertFalse(clearedState.isSiteRegisteredForWooPNs(-1))
        XCTAssertNil(clearedState.siteCredentialsBlogID)
    }

    func test_apns_failure_with_feature_flag_off_preserves_placeholder_registration() async {
        // Given
        configureSiteCredentialsSession()
        manager = await makeFallbackManagerWithFFOff()
        let state = PushNotificationRegistrationState(defaults: defaults)
        state.setWooPushNotificationTokenID(555, for: -1)
        state.markSiteAsRegisteredForWooPNs(-1)
        state.siteCredentialsBlogID = 42

        // When
        manager.registrationDidFail(with: SampleError.first)

        // Then
        XCTAssertEqual(manager.wooPushNotificationToken, "555")
        XCTAssertTrue(PushNotificationRegistrationState(defaults: defaults).isSiteRegisteredForWooPNs(-1))
        XCTAssertEqual(state.siteCredentialsBlogID, 42)
    }

    func test_notification_handlers_ignore_foreign_pushes_in_site_credentials_session() async throws {
        // Given
        configureSiteCredentialsSession()
        defaults.set("-1", forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications)
        let state = PushNotificationRegistrationState(defaults: defaults)
        state.isAuthenticatedWithoutWPCom = true
        state.siteCredentialsBlogID = 42
        let foreignWooPayload = notificationPayload(noteID: nil, type: .storeOrder, siteID: 99)
        let matchingWooPayload = notificationPayload(noteID: nil, type: .storeOrder, siteID: 42)
        manager = makeManager()

        application.applicationState = .active
        var foregroundNotifications: [WooCommerce.PushNotification] = []
        manager.foregroundNotifications.sink { foregroundNotifications.append($0) }.store(in: &subscriptions)

        // When
        _ = await manager.handleNotificationInTheForeground(try XCTUnwrap(MockNotification(userInfo: foreignWooPayload)))
        _ = await manager.handleNotificationInTheForeground(try XCTUnwrap(MockNotification(userInfo: matchingWooPayload)))

        // Then
        XCTAssertEqual(foregroundNotifications.map(\.siteID), [42])
        XCTAssertEqual(application.presentInAppMessages.count, 1)

        // When
        application.applicationState = .background
        var backgroundNotifications: [WooCommerce.PushNotification] = []
        manager.backgroundNotifications.sink { backgroundNotifications.append($0) }.store(in: &subscriptions)
        let foreignResult = await manager.handleRemoteNotificationInTheBackground(userInfo: foreignWooPayload)
        _ = await manager.handleRemoteNotificationInTheBackground(userInfo: matchingWooPayload)

        // Then
        XCTAssertEqual(foreignResult, .noData)
        XCTAssertEqual(backgroundNotifications.map(\.siteID), [42])

        // When
        application.applicationState = .inactive
        var inactiveNotifications: [WooCommerce.PushNotification] = []
        manager.inactiveNotifications.sink { inactiveNotifications.append($0) }.store(in: &subscriptions)
        await manager.handleUserResponseToNotification(try XCTUnwrap(MockNotificationResponse(notificationUserInfo: foreignWooPayload)))
        await manager.handleUserResponseToNotification(try XCTUnwrap(MockNotificationResponse(notificationUserInfo: matchingWooPayload)))

        // Then
        XCTAssertEqual(inactiveNotifications.map(\.siteID), [42])
    }
}


// MARK: - Private Methods
//
private extension PushNotificationsManagerTests {
    func configureSiteCredentialsSession() {
        storesManager.authenticate(credentials: SessionSettings.applicationPasswordCredentials)
        storesManager.sessionManager.setStoreId(WooConstants.placeholderStoreID)
        seedStoredDeviceToken(sampleTokenData.hexString)
    }

    /// Seeds the local state left behind by a prior Woo-driven (FF ON) registration.
    func seedPriorWooRegistration(siteIDs: String = "99", tokenID: String = "555", deviceID: String = "456") {
        defaults.set(siteIDs, forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications)
        defaults.set(tokenID, forKey: PushNotificationSharedConstants.UserDefaultsKeys.wooPushNotificationToken)
        defaults.set(deviceID, forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceID)
    }

    /// Seeds the persisted APNS device token — differing from `sampleTokenData` to simulate a rotation.
    func seedStoredDeviceToken(_ token: String) {
        defaults.set(token, forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceToken)
    }

    /// Sets up an FF-off migration scenario: a prior Woo registration for `registeredSiteIDs`,
    /// the given sites in storage, an authenticated session on store 99, and an FF-off manager.
    func makeMigrationScenario(
        registeredSiteIDs: String = "99",
        sites: [(siteID: Int64, url: String, isWPCom: Bool, isJetpackInstalled: Bool, isJetpackConnected: Bool)] = [(99, "https://example.com", true, true, true)],
        credentials: Credentials = SessionSettings.wpcomCredentials,
        analytics: Analytics = ServiceLocator.analytics,
        pluginVersionCheckerFactory: MockPluginVersionCheckerFactory? = nil
    ) async -> PushNotificationsManager {
        seedPriorWooRegistration(siteIDs: registeredSiteIDs)
        await insertSitesIntoStorageWithCapabilities(sites)
        storesManager.authenticate(credentials: credentials)
        storesManager.sessionManager.setStoreId(99)
        return await makeFallbackManagerWithFFOff(
            analytics: analytics,
            pluginVersionCheckerFactory: pluginVersionCheckerFactory
        )
    }

    func makeSelfDrivenManager(
        siteIDs: [Int64] = [100],
        registeredSiteIDs: String = "",
        pluginVersionCheckerFactory: MockPluginVersionCheckerFactory? = nil,
        inactiveSiteIDs: Set<Int64> = [],
        isJetpackInstalled: Bool = true,
        isJetpackConnected: Bool = true,
        jetpackCPSiteIDs: Set<Int64> = []
    ) async -> PushNotificationsManager {
        if registeredSiteIDs.isEmpty == false {
            defaults.set(registeredSiteIDs, forKey: PushNotificationSharedConstants.UserDefaultsKeys.siteIDsRegisteredForWooPushNotifications)
        }
        seedStoredDeviceToken(sampleTokenData.hexString)
        defaults.set("456", forKey: PushNotificationSharedConstants.UserDefaultsKeys.deviceID)
        let sites = siteIDs.map {
            (siteID: $0,
             url: "https://example.com/\($0)",
             isWPCom: true,
             isJetpackInstalled: isJetpackInstalled && !jetpackCPSiteIDs.contains($0),
             isJetpackConnected: isJetpackConnected && !jetpackCPSiteIDs.contains($0))
        }
        await insertSitesIntoStorageWithCapabilities(sites, inactiveSiteIDs: inactiveSiteIDs)
        storesManager.authenticate(credentials: SessionSettings.wpcomCredentials)
        storesManager.sessionManager.setStoreId(siteIDs.first)

        let eligibilityExpectation = expectation(description: "Eligibility check completed")
        eligibilityExpectation.assertForOverFulfill = false
        mockRemoteFeatureFlagAction(isEnabled: true) {
            eligibilityExpectation.fulfill()
        }
        let manager = makeManager(
            featureFlagService: MockFeatureFlagService(selfDrivenPushToken: true),
            pluginVersionCheckerFactory: pluginVersionCheckerFactory
        )
        await fulfillment(of: [eligibilityExpectation], timeout: 1.0)
        return manager
    }

    func seedNextCheck(_ date: Date, siteID: Int64) {
        let state = PushNotificationRegistrationState(defaults: defaults)
        state.setWooPushNextCheck(date, for: siteID)
    }

    func nextCheck(for siteID: Int64) -> Date? {
        PushNotificationRegistrationState(defaults: defaults).wooPushNextCheck(for: siteID)
    }

    /// Creates a manager whose self-driven eligibility resolves to `false`, awaiting the resolution.
    /// Seed any prior Woo state via `seedPriorWooRegistration()` before calling this.
    func makeFallbackManagerWithFFOff(
        analytics: Analytics = ServiceLocator.analytics,
        pluginVersionCheckerFactory: MockPluginVersionCheckerFactory? = nil
    ) async -> PushNotificationsManager {
        let eligibilityExpectation = expectation(description: "Eligibility check completed")
        eligibilityExpectation.assertForOverFulfill = false
        mockRemoteFeatureFlagAction(isEnabled: false, onCompletion: { eligibilityExpectation.fulfill() })
        let manager = makeManager(
            featureFlagService: MockFeatureFlagService(selfDrivenPushToken: false),
            pluginVersionCheckerFactory: pluginVersionCheckerFactory,
            analytics: analytics
        )
        await fulfillment(of: [eligibilityExpectation], timeout: 1.0)
        return manager
    }

    func stubUpdateNotificationSettings(result: Result<Void, Error> = .success(())) {
        storesManager.whenReceivingAction(ofType: AccountAction.self) { action in
            if case let .updateNotificationSettings(_, onCompletion) = action {
                onCompletion(result)
            }
        }
    }

    func stubWooPushActions(results: [Int64: Result<SelfDrivenPushRegistration, Error>] = [:], onRegistration: (() -> Void)? = nil) {
        guard let device = try? JSONDecoder().decode(DotcomDevice.self, from: Data(#"{"ID": "789"}"#.utf8)) else {
            return XCTFail("Failed to decode DotcomDevice")
        }
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            switch action {
            case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, _, onCompletion):
                onRegistration?()
                onCompletion(results[siteID] ?? .success(.init(tokenID: siteID + 1000, blogID: nil)))
            case let .registerDevice(_, _, _, onCompletion):
                onCompletion(device, nil)
            default:
                break
            }
        }
    }

    /// Stubs the migration's NotificationActions: WPCom device registration succeeds with
    /// deviceID "456", the Woo upsert returns record ID `siteID + 1000`, and the store-side
    /// delete completes with `unregisterResult`.
    func stubFallbackWooActions(unregisterResult: Result<Void, Error> = .success(())) {
        guard let device = try? JSONDecoder().decode(DotcomDevice.self, from: Data(#"{"ID": "456"}"#.utf8)) else {
            return XCTFail("Failed to decode DotcomDevice")
        }
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            switch action {
            case let .registerDevice(_, _, _, onCompletion):
                onCompletion(device, nil)
            case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, _, onCompletion):
                onCompletion(.success(.init(tokenID: siteID + 1000, blogID: nil)))
            case let .unregisterFromSelfDrivenPushNotifications(_, _, _, onCompletion):
                onCompletion(unregisterResult)
            default:
                break
            }
        }
    }

    var sampleTokenData: Data {
        Data(Sample.deviceToken.utf8)
    }

    var dispatchedRegisterDotcomDevice: Bool {
        storesManager.receivedActions.compactMap { $0 as? NotificationAction }.contains {
            if case .registerDevice = $0 { return true }
            return false
        }
    }

    var dispatchedUnregisterWooPushToken: Bool {
        storesManager.receivedActions.compactMap { $0 as? NotificationAction }.contains {
            if case .unregisterFromSelfDrivenPushNotifications = $0 { return true }
            return false
        }
    }

    var registrationAttempts: [Int64] {
        storesManager.receivedActions.compactMap { action in
            guard let action = action as? NotificationAction,
                  case let .registerDeviceForSelfDrivenPushNotifications(siteID, _, _, _, _, _, _) = action else {
                return nil
            }
            return siteID
        }
    }

    var pushNetworkActionCount: Int {
        storesManager.receivedActions.filter { $0 is NotificationAction || $0 is AccountAction }.count
    }

    /// Blog IDs touched by any `updateNotificationSettings` action.
    var blogIDsWithWPComSettingsWrites: [Int64] {
        storesManager.receivedActions.compactMap { $0 as? AccountAction }.flatMap { action -> [Int64] in
            guard case let .updateNotificationSettings(settings, _) = action else { return [] }
            return settings.blogs.map(\.blogID)
        }
    }

    /// Asserts the store-side Woo record was deleted for the site, with the record ID recovered
    /// through the upsert (which `stubFallbackWooActions` answers with `siteID + 1000`).
    func assertDeletedWooPushToken(siteID: Int64, file: StaticString = #filePath, line: UInt = #line) {
        let deleted = storesManager.receivedActions.compactMap { $0 as? NotificationAction }.contains {
            if case let .unregisterFromSelfDrivenPushNotifications(actionSiteID, tokenID, _, _) = $0 {
                return actionSiteID == siteID && tokenID == siteID + 1000
            }
            return false
        }
        XCTAssertTrue(deleted, "Expected Woo push token delete for site \(siteID)", file: file, line: line)
    }

    /// Asserts an `updateNotificationSettings` action re-enabled WPCom PNs (newComment/storeOrder true).
    func assertReenabledWPComPushNotifications(blogID: Int64 = 99,
                                               deviceID: Int64 = 456,
                                               file: StaticString = #filePath,
                                               line: UInt = #line) {
        let reenabled = storesManager.receivedActions.compactMap { $0 as? AccountAction }.contains {
            guard case let .updateNotificationSettings(settings, _) = $0,
                  let device = settings.blogs.first(where: { $0.blogID == blogID })?
                      .devices.first(where: { $0.deviceID == deviceID }) else {
                return false
            }
            return device.newComment == true && device.storeOrder == true
        }
        XCTAssertTrue(reenabled, "Expected WPCom PNs re-enabled for blog \(blogID)", file: file, line: line)
    }

    /// Asserts the local Woo registration state was cleared.
    func assertWooRegistrationCleared(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(manager.wooPushNotificationToken, file: file, line: line)
        XCTAssertTrue(manager.siteIDsRegisteredForWooPNs.isEmpty, file: file, line: line)
    }

    func makeManager(featureFlagService: FeatureFlagService = ServiceLocator.featureFlagService,
                     storageManager: MockStorageManager? = nil,
                     pluginVersionCheckerFactory: MockPluginVersionCheckerFactory? = nil,
                     remoteConfig: RemoteConfigProviding = MockRemoteConfig(),
                     analytics: Analytics = ServiceLocator.analytics) -> PushNotificationsManager {
        // Capture strong local references so the @autoclosure closures in
        // PushNotificationsConfiguration don't go through the test's IUO
        // properties, which may be nilled in tearDown while async Tasks are still in flight.
        let application = self.application!
        let defaults = self.defaults!
        let storesManager = self.storesManager!
        let userNotificationCenter = self.userNotificationCenter!

        let configuration = PushNotificationsConfiguration(application: application,
                                                           defaults: defaults,
                                                           storesManager: storesManager,
                                                           userNotificationsCenter: userNotificationCenter)

        return PushNotificationsManager(configuration: configuration,
                                        backgroundSynchronizerFactory: backgroundSynchronizerFactory,
                                        analytics: analytics,
                                        storageManager: storageManager ?? self.storageManager,
                                        featureFlagService: featureFlagService,
                                        makePluginVersionChecker: (pluginVersionCheckerFactory ?? MockPluginVersionCheckerFactory()).makeChecker,
                                        remoteConfig: remoteConfig,
                                        currentDate: { [weak self] in self?.now ?? Date() })
    }


    /// Returns a Notification Payload whose `type` is not in the app's known set.
    /// Mirrors `notificationPayload(...)` but uses a raw string `type` so the helper can
    /// bypass `Note.Kind`-typed call sites.
    func unknownTypeNotificationPayload(badgeCount: Int = 0,
                                        noteID: Int64? = 1234,
                                        type: String = "unknown_future_type",
                                        siteID: Int64 = 134,
                                        title: String = Sample.defaultTitle,
                                        subtitle: String? = nil,
                                        message: String? = nil) -> [String: Any] {
        var payload: [String: Any] = [
            "aps": [
                "badge": badgeCount,
                "alert": [
                    "title": title,
                    "subtitle": subtitle,
                    "body": message
                ]
            ] as [String: Any],
            "type": type,
            "blog": siteID
        ]
        if let noteID {
            payload["note_id"] = noteID
        }
        return payload
    }

    /// Returns a Sample Notification Payload
    ///
    /// - Parameter nullNoteID: When `true`, includes `note_id` as `NSNull` to mimic the Woo-driven
    ///   payload shape sent by the backend (key present with a null value, not omitted).
    ///
    func notificationPayload(badgeCount: Int = 0,
                             noteID: Int64? = 1234,
                             nullNoteID: Bool = false,
                             type: Note.Kind = .comment,
                             siteID: Int64 = 134,
                             title: String = Sample.defaultTitle,
                             subtitle: String? = nil,
                             message: String? = nil) -> [String: Any] {
        var payload: [String: Any] = [
            "aps": [
                "badge": badgeCount,
                "alert": [
                    "title": title,
                    "subtitle": subtitle,
                    "body": message
                ]
            ] as [String: Any],
            "type": type.rawValue,
            "blog": siteID
        ]
        if nullNoteID {
            payload["note_id"] = NSNull()
        } else if let noteID {
            payload["note_id"] = noteID
        }
        return payload
    }

    func mockSynchronizeNotificationsAction(error: Error? = nil) {
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            if case .synchronizeNotifications(let completion) = action {
                completion(error)
            }
        }
    }

    func mockSelfDrivenRegistrationActions(token: Int64 = 42, error: Error? = nil) {
        storesManager.whenReceivingAction(ofType: NotificationAction.self) { action in
            switch action {
            case .registerDeviceForSelfDrivenPushNotifications(_, _, _, _, _, _, let completion):
                if let error {
                    completion(.failure(error))
                } else {
                    completion(.success(.init(tokenID: token, blogID: nil)))
                }

            case .unregisterDevice(let deviceID, let onCompletion):
                XCTAssertEqual(deviceID, "wpcom-device-id")
                onCompletion(nil)

            default:
                break
            }
        }
    }

    func mockRemoteFeatureFlagAction(isEnabled: Bool, onCompletion: (() -> Void)? = nil) {
        storesManager.whenReceivingAction(ofType: FeatureFlagAction.self) { action in
            switch action {
            case .isRemoteFeatureFlagEnabled(_, _, _, let completion):
                completion(isEnabled)
                onCompletion?()
            case let .loadRemoteFeatureFlagsInEffect(completion):
                completion(nil)
            }
        }
    }

    func wooDrivenNotificationPayload(siteID: Int64, orderID: Int, title: String) throws -> [AnyHashable: Any] {
        let noteData: [String: Any] = [
            "notes": [
                [
                    "meta": [
                        "ids": [
                            "site": siteID,
                            "order": orderID
                        ]
                    ]
                ]
            ]
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: noteData)
        let compressedData = try (jsonData as NSData).compressed(using: .zlib)
        var dataWithHeader = Data([0x78, 0x9C])
        dataWithHeader.append(compressedData as Data)
        let base64Encoded = dataWithHeader.base64EncodedString()

        return [
            "blog": siteID,
            "note_full_data": base64Encoded,
            // The backend sends `note_id` as null (not omitted) for Woo-driven notifications.
            "note_id": NSNull(),
            "aps": [
                "category": "store_order",
                "badge": 1,
                "alert": [
                    "title": title
                ]
            ],
            "type": "store_order"
        ]
    }

    func insertSitesIntoStorage(siteIDs: [Int64]) async {
        await storageManager.performAndSaveAsync({ storage in
            for siteID in siteIDs {
                let site = storage.insertNewObject(ofType: Site.self)
                site.siteID = siteID
                site.isWooCommerceActive = NSNumber(value: true)
            }
        })
    }

    func insertSitesIntoStorageWithCapabilities(
        _ sites: [(siteID: Int64, url: String, isWPCom: Bool, isJetpackInstalled: Bool, isJetpackConnected: Bool)],
        inactiveSiteIDs: Set<Int64> = []
    ) async {
        await storageManager.performAndSaveAsync({ storage in
            for descriptor in sites {
                let site = storage.insertNewObject(ofType: Site.self)
                site.siteID = descriptor.siteID
                site.url = descriptor.url
                site.isWooCommerceActive = NSNumber(value: !inactiveSiteIDs.contains(descriptor.siteID))
                site.isWordPressStore = NSNumber(value: descriptor.isWPCom)
                site.isJetpackThePluginInstalled = descriptor.isJetpackInstalled
                site.isJetpackConnected = descriptor.isJetpackConnected
            }
        })
    }
}


// MARK: - Testing Constants
//
private struct Sample {

    /// Sample DeviceID
    ///
    static let deviceID = "1234"

    /// Sample DeviceToken
    ///
    static let deviceToken = "4fa963db2cfc824b0d67740ed2b1c0b472cce8eafcb82184905361eb88be55b9"

    /// UserDefaults Suite Name
    ///
    static let defaultSuiteName = "PushNotificationsTests"

    /// Sample Title
    ///
    static let defaultTitle = "You have a new order! 🎊"

    /// Sample Subtitle
    ///
    static let defaultSubtitle = "Your favorite shop"

    /// Sample Message
    ///
    static let defaultMessage = "Loren Ipsum Expectom patronum wingardium leviousm"
}

// MARK: - Mocks

private class MockPushNotificationBackgroundSynchronizer: PushNotificationBackgroundSynchronizerProtocol {
    var backgroundFetchResult: UIBackgroundFetchResult = .noData
    func sync() async -> UIBackgroundFetchResult {
        return backgroundFetchResult
    }
}

private class MockPushNotificationBackgroundSynchronizerFactory: PushNotificationBackgroundSynchronizerFactoryProtocol {
    var synchronizer = MockPushNotificationBackgroundSynchronizer()
    func make(userInfo: [AnyHashable: Any], stores: StoresManager) -> any PushNotificationBackgroundSynchronizerProtocol {
        return synchronizer
    }
}

@MainActor
private final class MockPluginVersionCheckerFactory {
    let checker: MockPluginVersionChecker
    private(set) var minimumVersions: [String] = []

    init(checker: MockPluginVersionChecker? = nil) {
        self.checker = checker ?? MockPluginVersionChecker()
    }

    func makeChecker(siteID: Int64, pluginPath: String, minimumVersion: String) -> PluginVersionCheckerProtocol & Sendable {
        minimumVersions.append(minimumVersion)
        return checker
    }
}
