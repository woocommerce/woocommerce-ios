import Foundation
import Testing
import Yosemite
import YosemiteTestHelpers
@testable import WooCommerce

/// My store and the Analytics Hub show the same numbers for a range only if they make the same requests.
@MainActor
@Suite(.serialized)
struct MyStoreAnalyticsHubParityTests {
    private let siteID: Int64 = 123
    /// UTC+14, so no simulator shares it and time zone mix-ups show up.
    private let timezone = TimeZone(identifier: "Pacific/Kiritimati") ?? .gmt
    /// 2026-01-01 00:30 there but still 31 December in UTC, so day, quarter and year all differ.
    private let currentDate = Date(timeIntervalSince1970: 1_767_177_000)
    private let timestampStore: UserDefaults

    init() throws {
        let suiteName = "MyStoreAnalyticsHubParityTests"
        timestampStore = try #require(UserDefaults(suiteName: suiteName))
        timestampStore.removePersistentDomain(forName: suiteName)
    }

    @Test(arguments: [StatsTimeRangeV4.today, .yesterday, .thisWeek, .lastWeek, .thisMonth, .lastMonth,
                      .quarterToDate, .lastQuarter, .thisYear, .lastYear])
    func test_sync_when_range_is_selected_then_requests_the_same_stats_as_the_Analytics_Hub(timeRange: StatsTimeRangeV4) async throws {
        // Given
        let myStoreStores = makeStores()
        let hubStores = makeStores()
        let analytics = WooAnalytics(analyticsProvider: MockAnalyticsProvider())
        let hub = AnalyticsHubViewModel(siteID: siteID,
                                        timeZone: timezone,
                                        statsTimeRange: timeRange,
                                        usageTracksEventEmitter: StoreStatsUsageTracksEventEmitter(analytics: analytics),
                                        stores: hubStores,
                                        storage: MockStorageManager(),
                                        analytics: analytics,
                                        currentDate: currentDate)

        // When
        try await PerformanceCardDataSyncUseCase(siteID: siteID,
                                                 siteTimezone: timezone,
                                                 timeRange: timeRange,
                                                 stores: myStoreStores,
                                                 timestampStore: timestampStore).sync(currentDate: currentDate)
        try await TopPerformersCardDataSyncUseCase(siteID: siteID,
                                                   siteTimezone: timezone,
                                                   timeRange: timeRange,
                                                   quantity: TopPerformersCardDataSyncUseCase.topEarnerStatsLimit,
                                                   stores: myStoreStores,
                                                   timestampStore: timestampStore).sync(currentDate: currentDate)
        await hub.updateData(for: [.revenue, .products, .sessions])

        // Then
        let myStoreRequests = requests(in: myStoreStores)
        #expect(myStoreRequests.count == 3)
        #expect(myStoreRequests.allSatisfy(requests(in: hubStores).contains))
        // Other suites read the standard defaults' timestamps, so this one must keep to its own store.
        #expect(DashboardTimestampStore.loadTimestamp(for: .topPerformers, at: timeRange.timestampRange, store: timestampStore) != nil)
    }
}

private extension MyStoreAnalyticsHubParityTests {
    /// The parameters that decide a request's numbers.
    enum Request: Equatable {
        case orders(StatsGranularityV4, earliest: Date, latest: Date, quantity: Int)
        case topPerformers(earliest: Date, latest: Date, quantity: Int)
        case visitors(TimeZone, StatGranularity, quantity: Int, latest: Date)
    }

    func makeStores() -> MockStoresManager {
        let stores = MockStoresManager(sessionManager: .testingInstance)
        stores.whenReceivingAction(ofType: StatsActionV4.self) { action in
            switch action {
            case let .retrieveStats(_, _, _, _, _, _, _, onCompletion),
                let .retrieveSiteVisitStats(_, _, _, _, onCompletion):
                onCompletion(.success(()))
            case let .retrieveCustomStats(_, _, _, _, _, _, _, onCompletion):
                onCompletion(.success(.fake()))
            case let .retrieveTopEarnerStats(_, _, _, _, _, _, _, _, onCompletion):
                onCompletion(.success(.fake()))
            case let .retrieveSiteSummaryStats(_, _, _, _, _, _, onCompletion):
                onCompletion(.success(.fake()))
            default:
                break
            }
        }
        return stores
    }

    /// My store loads orders with `retrieveStats`, the Hub with `retrieveCustomStats`.
    func requests(in stores: MockStoresManager) -> [Request] {
        stores.receivedActions.compactMap { action -> Request? in
            switch action as? StatsActionV4 {
            case let .retrieveStats(_, timeRange, _, earliest, latest, quantity, _, _):
                .orders(timeRange.intervalGranularity, earliest: earliest, latest: latest, quantity: quantity)
            case let .retrieveCustomStats(_, unit, _, earliest, latest, quantity, _, _):
                .orders(unit, earliest: earliest, latest: latest, quantity: quantity)
            case let .retrieveTopEarnerStats(_, _, _, earliest, latest, quantity, _, _, _):
                .topPerformers(earliest: earliest, latest: latest, quantity: quantity)
            case let .retrieveSiteSummaryStats(_, timezone, period, quantity, latest, _, _):
                .visitors(timezone, period, quantity: quantity, latest: latest)
            default:
                nil
            }
        }
    }
}
