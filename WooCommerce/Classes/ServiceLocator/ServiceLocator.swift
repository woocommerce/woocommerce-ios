import Foundation
import CocoaLumberjack
import Experiments
import Storage
import Yosemite
import Hardware
import WooFoundation
import WordPressShared
import protocol Networking.RemoteFeatureFlagOverrideStore
import class Networking.AlamofireNetwork

/// Provides global dependencies.
///
final class ServiceLocator {

    // MARK: - Private properties

    /// WooAnalytics Wrapper
    ///
    private static var _analytics: Analytics = {
        let provider = TracksProvider(consent: UserDefaultsAnalyticsConsent())
        return WooAnalytics(analyticsProvider: provider, consent: provider.consent)
    }()

    /// StoresManager
    ///
    private static var _stores: StoresManager = DefaultStoresManager(sessionManager: SessionManager.standard)

    /// WordPressAuthenticator Wrapper
    ///
    private static var _authenticationManager: Authentication = AuthenticationManager()

    private static var _featureFlagOverrideStore: FeatureFlagOverrideStore = UserDefaultsFeatureFlagOverrideStore()

    private static var _remoteFeatureFlagOverrideStore: RemoteFeatureFlagOverrideStore? = {
        if BuildConfiguration.current == .appStore {
            return nil
        } else {
            return RemoteFeatureFlagOverrideStoreAdapter(baseStore: _featureFlagOverrideStore)
        }
    }()

    /// FeatureFlagService
    ///
    private static var _featureFlagService: FeatureFlagService = {
        if BuildConfiguration.current == .appStore {
            return DefaultFeatureFlagService()
        } else {
            return OverridableFeatureFlagService(
                base: DefaultFeatureFlagService(),
                overrides: _featureFlagOverrideStore
            )
        }
    }()

    private static let _remoteConfigOverrideStore = RemoteConfigOverrideStore()

