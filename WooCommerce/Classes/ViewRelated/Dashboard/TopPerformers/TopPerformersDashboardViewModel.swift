import Combine
import Foundation
import WooFoundation
import Yosemite
import protocol Storage.StorageManagerType
import enum Networking.DotcomError
import enum Networking.NetworkError

/// View model for `TopPerformersDashboardView`
///
@MainActor
final class TopPerformersDashboardViewModel: ObservableObject {

    // Set externally to trigger callback upon hiding the Top Performers card.
    var onDismiss: (() -> Void)?

    @Published private(set) var timeRange = StatsTimeRangeV4.today
    @Published private(set) var syncingData = false
    @Published var selectedItem: TopEarnerStatsItem?
    @Published private(set) var syncingError: Error?
    @Published private(set) var analyticsEnabled = true
    @Published private(set) var analyticsImportUpdateMode: AnalyticsImportUpdateMode?

    let siteID: Int64
    let siteTimezone: TimeZone
    private let stores: StoresManager
    private let storageManager: StorageManagerType
    private let currencyFormatter: CurrencyFormatter
    private let currencySettings: CurrencySettings
    private let usageTracksEventEmitter: StoreStatsUsageTracksEventEmitter
    private let analytics: Analytics
    private let timestampStore: UserDefaults
    private let itemLimit: Int

    private var resultsController: ResultsController<StorageTopEarnerStats>?

    // Map of product IDs and their listeners
    private var entityListeners: [Int64: EntityListener<Product>] = [:]

    private var hasProductChanges = PassthroughSubject<Void, Never>()

    private var currentDate: Date {
        Date()
    }

    lazy var periodViewModel = TopPerformersPeriodViewModel(state: .loading(cached: [])) { [weak self] topPerformersItem in
        guard let self else { return }

        trackInteraction()
        if timeRange.isCustomTimeRange {
            trackCustomRangeEvent(.DashboardCustomRange.interacted())
        }
        selectedItem = topPerformersItem
    }

    private var topEarnerStats: TopEarnerStats? {
        resultsController?.fetchedObjects.first
    }

    /// Returns the last updated timestamp for the current time range.
    ///
    var lastUpdatedTimestamp: String {
        guard let timestamp = DashboardTimestampStore.loadTimestamp(for: .topPerformers, at: timeRange.timestampRange, store: timestampStore) else {
            return ""
        }

        let formatter = timestamp.isSameDay(as: .now) ? DateFormatter.timeFormatter : DateFormatter.dateAndTimeFormatter
        return formatter.string(from: timestamp)
    }


    private var latestLoadID = UUID()
    private let syncingDidFinishPublisher = PassthroughSubject<(error: Error?,
                                                                timeRange: StatsTimeRangeV4,
                                                                waitingTracker: WaitingTimeTracker), Never>()
    private var subscriptions = Set<AnyCancellable>()

    init(siteID: Int64,
         siteTimezone: TimeZone = .siteTimezone,
         stores: StoresManager = ServiceLocator.stores,
         storageManager: StorageManagerType = ServiceLocator.storageManager,
         currencyFormatter: CurrencyFormatter = CurrencyFormatter(currencySettings: ServiceLocator.currencySettings),
         currencySettings: CurrencySettings = ServiceLocator.currencySettings,
         usageTracksEventEmitter: StoreStatsUsageTracksEventEmitter,
         itemLimit: Int,
         analytics: Analytics = ServiceLocator.analytics,
         sharedTimeRange: StatsTimeRangeV4? = nil,
         timestampStore: UserDefaults = .standard) {
        self.siteID = siteID
        self.stores = stores
        self.siteTimezone = siteTimezone
        self.storageManager = storageManager
        self.currencyFormatter = currencyFormatter
        self.currencySettings = currencySettings
        self.analytics = analytics
        self.usageTracksEventEmitter = usageTracksEventEmitter
        self.timestampStore = timestampStore
        self.itemLimit = itemLimit

        observeSyncingCompletion()
        observeProductChanges()

        if let sharedTimeRange {
            timeRange = sharedTimeRange
            updateResultsController()
        } else {
            Task { @MainActor in
                self.timeRange = await loadLastTimeRange() ?? .today
                updateResultsController()
            }
        }
    }

    func didSelectTimeRange(_ newTimeRange: StatsTimeRangeV4) {
        guard timeRange != newTimeRange else { return }
        saveLastTimeRange(newTimeRange)
        didChangeSharedTimeRange(newTimeRange)

        Task { [weak self] in
            await self?.reloadDataIfNeeded()
        }
    }

    /// Follows My store's range without saving or loading it; My store reloads the card when it shows.
    func didChangeSharedTimeRange(_ newTimeRange: StatsTimeRangeV4) {
        guard timeRange != newTimeRange else { return }
        timeRange = newTimeRange
        // A range set from the other card must clear this state, since it hides this card's range picker.
        analyticsEnabled = true
        updateResultsController()
    }

