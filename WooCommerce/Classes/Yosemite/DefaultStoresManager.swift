import Combine
import Foundation
import Yosemite
import Synchronization
import enum Networking.DotcomError
import class Networking.UserAgent
import class Networking.WordPressOrgNetwork
import KeychainAccess
import class WidgetKit.WidgetCenter
import Experiments
import WordPressAuthenticator
import enum NetworkingCore.RequestAuthenticationMode
import enum PointOfSale.POSRolesPersistence
import enum PointOfSale.POSCustomAmountTaxPersistence
import enum PointOfSale.POSOnboardingGuidePersistence

// MARK: - DefaultStoresManager
//
class DefaultStoresManager: StoresManager {

    typealias WordPressComSiteInfoFetcher = (String, @escaping (Result<WordPressComSiteInfo, Error>) -> Void) -> Void

    private let sessionManagerLockQueue = DispatchQueue(label: "StoresManager.sessionManagerLockQueue")

    /// SessionManager: Persistent Storage for Session-Y Properties.
    /// Private property. To be only accessed through `sessionManager` to make
    /// access thread safe.
    /// This seems to fix a crash:
    /// `Thread 1: Simultaneous accesses to <MEMORY_ADDESS>, but modification requires exclusive access`
    /// https://github.com/woocommerce/woocommerce-ios/issues/878
    private var _sessionManager: SessionManagerProtocol

    private let defaults: UserDefaults

    /// Shared app-group defaults used by the notification service extension.
    private let pushNotificationDefaults: UserDefaults

    /// Keychain access. Used for sharing the auth access token with the widgets extension.
    ///
    private lazy var keychain = Keychain(service: WooConstants.keychainServiceName)

    /// Observes invalid WPCOM token notification
    ///
    private var invalidWPCOMTokenNotificationObserver: NSObjectProtocol?

    /// Observes invalid application password notification
    ///
    private var invalidApplicationPasswordNotificationObserver: NSObjectProtocol?

    private var siteCredentialsRejectedObserver: NSObjectProtocol?

    /// Observes unknown blog notification
    ///
    private var unknownBlogNotificationObserver: NSObjectProtocol?

    /// NotificationCenter
    ///
    private let notificationCenter: NotificationCenter

    /// Card present payment onboarding state
    ///
    private let cardPresentPaymentOnboardingStateCache: CardPresentPaymentOnboardingStateCache

    private let grdbManagerProvider: GRDBManagerProviding
    private let featureFlagService: FetchedFeatureFlagService

    private let wordPressComSiteInfoFetcher: WordPressComSiteInfoFetcher

    /// Tracks site IDs that are eligible for app password support to prevent duplicate analytics events
    ///
    private var trackedEligibleSites: Set<Int64> = []

    /// Network switching notification observers
    ///
    private var networkNotificationObservers: [NSObjectProtocol]?

    /// SessionManager: Persistent Storage for Session-Y Properties.
    /// This property is thread safe
    private(set) var sessionManager: SessionManagerProtocol {
        get {
            return sessionManagerLockQueue.sync {
                return _sessionManager
            }
        }

        set {
            sessionManagerLockQueue.sync {
                _sessionManager = newValue
            }
        }
    }

    /// Active StoresManager State.
    ///
    private var state: StoresManagerState {
        willSet {
            state.willLeave()
        }
        didSet {
            state.didEnter()
            isLoggedIn = isAuthenticated
        }
    }

    /// Indicates if the StoresManager is currently authenticated, or not.
    ///
    var isAuthenticated: Bool {
        return state is AuthenticatedState
    }

    /// Authentication mode for network requests
    var requestAuthenticationMode: RequestAuthenticationMode? {
        guard let state = state as? AuthenticatedState else {
            return nil
        }
        return state.requestAuthenticationMode
    }

    /// Indicates if the StoresManager is currently authenticated with site credentials only.
    ///
    var isAuthenticatedWithoutWPCom: Bool {
        guard let credentials = sessionManager.defaultCredentials else {
            return false
        }
        if case .wpcom = credentials {
            return false
        }
        return true
    }

    @Published private var isLoggedIn: Bool = false

