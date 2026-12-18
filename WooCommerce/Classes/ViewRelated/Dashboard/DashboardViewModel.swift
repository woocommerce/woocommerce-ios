import Foundation
import Yosemite
import Combine
import enum Networking.DotcomError
import enum Networking.WooConstants
import enum Storage.StatsVersion
import protocol Storage.StorageManagerType
import protocol Experiments.FeatureFlagService
import protocol WooFoundation.Analytics
import struct WooFoundation.WooCommerceComUTMProvider
import class UIKit.UIApplication
import class UIKit.UIDevice

/// Syncs data for dashboard stats UI and determines the state of the dashboard UI based on stats version.
@MainActor
final class DashboardViewModel: ObservableObject {
    /// Stats v4 is shown by default, then falls back to v3 if store stats are unavailable.
    @Published private(set) var statsVersion: StatsVersion = .v4

    @Published var announcementViewModel: AnnouncementCardViewModelProtocol? = nil

    @Published var modalJustInTimeMessageViewModel: JustInTimeMessageViewModel? = nil

    /// Whether the announcement banner should be shown.
    var shouldShowAnnouncementBanner: Bool {
        return announcementViewModel != nil
    }

    let storeOnboardingViewModel: StoreOnboardingViewModel
    let blazeCampaignDashboardViewModel: BlazeCampaignDashboardViewModel

    let storePerformanceViewModel: StorePerformanceViewModel
    let topPerformersViewModel: TopPerformersDashboardViewModel
    let inboxViewModel: InboxDashboardCardViewModel
    let reviewsViewModel: ReviewsDashboardCardViewModel
    let mostActiveCouponsViewModel: MostActiveCouponsCardViewModel
    let productStockCardViewModel: ProductStockDashboardCardViewModel
    let lastOrdersCardViewModel: LastOrdersDashboardCardViewModel
    let googleAdsDashboardCardViewModel: GoogleAdsDashboardCardViewModel

    @Published var justInTimeMessagesWebViewModel: WebViewSheetViewModel? = nil

    @Published private(set) var dashboardCards: [DashboardCard] = []

    /// Used to compare and reload only newly enabled cards
    ///
    private var previousDashboardCards: [DashboardCard] = []

    /// Set once the dashboard view has asked for its cards; a background launch alone never does.
    private var hasViewRequestedCards = false

    /// Cards fetched from storage
    ///
    private var savedCards: [DashboardCard] = []

    var unavailableCards: [DashboardCard] {
        dashboardCards.filter { $0.availability == .unavailable }
    }

    var availableCards: [DashboardCard] {
        dashboardCards.filter { $0.availability != .hide }
    }

    @Published private(set) var showOnDashboardCards: [DashboardCard] = []
    @Published private(set) var showOnDashboardFirstColumn: [DashboardCard] = []
    @Published private(set) var showOnDashboardSecondColumn: [DashboardCard] = []

    @Published private var isInAppFeedbackCardVisible = false

    private(set) var inAppFeedbackCardViewModel = InAppFeedbackCardViewModel()

    @Published var showingInAppFeedbackSurvey = false

    @Published var showingTapToPayAwarenessMoment = false

    @Published private(set) var jetpackBannerVisibleFromAppSettings = false

    @Published private(set) var isSiteEligibleToInstallJetpack = true

    @Published private(set) var isSelfDrivenPushNotificationRegistered = false

    @Published private(set) var shouldSuggestWPComConnection = false

    @Published private(set) var dismissedWPComConnectionSuggestion = false

    @Published private(set) var analyticsImportUpdateMode: AnalyticsImportUpdateMode?
    @Published private(set) var analyticsOrderDateType: AnalyticsOrderDateType?
    @Published private(set) var isSavingAnalyticsSettings = false
    // Bumped when a save ends, so a load that overlapped a save drops its older answer.
    private var analyticsSettingsSaveCount = 0
    @Published private var hasOrders = false

    @Published private(set) var isEligibleForStock = false

    @Published private(set) var isEligibleForStoreSetup = false

    @Published var notice: Notice?

    @Published var showingCustomization = false

    @Published var showingAnalyticsImportUpdateModeInfo = false

    @Published private(set) var showNewCardsNotice = false

    @Published private(set) var isReloadingAllData = false

    let siteID: Int64
    let stores: StoresManager
    private let featureFlagService: FeatureFlagService
    private let analytics: Analytics
    private let justInTimeMessagesManager: JustInTimeMessagesProvider
    private let userDefaults: UserDefaults
    private let pushNotesManager: PushNotesManager
    private let application: ApplicationAdapter
    private let analyticsSettings: DashboardAnalyticsSettingsUseCase
    private let storageManager: StorageManagerType
    private let aiAssistantEligibilityChecker: AIAssistantEligibilityCheckerProtocol
    private let analyticsCardsRedesignChecker: AnalyticsCardsRedesignCheckerProtocol
    private let usageTracksEventEmitter: StoreStatsUsageTracksEventEmitter
    private let blazeLocalNotificationScheduler: BlazeLocalNotificationScheduler
    private let tapToPayAwarenessMomentDeterminer: TapToPayAwarenessMomentDetermining
    private let clientSideBannerProvider: ClientSideBannerProvider
    private let pushNotificationEligibilityChecker: WooPushNotificationEligibilityChecking

    @Published private(set) var isAIAssistantEligible: Bool = false

    /// Read once at creation so My store never swaps its analytics cards mid-session.
    let showsRedesignedAnalyticsCards: Bool

    /// The ranges the redesigned analytics cards offer, in the design's order.
    let analyticsTimeRangeOptions: [StatsTimeRangeV4] = [
        .custom(from: .now, to: .now), .today, .yesterday, .lastWeek, .lastMonth, .lastQuarter, .lastYear,
        .thisWeek, .thisMonth, .quarterToDate, .thisYear
    ]

    /// Shared by the redesigned Performance and Top Performers cards.
    @Published var analyticsTimeRange: StatsTimeRangeV4 {
        didSet {
            guard showsRedesignedAnalyticsCards, analyticsTimeRange != oldValue else { return }
            analyticsSettings.saveAnalyticsTimeRange(analyticsTimeRange)
            topPerformersViewModel.didChangeSharedTimeRange(analyticsTimeRange)
            let visibleTopPerformers = showOnDashboardCards.filter { $0.type == .topPerformers }
            Task { [weak self] in
                await self?.reloadCardsIfNeeded(visibleTopPerformers)
            }
        }
    }

    private var subscriptions: Set<AnyCancellable> = []

    /// Dedicated cancellable for client-side banner site observation to prevent accumulation
    private var clientSideBannerObservationCancellable: AnyCancellable?

