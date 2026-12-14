import Combine
import protocol Storage.StorageManagerType
import Yosemite
import Foundation
import WooFoundation

/// Provides data and observables for UI in `StoreStatsV4PeriodViewController`.
final class StoreStatsPeriodViewModel {
    // MARK: - Public data & observables

    /// Used for chart updates.
    private(set) lazy var orderStatsIntervals: AnyPublisher<[OrderStatsV4Interval], Never> =
    $orderStatsData.map { $0.intervals }.eraseToAnyPublisher()

    /// Updated externally from user interactions with the chart.
    @Published var selectedIntervalIndex: Int? = nil

    /// Updated externally when the merchant picks a different revenue metric on the Performance card.
    /// Drives `revenueStatsText`. Defaults to `.total` to preserve existing behavior when the
    /// merchant has not yet made a selection.
    @Published var revenueType: DashboardRevenueStatsType = .total

    /// Emits order stats text values based on order stats and selected time interval.
    private(set) lazy var orderStatsText: AnyPublisher<String, Never> =
    Publishers.CombineLatest($orderStatsData.eraseToAnyPublisher(), $selectedIntervalIndex.eraseToAnyPublisher())
        .compactMap { [weak self] orderStatsData, selectedIntervalIndex in
            StatsDataTextFormatter.createOrderCountText(orderStats: orderStatsData.stats, selectedIntervalIndex: selectedIntervalIndex)
        }
        .removeDuplicates()
        .eraseToAnyPublisher()

    /// Emits revenue stats text values based on order stats, selected time interval, currency code,
    /// and the selected revenue metric.
    private(set) lazy var revenueStatsText: AnyPublisher<String, Never> =
    Publishers.CombineLatest4($orderStatsData.eraseToAnyPublisher(),
                              $selectedIntervalIndex.eraseToAnyPublisher(),
                              currencySettings.$currencyCode.eraseToAnyPublisher(),
                              $revenueType.eraseToAnyPublisher())
        .compactMap { [weak self] orderStatsData, selectedIntervalIndex, currencyCode, revenueType in
            guard let self else { return "-" }
            return StatsDataTextFormatter.createRevenueText(orderStats: orderStatsData.stats,
                                                            selectedIntervalIndex: selectedIntervalIndex,
                                                            revenueType: revenueType,
                                                            currencyFormatter: self.currencyFormatter,
                                                            currencyCode: currencyCode.rawValue)
        }
        .removeDuplicates()
        .eraseToAnyPublisher()

    /// Emits visitor stats text values based on site visit stats and selected time interval.
    private(set) lazy var visitorStatsText: AnyPublisher<String, Never> =
    Publishers.CombineLatest3($siteStats.eraseToAnyPublisher(), $selectedIntervalIndex.eraseToAnyPublisher(), $summaryStats.eraseToAnyPublisher())
        .compactMap { siteStats, selectedIntervalIndex, summaryStats in
            if let selectedIntervalIndex {
                return StatsDataTextFormatter.createVisitorCountText(siteStats: siteStats, selectedIntervalIndex: selectedIntervalIndex)
            } else {
                return StatsDataTextFormatter.createVisitorCountText(siteStats: summaryStats)
            }
        }
        .removeDuplicates()
        .eraseToAnyPublisher()

    /// Emits conversion stats text values based on order stats, site visit stats, and selected time interval.
    private(set) lazy var conversionStatsText: AnyPublisher<String, Never> =
    Publishers.CombineLatest4($orderStatsData.eraseToAnyPublisher(),
                              $siteStats.eraseToAnyPublisher(),
                              $selectedIntervalIndex.eraseToAnyPublisher(),
                              $summaryStats.eraseToAnyPublisher())
        .compactMap { orderStatsData, siteStats, selectedIntervalIndex, summaryStats in
            if let selectedIntervalIndex {
                return StatsDataTextFormatter.createConversionRateText(orderStats: orderStatsData.stats,
                                                                       siteStats: siteStats,
                                                                       selectedIntervalIndex: selectedIntervalIndex)
            } else {
                return StatsDataTextFormatter.createConversionRateText(orderStats: orderStatsData.stats, siteStats: summaryStats)
            }
        }
        .removeDuplicates()
        .eraseToAnyPublisher()

    /// Emits view models for time range bar that shows the time range for the selected time interval.
    private(set) lazy var timeRangeBarViewModel: AnyPublisher<StatsTimeRangeBarViewModel, Never> =
    Publishers.CombineLatest($orderStatsData.eraseToAnyPublisher(), $selectedIntervalIndex.eraseToAnyPublisher())
        .compactMap { [weak self] orderStatsData, selectedIntervalIndex in
            return self?.createTimeRangeBarViewModel(orderStatsData: orderStatsData, selectedIntervalIndex: selectedIntervalIndex)
        }
        .eraseToAnyPublisher()

    // MARK: - Private data

    @Published private var siteStats: SiteVisitStats?
    @Published private var summaryStats: SiteSummaryStats?

    typealias OrderStatsData = (stats: OrderStatsV4?, intervals: [OrderStatsV4Interval])
    @Published private var orderStatsData: OrderStatsData = (nil, [])

