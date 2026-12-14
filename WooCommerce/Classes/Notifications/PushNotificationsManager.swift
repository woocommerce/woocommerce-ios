import Combine
import Experiments
import Foundation
import UserNotifications
import AutomatticTracks
import Yosemite
import WooFoundation
import enum NetworkingCore.DotcomError
import enum NetworkingCore.NetworkError
import struct NetworkingCore.MetaContainer
import struct NetworkingCore.Note
import protocol Storage.StorageManagerType


/// PushNotificationsManager: Encapsulates all the tasks related to Push Notifications Auth + Registration + Handling.
///
final class PushNotificationsManager: PushNotesManager {

    @MainActor private lazy var paidOrderNoticeSuppressor = PaidOrderNoticeSuppressor(stores: stores,
                                                                                   currentDate: currentDate)

    @MainActor
    func suppressNewOrderNotice(for order: Order) {
        paidOrderNoticeSuppressor.recordPayment(for: order)
    }

    private var inAppNotices: Bool = true

    func disableInAppNotifications() {
        inAppNotices = false
    }

    func enableInAppNotifications() {
        inAppNotices = true
    }

    /// PushNotifications Configuration
    ///
    let configuration: PushNotificationsConfiguration

    /// An observable that emits values when the Remote Notifications are received while the app is
    /// in the foreground.
    ///
    var foregroundNotifications: AnyPublisher<PushNotification, Never> {
        foregroundNotificationsSubject.eraseToAnyPublisher()
    }

    /// Mutable reference to `foregroundNotifications`.
    private let foregroundNotificationsSubject = PassthroughSubject<PushNotification, Never>()

    /// An observable that emits values when the user taps to view the in-app notification while the app is
    /// in the foreground.
    ///
    var foregroundNotificationsToView: AnyPublisher<PushNotification, Never> {
        foregroundNotificationsToViewSubject.eraseToAnyPublisher()
    }

    /// Mutable reference to `foregroundNotificationsToView`.
    private let foregroundNotificationsToViewSubject = PassthroughSubject<PushNotification, Never>()

    /// An observable that emits values when a Remote Notification is received while the app is
    /// in inactive.
    ///
    var inactiveNotifications: AnyPublisher<PushNotification, Never> {
        inactiveNotificationsSubject.eraseToAnyPublisher()
    }

    /// Mutable reference to `inactiveNotifications`
    private let inactiveNotificationsSubject = PassthroughSubject<PushNotification, Never>()

    /// An observable that emits values when a Remote Notification is received while the app is
    /// in the background.
    ///
    var backgroundNotifications: AnyPublisher<PushNotification, Never> {
        backgroundNotificationsSubject.eraseToAnyPublisher()
    }

    /// Mutable reference to `backgroundNotifications`
    private let backgroundNotificationsSubject = PassthroughSubject<PushNotification, Never>()

    /// An observable that emits values when a local notification is received.
    ///
    var localNotificationUserResponses: AnyPublisher<UNNotificationResponse, Never> {
        localNotificationResponsesSubject.eraseToAnyPublisher()
    }

    /// Mutable reference to `localNotificationResponses`.
    private let localNotificationResponsesSubject = PassthroughSubject<UNNotificationResponse, Never>()

    /// Returns the current Application's State
    ///
    private var applicationState: UIApplication.State {
        return configuration.application.applicationState
    }

    private let registrationState: PushNotificationRegistrationState

    /// WordPress.com Device Identifier
    ///
    var deviceID: String? {
        registrationState.deviceID
    }

    /// Apple's Push Notification device token, as last received from APNs.
    ///
    var deviceToken: String? {
        registrationState.deviceToken
    }

    var wooPushNotificationToken: String? {
        registrationState.wooPushNotificationToken
    }

    func unmarkSiteAsRegisteredForWooPNs(_ siteID: Int64) {
        registrationState.unmarkSiteAsRegisteredForWooPNs(siteID)
    }

    /// Site IDs registered to Woo PN system.
    ///
    var siteIDsRegisteredForWooPNs: [Int64] {
        registrationState.siteIDsRegisteredForWooPNs
    }

    var siteIDsRegisteredForWooPNsPublisher: AnyPublisher<[Int64], Never> {
        registrationState.siteIDsRegisteredForWooPNsPublisher
    }

    var hasStoredSiteIDsRegisteredForWooPNs: Bool {
        registrationState.hasStoredSiteIDsRegisteredForWooPNs
    }

    private var siteID: Int64? {
        stores.sessionManager.defaultStoreID
    }

    private var stores: StoresManager {
        configuration.storesManager
    }

    private let analytics: Analytics
    private let storageManager: StorageManagerType

    private let backgroundSynchronizerFactory: PushNotificationBackgroundSynchronizerFactoryProtocol
    private let selfDriventPNEligiblityChecker: WooPushNotificationEligibilityCheck
    private let pluginVersionCheckerFactory: PluginVersionCheckerFactoryProtocol
    private let remoteConfig: RemoteConfigProviding
    private var selfDrivenPushNotificationEnabled: Bool?
    private var pendingTokenData: Data?
    private var selfDrivenPushEligibilityCheck: Task<Void, Never>?
    private var loggedInStateSubscription: AnyCancellable?
    private let currentDate: () -> Date
    /// The latest automatic Woo push refresh. A refresh waits for the previous one only when both started with the
    /// same credentials, so concurrent triggers never register a store twice per session.
    private var wooPushRefreshTask: (credentials: Credentials?, task: Task<Void, Never>)?

    /// Holds the latest device token result, delivered asynchronously via `registerDeviceToken(with:)` or `registrationDidFail(with:)`.
    /// Starts as `nil` (no result yet). `waitForDeviceToken()` reads `.value` for an immediate result
    /// or subscribes for the first non-nil emission.
    private let deviceTokenResult = CurrentValueSubject<Result<String, Error>?, Never>(nil)

    /// Whether `registerDeviceAndWaitForTokenAcceptance()` is actively waiting for a token.
    /// When true, `registerDeviceToken(with:)` skips its own registration path
    /// because the awaited flow handles it.
    private var isAwaitingTokenForRegistration = false

    /// Initializes the PushNotificationsManager.
    ///
    /// - Parameter configuration: PushNotificationsConfiguration Instance that should be used.
    ///
    init(configuration: PushNotificationsConfiguration = .default,
         backgroundSynchronizerFactory: PushNotificationBackgroundSynchronizerFactoryProtocol = PushNotificationBackgroundSynchronizerFactory(),
         analytics: Analytics = ServiceLocator.analytics,
         storageManager: StorageManagerType = ServiceLocator.storageManager,
         featureFlagService: FeatureFlagService = ServiceLocator.featureFlagService,
         pluginVersionCheckerFactory: PluginVersionCheckerFactoryProtocol = PluginVersionCheckerFactory(),
         remoteConfig: RemoteConfigProviding = ServiceLocator.remoteConfig,
         currentDate: @escaping () -> Date = Date.init) {
        self.configuration = configuration
        self.registrationState = PushNotificationRegistrationState(defaults: configuration.defaults, log: { DDLogInfo($0) })
        self.backgroundSynchronizerFactory = backgroundSynchronizerFactory
        self.analytics = analytics
        self.storageManager = storageManager
        self.pluginVersionCheckerFactory = pluginVersionCheckerFactory
        self.remoteConfig = remoteConfig
        self.currentDate = currentDate
        self.selfDriventPNEligiblityChecker = WooPushNotificationEligibilityCheck(
            featureFlagService: featureFlagService,
            stores: configuration.storesManager
        )
        observeLoggedInStateForSelfDrivenPushEligibility()
    }
}


// MARK: - Public Methods
//
extension PushNotificationsManager {