    private static let _remoteConfig: RemoteConfigService = {
        // Unauthenticated, so config is fetched before login too.
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil)
        let remote = RemoteConfigRemote(network: network)
        let identifier = Bundle.main.bundleIdentifier ?? ""
        let marketingVersion = Bundle.main.marketingVersion
        guard !BuildConfiguration.current.isProduction else {
            return RemoteConfigService(remote: remote, identifier: identifier, marketingVersion: marketingVersion)
        }
        let overrideStore = _remoteConfigOverrideStore
        return RemoteConfigService(remote: remote, identifier: identifier, marketingVersion: marketingVersion,
                                   overrides: { overrideStore.overrides })
    }()

    /// ImageService
    ///
    private static var _imageService: ImageService = DefaultImageService()

    /// In-App Notifications Presenter
    ///
    private static var _noticePresenter: NoticePresenter = DefaultNoticePresenter()

    /// Product image uploader
    ///
    private static var _productImageUploader: ProductImageUploaderProtocol = ProductImageUploader()

    /// Push Notifications Manager
    ///
    private static var _pushNotesManager: PushNotesManager = PushNotificationsManager()

    /// Shipping Settings
    ///
    private static var _shippingSettingsService: ShippingSettingsService?

    /// Selected Site Settings
    ///
    private static var _selectedSiteSettings = SelectedSiteSettings()

    /// Mirrors selectable WooCommerce sites into shared app-group `UserDefaults` for the
    /// `StoreWidgetsExtension` site picker. Idle until `start()` is called.
    ///
    private static var _widgetSiteListSyncManager = WidgetSiteListSyncManager()

    /// Currency Settings
    ///
    private static var _currencySettings = CurrencySettings()

    /// CoreData Stack
    ///
    private static var _storageManager = CoreDataManager(name: WooConstants.databaseStackName, crashLogger: crashLogging)

    /// GRDB Manager for local catalog persistence
    ///
    private static var _grdbManager: GRDBManagerProtocol?
    private static let grdbManagerLock = NSLock()

    /// Cocoalumberjack DDLog
    ///
    private static var _fileLogger: Logs = DDFileLogger()

    /// Recent warning and error log provider
    ///
    private static let _recentApplicationLogProvider = RecentApplicationLogProvider()

    /// Application Log Provider
    ///
    private static var _applicationLogProvider: ApplicationLogProvider = DefaultApplicationLogProvider()

    /// Crash Logging Stack
    ///
    private static var _crashLogging: CrashLoggingStack = WooCrashLoggingStack(
        featureFlagService: featureFlagService
    )

    /// Support for external Card Readers
    ///
    #if !targetEnvironment(macCatalyst)
    private static var _cardReader: CardReaderService = StripeCardReaderService()
    #else
    private static var _cardReader: CardReaderService = NoOpCardReaderService()
    #endif

    private static var _cardReaderConfigProvider: CommonReaderConfigProviding = CommonReaderConfigProvider(analytics: analytics)

    /// Support for printing receipts
    ///
    @MainActor private static var _receiptPrinter: PrinterService = AirPrintReceiptPrinterService()

    /// Support for discovering and connecting to external receipt printers
    ///
    private static var _printerDiscovery: PrinterDiscoveryService = {
        #if DEBUG
        if let scenario = ProcessConfiguration.fakeReceiptPrinterScenario {
            return FakePrinterDiscoveryService(scenario: scenario)
        }
        #endif
        return StarPrinterService()
    }()

    /// Observer for network connectivity
    ///
    private static var _connectivityObserver: ConnectivityObserver = DefaultConnectivityObserver()

    /// Store WPCom plan synchronizer.
    ///
    private static var _storePlanSynchronizer: StorePlanSynchronizing = StorePlanSynchronizer()

    /// Storage for general app settings
    ///
    private static var _generalAppSettings = GeneralAppSettingsStorage()

    @MainActor private static var _cardPresentPaymentsOnboardingIPPUsersRefresher =
    CardPresentPaymentsOnboardingIPPUsersRefresher()

    @MainActor
    private static let _tapToPayReconnectionController = TapToPayReconnectionController<TapToPayReaderConnectionAlertsProvider, CardPresentPaymentAlertsPresenter>(
            connectionControllerFactory: TapToPayCardReaderConnectionControllerFactory(
                alertProvider: TapToPayReaderConnectionAlertsProvider()))

    /// Tracker for app startup waiting time
    ///
    private static var _startupWaitingTimeTracker = AppStartupWaitingTimeTracker()

    /// Age range verification (Declared Age Range API wrapper)
    ///
    private static var _ageRangeVerificationService: AgeRangeVerificationServiceProtocol = AgeRangeVerificationService()

    /// Age rating change detector
    ///
    private static var _ageRatingChangeDetector = AgeRatingChangeDetector(
        defaults: .standard,
        provider: StoreKitAgeRatingProvider()
    )

    // MARK: - Getters

    /// Provides the access point to the analytics.
    /// - Returns: An implementation of the Analytics protocol. It defaults to WooAnalytics
    static var analytics: Analytics {
        return _analytics
    }

    /// Provides the access point to the store for overriding FFs.
    /// - Returns: An implementation of the FeatureFlagOverrideStore protocol. It defaults to UserDefaultsFeatureFlagOverrideStore
    static var featureFlagOverrideStore: FeatureFlagOverrideStore {
        return _featureFlagOverrideStore
    }

    /// Provides the access point to the store for overriding remote FFs.
    /// - Returns: An implementation of the RemoteFeatureFlagOverrideStore protocol. Returns nil for AppStore builds.
    static var remoteFeatureFlagOverrideStore: RemoteFeatureFlagOverrideStore? {
        return _remoteFeatureFlagOverrideStore
    }

    /// Provides the access point to the feature flag service.
    /// - Returns: An implementation of the FeatureFlagService protocol. It defaults to OverridableFeatureFlagService
    static var featureFlagService: FeatureFlagService {
        return _featureFlagService
    }

    static var remoteConfig: RemoteConfigService {
        _remoteConfig
    }

    static var remoteConfigOverrideStore: RemoteConfigOverrideStore {
        _remoteConfigOverrideStore
    }

    /// Provides the access point to the image service.
    /// - Returns: An implementation of the ImageService protocol. It defaults to DefaultImageService
    static var imageService: ImageService {
        return _imageService
    }

    /// Provides the access point to the stores.
    /// - Returns: An implementation of the StoresManager protocol. It defaults to DefaultStoresManager
    static var stores: StoresManager {
        return _stores
    }

    /// Provides the access point to the NoticePresenter.
    /// - Returns: An implementation of the NoticePresenter protocol. It defaults to DefaultNoticePresenter
    static var noticePresenter: NoticePresenter {
        return _noticePresenter
    }

    /// Provides the access point to the ProductImageUploaderProtocol.
    /// - Returns: An implementation of the ProductImageUploaderProtocol. It defaults to ProductImageUploader
    static var productImageUploader: ProductImageUploaderProtocol {
        return _productImageUploader
    }

    /// Provides the access point to the PushNotesManager.
    /// - Returns: An implementation of the PushNotesManager protocol. It defaults to PushNotificationsManager
    static var pushNotesManager: PushNotesManager {
        return _pushNotesManager
    }

    /// Provides the access point to the AuthenticationManager.
    /// - Returns: An implementation of the AuthenticationManager protocol. It defaults to DefaultAuthenticationManager
    static var authenticationManager: Authentication {
        return _authenticationManager
    }

    /// Shipping Settings
    ///
    static var shippingSettingsService: ShippingSettingsService {
        guard let shippingSettingsService = _shippingSettingsService else {
            let siteID = stores.sessionManager.defaultStoreID ?? Int64.min
            let service = StorageShippingSettingsService(siteID: siteID,
                                                         storageManager: storageManager)
            _shippingSettingsService = service
            return service
        }
        return shippingSettingsService
    }

    /// Provides the access point to the Site Settings for the current Site.
    /// - Returns: An instance of SelectedSiteSettings.
    static var selectedSiteSettings: SelectedSiteSettings {
        return _selectedSiteSettings
    }

    /// Provides the access point to the WidgetSiteListSyncManager.
    /// - Returns: A shared `WidgetSiteListSyncManager` instance. The instance is idle until
    ///   `start()` is called.
    static var widgetSiteListSyncManager: WidgetSiteListSyncManager {
        return _widgetSiteListSyncManager
    }

    /// Provides the access point to the Currency Settings for the current Site.
    /// - Returns: An instance of CurrencySettings.
    static var currencySettings: CurrencySettings {
        return _currencySettings
    }

    /// Provides the access point to the StorageManager.
    /// - Returns: An instance of CoreDataManager. Notice how we break the pattern we
    /// use in all other properties provided by the ServiceLocator. Mocked implementations
    /// of the CoreDataManager should be subclasses
    static var storageManager: CoreDataManager {
        return _storageManager
    }

    /// Provides the access point to the GRDBManager for local catalog persistence.
    /// - Returns: An instance of GRDBManagerProtocol
    /// - Throws: Fatal error if GRDBManager initialization fails
    static var grdbManager: GRDBManagerProtocol {
        withGRDBManagerLock {
            guard let grdbManager = _grdbManager else {
                do {
                    guard let documentsPath = FileManager.default.urls(
                        for: .documentDirectory,
                        in: .userDomainMask).first else {
                        fatalError("Failed to get the path to the documents directory.")
                    }

                    let databasePath = documentsPath.appendingPathComponent(WooConstants.localSQLiteDatabaseName).path
                    let manager = try GRDBManager(databasePath: databasePath)
                    DDLogInfo("Started GRDBManager with database path: \(databasePath)")
                    _grdbManager = manager
                    return manager
                } catch {
                    fatalError("Failed to initialize GRDBManager: \(error)")
                }
            }

            return grdbManager
        }
    }

    /// The already initialized GRDB manager, if any.
    /// This intentionally does not create the database.
    static var initializedGRDBManager: GRDBManagerProtocol? {
        withGRDBManagerLock {
            _grdbManager
        }
    }

    private static func withGRDBManagerLock<T>(_ block: () -> T) -> T {
        grdbManagerLock.lock()
        defer {
            grdbManagerLock.unlock()
        }
        return block()
    }

    /// Provides the access point to the FileLogger.
    /// - Returns: An implementation of the Logs protocol. It defaults to DDFileLogger
    static var fileLogger: Logs {
        return _fileLogger
    }

    static var recentApplicationLogProvider: RecentApplicationLogProvider {
        _recentApplicationLogProvider
    }

    static var applicationLogProvider: ApplicationLogProvider {
        return _applicationLogProvider
    }

    /// Provides an instance of `WordPressLoggingDelegate` for logging in WordPress libraries.
    static let wordPressLibraryLogger: WordPressLoggingDelegate = WordPressLibraryLogger()

    /// Provides the access point to the CrashLogger
    /// - Returns: An implementation
    static var crashLogging: CrashLoggingStack {
        return _crashLogging
    }

    /// Provides the last known `KeyboardState`.
    ///
    /// Because `static let` is lazy, this should be accessed when the app is started
    /// (i.e. AppDelegate) for it to accurately provide the last known state.
    ///
    static let keyboardStateProvider: KeyboardStateProviding = KeyboardStateProvider()

    /// The main object to use for presenting SMS (`MessageUI`) ViewControllers.
    ///
    static let messageComposerPresenter = MessageComposerPresenter()


    /// Provides the access point to the CardReaderService.
    /// - Returns: An implementation of the CardReaderService protocol.
    static var cardReaderService: CardReaderService {
        _cardReader
    }

    static var cardReaderConfigProvider: CommonReaderConfigProviding {
        _cardReaderConfigProvider
    }

    /// Provides the access point to the ReceiptPrinterService.
    /// - Returns: An implementation of the ReceiptPrinterService protocol.
    @MainActor static var receiptPrinterService: PrinterService {
        _receiptPrinter
    }

    /// Provides the access point to the receipt printer device service used to discover and connect to physical printers.
    /// - Returns: An implementation of the ReceiptPrinterServiceProtocol protocol.
    static func posReceiptPrinterService(siteTimezone: TimeZone) -> ReceiptPrinterServiceProtocol {
        ReceiptPrinterService(printerDiscoveryService: _printerDiscovery, currencySettings: currencySettings, siteTimezone: siteTimezone)
    }

    /// Provides access point to the ConnectivityObserver.
    /// - Returns: An implementation of the ConnectivityObserver protocol.
    static var connectivityObserver: ConnectivityObserver {
        _connectivityObserver
    }

    /// Provides access point to the `StorePlanSynchronizer`.
    ///
    static var storePlanSynchronizer: StorePlanSynchronizing {
        _storePlanSynchronizer
    }

    /// Provides access point to GeneralAppSettingsStorage
    /// - Returns: An instance of GeneralAppSetingsStorage
    static var generalAppSettings: GeneralAppSettingsStorage {
        _generalAppSettings
    }

    @MainActor static var cardPresentPaymentsOnboardingIPPUsersRefresher: CardPresentPaymentsOnboardingIPPUsersRefresher {
        _cardPresentPaymentsOnboardingIPPUsersRefresher
    }

    @MainActor
    static var tapToPayReconnectionController: TapToPayReconnectionController<TapToPayReaderConnectionAlertsProvider,
                                                                                CardPresentPaymentAlertsPresenter> {
        _tapToPayReconnectionController
    }

    /// Provides access point to the `AppStartupWaitingTimeTracker`.
    ///
    static var startupWaitingTimeTracker: AppStartupWaitingTimeTracker {
        _startupWaitingTimeTracker
    }

    static var ageRangeVerificationService: AgeRangeVerificationServiceProtocol {
        _ageRangeVerificationService
    }

    static var ageRatingChangeDetector: AgeRatingChangeDetector {
        _ageRatingChangeDetector
    }

    /// Provides access point to the `POSCatalogSyncCoordinator`.
    /// Returns nil if user is not authenticated.
    ///
    static var posCatalogSyncCoordinator: POSCatalogSyncCoordinatorProtocol? {
        return stores.posCatalogSyncCoordinator
    }
}