    // MARK: - Results controllers

    /// SiteVisitStats ResultsController: Loads site visit stats from the Storage Layer
    private lazy var siteStatsResultsController: ResultsController<StorageSiteVisitStats> = {
        let predicate = NSPredicate(format: "siteID = %ld AND granularity ==[c] %@ AND timeRange == %@",
                                    siteID,
                                    timeRange.siteVisitStatsGranularity.rawValue,
                                    timeRange.rawValue)
        let descriptor = NSSortDescriptor(keyPath: \StorageSiteVisitStats.date, ascending: false)
        return ResultsController(storageManager: storageManager, matching: predicate, sortedBy: [descriptor])
    }()

    /// OrderStats ResultsController: Loads order stats from the Storage Layer
    private lazy var orderStatsResultsController: ResultsController<StorageOrderStatsV4> = {
        let predicate = NSPredicate(format: "siteID = %ld AND timeRange ==[c] %@", siteID, timeRange.rawValue)
        return ResultsController(storageManager: storageManager, matching: predicate, sortedBy: [])
    }()

    /// SiteSummaryStats ResultsController: Loads site summary stats from the Storage Layer
    private lazy var summaryStatsResultsController: ResultsController<StorageSiteSummaryStats> = {
        let formattedDateString: String = {
            let date = timeRange.latestDate(currentDate: currentDate, siteTimezone: siteTimezone)
            // Stored summary stats are keyed by the day in the site time zone (`SiteStatsRemote`).
            // The shared `statsDayFormatter` stays in the device time zone until the first stats request,
            // so on a cold launch with the device ahead of the store it would query the next day and match nothing.
            return StatsStoreV4.summaryStatsDate(latestDate: date,
                                                 siteTimezone: siteTimezone,
                                                 quantity: AnalyticsHubTimeRangeSelection.SelectionType(timeRange).quantity)
        }()
        let predicate = NSPredicate(format: "siteID = %ld AND period == %@ AND date == %@",
                                    siteID,
                                    timeRange.summaryStatsGranularity.rawValue,
                                    formattedDateString)
        return ResultsController(storageManager: storageManager, matching: predicate, sortedBy: [])
    }()

    /// Returns `true` if there is no content for the selected time range.
    /// Useful for knowing when we are fetching data for the first time.
    ///
    var noDataFound: Bool {
        siteStatsResultsController.isEmpty || orderStatsResultsController.isEmpty || summaryStatsResultsController.isEmpty
    }

    // MARK: - Configurations

    /// Updated externally when reloading data.
    var siteTimezone: TimeZone

    private let siteID: Int64
    private let timeRange: StatsTimeRangeV4
    private let currentDate: Date
    private let currencyFormatter: CurrencyFormatter
    private let storageManager: StorageManagerType
    private let currencySettings: CurrencySettings
    private let crashLogging: CrashLogger
    private let analytics: Analytics

    private var cancellables: Set<AnyCancellable> = []
    private var reportedUnparseableDateStarts: Set<[String]> = []

    init(siteID: Int64,
         timeRange: StatsTimeRangeV4,
         siteTimezone: TimeZone,
         currentDate: Date,
         currencyFormatter: CurrencyFormatter,
         currencySettings: CurrencySettings,
         storageManager: StorageManagerType = ServiceLocator.storageManager,
         crashLogging: CrashLogger = ServiceLocator.crashLogging,
         analytics: Analytics = ServiceLocator.analytics) {
        self.siteID = siteID
        self.timeRange = timeRange
        self.siteTimezone = siteTimezone
        self.currentDate = currentDate
        self.currencyFormatter = currencyFormatter
        self.currencySettings = currencySettings
        self.storageManager = storageManager
        self.crashLogging = crashLogging
        self.analytics = analytics

        // Make sure the ResultsControllers are ready to observe changes to the data even before the view loads
        configureResultsControllers()
    }

    /// Manually update datasources using the already fetched information
    ///
    func loadCachedContent() {
        updateOrderDataIfNeeded()
        updateSiteVisitDataIfNeeded()
        updateSiteSummaryDataIfNeeded()
    }
}

// MARK: Private helpers for public data calculation
//
private extension StoreStatsPeriodViewModel {
    func createTimeRangeBarViewModel(orderStatsData: OrderStatsData, selectedIntervalIndex: Int?) -> StatsTimeRangeBarViewModel? {
        let orderStatsIntervals = orderStatsData.intervals
        guard let startDate = orderStatsIntervals.first?.dateStart(timeZone: self.siteTimezone),
              let lastInterval = orderStatsIntervals.last,
              let endDate = lastInterval.dateEnd(timeZone: siteTimezone) ?? lastInterval.dateStart(timeZone: siteTimezone) else {
            if case let .custom(start, end) = timeRange {
                // Ensure the bar is visible for updating the custom range even when no data is available.
                return StatsTimeRangeBarViewModel(startDate: start,
                                                  endDate: end,
                                                  timeRange: timeRange,
                                                  timezone: siteTimezone)
            } else {
                return nil
            }
        }
        guard let selectedIndex = selectedIntervalIndex,
              let date = orderStatsIntervals[safe: selectedIndex]?.dateStart(timeZone: siteTimezone) else {
            return StatsTimeRangeBarViewModel(startDate: startDate,
                                              endDate: endDate,
                                              timeRange: timeRange,
                                              timezone: siteTimezone)
        }
        return StatsTimeRangeBarViewModel(startDate: startDate,
                                          endDate: endDate,
                                          selectedDate: date,
                                          timeRange: timeRange,
                                          timezone: siteTimezone)
    }
}

