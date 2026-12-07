import Combine
import Foundation
import Yosemite
import UIKit
import KeychainAccess
import protocol Networking.ApplicationPasswordUseCase
import class Networking.OneTimeApplicationPasswordUseCase
import class Networking.DefaultApplicationPasswordUseCase
import struct Networking.ApplicationPasswordUseCaseFactory
import struct Networking.ApplicationPasswordStorage
import struct Networking.ApplicationPasswordOwner
import class Kingfisher.ImageCache
import class Networking.AlamofireNetwork

// MARK: - SessionManager Notifications
//
extension NSNotification.Name {

    /// Posted whenever the Default Account is updated.
    ///
    public static let defaultAccountWasUpdated = Foundation.Notification.Name(rawValue: "DefaultAccountWasUpdated")

    /// Posted after a Log out event happens.
    ///
    public static let logOutEventReceived = Foundation.Notification.Name(rawValue: "LogOutEventReceived")

    /// Posted whenever the app is about to terminate.
    ///
    public static let applicationTerminating = Foundation.Notification.Name(rawValue: "ApplicationTerminating")
}

private extension UserDefaults {
    @objc dynamic var defaultStoreID: Int {
        integer(forKey: Key.defaultStoreID.rawValue)
    }
}

/// SessionManager provides persistent storage for Session-Y Properties.
///
final class SessionManager: SessionManagerProtocol {
    /// Standard Session Manager
    ///
    static var standard: SessionManager {
        return SessionManager(defaults: .standard, keychainServiceName: WooConstants.keychainServiceName)
    }

    /// Reference to the UserDefaults Instance that should be used.
    ///
    private let defaults: UserDefaults

    /// KeychainAccess Wrapper.
    ///
    private let keychain: Keychain

    /// Cache which stores product images
    ///
    private let imageCache: ImageCache

    private let applicationPasswordUseCaseFactory: ApplicationPasswordUseCaseFactory

    /// Persists the non-secret cookie-nonce endpoint configuration alongside the session.
    ///
    private let cookieNonceEndpointStore: CookieNonceAuthenticationEndpointStore

    /// Serial queue for thread-safe credentials access
    ///
    private let credentialsQueue = DispatchQueue(label: "com.woocommerce.session.credentials", qos: .userInitiated)

    /// Makes sure the credentials are in sync with the watch session.
    ///
    private lazy var watchDependenciesSynchronizer = {
        let storedDependencies: WatchDependencies? = {
            guard let storeID = self.defaultStoreID, let credentials = self.loadCredentials() else {
                return nil
            }
            return WatchDependencies(storeID: storeID,
                                     storeName: defaultSite?.name ?? "",
                                     currencySettings: ServiceLocator.currencySettings,
                                     credentials: credentials,
                                     enablesCrashReports: defaults[.userOptedInCrashLogging] ?? true,
                                     account: defaultAccount)
        }()

        return WatchDependenciesSynchronizer(storedDependencies: storedDependencies)
    }()

    /// Default Credentials.
    ///
    var defaultCredentials: Credentials? {
        get {
            credentialsQueue.sync {
                loadCredentials()
            }
        }
        set {
            let shouldUpdateWatchSync = credentialsQueue.sync { () -> Bool in
                let currentCredentials = loadCredentials()
                guard newValue != currentCredentials else {
                    return false
                }
                retainCookieNonceAuthenticationEndpoints(for: newValue)

                removeCredentials()

                if let credentials = newValue {
                    saveCredentials(credentials)
                }

                return true
            }

            // Update watch synchronizer outside the sync block to avoid potential deadlocks
            // from @Published property triggering Combine subscribers that might read credentials
            if shouldUpdateWatchSync {
                watchDependenciesSynchronizer.credentials = newValue
            }
        }
    }

    /// Ephemeral: Default Account.
    ///
    var defaultAccount: Yosemite.Account? {
        didSet {
            defaults[.defaultAccountID] = defaultAccount?.userID
            NotificationCenter.default.post(name: .defaultAccountWasUpdated, object: defaultAccount)
            watchDependenciesSynchronizer.account = defaultAccount
        }
    }

    /// Default AccountID: Returns the last known Account's User ID.
    ///
    var defaultAccountID: Int64? {
        return defaults[.defaultAccountID]
    }

    /// Default StoreID.
    ///
    var defaultStoreID: Int64? {
        get {
            return defaults[.defaultStoreID]
        }
        set {
            defaults[.defaultStoreID] = newValue
            defaultStoreIDSubject.send(newValue)

            watchDependenciesSynchronizer.storeID = defaultStoreID
        }
    }

    /// Unique WooCommerce Store UUID.
    /// Do not confuse with `defaultStoreID` which is in fact the WPCom `siteID`.
    ///
    var defaultStoreUUID: String?

    /// Roles for the default Store Site.
    ///
    var defaultRoles: [User.Role] {
        get {
            guard let rawRoles = defaults[.defaultRoles] as? [String] else {
                return []
            }
            return rawRoles.compactMap { User.Role(rawValue: $0) }
        }
        set {
            defaults[.defaultRoles] = newValue.map(\.rawValue)
        }
    }