    /// Subject to receive web view sheet requests from the URL router
    private let showWebViewSheetSubject = PassthroughSubject<WebViewSheetViewModel?, Never>()

    /// URL router for client-side banners that tries deep links first, then falls back to web view
    private lazy var clientSideBannerURLRouter: UniversalLinkRouter = {
        UniversalLinkRouter.justInTimeMessagesUniversalLinkRouter(
            tabBarController: AppDelegate.shared.tabBarController,
            urlOpener: JustInTimeMessagesURLOpener(
                navigationTitle: POSPromoOnPhonesCampaign.Localization.cardButtonTitle,
                showWebViewSheetSubject: showWebViewSheetSubject
            )
        )
    }()

    var siteURLToShare: URL? {
        stores.sessionManager.defaultSite?.urlToShare
    }

    func trackShareStoreButtonTapped() {
        analytics.track(.dashboardShareStoreButtonTapped)
    }

    func trackAnalyticsHubButtonTapped() {
        analytics.track(event: .Dashboard.analyticsHubButtonTapped(timeRange: analyticsTimeRange))
    }

    private lazy var ordersResultsController: ResultsController<StorageOrder> = {
        let predicate = NSPredicate(format: "siteID == %lld", siteID)
        let sortDescriptorByID = NSSortDescriptor(keyPath: \StorageOrder.orderID, ascending: false)
        let resultsController = ResultsController<StorageOrder>(storageManager: storageManager,
                                                                matching: predicate,
                                                                fetchLimit: 1,
                                                                sortedBy: [sortDescriptorByID])
        return resultsController
    }()

    init(siteID: Int64,
         stores: StoresManager = ServiceLocator.stores,
         storageManager: StorageManagerType = ServiceLocator.storageManager,
         featureFlags: FeatureFlagService = ServiceLocator.featureFlagService,
         analytics: Analytics = ServiceLocator.analytics,
         userDefaults: UserDefaults = .standard,
         pushNotesManager: PushNotesManager = ServiceLocator.pushNotesManager,
         usageTracksEventEmitter: StoreStatsUsageTracksEventEmitter = StoreStatsUsageTracksEventEmitter(),
         blazeEligibilityChecker: BlazeEligibilityCheckerProtocol = BlazeEligibilityChecker(),
         googleAdsEligibilityChecker: GoogleAdsEligibilityChecker = DefaultGoogleAdsEligibilityChecker(),
         aiAssistantEligibilityChecker: AIAssistantEligibilityCheckerProtocol = AIAssistantEligibilityChecker(),
         analyticsCardsRedesignChecker: AnalyticsCardsRedesignCheckerProtocol? = nil,
         remoteConfig: RemoteConfigProviding = ServiceLocator.remoteConfig,
         localNotificationScheduler: BlazeLocalNotificationScheduler? = nil,
         tapToPayAwarenessMomentDeterminer: TapToPayAwarenessMomentDetermining? = nil,
         clientSideBannerProvider: ClientSideBannerProvider? = nil,
         pushNotificationEligibilityChecker: WooPushNotificationEligibilityChecking = WooPushNotificationEligibilityCheck(),
         application: ApplicationAdapter = UIApplication.shared) {
        self.siteID = siteID
        self.stores = stores
        self.storageManager = storageManager
        self.featureFlagService = featureFlags
        self.analytics = analytics
        self.userDefaults = userDefaults
        self.pushNotesManager = pushNotesManager
        self.application = application
        self.justInTimeMessagesManager = JustInTimeMessagesProvider(stores: stores, analytics: analytics)
        self.storeOnboardingViewModel = .init(siteID: siteID, isExpanded: false, stores: stores, defaults: userDefaults)
        self.blazeCampaignDashboardViewModel = .init(siteID: siteID,
                                                     stores: stores,
                                                     storageManager: storageManager,
                                                     blazeEligibilityChecker: blazeEligibilityChecker)
        let analyticsCardsRedesignChecker = analyticsCardsRedesignChecker
            ?? AnalyticsCardsRedesignChecker(stores: stores, featureFlagService: featureFlags)
        self.analyticsCardsRedesignChecker = analyticsCardsRedesignChecker
        self.showsRedesignedAnalyticsCards = analyticsCardsRedesignChecker.isEnabled
        let analyticsSettings = DashboardAnalyticsSettingsUseCase(siteID: siteID, stores: stores, timestampStore: userDefaults)
        self.analyticsSettings = analyticsSettings
        let analyticsTimeRange = showsRedesignedAnalyticsCards ? analyticsSettings.loadAnalyticsTimeRange() : .today
        self.analyticsTimeRange = analyticsTimeRange
        self.storePerformanceViewModel = .init(siteID: siteID,
                                               stores: stores,
                                               usageTracksEventEmitter: usageTracksEventEmitter,
                                               loadsOrderDateType: !showsRedesignedAnalyticsCards)
        self.topPerformersViewModel = .init(siteID: siteID,
                                            stores: stores,
                                            usageTracksEventEmitter: usageTracksEventEmitter,
                                            itemLimit: TopPerformersCardDataSyncUseCase.itemLimit(
                                                isAnalyticsRedesignEnabled: showsRedesignedAnalyticsCards,
                                                remoteConfig: remoteConfig
                                            ),
                                            sharedTimeRange: showsRedesignedAnalyticsCards ? analyticsTimeRange : nil,
                                            timestampStore: userDefaults)
        self.inboxViewModel = InboxDashboardCardViewModel(siteID: siteID, stores: stores)
        self.reviewsViewModel = ReviewsDashboardCardViewModel(siteID: siteID, stores: stores)
        self.mostActiveCouponsViewModel = MostActiveCouponsCardViewModel(siteID: siteID, stores: stores)
        self.productStockCardViewModel = ProductStockDashboardCardViewModel(siteID: siteID, stores: stores)
        self.lastOrdersCardViewModel = LastOrdersDashboardCardViewModel(siteID: siteID, stores: stores, application: application)
        self.googleAdsDashboardCardViewModel = GoogleAdsDashboardCardViewModel(
            siteID: siteID,
            eligibilityChecker: googleAdsEligibilityChecker,
            stores: stores
        )

        self.aiAssistantEligibilityChecker = aiAssistantEligibilityChecker
        self.usageTracksEventEmitter = usageTracksEventEmitter

        self.blazeLocalNotificationScheduler = localNotificationScheduler ?? DefaultBlazeLocalNotificationScheduler(siteID: siteID,
                                                                                                               stores: stores,
                                                                                                               storageManager: storageManager,
                                                                                                               userDefaults: userDefaults,
                                                                                                               blazeEligibilityChecker: blazeEligibilityChecker)
        self.blazeLocalNotificationScheduler.observeNotificationUserResponse()

        self.tapToPayAwarenessMomentDeterminer = tapToPayAwarenessMomentDeterminer ?? TapToPayAwarenessMomentDeterminer()

        self.clientSideBannerProvider = clientSideBannerProvider ?? ClientSideBannerProvider(
            stores: stores,
            analytics: analytics,
            featureFlagService: featureFlags,
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom
        )
        self.pushNotificationEligibilityChecker = pushNotificationEligibilityChecker

        configureTapToPayAwarnessMomentPresentation()
        seedAnalyticsImportUpdateModeFromCache()
        if showsRedesignedAnalyticsCards {
            analyticsOrderDateType = AnalyticsOrderDateType.cachedValue(siteID: siteID, storageManager: storageManager)
        }

        self.inAppFeedbackCardViewModel.onFeedbackGiven = { [weak self] feedback in
            self?.showingInAppFeedbackSurvey = feedback == .didntLike
            self?.onInAppFeedbackCardAction()
        }

        observeStockEligibility()
        observeStoreSetupEligibility()
        configureOrdersResultController()
        setupDashboardCards()
        observeValuesForDashboardCards()
        observeAIAssistantEligibility()
        refreshAnalyticsCardsRedesign()
        observeDashboardCardsAndReload()
        observeWPCOMSiteSuspendedState()
        observeSelfDrivenPushTokenPersistence()
        bindClientSideBannerWebViewSheet()
    }