    /// Reloads the card data if significantly time has passed.
    /// Set `forceRefresh` to `true` to always sync data, useful for pull to refresh scenarios.
    @MainActor
    func reloadDataIfNeeded(forceRefresh: Bool = false) async {
        let loadID = UUID()
        latestLoadID = loadID
        let timeRange = self.timeRange

        // Preemptively show any cached content
        // Stop if data is relatively new
        if !forceRefresh && DashboardTimestampStore.isTimestampFresh(for: .topPerformers, at: timeRange.timestampRange, store: timestampStore) {
            // A load still running for a previous range no longer owns the state, so end its loading here.
            syncingData = false
            // Clear any error left by a previous range so switching ranges recovers from it.
            syncingError = nil
            return updateUIInLoadedState()
        }

        syncingData = true
        syncingError = nil
        updateUIInLoadingState()
        let waitingTracker = WaitingTimeTracker(trackScenario: .dashboardTopPerformers)
        analytics.track(event: .DynamicDashboard.cardLoadingStarted(type: .topPerformers))
        var syncError: Error?
        do {
            let useCase = TopPerformersCardDataSyncUseCase(siteID: siteID,
                                                           siteTimezone: siteTimezone,
                                                           timeRange: timeRange,
                                                           quantity: itemLimit,
                                                           stores: stores,
                                                           timestampStore: timestampStore)
            try await useCase.sync()
        } catch {
            syncError = error
            DDLogError("⛔️ Dashboard (Top Performers) — Error synchronizing top earner stats: \(error)")
        }

        // A newer load owns the card state; this one only reports that it ended.
        guard loadID == latestLoadID else {
            return syncingDidFinishPublisher.send((error: syncError, timeRange: timeRange, waitingTracker: waitingTracker))
        }
        switch syncError {
        case DotcomError.noRestRoute?, NetworkError.notFound?:
            analyticsEnabled = false
        default:
            analyticsEnabled = true
        }
        syncingError = syncError
        syncingDidFinishPublisher.send((error: syncError, timeRange: timeRange, waitingTracker: waitingTracker))
        syncingData = false
        updateUIInLoadedState()
    }

    func dismissTopPerformers() {
        analytics.track(event: .DynamicDashboard.hideCardTapped(type: .topPerformers))
        onDismiss?()
    }

    /// Adds necessary tracking for the interaction
    func trackInteraction() {
        analytics.track(event: .DynamicDashboard.dashboardCardInteracted(type: .topPerformers))
        usageTracksEventEmitter.interacted()
    }

    /// To be triggered from the UI for custom range related events
    func trackCustomRangeEvent(_ event: WooAnalyticsEvent) {
        analytics.track(event: event)
    }

    func onViewAppear() {
        /// tracks `used_analytics`
        usageTracksEventEmitter.interacted()
    }

    func trackAnalyticsImportUpdateModeInfoTapped() {
        trackInteraction()
    }

    func setAnalyticsImportUpdateMode(_ mode: AnalyticsImportUpdateMode) {
        analyticsImportUpdateMode = mode
    }
}

// MARK: - Data for `TopPerformersDashboardView`
//
extension TopPerformersDashboardViewModel {
    var timeRangeText: String {
        guard let timeRangeViewModel = StatsTimeRangeBarViewModel(timeRange: timeRange, timezone: siteTimezone) else {
            return ""
        }
        return timeRangeViewModel.timeRangeText
    }

    var startDateForCustomRange: Date {
        if case let .custom(startDate, _) = timeRange {
            return startDate
        }
        return Date(timeInterval: -Constants.thirtyDaysInSeconds, since: endDateForCustomRange) // 30 days before end date
    }

    var endDateForCustomRange: Date {
        if case let .custom(_, endDate) = timeRange {
            return endDate
        }
        return Date()
    }

    var buttonTitleForCustomRange: String? {
        if case .custom = timeRange {
            return nil
        }
        return Localization.addCustomRange
    }

    var shouldShowScheduledAnalyticsImportInfo: Bool {
        analyticsImportUpdateMode == .scheduled
    }

    var shouldShowAnalyticsImportUpdateModeInfoButton: Bool {
        analyticsImportUpdateMode != nil
    }
}

// MARK: - Private helpers
//
private extension TopPerformersDashboardViewModel {
    func observeSyncingCompletion() {
        syncingDidFinishPublisher
            .receive(on: DispatchQueue.global(qos: .background))
            .sink { [weak self] result in
                guard let self else { return }
                if let error = result.error {
                    analytics.track(event: .DynamicDashboard.cardLoadingFailed(type: .topPerformers, error: error))
                } else {
                    analytics.track(event: .Dashboard.dashboardTopPerformersLoaded(timeRange: result.timeRange))
                    analytics.track(event: .DynamicDashboard.cardLoadingCompleted(type: .topPerformers))
                }
                analytics.track(event: result.waitingTracker.end())
            }
            .store(in: &subscriptions)
    }