    var defaultStoreIDPublisher: AnyPublisher<Int64?, Never> {
        defaultStoreIDSubject.eraseToAnyPublisher()
    }

    private let defaultStoreIDSubject: CurrentValueSubject<Int64?, Never>

    var defaultSitePublisher: AnyPublisher<Site?, Never> {
        $defaultSite.eraseToAnyPublisher()
    }

    /// Anonymous UserID.
    ///
    var anonymousUserID: String? {
        if let anonID = defaults[.defaultAnonymousID] as? String, !anonID.isEmpty {
            return anonID
        } else if let keychainAnonID = keychain.anonymousID, !keychainAnonID.isEmpty {
            defaults[.defaultAnonymousID] = keychainAnonID
            return keychainAnonID
        } else {
            let newValue = UUID().uuidString
            defaults[.defaultAnonymousID] = newValue
            keychain.anonymousID = newValue
            return newValue
        }
    }

    /// Default Store Site
    ///
    @Published var defaultSite: Site? {
        didSet {
            watchDependenciesSynchronizer.storeName = defaultSite?.name
        }
    }

    /// Cached WooCommerce version for the default store.
    ///
    var cachedWooCommerceVersion: String?

    func cookieNonceAuthenticationEndpoints(for credentials: Credentials) -> CookieNonceAuthenticationEndpoints? {
        guard let identity = cookieNonceIdentity(for: credentials) else {
            return nil
        }
        return cookieNonceEndpointStore.endpoints(siteURL: identity.siteURL, username: identity.username)
    }

    func saveCookieNonceAuthenticationEndpoints(_ endpoints: CookieNonceAuthenticationEndpoints,
                                                for credentials: Credentials) {
        guard let identity = cookieNonceIdentity(for: credentials) else {
            return
        }
        cookieNonceEndpointStore.save(endpoints, siteURL: identity.siteURL, username: identity.username)
    }

    func removeCookieNonceAuthenticationEndpoints(for credentials: Credentials) {
        guard let identity = cookieNonceIdentity(for: credentials) else {
            return
        }
        cookieNonceEndpointStore.remove(siteURL: identity.siteURL, username: identity.username)
    }

    /// Keeps strong reference of the use case to keep the password deletion request alive
    /// periphery: ignore
    var applicationPasswordUseCase: ApplicationPasswordUseCase?

    /// Designated Initializer.
    ///
    init(defaults: UserDefaults,
         keychainServiceName: String,
         imageCache: ImageCache = ImageCache.default,
         applicationPasswordUseCaseFactory: ApplicationPasswordUseCaseFactory = .init()) {
        self.defaults = defaults
        self.cookieNonceEndpointStore = CookieNonceAuthenticationEndpointStore(userDefaults: defaults)
        self.keychain = Keychain(service: keychainServiceName).accessibility(.afterFirstUnlock)
        self.imageCache = imageCache
        self.applicationPasswordUseCaseFactory = applicationPasswordUseCaseFactory

        defaultStoreIDSubject = .init(defaults[.defaultStoreID])

        // Listens when the core data stack is reset.
        NotificationCenter.default.addObserver(self, selector: #selector(resetTimestampsValues), name: .StorageManagerDidResetStorage, object: nil)


        // Listens when the cached data is invalidated.
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(resetTimestampsValues),
                                               name: .StorageManagerDidDropDatabase,
                                               object: nil)
    }

    /// Nukes all of the known Session's properties.
    ///
    func reset() {
        removeAllCookieNonceAuthenticationEndpoints()
        defaultAccount = nil
        defaultCredentials = nil
        defaultStoreID = nil
        defaultStoreUUID = nil
        defaultSite = nil
        cachedWooCommerceVersion = nil
        defaults[.storePhoneNumber] = nil
        defaults[.completedAllStoreOnboardingTasks] = nil
        defaults[.hasSavedPrivacyBannerSettings] = nil
        defaults[.usedProductDescriptionAI] = nil
        defaults[.hasDismissedWriteWithAITooltip] = nil
        defaults[.numberOfTimesWriteWithAITooltipIsShown] = nil
        defaults[.storeProfilerAnswers] = nil
        defaults[.aiPromptTone] = nil
        defaults[.themesPendingInstall] = nil
        defaults[.hiddenStoreIDs] = nil
        defaults[.blazeNoCampaignReminderOpened] = nil
        defaults[.blazeAbandonedCampaignCreationReminderOpened] = nil
        defaults[.blazeSelectedCampaignObjective] = nil
        defaults[.wpcomSiteSuspended] = nil
        defaults[.tapToPayAwarenessMomentFirstLaunchCompleted] = nil
        defaults[.applicationPasswordUnsupportedList] = nil
        defaults[.applicationPasswordsExperimentRemoteFFValue] = nil
        defaults[.hideWPComConnectionOnDashboard] = nil
        defaults[.hasOpenedDashboardAnalyticsUpdateModeInfo] = nil
        defaults[.debugMinWooVersionForSelfDrivenPushNotifications] = nil
        PendingAuthFlowStorage(userDefaults: defaults).clear()
        // Removing by owner keeps passwords saved for other stores, which the next account mustn't inherit.
        ApplicationPasswordStorage(keychain: keychain).removeApplicationPassword()
        resetTimestampsValues()
        imageCache.clearCache()
    }