    private func observeAIAssistantEligibility() {
        isAIAssistantEligible = aiAssistantEligibilityChecker.isEligible(for: stores.sessionManager.defaultSite)
        refreshAIAssistantEligibility(for: stores.sessionManager.defaultSite)

        stores.sessionManager.defaultSitePublisher
            .sink { [weak self] site in
                self?.refreshAIAssistantEligibility(for: site)
            }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                refreshAIAssistantEligibility(for: stores.sessionManager.defaultSite, useCache: false)
            }
            .store(in: &subscriptions)
    }

    /// The fetched value applies the next time My store is created.
    private func refreshAnalyticsCardsRedesign() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await analyticsCardsRedesignChecker.refresh()
        }
    }

    private func refreshAIAssistantEligibility(for site: Site?, useCache: Bool = true) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let eligible = await aiAssistantEligibilityChecker.isEligible(for: site, useCache: useCache)
            if isAIAssistantEligible != eligible {
                isAIAssistantEligible = eligible
            }
        }
    }

    /// Must be called by the `View` during the `onAppear()` event. This will
    /// update the visibility of the in-app feedback card.
    ///
    /// The visibility is updated on `onAppear()` to consider scenarios when the app is
    /// never terminated.
    ///
    @MainActor
    func onViewAppear() async {
        refreshIsInAppFeedbackCardVisibleValue()

        /// When the user creates a Blaze campaign after hiding the Blaze card
        /// we add the Blaze card back in `BlazeCampaignCreationCoordinator`.
        /// Here we need to get the updated cards from storage and update the dashboard accordingly.
        await loadDashboardCardsFromStorage()
        ensureAIAssistantCardInSavedCards()
        updateDashboardCards(canShowOnboarding: storeOnboardingViewModel.canShowInDashboard && isEligibleForStoreSetup,
                             canShowBlaze: blazeCampaignDashboardViewModel.canShowInDashboard,
                             canShowGoogle: googleAdsDashboardCardViewModel.canShowOnDashboard,
                             canShowStock: isEligibleForStock,
                             canShowAIAssistant: isAIAssistantEligible,
                             hasOrders: hasOrders)

        await reloadCardsWithBackgroundUpdateSupportIfNeeded()

        await blazeLocalNotificationScheduler.scheduleNoCampaignReminder()
    }

    func handleCustomizationDismissal() {
        configureNewCardsNotice(hasOrders: hasOrders)
    }

    func hideWPComConnectionSuggestion() {
        userDefaults.set(true, forKey: .hideWPComConnectionOnDashboard)
    }

    func onConnectWPComCardAppear() {
        analytics.track(.pushNotificationsCardView)
    }

    func onConnectWPComCardTapped() {
        analytics.track(event: .DynamicDashboard.dashboardCardInteracted(type: .connectWPCom))
    }

    @MainActor
    func reloadAllData(forceCardsRefresh: Bool = false) async {
        isReloadingAllData = true
        refreshAIAssistantEligibility(for: stores.sessionManager.defaultSite, useCache: false)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                await self?.syncDashboardEssentialData()
            }
            if dashboardCards.isNotEmpty {
                group.addTask { [weak self] in
                    guard let self else { return }
                    await reloadCardsIfNeeded(showOnDashboardCards, forceRefresh: forceCardsRefresh)
                }
            }
            group.addTask { [weak self] in
                await self?.loadDashboardCardsFromStorage()
            }
        }
        isReloadingAllData = false
    }

    /// Triggers the `.dashboardTimezonesDiffer` track event whenever the device local timezone and the current site timezone are different from each other
    ///
    func trackStatsTimezone(localTimezone: TimeZone, siteGMTOffset: Double) {
        let localGMTOffsetInHours = Double(localTimezone.secondsFromGMT()) / 3600
        guard localGMTOffsetInHours != siteGMTOffset else {
            return
        }

        analytics.track(event: .Dashboard.dashboardTimezonesDiffers(localTimezone: localGMTOffsetInHours, storeTimezone: siteGMTOffset))
    }

    func saveJetpackBenefitBannerDismissedTime() {
        let dismissAction = AppSettingsAction.setJetpackBenefitsBannerLastDismissedTime(time: Date())
        stores.dispatch(dismissAction)
    }

    func maybeSyncAnnouncementsAfterWebViewDismissed() {
        // Sync announcements again only when the JITM modal has been dismissed to avoid showing duplicated modals.
        if modalJustInTimeMessageViewModel == nil {
            Task {
                await syncAnnouncements(for: siteID)
            }
        }
    }

    /// Handles the CTA tap for client-side promotional banners.
    /// Uses `UniversalLinkRouter` to first try handling the URL as a deep link,
    /// falling back to showing a web view if no deep link route matches.
    func handleClientSideBannerCTATapped() {
        let utmProvider = WooCommerceComUTMProvider(
            campaign: "client_side_woo_pos_tablet_promo",
            source: "my_store",
            content: "woo_pos_tablet_promo_run_on_tablets",
            siteID: siteID
        )
        guard let url = utmProvider.urlWithUtmParams(string: POSPromoOnPhonesCampaign.ctaURLString) else {
            return
        }
        clientSideBannerURLRouter.handle(url: url)
    }

    /// Binds the client-side banner web view sheet subject to the published property
    private func bindClientSideBannerWebViewSheet() {
        showWebViewSheetSubject
            .sink { [weak self] webViewSheetViewModel in
                self?.justInTimeMessagesWebViewModel = webViewSheetViewModel
            }
            .store(in: &subscriptions)
    }

    func showCustomizationScreen() {
        // The app should remove the notice once a user opens the Customize screen (whether they end up customizing or not).
        // To do so, we save the current dashboard cards once when opening Customize. The current cards will already have
        // been generated with the new cards included, so saving it ensures that the notice is hidden in subsequent checks.
        if showNewCardsNotice {
            saveDashboardCards(cards: dashboardCards)
            showNewCardsNotice = false
        }
        showingCustomization = true
    }

    func didCustomizeDashboardCards(_ cards: [DashboardCard]) {
        let activeCardTypes = cards
            .filter { $0.enabled }
            .map(\.type)
        analytics.track(event: .DynamicDashboard.editorSaveTapped(types: activeCardTypes))
        saveDashboardCards(cards: cards)
        dashboardCards = cards
    }

    func onPullToRefresh() async {
        /// Track `used_analytics` if stat cards are enabled.
        let hasStatsCards = availableCards.contains(where: { $0.type == .performance || $0.type == .topPerformers })
        if hasStatsCards {
            usageTracksEventEmitter.interacted()
        }

        analytics.track(.dashboardPulledToRefresh)
        await reloadAllData(forceCardsRefresh: true)
        showAnalyticsImportUpdateModeNoticeIfNeeded()
    }

    func showAnalyticsImportUpdateModeInfo() {
        userDefaults[.hasOpenedDashboardAnalyticsUpdateModeInfo] = true
        notice = nil
        showingAnalyticsImportUpdateModeInfo = true
    }

    func makeAnalyticsUpdateModeBottomSheetViewModel() -> AnalyticsUpdateModeBottomSheetViewModel {
        AnalyticsUpdateModeBottomSheetViewModel(siteID: siteID,
                                                selectedMode: analyticsImportUpdateMode,
                                                stores: stores,
                                                onModeUpdated: { [weak self] mode in
            self?.applyAnalyticsImportUpdateMode(mode)
        })
    }

    @MainActor
    func loadAnalyticsOrderDateType() async {
        guard showsRedesignedAnalyticsCards else { return }
        do {
            guard let type = try await loadAnalyticsSetting(analyticsSettings.loadOrderDateType) else { return }
            if type != analyticsOrderDateType {
                // The type changed outside the app, so cached stats were counted by the old type.
                DashboardAnalyticsSettingsUseCase.removePerformanceTimestamps(store: analyticsSettings.timestampStore)
            }
            analyticsOrderDateType = type
        } catch {
            DDLogWarn("Could not fetch analytics order date type: \(error)")
        }
    }

    @MainActor
    func loadAnalyticsImportUpdateMode() async {
        do {
            guard let mode = try await loadAnalyticsSetting(analyticsSettings.loadUpdateMode) else { return }
            applyAnalyticsImportUpdateMode(mode)
        } catch {
            DDLogWarn("Could not fetch analytics import update mode: \(error)")
        }
    }

    @MainActor
    func saveAnalyticsImportUpdateMode(_ mode: AnalyticsImportUpdateMode) async {
        guard mode != analyticsImportUpdateMode, !isSavingAnalyticsSettings else { return }
        await saveAnalyticsSetting(errorTitle: AnalyticsUpdateModeBottomSheet.updateErrorNotice, retry: { [weak self] in
            await self?.saveAnalyticsImportUpdateMode(mode)
        }, save: {
            try await analyticsSettings.updateUpdateMode(mode)
            applyAnalyticsImportUpdateMode(mode)
        })
    }

    @MainActor
    func saveAnalyticsOrderDateType(_ type: AnalyticsOrderDateType) async {
        guard type != analyticsOrderDateType, !isSavingAnalyticsSettings else { return }
        await saveAnalyticsSetting(errorTitle: PerformanceCardOrderTypeBottomSheet.Localization.updateError, retry: { [weak self] in
            await self?.saveAnalyticsOrderDateType(type)
        }, save: {
            try await analyticsSettings.updateOrderDateType(type)
            analyticsOrderDateType = type
        })
    }
}