    /// Requests Authorization to receive Push Notifications, *only* when the current Status is not determined or provisional.
    ///
    /// - Parameter onCompletion: Closure to be executed on completion. Receives a Boolean indicating if we've got Push Permission.
    ///
    func ensureAuthorizationIsRequested(includesProvisionalAuth: Bool = false, onCompletion: ((Bool) -> Void)? = nil) {
        let nc = configuration.userNotificationsCenter

        nc.loadAuthorizationStatus(queue: .main) { [weak self] status in
            guard status == .notDetermined || status == .provisional else {
                onCompletion?(status == .authorized)
                return
            }

            nc.requestAuthorization(queue: .main, includesProvisionalAuth: includesProvisionalAuth) { [weak self] allowed in
                let stat: WooAnalyticsStat = allowed ? .pushNotificationOSAlertAllowed : .pushNotificationOSAlertDenied
                self?.analytics.track(stat)

                onCompletion?(allowed)
            }

            self?.analytics.track(.pushNotificationOSAlertShown)
        }
    }


    /// Registers the Application for Remote Notifications.
    ///
    func registerForRemoteNotifications() {
        DDLogInfo("📱 Registering for Remote Notifications...")
        configuration.application.registerForRemoteNotifications()
    }

    /// Registers for remote notifications, requests authorization, waits for the device token,
    /// and sends it to the push-tokens endpoint.
    /// - Returns: The token ID on success.
    /// - Throws: If any step in the registration pipeline fails.
    @MainActor
    func registerDeviceAndWaitForTokenAcceptance() async throws -> Int64 {
        #if targetEnvironment(simulator)
        if !isRunningTests {
            DDLogVerbose("👀 Push Notifications tokens are not supported in the Simulator - mocking success result")
            let mockTokenID = Int64.random(in: 99...9999)
            registrationState.setWooPushNotificationTokenID(mockTokenID)
            if let siteID {
                registrationState.markSiteAsRegisteredForWooPNs(siteID)
            }
            return mockTokenID
        }
        #endif

        // Reset any previous token result before starting a new registration
        deviceTokenResult.send(nil)

        // 1. Register with iOS for remote notifications
        registerForRemoteNotifications()

        // 2. Request authorization
        let _ = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            ensureAuthorizationIsRequested(includesProvisionalAuth: false) { granted in
                continuation.resume(returning: granted)
            }
        }

        // 3. Wait for device token from iOS
        let deviceToken = try await waitForDeviceToken()