// MARK: - Results controller
//
private extension StoreStatsPeriodViewModel {
    func configureResultsControllers() {
        configureSiteStatsResultsController()
        configureOrderStatsResultsController()
        configureSummaryStatsResultsController()
    }

    func configureOrderStatsResultsController() {
        orderStatsResultsController.onDidChangeContent = { [weak self] in
            self?.updateOrderDataIfNeeded()
            self?.updateSiteVisitDataIfNeeded()
        }
        orderStatsResultsController.onDidResetContent = { [weak self] in
            self?.updateOrderDataIfNeeded()
            self?.updateSiteVisitDataIfNeeded()
        }
        try? orderStatsResultsController.performFetch()
    }

    func configureSiteStatsResultsController() {
        siteStatsResultsController.onDidChangeContent = { [weak self] in
            self?.updateSiteVisitDataIfNeeded()
        }
        siteStatsResultsController.onDidResetContent = { [weak self] in
            self?.updateSiteVisitDataIfNeeded()
        }
        try? siteStatsResultsController.performFetch()
    }

    func configureSummaryStatsResultsController() {
        summaryStatsResultsController.onDidChangeContent = { [weak self] in
            self?.updateSiteSummaryDataIfNeeded()
        }
        summaryStatsResultsController.onDidResetContent = { [weak self] in
            self?.updateSiteSummaryDataIfNeeded()
        }
        try? summaryStatsResultsController.performFetch()
    }
}

// MARK: - Private Helpers
//
private extension StoreStatsPeriodViewModel {
    func updateSiteVisitDataIfNeeded() {
        /// If granularity of site stats and order stats are not equivalent,
        /// there can be discrepancy between site visit and order stats.
        /// Hide all site stats in that case.
        ///
        guard timeRange.shouldSupportSelectingVisitStats else {
            siteStats = nil
            return
        }

        let siteStats = siteStatsResultsController.fetchedObjects.first
        /// When the number of intervals for site visit stats is larger than order stats,
        /// the index of the stats will mismatch causing a discrepancy in data.
        /// Attempting to get only the last x items from site visit stats,
        /// with x being the number of intervals available from order stats.
        ///
        /// Use the parsed intervals (bad dates dropped) so the visit-stats index stays aligned with the chart.
        let orderIntervalCount = orderStatsData.intervals.count
        if orderIntervalCount > 0,
           let items = siteStats?.items,
           items.count > orderIntervalCount {
            let sortedItems = items.sorted(by: { lhs, rhs -> Bool in
                return lhs.period < rhs.period
            })
            let matchingItems = Array(sortedItems.suffix(orderIntervalCount))
            self.siteStats = siteStats?.copy(items: matchingItems)
        } else {
            self.siteStats = siteStats
        }
    }

    func updateSiteSummaryDataIfNeeded() {
        summaryStats = summaryStatsResultsController.fetchedObjects.first
    }

    func updateOrderDataIfNeeded() {
        let orderStats = orderStatsResultsController.fetchedObjects.first
        let intervals = StatsIntervalDataParser.sortStatsIntervals(from: orderStats)
        reportUnparseableIntervalsIfNeeded(in: orderStats, keptCount: intervals.count)
        orderStatsData = (stats: orderStats, intervals: intervals)
    }

    /// Reports each unique set of intervals dropped for an unparseable date once over the lifetime of the view model.
    func reportUnparseableIntervalsIfNeeded(in orderStats: OrderStatsV4?, keptCount: Int) {
        guard let orderStats, orderStats.intervals.count > keptCount else {
            return
        }
        // Match the timezone the parser dropped with, so the reported strings line up.
        let unparseableDateStarts = orderStats.intervals
            .filter { $0.dateStart(timeZone: .siteTimezone) == nil }
            .map(\.dateStart)
            .sorted()
        guard reportedUnparseableDateStarts.insert(unparseableDateStarts).inserted else {
            return
        }
        crashLogging.logMessage(
            "Dropped stats interval(s) with an unparseable date during dashboard sync",
            properties: ["dropped_interval_count": orderStats.intervals.count - keptCount,
                         "unparseable_date_starts": unparseableDateStarts],
            level: .error
        )
        analytics.track(event: .Dashboard.statsUnexpectedDateFormat(timeRange: timeRange,
                                                                     granularity: orderStats.granularity,
                                                                     dateStrings: unparseableDateStarts))
    }
}

private extension StoreStatsPeriodViewModel {
    enum Constants {
        static let yAxisMaximumValueWithoutRevenue: Double = 1
        static let yAxisMinimumValueWithoutRevenue: Double = -1
    }
}