    func observeProductChanges() {
        hasProductChanges
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] in
                Task {
                    await self?.reloadDataIfNeeded(forceRefresh: true)
                }
            }
            .store(in: &subscriptions)
    }

    func observeProducts(for items: [TopEarnerStatsItem]) {
        let ids = items.map { $0.productID }
        entityListeners = entityListeners.filter { ids.contains($0.key) }
        for item in items {
            if entityListeners[item.productID] == nil {
                let listener = createProductEntityListener(for: item)
                entityListeners[item.productID] = listener
            }
        }
    }

    func createProductEntityListener(for item: TopEarnerStatsItem) -> EntityListener<Product> {
        /// Mock product item out of details from top stat item
        var product = Product(
            siteID: siteID,
            productID: item.productID,
            name: item.productName ?? "",
            images: [ProductImage(
                imageID: -1,
                dateCreated: Date(),
                dateModified: nil,
                src: item.imageUrl ?? "",
                name: nil,
                alt: nil)
            ]
        )
        let entityListener = EntityListener(storageManager: ServiceLocator.storageManager, readOnlyEntity: product)
        entityListener.onUpsert = { [weak self] updatedProduct in
            // reload stats if there are changes to product
            guard let self,
                  updatedProduct.name != product.name ||
                    updatedProduct.imageURL != product.imageURL else {
                return
            }
            product = updatedProduct
            hasProductChanges.send(())
        }
        return entityListener
    }

    @MainActor
    func loadLastTimeRange() async -> StatsTimeRangeV4? {
        await withCheckedContinuation { continuation in
            let action = AppSettingsAction.loadLastSelectedTopPerformersTimeRange(siteID: siteID) { timeRange in
                continuation.resume(returning: timeRange)
            }
            stores.dispatch(action)
        }
    }

    func saveLastTimeRange(_ timeRange: StatsTimeRangeV4) {
        let action = AppSettingsAction.setLastSelectedTopPerformersTimeRange(siteID: siteID, timeRange: timeRange)
        stores.dispatch(action)

        // Assume we don't have a timestamp for a new custom range since we don't support saving multiple custom ranges timestamps.
        if timeRange.timestampRange == .custom {
            DashboardTimestampStore.removeTimestamp(for: .topPerformers, at: .custom, store: timestampStore)
        }
    }

    func updateResultsController() {
        let resultsController = createResultsController(timeRange: timeRange)
        self.resultsController = resultsController
        resultsController.onDidChangeContent = { [weak self] in
            self?.updateUIInLoadedState()
        }
        resultsController.onDidResetContent = { [weak self] in
            self?.updateUIInLoadedState()
        }

        do {
            try resultsController.performFetch()
        } catch {
            ServiceLocator.crashLogging.logError(error)
        }
    }

    /// Storage can hold more items than the card asks for, from an earlier, larger request.
    var displayedItems: [TopEarnerStatsItem] {
        Array((topEarnerStats?.items?.sorted(by: >) ?? []).prefix(itemLimit))
    }

    func updateUIInLoadingState() {
        periodViewModel.update(state: .loading(cached: displayedItems))
    }

    func updateUIInLoadedState() {
        guard !syncingData else {
            return
        }
        let items = displayedItems
        guard items.isNotEmpty else {
            entityListeners = [:]
            return periodViewModel.update(state: .loaded(rows: []))
        }
        periodViewModel.update(state: .loaded(rows: items))
        observeProducts(for: items)
    }

    func createResultsController(timeRange: StatsTimeRangeV4) -> ResultsController<StorageTopEarnerStats> {
        let granularity = timeRange.topEarnerStatsGranularity
        let formattedDateString: String = {
            let date = timeRange.latestDate(currentDate: currentDate, siteTimezone: siteTimezone)
            return StatsStoreV4.buildDateString(from: date, timeRange: timeRange)
        }()
        let predicate = NSPredicate(format: "granularity = %@ AND date = %@ AND siteID = %ld", granularity.rawValue, formattedDateString, siteID)
        let descriptor = NSSortDescriptor(key: "date", ascending: true)

        return ResultsController<StorageTopEarnerStats>(storageManager: storageManager, matching: predicate, sortedBy: [descriptor])
    }
}

// MARK: Constants
//
private extension TopPerformersDashboardViewModel {
    enum Constants {
        static let thirtyDaysInSeconds: TimeInterval = 86400*30
    }
    enum Localization {
        static let addCustomRange = NSLocalizedString(
            "topPerformerDashboardViewModel.addCustomRange",
            value: "Add",
            comment: "Button in date range picker to add a Custom Range tab"
        )
    }
}