        // 4. Send token to endpoint and wait for acceptance
        guard let siteID else {
            throw PushNotificationError.missingSiteID
        }
        return try await withCheckedThrowingContinuation { continuation in
            registerSelfDrivenPushNotificationFlow(with: deviceToken, siteID: siteID) { result in
                continuation.resume(with: result)
            }
        }
    }

    /// Waits for the device token to arrive via `registerDeviceToken(with:)`.
    /// Returns immediately if a result is already available, otherwise subscribes
    /// to `deviceTokenResult` with a 10-second timeout.
    @MainActor
    private func waitForDeviceToken() async throws -> String {
        isAwaitingTokenForRegistration = true

        defer {
            isAwaitingTokenForRegistration = false
        }

        if let existing = deviceTokenResult.value {
            return try existing.get()
        }

        guard
            let result = await deviceTokenResult
                .compactMap({ $0 })
                .timeout(.seconds(10), scheduler: DispatchQueue.main)
                .values
                .first(where: { _ in true })
        else {
            throw PushNotificationError.deviceTokenTimeout
        }

        return try result.get()
    }


    /// Unregisters the Application from both Woo and WordPress.com Push Notifications Services.
    ///
    func unregisterForRemoteNotifications(onCompletion: @escaping () -> Void) {
        unregisterForRemoteNotifications(alwaysClearWooRegistration: stores.isAuthenticatedWithoutWPCom,
                                         onCompletion: onCompletion)
    }

    private func unregisterForRemoteNotifications(alwaysClearWooRegistration: Bool,
                                                  onCompletion: @escaping () -> Void) {
        DDLogInfo("📱 Unregistering For Remote Notifications...")
        registrationState.clearWooPushNextChecks()
        wooPushRefreshTask = nil

        let group = DispatchGroup()

        if selfDrivenPushNotificationEnabled == true {
            group.enter()
            unregisterFromWooPushNotificationsIfPossible { result in
                switch result {
                case .success:
                    DDLogInfo("📱 Successfully unregistered from Woo Push Notifications!")
                case .failure(let error):
                    DDLogError("⛔️ Unable to unregister from Woo Push Notifications: \(error)")
                }
                group.leave()
            }
        }
        if selfDrivenPushNotificationEnabled == true || alwaysClearWooRegistration {
            registrationState.clearWooRegistration()
        }

        if stores.isAuthenticatedWithoutWPCom == false {
            group.enter()
            unregisterDotcomDeviceIfPossible() { error in
                if let error {
                    DDLogError("⛔️ Unable to unregister from WordPress.com Push Notifications: \(error)")
                } else {
                    DDLogInfo("📱 Successfully unregistered from WordPress.com Push Notifications!")
                }
                self.registrationState.clearWPComRegistration()
                group.leave()
            }
        }

        group.notify(queue: .main) {
            onCompletion()
        }
    }

    /// Unregisters the currently selected site's self-driven push token, tracking the deletion result.
    ///
    func unregisterFromWooPushNotificationsIfPossible(completion: @escaping (Result<Void, Error>) -> Void) {
        guard let siteID,
              let tokenID = registrationState.wooPushNotificationToken,
              let tokenIDInt = Int64(tokenID) else {
            return completion(.success(()))
        }
        stores.dispatch(NotificationAction.unregisterFromSelfDrivenPushNotifications(
            siteID: siteID,
            tokenID: tokenIDInt,
            // The target siteID is the currently selected site, so REST fallback via
            // `RequestConverter` is safe and preserved for site-credentials users who have no
            // Jetpack tunnel available.
            availableAsRESTRequest: true,
            onCompletion: { [weak self] result in
                if let self {
                    switch result {
                    case .success:
                        analytics.track(event: .PushNotifications.wooPushTokenDeleteSuccess(targetSite: loadTargetSite(siteID: siteID)))
                    case .failure(let error):
                        analytics.track(event: .PushNotifications.wooPushTokenDeleteError(targetSite: loadTargetSite(siteID: siteID), error: error))
                    }
                }
                completion(result)
            }
        ))
    }


    /// Resets the Badge Count.
    ///
    func resetBadgeCount(type: Note.Kind) {
        guard let siteID else {
            return
        }
        resetBadgeCount(type: type, siteID: siteID)
    }

    private func resetBadgeCount(type: Note.Kind, siteID: Int64) {
        let action = NotificationCountAction.reset(siteID: siteID, type: type) { [weak self] in
            // The badge shows the selected store's count, which may differ from the reset store.
            guard let self, let currentSiteID = self.siteID else { return }
            loadNotificationCountAndUpdateApplicationBadgeNumber(siteID: currentSiteID, type: type, postNotifications: false)
        }
        stores.dispatch(action)
    }

    func resetBadgeCountForAllStores(onCompletion: @escaping () -> Void) {
        let action = NotificationCountAction.resetForAllSites() { [weak self] in
            guard let self else { return }
            self.configuration.application.applicationIconBadgeNumber = AppIconBadgeNumber.clearsBadgeAndPotentiallyAllPushNotifications
            self.removeAllNotifications()
            onCompletion()
        }
        stores.dispatch(action)
    }

    func reloadBadgeCount() {
        guard let siteID else {
            return
        }
        loadNotificationCountAndUpdateApplicationBadgeNumber(siteID: siteID, type: nil, postNotifications: true)
    }

    /// Registers a specific site for self-driven push notifications when it is not already registered and its next check is due.
    /// - Parameter siteID: The site ID to register.
    /// - Throws: If registration fails or device token is not available.
    @MainActor
    func registerSiteForSelfDrivenPushNotifications(_ siteID: Int64) async throws {
        guard selfDrivenPushNotificationEnabled == true else {
            DDLogDebug("📱 Self-driven push notifications not enabled — skipping registration for site \(siteID)")
            return
        }
        guard let deviceToken = registrationState.deviceToken else {
            throw PushNotificationError.missingDeviceToken
        }
        guard !registrationState.isSiteRegisteredForWooPNs(siteID), isWooPushRefreshDue(for: siteID) else {
            DDLogDebug("📱 Site \(siteID) is registered or its next check is not due — skipping registration")
            return
        }
        try await registerSelfDrivenPushNotification(with: deviceToken, siteID: siteID)
    }

    /// Re-registers the device token with every visible store whose next check is due.
    @MainActor
    func refreshWooPushRegistrationsIfNeeded() async {
        let refreshCredentials = stores.sessionManager.defaultCredentials
        let previousRefresh = wooPushRefreshTask
        let refresh = Task { @MainActor [weak self] in
            guard let self else { return }
            if previousRefresh?.credentials == refreshCredentials {
                await previousRefresh?.task.value
            }
            await self.performWooPushRefresh()
        }
        wooPushRefreshTask = (credentials: refreshCredentials, task: refresh)
        await refresh.value
    }

    /// Registers the Device Token agains WordPress.com backend, if there's a default account.
    ///
    /// - Parameters:
    ///     - tokenData: APNS's Token Data
    ///     - defaultStoreID: Default WooCommerce Store ID
    ///
    func registerDeviceToken(with tokenData: Data) {
        // Always publish the token so `waitForDeviceToken()` can pick it up,
        // even when eligibility is not yet determined.
        deviceTokenResult.send(.success(tokenData.hexString))

        guard let selfDrivenPushNotificationEnabled else {
            pendingTokenData = tokenData
            DDLogDebug("📱 Self-driven eligibility not yet determined — storing token and re-checking")
            checkSelfDrivenPushNotificationsEligibility()
            return
        }
        let newToken = tokenData.hexString
        let deviceTokenChanged: Bool = {
            guard let existingToken = registrationState.deviceToken else {
                return false
            }
            return existingToken != newToken
        }()

        // When the device token changes while self-driven push is ON, clear registered site IDs so
        // all sites re-register with the new token.
        if selfDrivenPushNotificationEnabled, deviceTokenChanged {
            DDLogDebug("📱 Device token changed — clearing registered site IDs for re-registration")
            for siteID in registrationState.siteIDsRegisteredForWooPNs {
                registrationState.unmarkSiteAsRegisteredForWooPNs(siteID)
            }
        }

        // A new token makes every store due again, and WPCom needs it too: dropping the device ID
        // re-registers the device on this and later callbacks until it succeeds.
        if deviceTokenChanged {
            registrationState.clearWooPushNextChecks()
            registrationState.deviceID = nil
        }

        registrationState.applyNewDeviceToken(newToken)

        // The awaited flow handles its own registration,
        // so skip the existing path below.
        if isAwaitingTokenForRegistration {
            return
        }

        func registerForWPComPushNotificationsIfPossible(onRegistered: ((String) -> Void)? = nil) {
            if stores.isAuthenticatedWithoutWPCom { return }
            // Register in the Dotcom's Infrastructure
            registerDotcomDevice(with: newToken) { device, error in
                guard let deviceID = device?.deviceID else {
                    DDLogError("⛔️ Dotcom Push Notifications Registration Failure: \(error.debugDescription)")
                    return
                }

                DDLogVerbose("📱 Successfully registered Device ID \(deviceID) for Push Notifications")
                self.registrationState.deviceID = deviceID
                onRegistered?(deviceID)
            }
        }

        // Disables WPCom PNs for the sites registered for Woo-driven PNs (self-driven ON).
        func disableWPComForRegisteredWooSites(deviceID: String) {
            disableWPComPushNotificationsIfNeeded(siteIDs: registrationState.siteIDsRegisteredForWooPNs, deviceID: deviceID)
        }

        // Self-driven OFF: migrates prior Woo push registrations back to WPCom. Sites with a
        // working WPCom fallback (visible + full Jetpack) are re-enabled on WPCom first and
        // unregistered from their store only once that succeeds — a failure leaves them on Woo
        // push and the migration retries on the next launch. Sites without a fallback (hidden,
        // Jetpack CP, or a site-credentials session) are unregistered unconditionally.
        func migrateWooPushRegistrationsToWPComIfNeeded() {
            let wooRegisteredSites = registrationState.siteIDsRegisteredForWooPNs
            guard wooRegisteredSites.isNotEmpty else {
                registerForWPComPushNotificationsIfPossible()
                return
            }
            let fallbackSites = wooRegisteredSites.filter { hasWPComNotificationsFallback(siteID: $0) }
            deleteWooPushRegistrations(for: wooRegisteredSites.filter { !fallbackSites.contains($0) })
            guard fallbackSites.isNotEmpty else {
                registerForWPComPushNotificationsIfPossible()
                return
            }
            // PushNotesManager declares no isolation yet; remove with WOOMOB-4073.
            nonisolated(unsafe) weak let manager = self
            registerForWPComPushNotificationsIfPossible { deviceID in
                MainActor.assumeIsolated {
                    guard let manager else { return }
                    manager.enableWPComPushNotifications(siteIDs: fallbackSites, deviceID: deviceID) { success in
                        if success {
                            manager.deleteWooPushRegistrations(for: fallbackSites)
                        }
                    }
                }
            }
        }

        if selfDrivenPushNotificationEnabled {
            // WPCom only needs the device when it has none; new devices start with every site enabled,
            // so sites already on Woo push are disabled again once it's registered.
            if registrationState.deviceID == nil {
                registerForWPComPushNotificationsIfPossible(onRegistered: disableWPComForRegisteredWooSites)
            }
        } else {
            migrateWooPushRegistrationsToWPComIfNeeded()
        }
        Task { @MainActor [weak self] in
            await self?.refreshWooPushRegistrationsIfNeeded()
        }
    }


    /// Handles Push Notifications Registration Errors. This method unregisters the current device from the WordPress.com
    /// Push Service.
    ///
    /// - Parameter error: Error received after attempting to register for Push Notifications.
    ///
    func registrationDidFail(with error: Error) {
        DDLogError("⛔️ Push Notifications Registration Failure: \(error)")

        // Always publish the failure so `waitForDeviceToken()` can pick it up,
        // matching the symmetric behavior in `registerDeviceToken(with:)`.
        deviceTokenResult.send(.failure(error))

        guard !isAwaitingTokenForRegistration else {
            return
        }

        unregisterForRemoteNotifications(alwaysClearWooRegistration: false, onCompletion: {})
    }

    /// Handles a notification while the app is in foreground
    ///
    /// - Parameter notification: The delivered `UNNotification`
    /// - Returns: `UNNotificationPresentationOptions` indicating how (if at all) the system should present its own UI for this notification
    ///
    @MainActor
    func handleNotificationInTheForeground(_ notification: UNNotification) async -> UNNotificationPresentationOptions {
        let content = notification.request.content
        // Check if this is a local notification
        if !content.isRemoteNotification {
            // Display local notifications with banner and sound when app is in foreground
            let identifier = notification.request.identifier
            analytics.track(event: .LocalNotification.displayed(type: LocalNotification.Scenario.identifierForAnalytics(identifier),
                                                                userInfo: content.userInfo))
            return [.banner, .sound, .list]
        }

        guard applicationState == .active, content.isRemoteNotification, inAppNotices == true else {
            // Remote notifications not handled when the app is not active, or in-app notices are disabled
            return UNNotificationPresentationOptions(rawValue: 0)
        }

        guard PushNotificationSharedConstants.isKnownNotificationType(in: content.userInfo) else {
            DDLogVerbose("📱 Discarding foreground push notification with unknown type")
            return UNNotificationPresentationOptions(rawValue: 0)
        }

        guard registrationState.shouldSuppressDisconnectedSiteNotification(userInfo: content.userInfo) == false,
              registrationState.shouldSuppressOtherStoreNotification(userInfo: content.userInfo) == false else {
            return []
        }

        handleRemoteNotificationInAllAppStates(content.userInfo)

        if let foregroundNotification = PushNotification.from(userInfo: content.userInfo) {
            if registrationState.isSiteRegisteredForWooPNs(foregroundNotification.siteID),
               foregroundNotification.noteID != nil {
                // Ignore WPCom PNs if site is registered for Woo PNs
                return []
            }
            if !paidOrderNoticeSuppressor.shouldSuppress(foregroundNotification) {
                configuration.application
                    .presentInAppNotification(title: foregroundNotification.title,
                                              subtitle: foregroundNotification.subtitle,
                                              message: foregroundNotification.message,
                                              actionTitle: Localization.viewInAppNotification) { [weak self] in
                        guard let self, !POSContainment.blocksExternalRoutes else { return }
                        self.presentDetails(for: foregroundNotification)
                        self.foregroundNotificationsToViewSubject.send(foregroundNotification)
                        self.analytics.track(.viewInAppPushNotificationPressed,
                                                       withProperties: [AnalyticKey.type: foregroundNotification.kind.rawValue])
                    }
            }

            foregroundNotificationsSubject.send(foregroundNotification)

            // Only sync WPCom notifications if this is a WPCom notification (has noteID).
            // Woo-driven notifications don't have noteID and don't need WPCom notification sync.
            if foregroundNotification.noteID != nil {
                _ = await synchronizeNotifications()
            }
        }

        return UNNotificationPresentationOptions(rawValue: 0)
    }

    @MainActor
    func handleUserResponseToNotification(_ response: UNNotificationResponse) async {
        let userInfo = response.notification.request.content.userInfo

        // Silently discard remote notifications whose `type` we don't recognize, so newer push
        // types added server-side don't surface broken UI in older app versions. Local
        // notifications have no `type` key — `isKnownNotificationType` treats those as known so
        // they fall through to the local-response subject below.
        guard PushNotificationSharedConstants.isKnownNotificationType(in: userInfo) else {
            DDLogVerbose("📱 Discarding push notification response with unknown type")
            return
        }

        // Remote notification response is handled separately.
        if let notification = PushNotification.from(userInfo: userInfo) {
            guard registrationState.shouldSuppressDisconnectedSiteNotification(userInfo: userInfo) == false,
                  registrationState.shouldSuppressOtherStoreNotification(userInfo: userInfo) == false else {
                return
            }
            handleRemoteNotificationInAllAppStates(userInfo)
            await handleInactiveRemoteNotification(notification: notification)
        } else {
            localNotificationResponsesSubject.send(response)
        }
    }

    /// Handles a remote notification while the app is in the background.
    ///
    /// - Parameter userInfo: The notification's payload.
    /// - Returns: Whether there is any data fetched in the background.
    @MainActor
    func handleRemoteNotificationInTheBackground(userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard applicationState == .background, // Proceeds only if the app is in background.
              userInfo[APNSKey.type] != nil // Ensures that we are only processing a remote notification.
        else {
            return .noData
        }

        guard PushNotificationSharedConstants.isKnownNotificationType(in: userInfo) else {
            DDLogVerbose("📱 Discarding background push notification with unknown type")
            return .noData
        }

        guard registrationState.shouldSuppressDisconnectedSiteNotification(userInfo: userInfo) == false,
              registrationState.shouldSuppressOtherStoreNotification(userInfo: userInfo) == false else {
            return .noData
        }

        handleRemoteNotificationInAllAppStates(userInfo)

        if let notification = PushNotification.from(userInfo: userInfo) {
            backgroundNotificationsSubject.send(notification)
        }

        return await backgroundSynchronizerFactory.make(userInfo: userInfo, stores: configuration.storesManager).sync()
    }

    func requestLocalNotification(_ notification: LocalNotification, trigger: UNNotificationTrigger?) async {
        let center = configuration.userNotificationsCenter
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            DDLogError("⛔️ Unable to request a local notification due to invalid authorization status: \(settings.authorizationStatus)")
            return
        }

        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.userInfo = notification.userInfo

        if let categoryAndActions = notification.actions {
            let categoryIdentifier = categoryAndActions.category.rawValue
            let actions = categoryAndActions.actions.map {
                UNNotificationAction(identifier: $0.rawValue,
                                     title: $0.title,
                                     options: .foreground)
            }
            let category = UNNotificationCategory(identifier: categoryIdentifier,
                                                  actions: actions,
                                                  intentIdentifiers: [],
                                                  hiddenPreviewsBodyPlaceholder: nil,
                                                  categorySummaryFormat: nil,
                                                  // `customDismissAction` option is required for the dismiss action callback in
                                                  // `UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:)`
                                                  // with action identifier `UNNotificationDismissActionIdentifier`.
                                                  options: .customDismissAction)
            center.setNotificationCategories([category])
            content.categoryIdentifier = categoryIdentifier
        }

        let request = UNNotificationRequest(identifier: notification.scenario.identifier,
                                            content: content,
                                            trigger: trigger)
        do {
            try await center.add(request)
            analytics.track(event: .LocalNotification.scheduled(type: LocalNotification.Scenario.identifierForAnalytics(notification.scenario.identifier),
                                                                userInfo: notification.userInfo))
        } catch {
            DDLogError("⛔️ Unable to request a local notification: \(error)")
        }
    }

    func requestLocalNotificationIfNeeded(_ notification: LocalNotification, trigger: UNNotificationTrigger?) async {
        let center = configuration.userNotificationsCenter
        let pendingNotifications = await center.pendingNotificationRequests()
        let identifier = notification.scenario.identifier
        if pendingNotifications.map(\.identifier).contains(identifier) {
            return
        }
        await requestLocalNotification(notification, trigger: trigger)
    }

    func cancelLocalNotification(scenarios: [LocalNotification.Scenario]) async {
        let center = configuration.userNotificationsCenter
        let pending = await center.pendingNotificationRequests().filter {
            scenarios.map { LocalNotification.Scenario.identifierForAnalytics($0.identifier) }
                .contains(LocalNotification.Scenario.identifierForAnalytics($0.identifier))
        }
        center.removePendingNotificationRequests(withIdentifiers: pending.map { $0.identifier })
        pending.forEach { request in
            analytics.track(event: .LocalNotification.canceled(type: LocalNotification.Scenario.identifierForAnalytics(request.identifier),
                                                               userInfo: request.content.userInfo))
        }
    }

    func cancelAllNotifications() async {
        let center = configuration.userNotificationsCenter
        let pendingNotifications = await center.pendingNotificationRequests()
        removeAllNotifications()
        pendingNotifications.forEach { request in
            analytics.track(event: .LocalNotification.canceled(type: LocalNotification.Scenario.identifierForAnalytics(request.identifier),
                                                               userInfo: request.content.userInfo))
        }
    }
}