    /// Deletes application password
    ///
    func deleteApplicationPassword(using creds: Credentials?,
                                   cookieNonceAuthenticationEndpoints: CookieNonceAuthenticationEndpoints?,
                                   locally: Bool) {
        let (useCase, owner): (ApplicationPasswordUseCase?, ApplicationPasswordOwner?) = credentialsQueue.sync {
            guard let credentials = creds ?? loadCredentials() else {
                return (nil, nil)
            }
            let owner = ApplicationPasswordOwner(credentials: credentials, siteAddress: defaultSite?.url)
            switch credentials {
            case let .wporg(username, password, siteAddress):
                let authenticationEndpoints = cookieNonceAuthenticationEndpoints ?? self.cookieNonceAuthenticationEndpoints(for: credentials)
                let useCase = try? applicationPasswordUseCaseFactory.makeForWordPressOrg(
                    username: username,
                    password: password,
                    siteAddress: siteAddress,
                    authenticationEndpoints: authenticationEndpoints
                )
                return (useCase, owner)
            case let .applicationPassword(username, _, siteAddress):
                return (OneTimeApplicationPasswordUseCase(username: username, siteAddress: siteAddress), owner)
            case .wpcom:
                guard let siteID = defaultStoreID else {
                    return (nil, nil)
                }
                // Deleting from the site only needs the store's ID, so it isn't skipped while the store's address loads.
                let siteAddress = defaultSite?.url ?? ""
                let network = AlamofireNetwork(credentials: credentials, selectedSite: nil, appPasswordSupportState: nil)
                return (DefaultApplicationPasswordUseCase(type: .wpcom(siteID: siteID, siteAddress: siteAddress), network: network), owner)
            }
        }
        guard let useCase else {
            return
        }

        // Removed before the task runs, because logging out clears the saved password right after this call.
        let removedUUID = locally ? owner.flatMap { ApplicationPasswordStorage(keychain: keychain).removeApplicationPassword(for: $0)?.uuid } : nil
        applicationPasswordUseCase = useCase
        Task { @MainActor in
            do {
                try await useCase.deletePassword(uuid: removedUUID)
                applicationPasswordUseCase = nil
            } catch {
                DDLogError("⛔️ Failed to delete application password: \(error)")
            }
        }
    }
}


// MARK: - Private Methods
//
private extension SessionManager {

    /// Keeps the persisted endpoints only while they belong to the credentials being stored.
    ///
    func retainCookieNonceAuthenticationEndpoints(for credentials: Credentials?) {
        guard let credentials,
              let identity = cookieNonceIdentity(for: credentials) else {
            removeAllCookieNonceAuthenticationEndpoints()
            return
        }
        cookieNonceEndpointStore.removeUnlessOwned(siteURL: identity.siteURL, username: identity.username)
    }

    func cookieNonceIdentity(for credentials: Credentials) -> (siteURL: String, username: String)? {
        guard case let .wporg(username, password, siteURL) = credentials,
              username.isEmpty == false,
              password.isEmpty == false else {
            return nil
        }
        return (siteURL, username)
    }

    func removeAllCookieNonceAuthenticationEndpoints() {
        cookieNonceEndpointStore.remove()
    }

    /// Returns the Default Credentials, if any.
    ///
    func loadCredentials() -> Credentials? {
        guard let username = defaults[.defaultUsername] as? String,
              let secret = keychain[username],
              let siteAddress = defaults[.defaultSiteAddress] as? String else {
            return nil
        }

        // To cover the case of previous versions which don't have the credential type stored in user defaults
        guard let defaultCredentialsType = defaults[.defaultCredentialsType] as? String else {
            return .wpcom(username: username, authToken: secret, siteAddress: siteAddress)
        }

        return Credentials(rawType: defaultCredentialsType, username: username, secret: secret, siteAddress: siteAddress)
    }

    /// Persists the Credentials's authToken in the keychain, and username in User Settings.
    ///
    func saveCredentials(_ credentials: Credentials) {
        defaults[.defaultUsername] = credentials.username
        defaults[.defaultSiteAddress] = credentials.siteAddress
        defaults[.defaultCredentialsType] = credentials.rawType
        keychain[credentials.username] = credentials.secret
    }

    /// Nukes both, the AuthToken and Default Username.
    ///
    func removeCredentials() {
        guard let username = defaults[.defaultUsername] as? String else {
            return
        }

        keychain[username] = nil
        defaults[.defaultUsername] = nil
        defaults[.defaultCredentialsType] = nil
    }

    /// Removes timestamp values.
    ///
    @objc func resetTimestampsValues() {
        defaults[.latestBackgroundOrderSyncDate] = nil
        DashboardTimestampStore.resetStore(store: defaults)
    }
}