// MARK: Dashboard card persistence
//
private extension DashboardViewModel {
    @MainActor
    func loadDashboardCardsFromStorage() async {
        hasViewRequestedCards = true
        let storageCards = await withCheckedContinuation { continuation in
            stores.dispatch(AppSettingsAction.loadDashboardCards(siteID: siteID, onCompletion: { cards in
                continuation.resume(returning: cards)
            }))
        }
        savedCards = storageCards ?? []
    }

    func saveDashboardCards(cards: [DashboardCard]) {
        stores.dispatch(AppSettingsAction.setDashboardCards(siteID: siteID, cards: cards))
        savedCards = cards
    }

    /// Adds the AI Assistant card to saved layout when missing and the site is eligible.
    /// Skips once the card is already present (enabled or not), so an explicit disable is respected.
    func ensureAIAssistantCardInSavedCards() {
        guard isAIAssistantEligible else { return }
        guard savedCards.isNotEmpty else { return }
        guard !savedCards.contains(where: { $0.type == .aiAssistant }) else { return }

        let aiAssistantCard = DashboardCard(type: .aiAssistant, availability: .show, enabled: true)
        var updatedSaved = savedCards
        updatedSaved.insert(aiAssistantCard, at: savedCards.startIndex)
        saveDashboardCards(cards: updatedSaved)
    }
}

// MARK: Reload cards