// MARK: - Notification count & app badge number update
//
private extension PushNotificationsManager {
    func incrementNotificationCount(siteID: Int64, type: Note.Kind, incrementCount: Int, onCompletion: @escaping () -> Void) {
        let action = NotificationCountAction.increment(siteID: siteID, type: type, incrementCount: incrementCount, onCompletion: onCompletion)
        stores.dispatch(action)
    }

    func loadNotificationCountAndUpdateApplicationBadgeNumber(siteID: Int64, type: Note.Kind?, postNotifications: Bool) {
        loadNotificationCountAndUpdateApplicationBadgeNumber(siteID: siteID)
        if postNotifications {
            postBadgeReloadNotifications(type: type)
        }
    }

    func loadNotificationCountAndUpdateApplicationBadgeNumber(siteID: Int64) {
        let action = NotificationCountAction.load(siteID: siteID, type: .allKinds) { [weak self] count in
            self?.configuration.application.applicationIconBadgeNumber = count > 0 ?
                AppIconBadgeNumber.hasUnreadPushNotifications: AppIconBadgeNumber.clearsBadgeOnly
        }
        stores.dispatch(action)
    }

    func postBadgeReloadNotifications(type: Note.Kind?) {
        guard let type else {
            postBadgeReloadNotification(type: .comment)
            postBadgeReloadNotification(type: .storeOrder)
            return
        }
        postBadgeReloadNotification(type: type)
    }

