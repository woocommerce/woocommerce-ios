import Foundation
import Storage
import Networking

struct MockStatsActionV4Handler: MockActionHandler {
    typealias ActionType = StatsActionV4

    let objectGraph: MockObjectGraph
    let storageManager: StorageManagerType
    let store: StatsStoreV4

    init(objectGraph: MockObjectGraph, storageManager: any StorageManagerType & Sendable) {
        self.objectGraph = objectGraph
        self.storageManager = storageManager
        self.store = StatsStoreV4(dispatcher: Dispatcher(),
                                 storageManager: storageManager,
                                 network: NullNetwork())
    }

    func handle(action: ActionType) {
        switch action {
        case .retrieveStats(let siteID, let timeRange, _, _, _, _, _, let onCompletion):
            retrieveStats(siteID: siteID, timeRange: timeRange, onCompletion: onCompletion)
        case .retrieveSiteVisitStats(let siteID, _, let timeRange, _, let onCompletion):
            retrieveSiteVisitStats(siteID: siteID, timeRange: timeRange, onCompletion: onCompletion)
        case .retrieveTopEarnerStats(let siteID, let timeRange, _, _, _, _, _, _, let onCompletion):
            retrieveTopEarnerStats(siteID: siteID, timeRange: timeRange, onCompletion: onCompletion)
        case .retrieveSiteSummaryStats(let siteID, let siteTimezone, let period, _, let latestDateToInclude, _, let onCompletion):
            retrieveSiteSummaryStats(siteID: siteID,
                                     siteTimezone: siteTimezone,
                                     period: period,
                                     latestDateToInclude: latestDateToInclude,
                                     onCompletion: onCompletion)
        default: unimplementedAction(action: action)
        }
    }

    func retrieveSiteSummaryStats(siteID: Int64,
                                  siteTimezone: TimeZone,
                                  period: StatGranularity,
                                  latestDateToInclude: Date,
                                  onCompletion: @escaping @Sendable (Result<SiteSummaryStats, Error>) -> ()) {
        let mockStats = ScreenshotObjectGraph.createSiteSummaryStats(siteId: siteID,
                                                                 siteTimezone: siteTimezone,
                                                                 period: period,
                                                                 latestDateToInclude: latestDateToInclude,
                                                                 visitors: 2734,
                                                                 views: 5104)
        store.upsertStoredSiteSummaryStats(readOnlyStats: mockStats)

        onCompletion(.success(mockStats))
    }

    func retrieveStats(siteID: Int64, timeRange: StatsTimeRangeV4, onCompletion: @escaping @Sendable (Result<Void, Error>) -> ()) {

        switch timeRange {
            case .today:
                success(onCompletion)
            case .thisWeek:
                success(onCompletion)
            case .thisMonth:
            store.upsertStoredOrderStats(readOnlyStats: objectGraph.thisMonthOrderStats, timeRange: timeRange) {
                onCompletion(.success(()))
            }
            case .thisYear:
                success(onCompletion)
            case .custom, .yesterday, .lastWeek, .lastMonth, .quarterToDate, .lastQuarter, .lastYear:
                success(onCompletion)
        }
    }

    func retrieveSiteVisitStats(siteID: Int64, timeRange: StatsTimeRangeV4, onCompletion: @escaping @Sendable (Result<Void, Error>) -> ()) {

        switch timeRange {
            case .today:
                success(onCompletion)
            case .thisWeek:
                success(onCompletion)
            case .thisMonth:
            store.upsertStoredSiteVisitStats(readOnlyStats: objectGraph.thisMonthVisitStats, timeRange: timeRange) {
                onCompletion(.success(()))
            }
            case .thisYear:
                success(onCompletion)
            case .custom, .yesterday, .lastWeek, .lastMonth, .quarterToDate, .lastQuarter, .lastYear:
                success(onCompletion)
        }
    }

    func retrieveTopEarnerStats(siteID: Int64, timeRange: StatsTimeRangeV4, onCompletion: @escaping @Sendable (Result<TopEarnerStats, Error>) -> ()) {

        switch timeRange {
        case .today:
            onCompletion(.success(objectGraph.thisMonthTopProducts))
        case .thisWeek:
            onCompletion(.success(objectGraph.thisMonthTopProducts))
        case .thisMonth:
            let stats = objectGraph.thisMonthTopProducts
            store.upsertStoredTopEarnerStats(readOnlyStats: stats) {
                onCompletion(.success(stats))
            }
        case .thisYear:
            onCompletion(.success(objectGraph.thisMonthTopProducts))
        case .custom, .yesterday, .lastWeek, .lastMonth, .quarterToDate, .lastQuarter, .lastYear:
            onCompletion(.success(objectGraph.thisMonthTopProducts))
        }
    }
}