private extension DashboardViewModel {
    /// Sync essential data to construct the dashboard.
    ///
    /// Split into two phases to reduce the initial request burst and avoid
    /// rate limiting (429 errors) on self-hosted sites. Phase 1 handles data
    /// needed for the initial dashboard render; phase 2 handles card availability
    /// checks that only toggle visibility and can appear slightly later.
    ///
    @MainActor
    func syncDashboardEssentialData() async {
        // Phase 1: Data needed for initial dashboard render.
        // Local checks (no network) + hasOrders check (1 request).
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                await self?.updateJetpackBannerVisibilityFromAppSettings()
            }
            group.addTask { [weak self] in
                await self?.updateHasOrdersStatus()
            }
            group.addTask { [weak self] in
                await self?.updateSelfDrivenPushRegistrationStatus()
            }
        }

        // Phase 2: Card availability checks and announcements.
        // These toggle card visibility, load banners, and sync analytics card settings - not needed for initial render.
        // Deferred to reduce the concurrent request count in the initial burst.
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                await self?.loadAnalyticsImportUpdateMode()
            }
            group.addTask { [weak self] in
                await self?.loadAnalyticsOrderDateType()
            }
            group.addTask { [weak self] in
                guard let self else { return }
                await self.syncAnnouncements(for: self.siteID)
            }
            group.addTask { [weak self] in
                await self?.blazeCampaignDashboardViewModel.checkAvailability()
            }
            group.addTask { [weak self] in
                await self?.googleAdsDashboardCardViewModel.checkAvailability()
            }
        }
    }

    /// Reloads store onboarding tasks
    ///
    @MainActor
    func reloadStoreOnboardingTasks() async {
        await storeOnboardingViewModel.reloadTasks()
    }

    /// Reloads Blaze dashboard campaign view
    ///
    @MainActor
    func reloadBlazeCampaignView() async {
        await blazeCampaignDashboardViewModel.reload()
    }

    /// Checks for announcements to show on the dashboard.
    /// For Jetpack-connected stores, attempts to load server-side JITMs.
    /// For non-Jetpack stores, attempts to load client-side banners.
    ///
    @MainActor
    func syncAnnouncements(for siteID: Int64) async {
        let site = stores.sessionManager.defaultSite
        let connectionType = SiteConnectionType(site: site)

        // For placeholder sites, always observe for updates since Jetpack status
        // may not be confirmed yet (see restoreWordPressSite flow).
        let isPlaceholderSite = site?.siteID == Networking.WooConstants.placeholderSiteID

        switch connectionType {
        case .fullJetpack, .jetpackConnectionPackage:
            await syncJustInTimeMessages(for: siteID)
        case .nonJetpack:
            if isPlaceholderSite {
                // Wait for site update to confirm Jetpack status
                observeSiteForClientSideBanner(skipFirst: true)
            } else if let site, let clientBannerVM = await clientSideBannerProvider.loadBanner(for: site) {
                announcementViewModel = clientBannerVM
                modalJustInTimeMessageViewModel = nil
            }
        case .unknown:
            observeSiteForClientSideBanner(skipFirst: false)
            await syncJustInTimeMessages(for: siteID)
        }
    }

    /// Observes the site publisher to load client-side banners when the site becomes non-Jetpack.
    /// - Parameter skipFirst: If true, skips the first emission (used when current site data may be incomplete).
    private func observeSiteForClientSideBanner(skipFirst: Bool = false) {
        clientSideBannerObservationCancellable?.cancel()

        var publisher = stores.sessionManager.defaultSitePublisher
            .compactMap { $0 }
            .eraseToAnyPublisher()

        if skipFirst {
            publisher = publisher
                .dropFirst()
                .eraseToAnyPublisher()
        }

        clientSideBannerObservationCancellable = publisher
            .first(where: { site in
                SiteConnectionType(site: site) == .nonJetpack
            })
            .sink { [weak self] site in
                guard let self else { return }
                Task { @MainActor in
                    if let clientBannerVM = await self.clientSideBannerProvider.loadBanner(for: site) {
                        self.announcementViewModel = clientBannerVM
                        self.modalJustInTimeMessageViewModel = nil
                    }
                }
            }
    }

    func observeDashboardCardsAndReload() {
        $dashboardCards
            .filter({ $0.isNotEmpty })
            .removeDuplicates()
            .sink(receiveValue: { [weak self] cards in
                guard let self else { return }

                let newlyEnabledCards = {
                    let previouslyEnabledCards = Set(
                        self.previousDashboardCards
                            .filter { $0.enabled }
                    )
                    let currentlyEnabledCards = Set(
                        cards
                            .filter { $0.enabled }
                    )
                    return Array(currentlyEnabledCards.subtracting(previouslyEnabledCards))
                }()

                previousDashboardCards = cards

                // Background launches (BGAppRefresh, silent push) build this view model with no view;
                // reloading here emits dashboard events that Looker counts as user activity.
                guard newlyEnabledCards.isNotEmpty,
                      hasViewRequestedCards || application.applicationState != .background else {
                    return
                }
                Task { @MainActor in
                    await self.reloadCardsIfNeeded(newlyEnabledCards)
                }
            })
            .store(in: &subscriptions)

        $dashboardCards.combineLatest($isInAppFeedbackCardVisible, $shouldSuggestWPComConnection)
            .combineLatest($showNewCardsNotice, $hasOrders, $isReloadingAllData)
            .sink { [weak self] combinedResult in
                guard let self else { return }
                let ((cards, showFeedbackCard, suggestWPComConnection),
                     showNewCardsNotice,
                     hasOrders,
                     isReloading) = combinedResult
                let cardsToShow: [DashboardCard] = {
                    var allCards = cards.filter { $0.availability == .show && $0.enabled }

                    // Append feedback card after the first card
                    let feedbackCard = DashboardCard.inAppFeedBackCard
                    if allCards.isEmpty, showFeedbackCard {
                        allCards.append(feedbackCard)
                    } else if showFeedbackCard {
                        allCards.insert(feedbackCard, at: 1)
                    }

                    if showNewCardsNotice && !isReloading {
                        allCards.append(DashboardCard.newCardsNoticeCard)
                    }

                    if !hasOrders && !isReloading {
                        allCards.append(DashboardCard.shareStoreCard)
                    }

                    /// Insert card for connecting WPCom at the top if needed
                    if suggestWPComConnection {
                        allCards.insert(DashboardCard.connectWPCom, at: 0)
                    }

                    return allCards
                }()
                showOnDashboardCards = cardsToShow
                var firstColumn = [DashboardCard]()
                var secondColumn = [DashboardCard]()
                for (index, value) in cardsToShow.enumerated() {
                    if index % 2 == 0 {
                        firstColumn.append(value)
                    } else {
                        secondColumn.append(value)
                    }
                }
                showOnDashboardFirstColumn = firstColumn
                showOnDashboardSecondColumn = secondColumn
            }
            .store(in: &subscriptions)
    }

    @MainActor
    func reloadCardsIfNeeded(_ cards: [DashboardCard], forceRefresh: Bool = false) async {
        await withTaskGroup(of: Void.self) { group in
            cards.forEach { card in
                switch card.type {
                case .onboarding:
                    group.addTask { [weak self] in
                        await self?.reloadStoreOnboardingTasks()
                    }
                case .performance:
                    group.addTask { [weak self] in
                        await self?.storePerformanceViewModel.reloadDataIfNeeded(forceRefresh: forceRefresh)
                    }
                case .topPerformers:
                    group.addTask { [weak self] in
                        await self?.topPerformersViewModel.reloadDataIfNeeded(forceRefresh: forceRefresh)
                    }
                case .blaze:
                    group.addTask { [weak self] in
                        await self?.reloadBlazeCampaignView()
                    }
                case .inbox:
                    group.addTask { [weak self] in
                        await self?.inboxViewModel.reloadData()
                    }
                case .coupons:
                    group.addTask { [weak self] in
                        await self?.mostActiveCouponsViewModel.reloadData()
                    }
                case .stock:
                    group.addTask { [weak self] in
                        await self?.productStockCardViewModel.reloadDataIfNeeded(forceRefresh: forceRefresh)
                    }
                case .reviews:
                    group.addTask { [weak self] in
                        await self?.reviewsViewModel.reloadData()
                    }
                case .lastOrders:
                    group.addTask { [weak self] in
                        await self?.lastOrdersCardViewModel.reloadData()
                    }
                case .googleAds:
                    group.addTask { [weak self] in
                        await self?.googleAdsDashboardCardViewModel.reloadCard()
                    }
                case .inAppFeedback, .newCardsNotice, .shareStore, .connectWPCom, .aiAssistant:
                    break // do nothing
                }
            }
        }
    }

    /// Reload supported card data if needed, but only if we are not already loading data.
    ///
    func reloadCardsWithBackgroundUpdateSupportIfNeeded() async {
        guard !isReloadingAllData else {
            return
        }

        var cardsSupportingRefreshOnAppearance = Set(DashboardTimestampStore.Card.allCases.map { $0.dashboardCard } )
        cardsSupportingRefreshOnAppearance.insert(.stock)
        let supportedVisibleCards = showOnDashboardCards.filter { cardsSupportingRefreshOnAppearance.contains($0.type) }

        await reloadCardsIfNeeded(supportedVisibleCards)
    }
}