    func postBadgeReloadNotification(type: Note.Kind) {
        switch type {
        case .comment:
            NotificationCenter.default.post(name: .reviewsBadgeReloadRequired, object: nil)
        case .storeOrder:
            NotificationCenter.default.post(name: .ordersBadgeReloadRequired, object: nil)
        default:
            break
        }
    }

    func removeAllNotifications() {
        configuration.userNotificationsCenter.removeAllNotifications()
    }
}

// MARK: - Push Handlers
//
private extension PushNotificationsManager {

    /// Handles a Support Remote Notification
    ///
    /// - Note: This should actually be *private*. BUT: for unit testing purposes we'll have to keep it public. Sorry.
    ///
    /// - Parameters:
    ///     - userInfo: The Notification's Payload
    ///     - completionHandler: A callback, to be executed on completion
    ///
    /// - Returns: True when handled. False otherwise
    ///
    func handleSupportNotification(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard userInfo.string(forKey: APNSKey.type) == PushType.zendesk else {
            return false
        }

        trackNotification(with: userInfo)
        return true
    }

    /// Handles a Remote Push Notification Payload regardless of the application state.
    ///
    func handleRemoteNotificationInAllAppStates(_ userInfo: [AnyHashable: Any]) {
        DDLogVerbose("📱 Push Notification Received: \n\(userInfo)\n")

        if let typeString = userInfo.string(forKey: APNSKey.type),
           let type = Note.Kind(rawValue: typeString),
           let siteID,
           let notificationSiteID = userInfo[APNSKey.siteID] as? Int64 {
            // Badge: Update. Site-credential sessions read the badge from the placeholder ID, not the push's blog ID.
            let countSiteID = PushNotification.resolvedSiteID(notificationSiteID, stores: stores)
            incrementNotificationCount(siteID: countSiteID, type: type, incrementCount: 1) { [weak self] in
                self?.loadNotificationCountAndUpdateApplicationBadgeNumber(siteID: siteID, type: type, postNotifications: true)
            }

            // Update related product when review notification is received
            if type == .comment, let productID = userInfo[APNSKey.postID] as? Int64 {
                updateProduct(productID, siteID: notificationSiteID)
            }
        }

        // Badge: Reset
        guard userInfo.string(forKey: APNSKey.type) != PushType.badgeReset else {
            return
        }

        // Analytics
        trackNotification(with: userInfo)

        // Handles support notification in different app states.
        // Note: support notifications are currently not working - https://github.com/woocommerce/woocommerce-ios/issues/3776
        _ = handleSupportNotification(userInfo)
    }

    /// Handles a remote notification while the app is inactive.
    ///
    /// - Parameter notification: Push notification content from a remote notification.
    @MainActor
    func handleInactiveRemoteNotification(notification: WooCommerce.PushNotification) async {
        guard applicationState == .inactive else {
            return
        }

        DDLogVerbose("📱 Handling Remote Notification in Inactive State")

        presentDetails(for: notification)

        inactiveNotificationsSubject.send(notification)
    }

    /// Reload related product when review notification is received
    ///
    func updateProduct(_ productID: Int64, siteID: Int64) {
        let action = ProductAction.retrieveProduct(siteID: siteID,
                                                   productID: productID) { _ in
            // ResultsController<StorageProduct> will reload the Product List (ProductsViewController)
        }
        stores.dispatch(action)
    }
}

private extension PushNotificationsManager {
    func presentDetails(for notification: PushNotification) {
        if notification.kind != .comment {
            configuration.application.presentNotificationDetails(notification: notification)
        }
        // The Products tab clears this on appear, but it may already be visible when the push is opened.
        if notification.kind == .storeStock {
            resetBadgeCount(type: .storeStock, siteID: notification.resolvedSiteID(stores: stores))
        }
    }
}


// MARK: - Dotcom Device Registration
//
private extension PushNotificationsManager {

    /// Re-registers the stored token with every visible store whose next check is due.
    @MainActor
    func performWooPushRefresh() async {
        guard stores.isAuthenticated, let deviceToken = registrationState.deviceToken else {
            return
        }
        guard selfDrivenPushNotificationEnabled == true else {
            return
        }
        do {
            try await registerSelfDrivenPushNotificationsForAllSites(with: deviceToken)
        } catch {
            DDLogError("⛔️ Woo push registration failed for some sites: \(error)")
        }
    }

    /// A store is due when it has no scheduled check, the check has been reached, or the check is
    /// more than a day ahead because the device clock moved backwards.
    func isWooPushRefreshDue(for siteID: Int64) -> Bool {
        guard let nextCheck = registrationState.wooPushNextCheck(for: siteID) else {
            return true
        }
        let remaining = nextCheck.timeIntervalSince(currentDate())
        return remaining <= 0 || remaining > Self.wooPushRefreshInterval
    }

    static let wooPushRefreshInterval: TimeInterval = 24 * 60 * 60
    static let wooPushRetryInterval: TimeInterval = 4 * 60 * 60

    private func scheduleNextWooPushCheck(for siteID: Int64, after interval: TimeInterval) {
        registrationState.setWooPushNextCheck(currentDate().addingTimeInterval(interval), for: siteID)
    }

    /// Woo Core answers `rest_no_route` when push notifications are turned off on the store:
    /// through the Jetpack tunnel as `DotcomError.noRestRoute`, over REST as a 404 with that code.
    func isWooPushRouteMissing(_ error: Error) -> Bool {
        if let dotcomError = error as? DotcomError, case .noRestRoute = dotcomError {
            return true
        }
        if let networkError = error as? NetworkError, case .notFound = networkError, networkError.errorCode == "rest_no_route" {
            return true
        }
        return false
    }

    /// Woo push is off on the store (or WooCommerce is too old for it): drops the local registration and
    /// schedules the next check according to whether WPCom notifications can be restored.
    private func handleWooPushUnavailable(siteID: Int64,
                                          deviceToken: String) {
        guard stores.isAuthenticated, registrationState.deviceToken == deviceToken else { return }
        registrationState.unmarkSiteAsRegisteredForWooPNs(siteID)
        let hasFallback = hasWPComNotificationsFallback(siteID: siteID)
        let interval = hasFallback ? Self.wooPushRetryInterval : Self.wooPushRefreshInterval
        scheduleNextWooPushCheck(for: siteID, after: interval)
        guard hasFallback else {
            return
        }
        let deviceID = registrationState.deviceID
        // PushNotesManager declares no isolation yet; remove with WOOMOB-4073.
        nonisolated(unsafe) let manager = self
        MainActor.assumeIsolated {
            manager.enableWPComPushNotifications(siteIDs: [siteID], deviceID: deviceID) { [weak manager] enabled in
                guard enabled, let manager,
                      manager.stores.isAuthenticated,
                      manager.registrationState.deviceToken == deviceToken else {
                    return
                }
                manager.scheduleNextWooPushCheck(for: siteID, after: Self.wooPushRefreshInterval)
            }
        }
    }

    /// Whether WPCom can deliver the site's notifications: a WPCom session and a visible, fully Jetpack-connected
    /// site. Jetpack CP sites have no WPCom notifications.
    func hasWPComNotificationsFallback(siteID: Int64) -> Bool {
        guard !stores.isAuthenticatedWithoutWPCom,
              !UserDefaults.standard.hiddenStoreIDs.contains(siteID),
              let site = loadTargetSite(siteID: siteID) else {
            return false
        }
        return site.isJetpackConnected && site.isJetpackThePluginInstalled
    }