    var isLoggedInPublisher: AnyPublisher<Bool, Never> {
        $isLoggedIn
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// Indicates if we need a Default StoreID, or there's one already set.
    ///
    var needsDefaultStore: Bool {
        return sessionManager.defaultStoreID == nil
    }

    var needsDefaultStorePublisher: AnyPublisher<Bool, Never> {
        sessionManager.defaultStoreIDPublisher
            .map { $0 == nil }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    var siteID: AnyPublisher<Int64?, Never> {
        sessionManager.defaultStoreIDPublisher
    }

    var site: AnyPublisher<Site?, Never> {
        sessionManager.defaultSitePublisher
    }

    /// Provides access to the session-scoped POS catalog sync coordinator
    ///
    var posCatalogSyncCoordinator: POSCatalogSyncCoordinatorProtocol? {
        (state as? AuthenticatedState)?.posCatalogSyncCoordinator
    }

    /// Provides access to the session-scoped POS catalog eligibility checker
    ///
    var posCatalogEligibilityChecker: POSLocalCatalogEligibilityServiceProtocol? {
        get {
            (state as? AuthenticatedState)?.posCatalogEligibilityChecker
        }
        set {
            (state as? AuthenticatedState)?.posCatalogEligibilityChecker = newValue
        }
    }

    /// Designated Initializer
    ///
    init(sessionManager: SessionManagerProtocol,
         notificationCenter: NotificationCenter = .default,
         defaults: UserDefaults = .standard,
         pushNotificationDefaults: UserDefaults = .group ?? .standard,
         stateFactory: (SessionManagerProtocol) -> StoresManagerState = { AuthenticatedState(sessionManager: $0) ?? DeauthenticatedState() },
         cardPresentPaymentOnboardingStateCache: CardPresentPaymentOnboardingStateCache = .shared,
         grdbManagerProvider: GRDBManagerProviding = ServiceLocatorGRDBManagerProvider(),
         featureFlagService: FetchedFeatureFlagService = ServiceLocator.fetchedFeatureFlagService,
         wordPressComSiteInfoFetcher: @escaping WordPressComSiteInfoFetcher = { siteURL, completion in
             WordPressAuthenticator.fetchSiteInfo(for: siteURL, onCompletion: completion)
         }) {
        _sessionManager = sessionManager
        self.state = stateFactory(sessionManager)
        self.notificationCenter = notificationCenter
        self.defaults = defaults
        self.pushNotificationDefaults = pushNotificationDefaults
        self.cardPresentPaymentOnboardingStateCache = cardPresentPaymentOnboardingStateCache
        self.grdbManagerProvider = grdbManagerProvider
        self.featureFlagService = featureFlagService
        self.wordPressComSiteInfoFetcher = wordPressComSiteInfoFetcher

        isLoggedIn = isAuthenticated
        PushNotificationRegistrationState(defaults: pushNotificationDefaults).isAuthenticatedWithoutWPCom = isLoggedIn && isAuthenticatedWithoutWPCom
        if isLoggedIn, case .some(.wpcom) = sessionManager.defaultCredentials {
            startObservingNetworkNotifications()
        } else if isLoggedIn {
            PushNotificationRegistrationState(defaults: pushNotificationDefaults).clearConnectedSiteIDs()
            listenToApplicationPasswordInvalidatedNotification()
        }
    }

    /// This should only be invoked after all the ServiceLocator dependencies in this function are initialized to avoid circular reference.
    func initializeAfterDependenciesAreInitialized() {
        fullyDeauthenticateIfNeeded()
        restoreSessionAccountIfPossible()
        restoreSessionSiteIfPossible()
    }


    /// Forwards the Action to the current State.
    ///
    func dispatch(_ action: Action) {
        guard let accountAction = action as? AccountAction else {
            return state.onAction(action)
        }

        // StoresManager.dispatch is nonisolated until WOOMOB-4186; Dispatcher calls run on main.
        nonisolated(unsafe) let manager = self
        switch accountAction {
        case let .loadAndSynchronizeSite(siteID, forcedUpdate, shouldSynchronize, onCompletion):
            MainActor.assumeIsolated {
                manager.loadAndSynchronizeSite(siteID: siteID,
                                               forcedUpdate: forcedUpdate,
                                               shouldSynchronize: shouldSynchronize,
                                               onCompletion: onCompletion)
            }
        case let .synchronizeSites(siteIDToPreserve, onCompletion):
            MainActor.assumeIsolated {
                manager.synchronizeSites(preservingSiteID: siteIDToPreserve, onCompletion: onCompletion)
            }
        case let .synchronizeSitesAndReturnSelectedSiteInfo(siteAddress, onCompletion):
            MainActor.assumeIsolated {
                manager.synchronizeSitesAndReturnSelectedSiteInfo(siteAddress: siteAddress, onCompletion: onCompletion)
            }
        default:
            state.onAction(action)
        }
    }

    /// Forwards the Actions to the current State.
    ///
    func dispatch(_ actions: [Action]) {
        for action in actions {
            dispatch(action)
        }
    }

    /// Switches the internal state to Authenticated.
    ///
    @discardableResult
    func authenticate(credentials: Credentials) -> StoresManager {
        authenticate(credentials: credentials, cookieNonceAuthenticationEndpoints: nil)
    }

    @discardableResult
    func authenticate(credentials: Credentials,
                      cookieNonceAuthenticationEndpoints: CookieNonceAuthenticationEndpoints?) -> StoresManager {
        let currentWPComToken = wpcomAuthToken(for: sessionManager.defaultCredentials)
        if currentWPComToken == nil || currentWPComToken != wpcomAuthToken(for: credentials) {
            PushNotificationRegistrationState(defaults: pushNotificationDefaults).clearConnectedSiteIDs()
        }

        state = AuthenticatedState(credentials: credentials,
                                   sessionManager: sessionManager,
                                   cookieNonceAuthenticationEndpoints: cookieNonceAuthenticationEndpoints)
        sessionManager.defaultCredentials = credentials
        PushNotificationRegistrationState(defaults: pushNotificationDefaults).isAuthenticatedWithoutWPCom = isAuthenticatedWithoutWPCom

        if case .wpcom = credentials {
            stopObservingApplicationPasswordInvalidation()
            listenToWPCOMInvalidWPCOMTokenNotification()
            listenToUnknownBlogNotification()
            startObservingNetworkNotifications()
        } else {
            removeAuthenticationFailureObservers()
            listenToApplicationPasswordInvalidatedNotification()
            stopObservingNetworkNotifications()
        }

        return self
    }

    /// De-authenticates upon receiving `RemoteDidReceiveInvalidTokenError` notification
    ///
    func listenToWPCOMInvalidWPCOMTokenNotification() {
        // Block-based observers are only unregistered via `removeObserver`; reassigning the token
        // would otherwise leave the previous registration live (this method can be called more than once).
        if let invalidWPCOMTokenNotificationObserver {
            notificationCenter.removeObserver(invalidWPCOMTokenNotificationObserver)
        }
        invalidWPCOMTokenNotificationObserver = notificationCenter.addObserver(forName: .RemoteDidReceiveInvalidTokenError,
                                                                               object: nil,
                                                                               queue: .main) { [weak self] _ in
            // Only track when a logout is actually about to happen. Multiple in-flight requests can each post
            // this notification, and already-queued `.main` blocks still run after the first sign-out —
            // checking `isAuthenticated` keeps the count to one per sign-out.
            if self?.isAuthenticated == true {
                ServiceLocator.analytics.track(event: .Authentication.involuntaryLogout(reason: .invalidToken))
            }
            _ = self?.deauthenticate()
        }
    }

    /// De-authenticates after application password invalidation or site credential rejection for non-WP.com sessions.
    ///
    func listenToApplicationPasswordInvalidatedNotification() {
        stopObservingApplicationPasswordInvalidation()
        invalidApplicationPasswordNotificationObserver = notificationCenter.addObserver(forName: .ApplicationPasswordInvalidated,
                                                                                        object: nil,
                                                                                        queue: .main) { [weak self] note in
            // A check from an earlier login can end after logging in again, to another site or account.
            guard let self,
                  isAuthenticatedWithoutWPCom,
                  let credentials = sessionManager.defaultCredentials,
                  notification(note, matches: credentials) else {
                return
            }
            let isDisabled = (note.object as? ApplicationPasswordUseCaseError) == .applicationPasswordsDisabled
            ServiceLocator.analytics.track(event: .Authentication.involuntaryLogout(
                reason: isDisabled ? .applicationPasswordsDisabled : .applicationPasswordUnauthorized
            ))
            _ = deauthenticate()
        }

        siteCredentialsRejectedObserver = notificationCenter.addObserver(forName: .ApplicationPasswordsGenerationFailed,
                                                                          object: nil,
                                                                          queue: .main) { [weak self] note in
            // A creation from an earlier login can end after logging in again, to another site or account.
            guard let self,
                  (note.object as? ApplicationPasswordUseCaseError) == .siteCredentialsRejected,
                  let credentials = sessionManager.defaultCredentials,
                  case .wporg = credentials,
                  notification(note, matches: credentials) else {
                return
            }
            ServiceLocator.analytics.track(event: .Authentication.involuntaryLogout(reason: .siteCredentialsRejected))
            _ = deauthenticate()
        }
    }

    private func notification(_ note: Notification, matches credentials: Credentials) -> Bool {
        (note.userInfo?[ApplicationPasswordGenerationUserInfoKey.siteAddress] as? String) == credentials.siteAddress &&
        (note.userInfo?[ApplicationPasswordGenerationUserInfoKey.username] as? String) == credentials.username
    }

    func stopObservingApplicationPasswordInvalidation() {
        if let invalidApplicationPasswordNotificationObserver {
            notificationCenter.removeObserver(invalidApplicationPasswordNotificationObserver)
            self.invalidApplicationPasswordNotificationObserver = nil
        }
        if let siteCredentialsRejectedObserver {
            notificationCenter.removeObserver(siteCredentialsRejectedObserver)
            self.siteCredentialsRejectedObserver = nil
        }
    }

    /// Resets the selected store upon receiving `RemoteDidReceiveUnknownBlogError` notification.
    ///
    /// WPCom no longer recognizes the selected site ID, so we clear it and route the user
    /// to the store picker while keeping them authenticated.
    ///
    func listenToUnknownBlogNotification() {
        // Block-based observers are only unregistered via `removeObserver`; reassigning the token
        // would otherwise leave the previous registration live (this method can be called more than once).
        if let unknownBlogNotificationObserver {
            notificationCenter.removeObserver(unknownBlogNotificationObserver)
        }
        unknownBlogNotificationObserver = notificationCenter.addObserver(forName: .RemoteDidReceiveUnknownBlogError,
                                                                         object: nil,
                                                                         queue: .main) { [weak self] _ in
            self?.resetSelectedStore(reason: .unknownBlog)
        }
    }

    /// Unregisters the WPCOM authentication-failure observers (invalid token and unknown blog).
    ///
    /// Block-based observers must be removed via `removeObserver`; setting the token to `nil` alone
    /// leaves the registration live and firing.
    ///
    private func removeAuthenticationFailureObservers() {
        if let invalidWPCOMTokenNotificationObserver {
            notificationCenter.removeObserver(invalidWPCOMTokenNotificationObserver)
        }
        invalidWPCOMTokenNotificationObserver = nil

        if let unknownBlogNotificationObserver {
            notificationCenter.removeObserver(unknownBlogNotificationObserver)
        }
        unknownBlogNotificationObserver = nil
    }

    /// Synchronizes all of the Session's Entities.
    ///
    @discardableResult
    func synchronizeEntities(preservingSelectedSite: Bool = false, onCompletion: (() -> Void)? = nil) -> StoresManager {
        let selectedSiteID = preservingSelectedSite ? sessionManager.defaultStoreID : nil
        let group = DispatchGroup()
        // StoresManager declares no isolation until WOOMOB-4186; this runs on main.
        nonisolated(unsafe) let manager = self
        MainActor.assumeIsolated {
            group.enter()
            manager.synchronizeAccount { [weak manager] _ in
                group.enter()
                manager?.synchronizeAccountSettings { _ in
                    group.leave()
                }
                group.leave()
            }

            group.enter()
            manager.synchronizeSitesForSession(preservingSiteID: selectedSiteID) { _ in
                group.leave()
            }
        }

        group.notify(queue: .main) {
            onCompletion?()
        }

        return self
    }

    /// Prepares for changing the selected store and remains Authenticated.
    ///
    func removeDefaultStore() {
        sessionManager.deleteApplicationPassword(locally: true)
        ServiceLocator.analytics.refreshUserData()
        ZendeskProvider.shared.reset()
    }

    /// Resets the selected store while remaining authenticated, routing the user to the store picker.
    ///
    /// Triggered when WPCom returns an `unknown_blog` error or a successful site-list sync omits
    /// the selected site. The reason is tracked to distinguish these cases. Clearing
    /// `defaultStoreID` makes `needsDefaultStore` emit `true`, which the `AppCoordinator` observes
    /// to present the store picker.
    ///
    func resetSelectedStore(reason: WooAnalyticsEvent.SelectedStoreResetReason) {
        // Guard against repeated resets: many in-flight requests can fail with `unknown_blog`
        // simultaneously, each posting a notification. Once the store is cleared, ignore the rest.
        guard let siteID = sessionManager.defaultStoreID else {
            return
        }

        ServiceLocator.analytics.track(event: .selectedSiteReset(reason: reason))

        // Stop any ongoing catalog sync tasks for the site before clearing it.
        Task {
            await posCatalogSyncCoordinator?.stopOngoingSyncs(for: siteID)
        }

        removeDefaultStore()

        sessionManager.defaultStoreID = nil
        sessionManager.defaultSite = nil
    }

    /// Fully deauthenticates the user, if needed.
    ///
    /// This handles the scenario where `DefaultStoresManager` can't be initialized
    /// in an authenticated state, but the default store is unexpectedly still set.
    ///
    private func fullyDeauthenticateIfNeeded() {
        guard !isLoggedIn && !needsDefaultStore else {
            return
        }

        deauthenticate()
    }

    // Start push work before replacing the session or notifying observers about a store change.
    private func withPushNotesManager(_ action: @MainActor @Sendable (PushNotesManager) -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { action(ServiceLocator.pushNotesManager) }
        } else {
            DispatchQueue.main.sync { action(ServiceLocator.pushNotesManager) }
        }
    }

    /// Switches the state to a Deauthenticated one.
    ///
    @discardableResult
    func deauthenticate() -> StoresManager {
        let registrationState = PushNotificationRegistrationState(defaults: pushNotificationDefaults)
        registrationState.clearConnectedSiteIDs()
        registrationState.isAuthenticatedWithoutWPCom = false
        registrationState.siteCredentialsBlogID = nil
        // Retain the old session until unregistration completes. The callback never reads or mutates it.
        // Remove the lifetime-only escape when StoresManager is main-actor isolated (WOOMOB-4186).
        nonisolated(unsafe) let currentState = state
        withPushNotesManager { manager in
            manager.resetBadgeCountForAllStores(onCompletion: {})
            manager.unregisterForRemoteNotifications {
                DDLogInfo("📱 Push notification unregistration completed after logout")
                _ = currentState
            }
        }

        removeAuthenticationFailureObservers()
        stopObservingApplicationPasswordInvalidation()
        stopObservingNetworkNotifications()
        trackedEligibleSites.removeAll()

        if isAuthenticated {
            let resetAction = CardPresentPaymentAction.reset(onCompletion: {})
            dispatch(resetAction)
        }

        let siteIDForSync = sessionManager.defaultStoreID
        let syncCoordinator = posCatalogSyncCoordinator
        let grdbManager = grdbManagerProvider.initializedGRDBManager

        // Stop any ongoing catalog sync tasks before resetting session.
        if let siteID = siteIDForSync {
            Task {
                await syncCoordinator?.stopOngoingSyncs(for: siteID)
            }
        }

        // Purge the local POS PINs and lock flags for every site visited this session, so a different
        // user signing in on this device can't inherit the PINs or land on a previous store's lock screen.
        do {
            try POSRolesPersistence.clearAll()
        } catch {
            ServiceLocator.crashLogging.logError(error)
        }

        POSCustomAmountTaxPersistence.clearAll(userDefaults: defaults)
        POSOnboardingGuidePersistence.clearAll(userDefaults: defaults)

        sessionManager.deleteApplicationPassword(locally: true)
        // Before the session and `state` change, because both can build screens that read flags.
        featureFlagService.startLoggedOutState()
        sessionManager.reset()
        state = DeauthenticatedState()

        ServiceLocator.analytics.refreshUserData()
        ZendeskProvider.shared.reset()
        ServiceLocator.storageManager.reset()

        // Reset GRDB on a background thread to avoid blocking logout when there's a large catalog to delete.
        if let grdbManager {
            Task.detached(priority: .userInitiated) {
                do {
                    try grdbManager.reset()
                } catch {
                    DDLogError("Could not reset GRDB database: \(error)")
                }
            }
        }

        if Thread.isMainThread {
            MainActor.assumeIsolated { ServiceLocator.productImageUploader.reset() }
        } else {
            DispatchQueue.main.sync { ServiceLocator.productImageUploader.reset() }
        }

        updateAndReloadWidgetInformation(with: nil)

        cardPresentPaymentOnboardingStateCache.invalidate()

        NotificationCenter.default.post(name: .logOutEventReceived, object: nil)

        return self
    }

    /// Updates the Default Store as specified.
    /// After this call, `siteID` is updated while `site` might still be nil when it is a newly connected site.
    /// In the case of a newly connected site, it synchronizes the site asynchronously and `site` observable is updated.
    ///
    func updateDefaultStore(storeID: Int64) {
        // Stop any ongoing catalog sync tasks for the old site before switching.
        // Without this, the in-flight sync continues polling but AlamofireNetwork's
        // selectedSite publisher switches to the new site's credentials, causing
        // the old task to download the wrong site's catalog and persist it under the old siteID.
        if let oldSiteID = sessionManager.defaultStoreID {
            Task {
                await posCatalogSyncCoordinator?.stopOngoingSyncs(for: oldSiteID)
            }
        }

        sessionManager.defaultStoreID = storeID
        // Because `defaultSite` is loaded or synced asynchronously, it is reset here so that any UI that calls this does not show outdated data.
        // For example, `sessionManager.defaultSite` is used to show site name in various screens in the app.
        sessionManager.defaultSite = nil
        defaults[.storePhoneNumber] = nil
        defaults[.completedAllStoreOnboardingTasks] = nil
        defaults[.usedProductDescriptionAI] = nil
        defaults[.hasDismissedWriteWithAITooltip] = nil
        defaults[.numberOfTimesWriteWithAITooltipIsShown] = nil
        defaults[.latestBackgroundOrderSyncDate] = nil
        DashboardTimestampStore.resetStore()
        restoreSessionSiteIfPossible()
        withPushNotesManager { $0.reloadBadgeCount() }

        NotificationCenter.default.post(name: .StoresManagerDidUpdateDefaultSite, object: nil)
    }

    /// Updates the default site only in cases where a site's properties are updated (e.g. after installing & activating Jetpack-the-plugin).
    ///
    func updateDefaultStore(_ site: Site) {
        guard site.siteID == sessionManager.defaultStoreID else {
            return
        }

        sessionManager.defaultSite = siteByApplyingCookieNonceAuthenticationEndpoints(to: site)

        /// Triggers root endpoint to check if application password is available
        dispatch(SettingAction.retrieveSiteAPI(siteID: site.siteID) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let siteAPI):
                let updatedSite = site.copy(applicationPasswordAvailable: siteAPI.applicationPasswordAvailable)
                sessionManager.defaultSite = siteByApplyingCookieNonceAuthenticationEndpoints(to: updatedSite)
            case .failure:
                break // ignores failure
            }
        })
    }

    /// Updates the user roles for the default Store site.
    ///
    func updateDefaultRoles(_ roles: [Yosemite.User.Role]) {
        sessionManager.defaultRoles = roles
    }

    func shouldAuthenticateAdminPage(for site: Site) -> Bool {
        /// Auto-authentication for web view works if the site has SSO or if user is authenticated with site credentials
        guard site.hasSSOEnabled || isAuthenticatedWithoutWPCom else {
            return false
        }
        return true
    }

    /// Overlays verified direct-site endpoints while preserving the fetched site's identity and metadata.
    /// Returns the original site whenever the credential, endpoint, and fetched-site identities do not all match.
    func siteByApplyingCookieNonceAuthenticationEndpoints(to site: Site) -> Site {
        guard site.isNonJetpackSite,
              let credentials = sessionManager.defaultCredentials,
              case let .wporg(_, _, siteAddress) = credentials,
              let credentialURL = URL(string: siteAddress),
              let siteURL = URL(string: site.url),
              let endpoints = sessionManager.cookieNonceAuthenticationEndpoints(for: credentials) else {
            return site
        }

        do {
            let credentialIdentity = try CookieNonceAuthenticationEndpoints(siteURL: credentialURL)
            let siteIdentity = try CookieNonceAuthenticationEndpoints(siteURL: siteURL)
            let siteIdentityMatchesEndpoints = siteIdentity.siteURL == endpoints.siteURL ||
                isDefaultPortHTTPSPromotion(from: endpoints.siteURL, to: siteIdentity.siteURL)
            guard credentialIdentity.siteURL == endpoints.siteURL,
                  siteIdentityMatchesEndpoints else {
                return site
            }
            return site.copy(
                adminURL: endpoints.adminBaseURL.absoluteString,
                loginURL: endpoints.loginEntryURL.absoluteString
            )
        } catch {
            return site
        }
    }

    /// WordPress may report an HTTPS canonical URL after credentials and endpoints were verified against HTTP.
    /// This mirrors the endpoint policy's only supported cross-scheme identity change: default-port HTTP to HTTPS.
    private func isDefaultPortHTTPSPromotion(from source: URL, to destination: URL) -> Bool {
        guard source.scheme == "http",
              destination.scheme == "https",
              var promotedSource = URLComponents(url: source, resolvingAgainstBaseURL: false),
              promotedSource.port == nil else {
            return false
        }
        promotedSource.scheme = "https"
        return promotedSource.url == destination
    }
}