// MARK: - Testability

/// The setters declared in this extension are meant to be used only from the test bundle
extension ServiceLocator {
    static func setAnalytics(_ mock: Analytics) {
        guard isRunningTests() else {
            return
        }

        _analytics = mock
    }

    static func setFeatureFlagService(_ mock: FeatureFlagService) {
        guard isRunningTests() else {
            return
        }

        _featureFlagService = mock
    }

    static func setStores(_ mock: StoresManager) {
        guard isRunningTests() || ProcessConfiguration.shouldUseScreenshotsNetworkLayer else {
            return
        }

        _stores = mock
    }

    static func setNoticePresenter(_ mock: NoticePresenter) {
        guard isRunningTests() else {
            return
        }

        _noticePresenter = mock
    }

    static func setPushNotesManager(_ mock: PushNotesManager) {
        guard isRunningTests() else {
            return
        }

        _pushNotesManager = mock
    }

    static func setAuthenticationManager(_ mock: Authentication) {
        guard isRunningTests() else {
            return
        }

        _authenticationManager = mock
    }

    static func setShippingSettingsService(_ mock: ShippingSettingsService) {
        guard isRunningTests() else {
            return
        }

        _shippingSettingsService = mock
    }

    static func setSelectedSiteSettings(_ mock: SelectedSiteSettings) {
        guard isRunningTests() else {
            return
        }

        _selectedSiteSettings = mock
    }