// MARK: Private helpers
private extension DashboardViewModel {
    func observeValuesForDashboardCards() {
        let canShowOnboarding = storeOnboardingViewModel.$canShowInDashboard
            .combineLatest($isEligibleForStoreSetup)
            .map { $0 && $1 }

        canShowOnboarding
            .combineLatest(blazeCampaignDashboardViewModel.$canShowInDashboard,
                           $isEligibleForStock)
            .combineLatest(googleAdsDashboardCardViewModel.$canShowOnDashboard,
                           $hasOrders)
            .combineLatest($isAIAssistantEligible)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] combinedResult in
                guard let self else { return }
                let (((canShowOnboarding, canShowBlaze, canShowStock),
                      canShowGoogle,
                      hasOrders),
                     isAIAssistantEligible) = combinedResult
                updateDashboardCards(canShowOnboarding: canShowOnboarding,
                                     canShowBlaze: canShowBlaze,
                                     canShowGoogle: canShowGoogle,
                                     canShowStock: canShowStock,
                                     canShowAIAssistant: isAIAssistantEligible,
                                     hasOrders: hasOrders)
            }
            .store(in: &subscriptions)
    }

    func observeWPCOMSiteSuspendedState() {
        userDefaults.publisher(for: \.wpcomSiteSuspended)
            .map { !$0 }
            .assign(to: &$isSiteEligibleToInstallJetpack)
    }

    func observeSelfDrivenPushTokenPersistence() {
        pushNotesManager.siteIDsRegisteredForWooPNsPublisher
            .combineLatest(userDefaults.publisher(for: \.hideWPComConnectionOnDashboard),
                           stores.sessionManager.defaultSitePublisher)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                guard let self else { return }
                Task {
                    await self.updateSelfDrivenPushRegistrationStatus()
                }
            }
            .store(in: &subscriptions)
    }

    /// Checks for Just In Time Messages and prepares the announcement if needed.
    ///
    @MainActor
    func syncJustInTimeMessages(for siteID: Int64) async {
        let viewModel = try? await justInTimeMessagesManager.loadMessage(for: .dashboard, siteID: siteID)
        viewModel?.$showWebViewSheet.assign(to: &self.$justInTimeMessagesWebViewModel)
        switch viewModel?.template {
        case .some(.banner):
            announcementViewModel = viewModel
        case .some(.modal):
            modalJustInTimeMessageViewModel = viewModel
        default:
            announcementViewModel = nil
            modalJustInTimeMessageViewModel = nil
        }
    }

    func observeStockEligibility() {
        stores.site
            .removeDuplicates()
            .map { $0 != nil }
            .assign(to: &$isEligibleForStock)
    }

    func observeStoreSetupEligibility() {
        stores.site
            .removeDuplicates()
            .map { $0 != nil }
            .assign(to: &$isEligibleForStoreSetup)
    }

    func configureOrdersResultController() {
        func refreshHasOrders() {
            /// Upon logging out, `CoreDataManager` clears the storage triggering data change.
            /// Checking the authentication state helps avoiding reloading data
            /// in the unauthenticated state.
            guard stores.isAuthenticated else {
                return
            }

            guard ordersResultsController.fetchedObjects.isEmpty else {
                hasOrders = true
                return
            }

            Task { @MainActor [weak self] in
                await self?.updateHasOrdersStatus()
            }
        }

        ordersResultsController.onDidChangeContent = {
            refreshHasOrders()
        }
        ordersResultsController.onDidResetContent = {
            refreshHasOrders()
        }

        do {
            try ordersResultsController.performFetch()
            refreshHasOrders()
        } catch {
            ServiceLocator.crashLogging.logError(error)
        }
    }

    func setupDashboardCards() {
        let showCustomizationScreen: (() -> Void) = { [weak self] in
            self?.showCustomizationScreen()
        }
        storeOnboardingViewModel.onDismiss = showCustomizationScreen
        blazeCampaignDashboardViewModel.onDismiss = showCustomizationScreen
        storePerformanceViewModel.onDismiss = showCustomizationScreen
        topPerformersViewModel.onDismiss = showCustomizationScreen
        inboxViewModel.onDismiss = showCustomizationScreen
        reviewsViewModel.onDismiss = showCustomizationScreen
        mostActiveCouponsViewModel.onDismiss = showCustomizationScreen
        productStockCardViewModel.onDismiss = showCustomizationScreen
        lastOrdersCardViewModel.onDismiss = showCustomizationScreen
        googleAdsDashboardCardViewModel.onDismiss = showCustomizationScreen
    }

    func seedAnalyticsImportUpdateModeFromCache() {
        guard let cached = AnalyticsImportUpdateMode.cachedValue(siteID: siteID, storageManager: storageManager) else {
            return
        }
        applyAnalyticsImportUpdateMode(cached)
    }

    /// Returns nil when a save ended or is running meanwhile, so a stale answer can't overwrite it.
    @MainActor
    func loadAnalyticsSetting<Value>(_ load: () async throws -> Value) async throws -> Value? {
        let saveCount = analyticsSettingsSaveCount
        let value = try await load()
        guard saveCount == analyticsSettingsSaveCount, !isSavingAnalyticsSettings else { return nil }
        return value
    }

    @MainActor
    func saveAnalyticsSetting(errorTitle: String, retry: @escaping @MainActor () async -> Void, save: () async throws -> Void) async {
        isSavingAnalyticsSettings = true
        defer {
            isSavingAnalyticsSettings = false
            analyticsSettingsSaveCount += 1
        }
        do {
            try await save()
        } catch {
            DDLogError("⛔️ Error saving analytics setting: \(error)")
            ServiceLocator.crashLogging.logError(error)
            notice = Notice(title: errorTitle, feedbackType: .error, actionTitle: Localization.retry, actionHandler: {
                Task { @MainActor in await retry() }
            })
        }
    }

    func applyAnalyticsImportUpdateMode(_ mode: AnalyticsImportUpdateMode) {
        analyticsImportUpdateMode = mode
        storePerformanceViewModel.setAnalyticsImportUpdateMode(mode)
        topPerformersViewModel.setAnalyticsImportUpdateMode(mode)
    }

    func showAnalyticsImportUpdateModeNoticeIfNeeded() {
        let hasVisibleStatsCard = showOnDashboardCards.contains { $0.type == .performance || $0.type == .topPerformers }
        guard analyticsImportUpdateMode == .scheduled,
              hasVisibleStatsCard,
              userDefaults[.hasOpenedDashboardAnalyticsUpdateModeInfo] as? Bool != true else {
            return
        }

        notice = Notice(
            message: Localization.analyticsImportUpdateModeNoticeTitle,
            feedbackType: .warning,
            actionTitle: Localization.learnMore,
            actionHandler: { [weak self] in
                Task { @MainActor in
                    self?.showAnalyticsImportUpdateModeInfo()
                }
            }
        )
    }

    func generateDefaultCards(canShowOnboarding: Bool,
                              canShowBlaze: Bool,
                              canShowGoogle: Bool,
                              canShowAnalytics: Bool,
                              canShowLastOrders: Bool,
                              canShowStock: Bool,
                              canShowAIAssistant: Bool) -> [DashboardCard] {
        var cards = [DashboardCard]()

        cards.append(DashboardCard(type: .aiAssistant,
                                   availability: canShowAIAssistant ? .show : .hide,
                                   enabled: canShowAIAssistant))

        // Onboarding card.
        // When not available, Onboarding card needs to be hidden from Dashboard and Customize
        cards.append(DashboardCard(type: .onboarding,
                                   availability: canShowOnboarding ? .show : .hide,
                                   enabled: canShowOnboarding))

        // Performance and Top Performance cards (also known as Analytics cards).
        // When not available, Analytics cards need to be hidden from Dashboard, but appear on Customize as "Unavailable"
        cards.append(DashboardCard(type: .performance,
                                   availability: canShowAnalytics ? .show : .unavailable,
                                   enabled: canShowAnalytics))

        cards.append(DashboardCard(type: .topPerformers,
                                   availability: canShowAnalytics ? .show : .unavailable,
                                   enabled: canShowAnalytics))

        // Blaze card.
        // When not available, Blaze card needs to be hidden from Dashboard and Customize
        cards.append(DashboardCard(type: .blaze,
                                   availability: canShowBlaze ? .show : .hide,
                                   enabled: canShowBlaze))

        cards.append(DashboardCard(type: .inbox,
                                   availability: .show,
                                   enabled: false))
        cards.append(DashboardCard(type: .reviews, availability: .show, enabled: false))
        cards.append(DashboardCard(type: .coupons, availability: .show, enabled: false))

        cards.append(
            DashboardCard(
                type: .stock,
                availability: canShowStock ? .show : .hide,
                enabled: false
            )
        )

        // When not available, Last orders cards need to be hidden from Dashboard, but appear on Customize as "Unavailable"
        cards.append(DashboardCard(type: .lastOrders,
                                   availability: canShowLastOrders ? .show : .unavailable,
                                   enabled: false))

        cards.append(DashboardCard(type: .googleAds,
                                   availability: canShowGoogle ? .show : .hide,
                                   enabled: canShowGoogle))

        return cards
    }

    func updateDashboardCards(canShowOnboarding: Bool,
                              canShowBlaze: Bool,
                              canShowGoogle: Bool,
                              canShowStock: Bool,
                              canShowAIAssistant: Bool,
                              hasOrders: Bool) {

        let canShowAnalytics = hasOrders
        let canShowLastOrders = hasOrders

        // First, generate latest cards state based on current canShow states
        let initialCards = generateDefaultCards(canShowOnboarding: canShowOnboarding,
                                                canShowBlaze: canShowBlaze,
                                                canShowGoogle: canShowGoogle,
                                                canShowAnalytics: canShowAnalytics,
                                                canShowLastOrders: canShowLastOrders,
                                                canShowStock: canShowStock,
                                                canShowAIAssistant: canShowAIAssistant)

        // Next, get saved cards and preserve existing enabled state for all available cards.
        // This is needed because even if a user already disabled an available card and saved it, in `initialCards`
        // the same card might be set to be enabled. To respect user's setting, we need to check the saved state and re-apply it.
        let updatedCards = initialCards.map { initialCard in
            if let savedCard = savedCards.first(where: { $0.type == initialCard.type }),
               savedCard.availability == .show && initialCard.availability == .show {
                return initialCard.copy(enabled: savedCard.enabled)
            } else {
                return initialCard
            }
        }

        /// If no saved cards are found, display the default cards.
        if savedCards.isEmpty {
            dashboardCards = updatedCards
        } else {

            // Reorder dashboardCards based on original ordering in savedCards
            let reorderedCards = savedCards.compactMap { savedCard in
                updatedCards.first(where: { $0.type == savedCard.type })
            }

            // Get any remaining available cards and disable them.
            let remainingCards = Set(updatedCards).subtracting(savedCards)
                .filter { card in
                    card.availability == .show &&
                    !savedCards.contains(where: { $0.type == card.type })
                }
                .map { $0.copy(enabled: false) }

            // Append the remaining cards to the end of the list
            dashboardCards = reorderedCards + remainingCards
        }

        configureNewCardsNotice(hasOrders: hasOrders)
    }

    /// Determines whether to show the notice that new cards are available and can be found in the Customize screen.
    /// - Parameter hasOrders: A Boolean indicating whether the site has orders. If the site has no orders,
    ///   the app will display the "Share Your Store" card, and the notice should remain hidden.
    func configureNewCardsNotice(hasOrders: Bool) {
        guard hasOrders else {
            return
        }

        let savedCardTypes = Set(savedCards.map { $0.type })
        let savedCardContainsAllNewCards = Constants.m2CardSet.isSubset(of: savedCardTypes)

        if savedCardContainsAllNewCards {
            showNewCardsNotice = false
        } else {
            showNewCardsNotice = true
        }
    }

    @MainActor
    func updateHasOrdersStatus() async {
        do {
            hasOrders = try await loadHasOrdersStatus()
        } catch {
            DDLogError("⛔️ Dashboard (Share Your Store) — Error checking if site has orders: \(error)")
        }
    }

    @MainActor
    func loadHasOrdersStatus() async throws -> Bool {
        return try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(OrderAction.checkIfStoreHasOrders(siteID: self.siteID, onCompletion: { result in
                switch result {
                case .success(let hasOrders):
                    continuation.resume(returning: hasOrders)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }))
        }
    }

    @MainActor
    func loadJetpackBannerVisibilityFromAppSettings() async -> Bool {
        await withCheckedContinuation { continuation in
            stores.dispatch(AppSettingsAction.loadJetpackBenefitsBannerVisibility(currentTime: Date(),
                                                                               calendar: .current) {  isVisibleFromAppSettings in
                continuation.resume(returning: isVisibleFromAppSettings)
            })
        }
    }

    @MainActor
    func updateJetpackBannerVisibilityFromAppSettings() async {
        jetpackBannerVisibleFromAppSettings = await loadJetpackBannerVisibilityFromAppSettings()
    }

    func updateSelfDrivenPushRegistrationStatus() async {
        let registeredSiteIDs = pushNotesManager.siteIDsRegisteredForWooPNs
        isSelfDrivenPushNotificationRegistered = registeredSiteIDs.contains(siteID)
        dismissedWPComConnectionSuggestion = userDefaults.hideWPComConnectionOnDashboard

        guard let defaultSite = stores.sessionManager.defaultSite,
              defaultSite.siteID == siteID else {
            shouldSuggestWPComConnection = false
            return
        }

        let isEligibleForSelfDrivenPN = await pushNotificationEligibilityChecker.checkEligibility()
        shouldSuggestWPComConnection = pushNotesManager.hasStoredSiteIDsRegisteredForWooPNs &&
            registeredSiteIDs.contains(siteID) == false &&
            (stores.isAuthenticatedWithoutWPCom || defaultSite.isJetpackCPConnected) &&
            !dismissedWPComConnectionSuggestion &&
            isEligibleForSelfDrivenPN
    }
}