// MARK: - Private Methods
//
private extension DefaultStoresManager {

    /// Runs `/me/sites` only for WordPress.com sessions and applies successful results while the
    /// credentials that started the request are still active.
    @MainActor
    func synchronizeSites(preservingSiteID: Int64? = nil, onCompletion: @escaping @Sendable (Result<SiteSynchronizationResult, Error>) -> Void) {
        guard let authToken = wpcomAuthToken(for: sessionManager.defaultCredentials) else {
            onCompletion(.failure(StoresManagerError.missingDefaultSite))
            return
        }

        let reconcile: @MainActor @Sendable (SiteSynchronizationResult) -> Void = { [weak self] result in
            self?.reconcileSynchronizedSites(result, authToken: authToken, preservingSiteID: preservingSiteID)
        }
        state.onAction(AccountAction.synchronizeSites(preservingSiteID: preservingSiteID) { result in
            if case let .success(value) = result {
                MainActor.assumeIsolated { reconcile(value) }
            }
            onCompletion(result)
        })
    }

    @MainActor
    func loadAndSynchronizeSite(siteID: Int64,
                                forcedUpdate: Bool,
                                shouldSynchronize: Bool,
                                onCompletion: @escaping @Sendable (Result<SiteLoadResult, Error>) -> Void) {
        let authToken = wpcomAuthToken(for: sessionManager.defaultCredentials)
        let reconcile: @MainActor @Sendable (SiteLoadResult) -> Void = { [weak self] result in
            if let synchronizationResult = result.synchronizationResult, let authToken {
                self?.reconcileSynchronizedSites(synchronizationResult, authToken: authToken)
            }
        }
        state.onAction(AccountAction.loadAndSynchronizeSite(siteID: siteID,
                                                            forcedUpdate: forcedUpdate,
                                                            shouldSynchronize: shouldSynchronize && authToken != nil) { result in
            if case let .success(value) = result, value.synchronizationResult != nil {
                MainActor.assumeIsolated { reconcile(value) }
            }
            onCompletion(result)
        })
    }