    static func setCurrencySettings(_ mock: CurrencySettings) {
        guard isRunningTests() else {
            return
        }

        _currencySettings = mock
    }

    static func setStorageManager(_ mock: CoreDataManager) {
        guard isRunningTests() else {
            return
        }

        _storageManager = mock
    }

    static func setFileLogger(_ mock: Logs) {
        guard isRunningTests() else {
            return
        }

        _fileLogger = mock
    }

    static func setCrashLogging(_ mock: CrashLoggingStack) {
        guard isRunningTests() else {
            return
        }

        _crashLogging = mock
    }

    static func setCardReader(_ mock: CardReaderService) {
        guard isRunningTests() else {
            return
        }
        #if !targetEnvironment(macCatalyst)
        _cardReader = mock
        #endif
    }

    static func setCardReaderConfigProvider(_ mock: CommonReaderConfigProviding) {
        guard isRunningTests() else {
            return
        }

        _cardReaderConfigProvider = mock
    }

    @MainActor static func setReceiptPrinter(_ mock: PrinterService) {
        guard isRunningTests() else {
            return
        }

        _receiptPrinter = mock
    }

    static func setAgeRangeVerificationService(_ mock: AgeRangeVerificationServiceProtocol) {
        guard isRunningTests() else {
            return
        }

        _ageRangeVerificationService = mock
    }

    static func setAgeRatingChangeDetector(_ mock: AgeRatingChangeDetector) {
        guard isRunningTests() else {
            return
        }

        _ageRatingChangeDetector = mock
    }

    static func setConnectivityObserver(_ mock: ConnectivityObserver) {
        guard isRunningTests() else {
            return
        }

        _connectivityObserver = mock
    }

    static func setGeneralAppSettingsStorage(_ mock: GeneralAppSettingsStorage) {
        guard isRunningTests() else {
            return
        }

        _generalAppSettings = mock
    }

    static func setProductImageUploader(_ mock: ProductImageUploaderProtocol) {
        guard isRunningTests() else {
            return
        }

        _productImageUploader = mock
    }
}


private extension ServiceLocator {
    static func isRunningTests() -> Bool {
        return NSClassFromString("XCTestCase") != nil
    }
}