    /// Self-driven push eligibility depends on the logged-in account, so it is unknown at the start of every session
    /// until it's checked. Device tokens received before the check completes wait for its result. A token still
    /// waiting from the previous session is dropped, as iOS delivers it again once the app registers for push.
    func observeLoggedInStateForSelfDrivenPushEligibility() {
        loggedInStateSubscription = stores.isLoggedInPublisher.sink { [weak self] _ in
            guard let self else { return }
            selfDrivenPushNotificationEnabled = nil
            pendingTokenData = nil
            checkSelfDrivenPushNotificationsEligibility()
        }
    }

    func checkSelfDrivenPushNotificationsEligibility() {
        selfDrivenPushEligibilityCheck?.cancel()
        selfDrivenPushEligibilityCheck = Task { @MainActor in
            let isEnabled = await selfDriventPNEligiblityChecker.checkEligibility()
            // A newer check replaced this one, for example after a login or logout.
            guard !Task.isCancelled else { return }
            if selfDrivenPushNotificationEnabled != isEnabled {
                selfDrivenPushNotificationEnabled = isEnabled
                if let pendingTokenData {
                    self.pendingTokenData = nil
                    registerDeviceToken(with: pendingTokenData)
                }
            }
        }
    }

    /// Registers an APNS DeviceToken in the WordPress.com backend.
    ///
    func registerDotcomDevice(with deviceToken: String, onCompletion: @escaping (DotcomDevice?, Error?) -> Void) {
        let device = APNSDevice(deviceToken: deviceToken)
        let action = NotificationAction.registerDevice(device: device,
                                                       applicationId: WooConstants.pushApplicationID,
                                                       applicationVersion: Bundle.main.version,
                                                       onCompletion: onCompletion)
        stores.dispatch(action)
    }

    /// Registers the push notification token for all user sites concurrently.
    /// Throws if any site fails to register.
    @MainActor
    func registerSelfDrivenPushNotificationsForAllSites(with deviceToken: String) async throws {
        let hiddenSiteIDs = UserDefaults.standard.hiddenStoreIDs
        var allSiteIDs = storageManager.viewStorage.loadAllSites()
            .filter { $0.isWooCommerceActive?.boolValue == true && !hiddenSiteIDs.contains($0.siteID) }
            .map(\.siteID)
        if allSiteIDs.isEmpty, let siteID {
            allSiteIDs = [siteID]
        }

        let siteIDsToRegister = allSiteIDs.filter { isWooPushRefreshDue(for: $0) }
        guard siteIDsToRegister.isNotEmpty else {
            DDLogDebug("📱 All \(allSiteIDs.count) site(s) have a next check that is not due")
            return
        }

        DDLogDebug("📱 Registering push token for \(siteIDsToRegister.count) site(s): \(siteIDsToRegister) " +
                   "(skipping \(allSiteIDs.count - siteIDsToRegister.count) site(s) whose next check is not due)")

        var failedSiteIDs: [Int64] = []
        await withTaskGroup(of: (Int64, Bool).self) { group in
            for siteID in siteIDsToRegister {
                group.addTask { [weak self] in
                    do {
                        try await self?.registerSelfDrivenPushNotification(with: deviceToken, siteID: siteID)
                        return (siteID, true)
                    } catch {
                        return (siteID, false)
                    }
                }
            }
            for await (siteID, succeeded) in group where !succeeded {
                failedSiteIDs.append(siteID)
            }
        }

        if failedSiteIDs.isNotEmpty {
            throw PushNotificationError.siteRegistrationFailed(siteIDs: failedSiteIDs)
        }
    }

    /// Looks up the target `Yosemite.Site` for analytics attribution.
    ///
    /// For WPCom users, sites are persisted in storage, so the primary path is a direct lookup.
    /// For site-credentials users, the synced site is assigned to `sessionManager.defaultSite`
    /// but not written to storage, so we fall back to the session's default site when — and only
    /// when — its `siteID` matches the requested one. The match guard prevents a storage miss on a
    /// non-default site (unlikely, but possible in the WPCom multi-site case) from silently
    /// attributing the event to the selected site, which is the very bug this fix addresses.
    private func loadTargetSite(siteID: Int64) -> Yosemite.Site? {
        if let site = storageManager.viewStorage.loadSite(siteID: siteID)?.toReadOnly() {
            return site
        }
        let defaultSite = stores.sessionManager.defaultSite
        return defaultSite?.siteID == siteID ? defaultSite : nil
    }

    /// Registers the push notification token for a single site with analytics tracking.
    /// - Throws: Error if registration fails.
    @MainActor
    private func registerSelfDrivenPushNotification(with deviceToken: String, siteID: Int64) async throws {
        DDLogDebug("📱 Requesting push token registration for site \(siteID)")
        do {
            let tokenID = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int64, Error>) in
                registerSelfDrivenPushNotificationFlow(with: deviceToken, siteID: siteID) { result in
                    continuation.resume(with: result)
                }
            }
            DDLogDebug("📱 Push token registration succeeded for site \(siteID): tokenID \(tokenID)")
            analytics.track(event: .PushNotifications.wooPushTokenRegisterSuccess(targetSite: loadTargetSite(siteID: siteID)))
        } catch {
            DDLogDebug("📱 Push token registration failed for site \(siteID): \(error)")
            if case PushNotificationError.notAuthenticated = error {
                throw error
            }
            analytics.track(event: .PushNotifications.wooPushTokenRegisterError(targetSite: loadTargetSite(siteID: siteID), error: error))
            throw error
        }
    }
}

// Not private, so unit tests can run a single site's registration flow.
extension PushNotificationsManager {
    func registerSelfDrivenPushNotificationFlow(with deviceToken: String,
                                                siteID: Int64,
                                                onCompletion: @escaping (Result<Int64, Error>) -> Void) {
        DDLogInfo("📱 Registering self-driven push notification token for site \(siteID)")
        let registrationSiteAddress = siteID == PushNotificationSharedConstants.placeholderSiteID && stores.isAuthenticatedWithoutWPCom
            ? stores.sessionManager.defaultCredentials?.siteAddress
            : nil

        // Check plugin version before attempting registration
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard isRegistrationSessionCurrent(siteID: siteID, siteAddress: registrationSiteAddress) else {
                onCompletion(.failure(PushNotificationError.notAuthenticated))
                return
            }
            let minimumVersion = remoteConfig.value(for: .pushNotificationsMinWooVersion)
            let pluginVersionChecker = pluginVersionCheckerFactory.makeChecker(
                siteID: siteID,
                pluginPath: WooPluginRequirements.pluginPath,
                minimumVersion: minimumVersion
            )
            do {
                let result = try await pluginVersionChecker.checkCompatibility()
                guard isRegistrationSessionCurrent(siteID: siteID, siteAddress: registrationSiteAddress) else {
                    onCompletion(.failure(PushNotificationError.notAuthenticated))
                    return
                }
                if case .incompatible(let currentVersion, _) = result {
                    DDLogError("⛔️ Unable to register self-driven push token: WooCommerce plugin version \(currentVersion) is below required \(minimumVersion)")
                    handleWooPushUnavailable(siteID: siteID, deviceToken: deviceToken)
                    onCompletion(.failure(PushNotificationError.pluginVersionIncompatible(
                        currentVersion: currentVersion,
                        requiredVersion: minimumVersion
                    )))
                    return
                }
            } catch {
                DDLogError("⛔️ Failed to check plugin version: \(error)")
                // Continue with registration even if version check fails - the server will validate
            }

            // Plugin version is compatible (or check failed), proceed with registration
            performDeviceRegistration(siteID: siteID,
                                      deviceToken: deviceToken,
                                      registrationSiteAddress: registrationSiteAddress,
                                      onCompletion: onCompletion)
        }
    }
}

private extension PushNotificationsManager {
    private func isRegistrationSessionCurrent(siteID: Int64, siteAddress: String?) -> Bool {
        guard stores.isAuthenticated else {
            return false
        }
        guard siteID == PushNotificationSharedConstants.placeholderSiteID else {
            return true
        }
        guard let siteAddress else {
            return false
        }
        return stores.isAuthenticatedWithoutWPCom && stores.sessionManager.defaultCredentials?.siteAddress == siteAddress
    }