    @MainActor
    func synchronizeSitesAndReturnSelectedSiteInfo(siteAddress: String,
                                                    onCompletion: @escaping @Sendable (Result<SelectedSiteSynchronizationResult, Error>) -> Void) {
        guard let authToken = wpcomAuthToken(for: sessionManager.defaultCredentials) else {
            onCompletion(.failure(StoresManagerError.missingDefaultSite))
            return
        }

        let reconcile: @MainActor @Sendable (SelectedSiteSynchronizationResult) -> Void = { [weak self] result in
            self?.reconcileSynchronizedSites(result.synchronizationResult, authToken: authToken)
        }
        state.onAction(AccountAction.synchronizeSitesAndReturnSelectedSiteInfo(siteAddress: siteAddress) { result in
            if case let .success(value) = result {
                MainActor.assumeIsolated { reconcile(value) }
            }
            onCompletion(result)
        })
    }

    func reconcileSynchronizedSites(_ result: SiteSynchronizationResult, authToken: String, preservingSiteID: Int64? = nil) {
        guard wpcomAuthToken(for: sessionManager.defaultCredentials) == authToken else {
            return
        }

        // Setup has just verified this store; keep its notifications enabled while `/me/sites` catches up.
        var connectedSiteIDs = result.siteIDs
        if let preservingSiteID, connectedSiteIDs.contains(preservingSiteID) == false {
            connectedSiteIDs.append(preservingSiteID)
        }
        PushNotificationRegistrationState(defaults: pushNotificationDefaults).updateConnectedSiteIDs(connectedSiteIDs)

        if let currentSiteID = sessionManager.defaultStoreID, connectedSiteIDs.contains(currentSiteID) == false {
            resetSelectedStore(reason: .missingFromSitesSync)
        }
    }