// MARK: InAppFeedback card
//
private extension DashboardViewModel {
    /// Updates the card visibility state stored in `isInAppFeedbackCardVisible` by updating the app last feedback date.
    ///
    func onInAppFeedbackCardAction() {
        let action = AppSettingsAction.updateFeedbackStatus(type: .general, status: .given(Date())) { [weak self] result in
            guard let self else {
                return
            }

            if let error = result.failure {
                ServiceLocator.crashLogging.logError(error)
            }

            self.refreshIsInAppFeedbackCardVisibleValue()
        }
        stores.dispatch(action)
    }

    /// Calculates and updates the value of `isInAppFeedbackCardVisible`.
    func refreshIsInAppFeedbackCardVisibleValue() {
        let action = AppSettingsAction.loadFeedbackVisibility(type: .general) { [weak self] result in
            guard let self else {
                return
            }

            switch result {
            case .success(let shouldBeVisible):
                self.sendIsInAppFeedbackCardVisibleValueAndTrackIfNeeded(shouldBeVisible)
            case .failure(let error):
                ServiceLocator.crashLogging.logError(error)
                // We'll just send a `false` value. I think this is the safer bet.
                self.sendIsInAppFeedbackCardVisibleValueAndTrackIfNeeded(false)
            }
        }
        stores.dispatch(action)
    }