    private func performDeviceRegistration(siteID: Int64,
                                           deviceToken: String,
                                           registrationSiteAddress: String?,
                                           onCompletion: @escaping (Result<Int64, Error>) -> Void) {
        guard isRegistrationSessionCurrent(siteID: siteID, siteAddress: registrationSiteAddress) else {
            onCompletion(.failure(PushNotificationError.notAuthenticated))
            return
        }
        let device = APNSDevice(deviceToken: deviceToken)
        // REST fallback via `RequestConverter` routes to the currently selected site's URL, dropping
        // the target `siteID` from the original `JetpackRequest`. It's only safe when the target is
        // the selected site (e.g. site-credentials users with no Jetpack tunnel). For any cross-site
        // registration (multi-store fan-out, re-enabling a hidden site) force the Jetpack tunnel.
        let isTargetSiteSelected = siteID == self.siteID
        let action = NotificationAction.registerDeviceForSelfDrivenPushNotifications(
            siteID: siteID,
            device: device,
            applicationID: WooConstants.pushApplicationID,
            deviceLocale: Locale.current.languageRegionIdentifier ?? Locale.current.identifier,
            appVersion: Bundle.main.version,
            availableAsRESTRequest: isTargetSiteSelected
        ) { [weak self] result in
            guard let self else { return }
            guard self.isRegistrationSessionCurrent(siteID: siteID, siteAddress: registrationSiteAddress) else {
                onCompletion(result.map(\.tokenID))
                return
            }

            switch result {
            case .success(let registration):
                self.handleSelfDrivenRegistrationSuccess(registration: registration,
                                                        siteID: siteID,
                                                        deviceToken: deviceToken,
                                                        onCompletion: onCompletion)

            case .failure(let error):
                DDLogError("⛔️ Unable to register self-driven push token for site \(siteID): \(error)")
                if self.stores.isAuthenticated && self.registrationState.deviceToken == deviceToken {
                    if self.isWooPushRouteMissing(error) {
                        self.handleWooPushUnavailable(siteID: siteID, deviceToken: deviceToken)
                    } else {
                        self.scheduleNextWooPushCheck(for: siteID, after: Self.wooPushRetryInterval)
                    }
                }
                onCompletion(.failure(error))
            }
        }

        stores.dispatch(action)
    }

    private func handleSelfDrivenRegistrationSuccess(registration: SelfDrivenPushRegistration,
                                                     siteID: Int64,
                                                     deviceToken: String,
                                                     onCompletion: @escaping (Result<Int64, Error>) -> Void) {
        guard stores.isAuthenticated, registrationState.deviceToken == deviceToken else {
            onCompletion(.success(registration.tokenID))
            return
        }
        registrationState.setWooPushNotificationTokenID(registration.tokenID)
        if siteID == PushNotificationSharedConstants.placeholderSiteID, let blogID = registration.blogID {
            registrationState.siteCredentialsBlogID = blogID
        }
        let wasRegistered = registrationState.isSiteRegisteredForWooPNs(siteID)
        registrationState.markSiteAsRegisteredForWooPNs(siteID)
        scheduleNextWooPushCheck(for: siteID, after: Self.wooPushRefreshInterval)
        // WPCom is already disabled for registered stores; a new device disables every registered store through the existing onRegistered path.
        if !wasRegistered {
            disableWPComPushNotificationsIfNeeded(siteIDs: [siteID], deviceID: registrationState.deviceID)
        }
        onCompletion(.success(registration.tokenID))
    }

    /// Unregisters the known DeviceID (if any) from the Push Notifications Backend.
    ///
    func unregisterDotcomDeviceIfPossible(onCompletion: @escaping (Error?) -> Void) {
        guard let knownDeviceId = registrationState.deviceID else {
            onCompletion(nil)
            return
        }

        unregisterDotcomDevice(with: knownDeviceId, onCompletion: onCompletion)
    }

    /// Unregisters a given DeviceID from the Push Notifications backend.
    ///
    func unregisterDotcomDevice(with deviceID: String, onCompletion: @escaping (Error?) -> Void) {
        let action = NotificationAction.unregisterDevice(deviceId: deviceID, onCompletion: onCompletion)
        configuration.storesManager.dispatch(action)
    }

    /// Disables mobile push notifications for given site IDs.
    ///
    func disableWPComPushNotificationsIfNeeded(siteIDs: [Int64], deviceID: String?) {
        guard let deviceID, let deviceIDInt = Int64(deviceID),
              siteIDs.isNotEmpty,
              !configuration.storesManager.isAuthenticatedWithoutWPCom else {
            return
        }
        let updatedBlogs = siteIDs.map {
            NotificationSettings.Blog(blogID: $0, devices: [
                .init(deviceID: deviceIDInt, newComment: false, storeOrder: false)
            ])
        }
        let siteSettings = NotificationSettings(blogs: updatedBlogs)
        // Lifetime-only reference; remove with WOOMOB-4073.
        nonisolated(unsafe) weak let manager = self
        stores.dispatch(AccountAction.updateNotificationSettings(notificationSettings: siteSettings, onCompletion: { [analytics] result in
            guard manager != nil else { return }
            switch result {
            case .success:
                analytics.track(.wpcomDeviceDisablePushNotificationsSuccess)
            case .failure(let error):
                analytics.track(.wpcomDeviceDisablePushNotificationsError, withError: error)
            }
        }))
    }

    /// Re-enables mobile push notifications for the given site IDs, when falling back to
    /// WPCom-driven notifications after self-driven push is turned off.
    ///
    /// - Note: re-enables both `newComment` and `storeOrder` — any custom WPCom preference was
    ///   already lost when we disabled them on Woo registration.
    ///
    @MainActor
    func enableWPComPushNotifications(siteIDs: [Int64], deviceID: String?, onCompletion: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard let deviceID, let deviceIDInt = Int64(deviceID),
              siteIDs.isNotEmpty,
              !configuration.storesManager.isAuthenticatedWithoutWPCom else {
            return onCompletion(false)
        }
        let updatedBlogs = siteIDs.map {
            NotificationSettings.Blog(blogID: $0, devices: [
                .init(deviceID: deviceIDInt, newComment: true, storeOrder: true)
            ])
        }
        let siteSettings = NotificationSettings(blogs: updatedBlogs)
        let handleResult = makeWPComPushNotificationCompletion(onCompletion: onCompletion)
        stores.dispatch(AccountAction.updateNotificationSettings(notificationSettings: siteSettings) { result in
            runOnMainActor { handleResult(result) }
        })
    }

    @MainActor
    private func makeWPComPushNotificationCompletion(
        onCompletion: @escaping @MainActor @Sendable (Bool) -> Void
    ) -> @MainActor @Sendable (Result<Void, Error>) -> Void {
        { [weak self] result in
            guard let self else { return onCompletion(false) }
            switch result {
            case .success:
                self.analytics.track(.wpcomDeviceEnablePushNotificationsSuccess)
                onCompletion(true)
            case .failure(let error):
                self.analytics.track(.wpcomDeviceEnablePushNotificationsError, withError: error)
                onCompletion(false)
            }
        }
    }