    func wpcomAuthToken(for credentials: Credentials?) -> String? {
        guard case let .wpcom(_, authToken, _) = credentials else {
            return nil
        }
        return authToken
    }

    /// Loads the Default Account into the current Session, if possible.
    ///
    func restoreSessionAccountIfPossible() {
        guard let accountID = sessionManager.defaultAccountID else {
            return
        }

        restoreSessionAccount(with: accountID)
    }

    /// Loads the specified accountID into the Session, if possible.
    ///
    func restoreSessionAccount(with accountID: Int64) {
        let action = AccountAction.loadAccount(userID: accountID) { [weak self] account in
            guard let `self` = self, let account else {
                return
            }
            self.replaceTempCredentialsIfNecessary(account: account)
            self.sessionManager.defaultAccount = account
        }

        dispatch(action)
    }

    /// Synchronizes the WordPress.com Account, associated with the current credentials.
    ///
    @MainActor
    func synchronizeAccount(onCompletion: @escaping (Result<Void, Error>) -> Void) {
        let action = AccountAction.synchronizeAccount { [weak self] result in
            switch result {
            case .success(let account):
                if let self, self.isAuthenticated {
                    self.sessionManager.defaultAccount = account
                    ServiceLocator.analytics.refreshUserData()
                }
                onCompletion(.success(()))
            case .failure(let error):
                onCompletion(.failure(error))
            }
        }

        dispatch(action)
    }

    /// Synchronizes the WordPress.com Account Settings, associated with the current credentials.
    ///
    @MainActor
    func synchronizeAccountSettings(onCompletion: @escaping (Result<Void, Error>) -> Void) {
        guard let userID = sessionManager.defaultAccount?.userID else {
            onCompletion(.failure(StoresManagerError.missingDefaultSite))
            return
        }

        let action = AccountAction.synchronizeAccountSettings(userID: userID) { [weak self] result in
            switch result {
            case .success(let accountSettings):
                if let self, self.isAuthenticated {
                    // Save the user's preference
                    ServiceLocator.analytics.setUserHasOptedOut(accountSettings.tracksOptOut)
                    UpdateCrashReportingSettingUseCase().handleRemoteValue(accountSettings.crashReportingOptOut)
                }
                onCompletion(.success(()))
            case .failure(let error):
                onCompletion(.failure(error))
            }
        }

        dispatch(action)
    }

    /// Replaces the temporary UUID username in default credentials with the
    /// actual username from the passed account. This *shouldn't* be necessary
    /// under normal conditions but is a safety net in case there is an error
    /// preventing the temp username from being updated during login.
    ///
    func replaceTempCredentialsIfNecessary(account: Account) {
        guard
            let credentials = sessionManager.defaultCredentials,
            case let .wpcom(_, authToken, siteAddress) = credentials, // Only WPCOM creds have placeholder `username`. WPOrg creds have user entered `username`
            credentials.hasPlaceholderUsername() else {
            return
        }
        authenticate(credentials: .wpcom(username: account.username, authToken: authToken, siteAddress: siteAddress))
    }