    /// Updates the value of `isInAppFeedbackCardVisible` and tracks a "shown" event
    /// if the value changed from `false` to `true`.
    func sendIsInAppFeedbackCardVisibleValueAndTrackIfNeeded(_ newValue: Bool) {
        let trackEvent = isInAppFeedbackCardVisible == false && newValue == true

        isInAppFeedbackCardVisible = newValue
        if trackEvent {
            analytics.track(event: .appFeedbackPrompt(action: .shown))
        }
    }
}

// MARK: - Tap to Pay awareness moment presentation

private extension DashboardViewModel {
    func configureTapToPayAwarnessMomentPresentation() {
        Task { @MainActor [weak self] in
            guard let self else { return }

            if await tapToPayAwarenessMomentDeterminer.shouldPresent() {
                showingTapToPayAwarenessMoment = true
                tapToPayAwarenessMomentDeterminer.setPresented()
            }
        }
    }
}

// MARK: - Constants
//
private extension DashboardViewModel {
    enum Constants: Sendable {
        static let topEarnerStatsLimit: Int = 5
        static let dashboardScreenName = "my_store"
        static let orderPageNumber = 1
        static let orderPageSize = 1

        static let m2CardSet: Set<DashboardCard.CardType> = [.inbox, .reviews, .coupons, .stock, .lastOrders]
    }

    enum Localization {
        static let analyticsImportUpdateModeNoticeTitle = NSLocalizedString(
            "dashboardViewModel.analyticsImportUpdateModeNotice.title",
            value: "Stats may be up to 12 hours delayed.",
            comment: "Notice shown on dashboard pull-to-refresh when analytics updates are scheduled every 12 hours."
        )
        static let learnMore = NSLocalizedString(
            "dashboardViewModel.analyticsImportUpdateModeNotice.learnMore",
            value: "Learn more",
            comment: "Action title on the dashboard notice about scheduled analytics updates."
        )
        static let retry = NSLocalizedString(
            "dashboardViewModel.analyticsSettings.retry",
            value: "Retry",
            comment: "Action title on the dashboard notice shown when saving an analytics setting fails."
        )
    }
}

extension UserDefaults {
    @objc dynamic var hideWPComConnectionOnDashboard: Bool {
        bool(forKey: Key.hideWPComConnectionOnDashboard.rawValue)
    }
}
