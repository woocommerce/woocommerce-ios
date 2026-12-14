import Foundation
import Testing
import Yosemite
import YosemiteTestHelpers
@testable import WooCommerce

/// My store and the Analytics Hub must show the same numbers for a range, so they must make the same stats requests.
@MainActor
@Suite(.serialized)
struct MyStoreAnalyticsHubParityTests {
    private let siteID: Int64 = 123
    /// UTC+14, so no simulator shares it and time zone mix-ups show up.
    private let timezone = TimeZone(identifier: "Pacific/Kiritimati") ?? .gmt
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
                                        analytics: analytics)

        // When
        try await PerformanceCardDataSyncUseCase(siteID: siteID,
                                                 siteTimezone: timezone,
                                                 timeRange: timeRange,
                                                 stores: myStoreStores,
                                                 timestampStore: timestampStore).sync(includingPreviousPeriod: true)
        try await TopPerformersCardDataSyncUseCase(siteID: siteID,
                                                   siteTimezone: timezone,
                                                   timeRange: timeRange,
                                                   stores: myStoreStores,
                                                   timestampStore: timestampStore).sync()
        await hub.updateData(for: [.revenue, .products, .sessions])

        // Then
        let hubOrderStats = customStatsRequests(in: hubStores).sorted { $0.latest < $1.latest }
        #expect(hubOrderStats.count == 2)
        #expect(savedOrderStatsRequests(in: myStoreStores) == Array(hubOrderStats.suffix(1)))
        let previousPeriod = try #require(customStatsRequests(in: myStoreStores).first)
        let hubPreviousPeriod = try #require(hubOrderStats.first)
        #expect(previousPeriod.copy(latest: hubPreviousPeriod.latest) == hubPreviousPeriod)
        // "To date" previous periods end at the current time, which the Hub reads itself a moment later.
        #expect(abs(previousPeriod.latest.timeIntervalSince(hubPreviousPeriod.latest)) < 60)
        #expect(topPerformersRequests(in: myStoreStores) == topPerformersRequests(in: hubStores))
        #expect(visitorsRequests(in: myStoreStores) == visitorsRequests(in: hubStores))
        // Other suites read the standard defaults' timestamps, so this one must keep to its own store.
        #expect(DashboardTimestampStore.loadTimestamp(for: .topPerformers, at: timeRange.timestampRange, store: timestampStore) != nil)
    }
}

private extension MyStoreAnalyticsHubParityTests {
    struct OrderStatsRequest: Equatable {
        let unit: StatsGranularityV4
        let earliest: Date
        let latest: Date
        let quantity: Int

        func copy(latest: Date) -> OrderStatsRequest {
            OrderStatsRequest(unit: unit, earliest: earliest, latest: latest, quantity: quantity)
        }
    }

    struct TopPerformersRequest: Equatable {
        let earliest: Date
        let latest: Date
        let quantity: Int
    }

    struct VisitorsRequest: Equatable {
        let timezone: TimeZone
        let period: StatGranularity
        let quantity: Int
        let latest: Date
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

    /// My store saves its current period through `retrieveStats`, so only that request carries a `StatsTimeRangeV4`.
    func savedOrderStatsRequests(in stores: MockStoresManager) -> [OrderStatsRequest] {
        stores.receivedActions.compactMap { action -> OrderStatsRequest? in
            guard case let .retrieveStats(_, timeRange, _, earliest, latest, quantity, _, _) = action as? StatsActionV4 else {
                return nil
            }
            return OrderStatsRequest(unit: timeRange.intervalGranularity, earliest: earliest, latest: latest, quantity: quantity)
        }
    }

    func customStatsRequests(in stores: MockStoresManager) -> [OrderStatsRequest] {
        stores.receivedActions.compactMap { action -> OrderStatsRequest? in
            guard case let .retrieveCustomStats(_, unit, _, earliest, latest, quantity, _, _) = action as? StatsActionV4 else {
                return nil
            }
            return OrderStatsRequest(unit: unit, earliest: earliest, latest: latest, quantity: quantity)
        }
    }

    func topPerformersRequests(in stores: MockStoresManager) -> [TopPerformersRequest] {
        stores.receivedActions.compactMap { action -> TopPerformersRequest? in
            guard case let .retrieveTopEarnerStats(_, _, _, earliest, latest, quantity, _, _, _) = action as? StatsActionV4 else {
                return nil
            }
            return TopPerformersRequest(earliest: earliest, latest: latest, quantity: quantity)
        }
    }

    func visitorsRequests(in stores: MockStoresManager) -> [VisitorsRequest] {
        stores.receivedActions.compactMap { action -> VisitorsRequest? in
            guard case let .retrieveSiteSummaryStats(_, timezone, period, quantity, latest, _, _) = action as? StatsActionV4 else {
                return nil
            }
            return VisitorsRequest(timezone: timezone, period: period, quantity: quantity, latest: latest)
        }
    }
}