    /// Synchronizes the WordPress.com Sites, associated with the current credentials.
    ///
    @MainActor
    func synchronizeSitesForSession(preservingSiteID: Int64?, onCompletion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        let action = AccountAction
            .synchronizeSites(preservingSiteID: preservingSiteID) { result in
                onCompletion(result.map { _ in () })
            }
        dispatch(action)
    }

    /// Tracks the site connection type for the default site.
    private func trackSiteConnectionType() {
        let siteConnectionType = SiteConnectionType(site: sessionManager.defaultSite)
        ServiceLocator.analytics.track(event: .Dashboard.siteConnectionTypeIdentified(siteConnectionType: siteConnectionType))
    }

    /// Synchronizes the settings for the specified site, if possible.
    ///
    func synchronizeSettings(with siteID: Int64, onCompletion: @escaping () -> Void) {
        guard siteID != 0 else {
            // Just return if the siteID == 0 so we are not making extra requests
            return
        }

        let group = DispatchGroup()
        let errors = Mutex([Error]())

        group.enter()
        let generalSettingsAction = SettingAction.synchronizeGeneralSiteSettings(siteID: siteID) { error in
            ServiceLocator.selectedSiteSettings.refresh()
            if let error {
                errors.withLock { $0.append(error) }
            }
            group.leave()
        }
        dispatch(generalSettingsAction)

        group.enter()
        let productSettingsAction = SettingAction.synchronizeProductSiteSettings(siteID: siteID) { error in
            if let error {
                errors.withLock { $0.append(error) }
            }
            group.leave()
        }
        dispatch(productSettingsAction)

        /// skips synchronizing site plan if logged in with WPOrg credentials
        /// because this requires a WPCom endpoint.
        if isAuthenticatedWithoutWPCom == false {
            group.enter()
            let sitePlanAction = AccountAction.synchronizeSitePlan(siteID: siteID) { result in
                if case let .failure(error) = result {
                    errors.withLock { $0.append(error) }
                }
                group.leave()
            }
            dispatch(sitePlanAction)
        }

        group.notify(queue: .main) {
            let errors = errors.withLock { $0 }
            if errors.isEmpty {
                DDLogInfo("🎛 Site settings sync completed for siteID \(siteID)")
            } else {
                DDLogError("⛔️ Site settings sync had \(errors.count) error(s) for siteID \(siteID): \(errors)")
            }
            onCompletion()
        }
    }

    /// Synchronizes all payment gateways.
    ///
    func synchronizePaymentGateways(siteID: Int64) {
        let action = PaymentGatewayAction.synchronizePaymentGateways(siteID: siteID) { result in
            if let error = result.failure {
                DDLogError("⛔️ Failed to sync payment gateways for siteID: \(siteID). Error: \(error)")
            }
        }
        dispatch(action)
    }

    /// Synchronizes the order statuses, if possible.
    ///
    @MainActor
    func retrieveOrderStatus(with siteID: Int64) async -> [OrderStatus]? {
        guard siteID != 0 else {
            // Just return if the siteID == 0 so we are not making extra requests
            return nil
        }

        return await withCheckedContinuation { continuation in
            dispatch(OrderStatusAction.retrieveOrderStatuses(siteID: siteID) { result in
                switch result {
                    case let .success(statuses):
                        continuation.resume(returning: statuses)
                    case let .failure(error):
                        DDLogError("⛔️ Could not successfully fetch order statuses for siteID \(siteID): \(error)")
                        continuation.resume(returning: nil)
                }
            })
        }
    }

    /// Synchronizes the number of products for site snapshot tracking.
    ///
    @MainActor
    func retrieveNumberOfProducts(siteID: Int64) async -> Int64? {
        guard siteID != 0 else {
            // Just return if the siteID == 0 so we are not making extra requests
            return nil
        }

        return await withCheckedContinuation { continuation in
            dispatch(ProductAction.fetchNumberOfProducts(siteID: siteID) { result in
                switch result {
                    case let .success(numberOfProducts):
                        continuation.resume(returning: numberOfProducts)
                    case let .failure(error):
                        DDLogError("⛔️ Could not successfully fetch number of products for siteID \(siteID): \(error)")
                        continuation.resume(returning: nil)
                }
            })
        }
    }

    /// Synchronizes all add-ons groups(global add-ons).
    ///
    func synchronizeAddOnsGroups(siteID: Int64) {
        let action = AddOnGroupAction.synchronizeAddOnGroups(siteID: siteID) { result in
            if let error = result.failure {
                if case .noRestRoute = error as? DotcomError {
                    DDLogError("⚠️ Endpoint for add-on groups is unreachable for siteID: \(siteID). WC Product Add-Ons plugin may be missing.")
                } else {
                    DDLogError("⛔️ Failed to sync add-on groups for siteID: \(siteID). Error: \(error)")
                }
            }
        }
        dispatch(action)
    }

    ///  Implements a retry logic for fetching the store information i.e. `store_id` to reduce the chances of it being missing.
    ///  We use three attempts with an exponential backoff.
    ///
    @MainActor
    func fetchSystemInformationAndRetryIfFails(siteID: Int64,
                                               retryCount: Int = 0) async -> SystemInformation? {
        guard retryCount <= 3 else {
            return nil
        }

        let waitTime = Int(pow(Double(2), Double(retryCount)))
        try? await Task.sleep(for: .seconds(waitTime))

        if let info = await synchronizeSystemInformation(siteID: siteID) {
            return info
        } else {
            return await fetchSystemInformationAndRetryIfFails(siteID: siteID, retryCount: retryCount + 1)
        }
    }

    /// Synchronizes all system information for the store with specified ID.
    /// When finished, loads the store uuid into the session.
    ///
    @MainActor
    func synchronizeSystemInformation(siteID: Int64) async -> SystemInformation? {
        let result: Result<SystemInformation, Error> = await withCheckedContinuation { continuation in
            dispatch(SystemStatusAction.synchronizeSystemInformation(siteID: siteID) { result in
                continuation.resume(returning: result)
            })
        }
        switch result {
        case let .success(systemInformation):
            DDLogInfo("🟢 Successfully synced system information")
            loadStoreUUID(siteID: siteID)
            loadCachedWooCommerceVersion(siteID: siteID)
            return systemInformation
        case let .failure(error):
            DDLogError("⛔️ Failed to sync system plugins for siteID: \(siteID). Error: \(error)")
            return nil
        }
    }

    /// Synchronizes all site plugins for the store with specified ID
    ///
    func synchronizeSitePlugins(siteID: Int64) {
        // Check if the user is an admin, otherwise they can't fetch plugins.
        guard sessionManager.defaultRoles.contains(.administrator) == true else {
            DDLogError("⛔️ Failed to sync site plugins for siteID: \(siteID). The user is not an admin.")
            return
        }
        let action = SitePluginAction.synchronizeSitePlugins(siteID: siteID) { result in
            if let error = result.failure {
                DDLogError("⛔️ Failed to sync site plugins for siteID: \(siteID). Error: \(error)")
            }
        }
        dispatch(action)
    }