    /// Deletes the store-side Woo push token records for the given sites, unmarking each site
    /// only after its delete succeeds so a failed site retries on the next launch.
    ///
    /// Registration returns a per-site record ID but only the last one is kept locally. The
    /// store's create endpoint upserts by device UUID/token and returns the existing record's
    /// ID, so re-registering first recovers the ID to delete.
    func deleteWooPushRegistrations(for siteIDs: [Int64]) {
        guard siteIDs.isNotEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            for siteID in siteIDs {
                do {
                    let tokenID = try await upsertWooPushTokenRecord(siteID: siteID)
                    try await deleteWooPushTokenRecord(siteID: siteID, tokenID: tokenID)
                    registrationState.unmarkSiteAsRegisteredForWooPNs(siteID)
                    analytics.track(event: .PushNotifications.wooPushTokenDeleteSuccess(targetSite: loadTargetSite(siteID: siteID)))
                    DDLogInfo("📱 Woo push token deleted for site \(siteID)")
                } catch {
                    if case .notFound = error as? NetworkError {
                        // The route or record is gone (plugin downgraded or feature disabled) —
                        // there is nothing left to delete.
                        registrationState.unmarkSiteAsRegisteredForWooPNs(siteID)
                    }
                    analytics.track(event: .PushNotifications.wooPushTokenDeleteError(targetSite: loadTargetSite(siteID: siteID), error: error))
                    DDLogError("⛔️ Unable to delete Woo push token for site \(siteID): \(error)")
                }
            }
            if registrationState.siteIDsRegisteredForWooPNs.isEmpty {
                registrationState.clearWooRegistration()
            }
        }
    }

    /// Dispatched directly rather than through the registration flow so the upsert doesn't
    /// re-mark the site or overwrite the stored record ID.
    @MainActor
    private func upsertWooPushTokenRecord(siteID: Int64) async throws -> Int64 {
        guard let deviceToken = registrationState.deviceToken else {
            throw PushNotificationError.missingDeviceToken
        }
        return try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(NotificationAction.registerDeviceForSelfDrivenPushNotifications(
                siteID: siteID,
                device: APNSDevice(deviceToken: deviceToken),
                applicationID: WooConstants.pushApplicationID,
                deviceLocale: Locale.current.languageRegionIdentifier ?? Locale.current.identifier,
                appVersion: Bundle.main.version,
                // REST fallback routes to the selected site's URL, so it is only safe when the
                // target is the selected site; cross-site calls go through the Jetpack tunnel.
                availableAsRESTRequest: siteID == self.siteID
            ) { result in
                continuation.resume(with: result.map(\.tokenID))
            })
        }
    }

    @MainActor
    private func deleteWooPushTokenRecord(siteID: Int64, tokenID: Int64) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            stores.dispatch(NotificationAction.unregisterFromSelfDrivenPushNotifications(
                siteID: siteID,
                tokenID: tokenID,
                availableAsRESTRequest: siteID == self.siteID
            ) { result in
                continuation.resume(with: result)
            })
        }
    }
}


// MARK: - Analytics
//
private extension PushNotificationsManager {

    /// Tracks the specified Notification's Payload.
    ///
    func trackNotification(with userInfo: [AnyHashable: Any]) {
        var properties = [String: WooAnalyticsEventPropertyType]()

        // Determine notification source - Woo driven PNs don't have `note_id` in the payload.
        // The value may be absent, Swift `nil`, or `NSNull`, so resolve it via `string(forKey:)`,
        // which normalizes all of those to `nil`.
        let isWooDriven = userInfo.string(forKey: APNSKey.identifier) == nil
        properties[AnalyticKey.source] = isWooDriven ? NotificationSource.wooDriven : NotificationSource.wpcom

        // Set identifier based on source
        if let noteID = userInfo.string(forKey: APNSKey.identifier) {
            properties[AnalyticKey.identifier] = noteID
        } else if isWooDriven {
            if let notification = PushNotification.from(userInfo: userInfo),
               let localID = localIdentifier(kind: notification.kind, meta: notification.meta) {
                properties[AnalyticKey.identifier] = localID
            }
        }

        if let type = userInfo.string(forKey: APNSKey.type) {
            properties[AnalyticKey.type] = type
        }

        if let theToken = registrationState.deviceToken {
            properties[AnalyticKey.token] = theToken
        }

        // Attribute the event to the notification's origin site, not the currently selected one.
        let notificationSiteID = userInfo.integer(forKey: APNSKey.siteID)
        let originSiteID: Int64?
        let originSite: Yosemite.Site?
        if stores.isAuthenticatedWithoutWPCom {
            // Application-password sessions are single-site and the payload site ID is unreliable, so use the selected site.
            properties[AnalyticKey.fromSelectedSite] = true
            originSiteID = siteID
            originSite = stores.sessionManager.defaultSite
        } else {
            originSiteID = notificationSiteID
            originSite = notificationSiteID.flatMap { loadTargetSite(siteID: $0) }
            if let siteID, let notificationSiteID {
                properties[AnalyticKey.fromSelectedSite] = siteID == notificationSiteID
            }
        }

        switch applicationState {
        case .inactive:
            analytics.track(event: .PushNotifications.pushNotificationAlertPressed(originSiteID: originSiteID,
                                                                                  originSite: originSite,
                                                                                  properties: properties))
        default:
            properties[AnalyticKey.appState] = applicationState.rawValue
            analytics.track(event: .PushNotifications.pushNotificationReceived(originSiteID: originSiteID,
                                                                              originSite: originSite,
                                                                              properties: properties))
        }
    }

    /// Maps notification kind to the appropriate meta key for entity ID extraction.
    func metaKey(for kind: Note.Kind) -> MetaContainer.Keys? {
        switch kind {
        case .storeOrder:
            return .order
        case .comment, .commentLike:
            return .comment
        case .blazePerformedNote, .blazeCancelledNote, .blazeRejectedNote, .blazeApprovedNote:
            return .campaignID
        default:
            return nil
        }
    }

    /// Generates a local identifier for Woo-driven notifications.
    /// Format: <site-id>:<type>:<entity-id>
    func localIdentifier(kind: Note.Kind, meta: MetaContainer?) -> String? {
        guard let siteID = meta?.identifier(forKey: .site),
              let key = metaKey(for: kind),
              let entityID = meta?.identifier(forKey: key) else {
            return nil
        }
        return "\(siteID):\(kind.rawValue):\(entityID)"
    }
}


// MARK: - Yosemite Methods
//
private extension PushNotificationsManager {

    /// Synchronizes all of the Notifications. On success this method will always signal `.newData`, and `.noData` on error.
    ///
    @MainActor
    func synchronizeNotifications() async -> UIBackgroundFetchResult {
        await withCheckedContinuation { continuation in
            let action = NotificationAction.synchronizeNotifications { error in
                DDLogInfo("📱 Finished Synchronizing Notifications!")

                let result = (error == nil) ? UIBackgroundFetchResult.newData : .noData
                continuation.resume(returning: result)
            }

            DDLogInfo("📱 Synchronizing Notifications in \(applicationState.description) State...")
            configuration.storesManager.dispatch(action)
        }
    }
}

// MARK: - UNNotificationContent Extension

private extension UNNotificationContent {
    var isRemoteNotification: Bool {
        userInfo[APNSKey.type] != nil
    }
}

// MARK: - App Icon Badge Number

enum AppIconBadgeNumber {
    /// Indicates that there are unread push notifications in Notification Center.
    static let hasUnreadPushNotifications = 1
    /// An unofficial workaround to clear the app icon badge without clearing all push notifications in Notification Center.
    static let clearsBadgeOnly = -1
    /// Clears the app icon badge and potentially all push notifications in Notification Center.
    static let clearsBadgeAndPotentiallyAllPushNotifications = 0
}

// MARK: - Private Types
//

private enum AnalyticKey {
    static let identifier = "push_notification_note_id"
    static let type = "push_notification_type"
    static let token = "push_notification_token"
    static let fromSelectedSite = "is_from_selected_site"
    static let appState = "app_state"
    static let source = "push_notification_source"
}

private enum NotificationSource {
    static let wpcom = "wpcom"
    static let wooDriven = "woo_driven"
}

private enum PushNotificationError: Error {
    case deviceTokenTimeout
    case missingSiteID
    case missingDeviceToken
    case siteRegistrationFailed(siteIDs: [Int64])
    case pluginVersionIncompatible(currentVersion: String, requiredVersion: String)
    case notAuthenticated
}

private enum PushType {
    static let badgeReset = "badge-reset"
    static let zendesk = "zendesk"
}

private extension PushNotificationsManager {
    enum Localization {
        static let viewInAppNotification = NSLocalizedString("View", comment: "Action title in an in-app notification to view more details.")
    }
}