    /// Synchronizes the Woo Subscriptions settings, which decide whether each legacy subscription product type can be created.
    /// The settings group only exists while the plugin is active, so this has to run after the system plugins sync.
    ///
    func synchronizeSubscriptionSettingsIfNeeded(siteID: Int64) {
        let activeSubscriptionsPlugin = ServiceLocator.storageManager.viewStorage.loadSystemPlugin(
            siteID: siteID,
            fileNameWithoutExtension: Plugin.wooSubscriptions.fileNameWithoutExtension,
            active: true
        )
        guard activeSubscriptionsPlugin != nil else {
            return
        }
        let action = SettingAction.synchronizeSubscriptionSiteSettings(siteID: siteID) { result in
            if let error = result.failure {
                DDLogError("⛔️ Failed to sync Woo Subscriptions settings for siteID: \(siteID). Error: \(error)")
            }
        }
        dispatch(action)
    }

    /// Loads the stored `storeUUID` from the `AppSettings` store.
    ///
    func loadStoreUUID(siteID: Int64) {
        let action = AppSettingsAction.getStoreID(siteID: siteID) { [weak self] storeUUID in
            self?.sessionManager.defaultStoreUUID = storeUUID
            DDLogInfo("🟢 Loaded Store UUID: " + (String(describing: storeUUID)))
        }
        dispatch(action)
    }

    /// Loads the WooCommerce plugin version from storage and caches it in memory for the session only
    ///
    func loadCachedWooCommerceVersion(siteID: Int64) {
        guard sessionManager.defaultStoreID == siteID else {
            return
        }
        let version = ServiceLocator.storageManager.viewStorage.loadSystemPlugin(
            siteID: siteID,
            fileNameWithoutExtension: Plugin.wooCommerce.fileNameWithoutExtension,
            active: nil
        )?.toReadOnly().version

        sessionManager.cachedWooCommerceVersion = version
    }

    /// Sends telemetry data after availability check
    ///
    func sendTelemetryIfNeeded(siteID: Int64) {
        let checkAvailabilityAction = AppSettingsAction.getTelemetryInfo(siteID: siteID) { [weak self] isAvailable, telemetryLastReportedTime in
            guard let self else { return }

            // The availability flag comes from a WP.com-only request, so site-credential sessions send regardless.
            if isAvailable || self.isAuthenticatedWithoutWPCom {
                self.sendTelemetry(siteID: siteID,
                                   telemetryLastReportedTime: telemetryLastReportedTime,
                                   installationDate: self.defaults.object(forKey: .installationDate))
            }
        }
        dispatch(checkAvailabilityAction)
    }

    /// Sends telemetry data
    ///
    func sendTelemetry(siteID: Int64, telemetryLastReportedTime: Date?, installationDate: Date?) {
        let action = TelemetryAction.sendTelemetry(siteID: siteID,
                                                   versionString: UserAgent.bundleShortVersion,
                                                   telemetryLastReportedTime: telemetryLastReportedTime,
                                                   installationDate: installationDate) { [weak self] result in
            guard let self else { return }

            switch result {
            case .success:
                DDLogInfo("Successfully sent telemetry for siteID: \(siteID).")
            case .failure(let error as TelemetryError) where error == .requestThrottled:
                return
            case .failure(let error):
                DDLogError("⛔️ Failed to send telemetry for siteID: \(siteID). Error: \(error)")
            }
            // Saved after failures too, as on Android, so a store that can't record usage is retried daily.
            self.dispatch(AppSettingsAction.setTelemetryLastReportedTime(siteID: siteID, time: Date()))
        }
        dispatch(action)
    }

    /// Loads the Default Site into the current Session, if possible.
    ///
    func restoreSessionSiteIfPossible() {
        guard let siteID = sessionManager.defaultStoreID else {
            return
        }

        if siteID == WooConstants.placeholderStoreID,
           let url = sessionManager.defaultCredentials?.siteAddress {
            restoreWordPressSite(with: url)
        } else {
            restoreJetpackSiteAndSynchronizeIfNeeded(with: siteID)
        }

        // Requests are split into three batches to avoid rate limiting (429 errors)
        // on self-hosted sites. The dashboard also fires its own requests concurrently
        // (via syncDashboardEssentialData), so keeping each batch small is important.
        //
        // Batch 1 (immediate): Site settings — needed for dashboard rendering.
        loadStoreUUID(siteID: siteID)
        loadCachedWooCommerceVersion(siteID: siteID)
        synchronizeSettings(with: siteID) { [weak self] in
            guard let self else { return }
            ServiceLocator.shippingSettingsService.update(siteID: siteID)

            // Batch 2 (after settings complete): Order statuses and system info for snapshot tracking.
            // Sequenced after batch 1 so these don't overlap with the initial burst.
            Task { @MainActor [weak self] in
                guard let self else { return }
                async let orderStatuses = retrieveOrderStatus(with: siteID)
                async let systemInformation = fetchSystemInformationAndRetryIfFails(siteID: siteID)

                trackSnapshotIfNeeded(siteID: siteID, orderStatuses: await orderStatuses, systemPlugins: await systemInformation?.systemPlugins)

                // Batch 3 (after batch 2 completes): Non-essential data.
                synchronizePaymentGateways(siteID: siteID)
                synchronizeAddOnsGroups(siteID: siteID)
                synchronizeSitePlugins(siteID: siteID)
                synchronizeSubscriptionSettingsIfNeeded(siteID: siteID)
                sendTelemetryIfNeeded(siteID: siteID)
            }
        }
    }

    /// Load the site with the specified URL into the session if possible.
    ///
    func restoreWordPressSite(with url: String) {
        let action = WordPressSiteAction.fetchSiteInfo(siteURL: url) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let site):
                self.sessionManager.defaultSite = self.siteByApplyingCookieNonceAuthenticationEndpoints(to: site)
                self.updateAndReloadWidgetInformation(with: site.siteID)
                /// Trigger the `v1.1/connect/site-info` API to get information about
                /// the site's Jetpack status and whether it's a WPCom site.
                wordPressComSiteInfoFetcher(url) { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case .success(let info):
                        let updatedSite = site.copy(isJetpackThePluginInstalled: info.hasJetpack,
                                                    isJetpackConnected: info.isJetpackConnected,
                                                    isWordPressComStore: info.isWPCom && !isAuthenticatedWithoutWPCom)
                        self.sessionManager.defaultSite = self.siteByApplyingCookieNonceAuthenticationEndpoints(to: updatedSite)
                        trackSiteConnectionType()
                        self.updateAndReloadWidgetInformation(with: site.siteID)
                    case .failure(let error):
                        DDLogError("⛔️ Cannot fetch generic site info: \(error)")
                    }
                }
            case .failure(let error):
                DDLogError("⛔️ Cannot fetch WordPress site info: \(error)")
            }
        }
        dispatch(action)
    }

    /// Loads the specified siteID into the Session, if possible.
    /// If the site does not exist in storage, it synchronizes the site asynchronously.
    ///
    func restoreJetpackSiteAndSynchronizeIfNeeded(with siteID: Int64) {
        // StoresManager declares no isolation until WOOMOB-4186; this runs on main.
        nonisolated(unsafe) let manager = self
        let handleResult = MainActor.assumeIsolated {
            manager.makeRestoreJetpackSiteCompletion(siteID: siteID)
        }
        dispatch(AccountAction.loadAndSynchronizeSite(siteID: siteID, forcedUpdate: false, shouldSynchronize: true) { result in
            guard case .success = result else { return }
            runOnMainActor { handleResult(result) }
        })
    }

    @MainActor
    func makeRestoreJetpackSiteCompletion(siteID: Int64) -> @MainActor @Sendable (Result<SiteLoadResult, Error>) -> Void {
        { [weak self] result in
            guard let self else { return }
            guard case let .success(siteLoadResult) = result else {
                return
            }
            // A slower load for a previously selected store must not replace the current store's site.
            guard siteID == sessionManager.defaultStoreID else {
                return
            }
            sessionManager.defaultSite = siteLoadResult.site
            updateAndReloadWidgetInformation(with: siteID)

            /// Triggers root endpoint to check if application password is available
            dispatch(SettingAction.retrieveSiteAPI(siteID: siteID) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let siteAPI):
                    guard siteID == sessionManager.defaultStoreID else {
                        return
                    }
                    let updatedSite = siteLoadResult.site.copy(applicationPasswordAvailable: siteAPI.applicationPasswordAvailable)
                    sessionManager.defaultSite = updatedSite
                    trackSiteConnectionType()
                    updateAndReloadWidgetInformation(with: siteID)
                case .failure(let error):
                    DDLogError("⛔️ Cannot trigger root endpoint: \(error)")
                }
            })
        }
    }

    /// Updates the necessary dependencies for the widget to function correctly.
    /// Reloads widgets timelines.
    ///
    func updateAndReloadWidgetInformation(with siteID: Int64?) {
        // Token/password to fire network requests
        keychain.currentAuthToken = nil
        keychain.siteCredentialPassword = nil
        switch sessionManager.defaultCredentials {
        case let .wpcom(_, authToken, _):
            keychain.currentAuthToken = authToken
        case let .wporg(username, password, siteAddress):
            keychain.siteCredentialPassword = password
            UserDefaults.group?[.defaultUsername] = username
            UserDefaults.group?[.defaultSiteAddress] = siteAddress
        case let .applicationPassword(username, _, siteAddress):
            UserDefaults.group?[.defaultUsername] = username
            UserDefaults.group?[.defaultSiteAddress] = siteAddress
        default:
            break
        }

        // Non-critical store info
        UserDefaults.group?[.defaultStoreID] = siteID
        UserDefaults.group?[.defaultStoreName] = sessionManager.defaultSite?.name

        // Currency Settings are stored in `SelectedSiteSettings.defaultStoreCurrencySettings`

        // Reload widgets UI
        WidgetCenter.shared.reloadAllTimelines()
    }

    func trackSnapshotIfNeeded(siteID: Int64, orderStatuses: [OrderStatus]?, systemPlugins: [SystemPlugin]?) {
        Task { @MainActor in
            let snapshotTracker = SiteSnapshotTracker(siteID: siteID)
            guard let orderStatuses, let systemPlugins else {
                return
            }
            guard snapshotTracker.needsTracking() else {
                return
            }
            // Only fetches number of products when snapshot tracking is needed.
            guard let numberOfProducts = await retrieveNumberOfProducts(siteID: siteID) else {
                return
            }
            snapshotTracker.trackIfNeeded(orderStatuses: orderStatuses,
                                          numberOfProducts: numberOfProducts,
                                          systemPlugins: systemPlugins)
        }
    }

    /// Sets up network switching notification observers
    ///
    func startObservingNetworkNotifications() {
        let eligibleSiteObserver = notificationCenter.addObserver(
            forName: .JetpackSiteEligibleForAppPasswordSupport,
            object: nil,
            queue: .main) { [weak self] note in
                self?.trackJetpackSiteEligible(note: note)
            }

        let siteFlaggedObserver = notificationCenter.addObserver(
            forName: .JetpackSiteFlaggedUnsupportedForApplicationPassword,
            object: nil,
            queue: .main) { [weak self] note in
                self?.trackJetpackSiteFlagged(note: note)
            }

        networkNotificationObservers = [eligibleSiteObserver, siteFlaggedObserver]
    }

    /// Removes network switching notification observers
    ///
    func stopObservingNetworkNotifications() {
        networkNotificationObservers?.forEach { observer in
            notificationCenter.removeObserver(observer)
        }
        networkNotificationObservers = nil
    }

    /// Tracks Jetpack site eligible for app password support with deduplication
    ///
    func trackJetpackSiteEligible(note: Notification) {
        guard let siteID = note.object as? Int64,
              sessionManager.defaultSite?.siteID == siteID else {
            return
        }
        // Only track if we haven't already tracked this site
        if !trackedEligibleSites.contains(siteID) {
            trackedEligibleSites.insert(siteID)
            ServiceLocator.analytics.track(.jetpackSiteEligibleForAppPasswordSupport)
        }
    }

    /// Tracks Jetpack site flagged as unsupported and removes from eligible tracking
    ///
    private func trackJetpackSiteFlagged(note: Notification) {
        guard let properties = note.object as? [String: Any] else {
            return
        }
        // Get the current site ID and remove from tracked sites
        if let siteID = sessionManager.defaultStoreID {
            trackedEligibleSites.remove(siteID)
        }
        ServiceLocator.analytics.track(.jetpackSiteFlaggedUnsupportedForAppPasswords, withProperties: properties)
    }
}


// MARK: - StoresManagerState
//
protocol StoresManagerState {

    /// Executed before the state is deactivated.
    ///
    func willLeave()

    /// Executed whenever the State is activated.
    ///
    func didEnter()

    /// Executed whenever an Action is received.
    ///
    func onAction(_ action: Action)
}


// MARK: - StoresManagerError
//
enum StoresManagerError: Error {
    case missingDefaultSite
}

func runOnMainActor(_ operation: @escaping @MainActor @Sendable () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated { operation() }
    } else {
        DispatchQueue.main.async { operation() }
    }
}
