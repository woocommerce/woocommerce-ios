import Foundation
import Testing
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct PerformanceCardDataSyncUseCaseTests {
    private let siteID: Int64 = 123
    private let timezone = TimeZone.gmt
    /// 15 Jan 2026, 12:00 GMT.
    private let fixedDate = Date(timeIntervalSince1970: 1_768_478_400)
    /// A private suite keeps "Last updated" timestamps away from tests using the standard defaults.
    private let timestampStore: UserDefaults

    init() throws {
        let suiteName = "PerformanceCardDataSyncUseCaseTests"
        timestampStore = try #require(UserDefaults(suiteName: suiteName))
        timestampStore.removePersistentDomain(forName: suiteName)
    }

    @Test func sync_when_previous_period_not_requested_then_makes_no_extra_request() async throws {
        // Given
        let stores = makeStores(previousPeriodResult: .success(.fake()))
        let useCase = makeUseCase(stores: stores)

        // When
        let previousPeriodStats = try await useCase.sync()

        // Then
        #expect(previousPeriodStats == nil)
        #expect(customStatsRequests(in: stores).isEmpty)
    }

    @Test func sync_when_previous_period_requested_then_returns_stats_from_before_the_current_period() async throws {
        // Given
        let expectedStats = OrderStatsV4.fake().copy(siteID: siteID, granularity: .hourly)
        let stores = makeStores(previousPeriodResult: .success(expectedStats))
        let useCase = makeUseCase(stores: stores)

        // When
        let previousPeriodStats = try await useCase.sync(includingPreviousPeriod: true, currentDate: fixedDate)

        // Then
        #expect(previousPeriodStats == expectedStats)
        let request = try #require(customStatsRequests(in: stores).first)
        // Comparing with yesterday is only meaningful when yesterday is fully before today.
        #expect(request.latest < calendar.startOfDay(for: fixedDate))
        #expect(request.unit == .hourly)
    }

    @Test func sync_when_previous_period_requested_then_both_periods_come_from_the_same_date() async throws {
        // Given
        let stores = makeStores(previousPeriodResult: .success(.fake()))
        let useCase = makeUseCase(stores: stores)

        // When
        _ = try await useCase.sync(includingPreviousPeriod: true, currentDate: fixedDate)

        // Then
        // Both periods must come from the same instant, or Today is compared with a slice of itself.
        let currentLatest = try #require(stores.receivedActions.compactMap { action -> Date? in
            guard case let .retrieveStats(_, _, _, _, latest, _, _, _) = action as? StatsActionV4 else {
                return nil
            }
            return latest
        }.first)
        let previousLatest = try #require(customStatsRequests(in: stores).first?.latest)
        #expect(calendar.component(.day, from: currentLatest) == 15)
        #expect(calendar.component(.day, from: previousLatest) == 14)
    }

    @Test func sync_when_previous_period_request_fails_then_still_saves_current_stats() async throws {
        // Given
        let stores = makeStores(previousPeriodResult: .failure(NSError(domain: "test", code: 0)))
        let useCase = makeUseCase(stores: stores)

        // When
        let previousPeriodStats = try await useCase.sync(includingPreviousPeriod: true)
        let isCurrentStatsFresh = DashboardTimestampStore.isTimestampFresh(for: .performance, at: .today, store: timestampStore)

        // Then
        // A missing comparison should only hide the comparison, not fail the card.
        #expect(previousPeriodStats == nil)
        #expect(isCurrentStatsFresh)
    }

    @Test func sync_when_only_visitor_stats_fail_then_throws_their_error_after_requesting_revenue_stats() async {
        // Given
        let stores = makeStores(visitStatsError: SiteStatsStoreError.unknown)
        let useCase = makeUseCase(stores: stores)

        // When
        let error = await #expect(throws: SiteStatsStoreError.self) {
            try await useCase.sync()
        }
        let isCurrentStatsFresh = DashboardTimestampStore.isTimestampFresh(for: .performance, at: .today, store: timestampStore)

        // Then
        #expect(error == .unknown)
        #expect(revenueStatsRequestCount(in: stores) == 1)
        // The next reload has to retry, or the missing visitor values would be served as fresh.
        #expect(!isCurrentStatsFresh)
    }

    @Test func sync_when_visitor_stats_fail_after_a_full_sync_then_the_earlier_timestamp_is_no_longer_fresh() async throws {
        // Given
        try await makeUseCase(stores: makeStores()).sync()
        #expect(DashboardTimestampStore.isTimestampFresh(for: .performance, at: .today, store: timestampStore))
        let useCase = makeUseCase(stores: makeStores(visitStatsError: SiteStatsStoreError.unknown))

        // When
        await #expect(throws: SiteStatsStoreError.self) {
            try await useCase.sync()
        }

        // Then
        // Revenue stats are newer than the visitor stats now, so the range must sync again on the next reload.
        #expect(!DashboardTimestampStore.isTimestampFresh(for: .performance, at: .today, store: timestampStore))
    }

    @Test func sync_when_revenue_stats_fail_after_a_full_sync_then_the_earlier_timestamp_stays_fresh() async throws {
        // Given
        try await makeUseCase(stores: makeStores()).sync()
        let useCase = makeUseCase(stores: makeStores(delayedRevenueStatsError: NSError(domain: "revenue", code: 1)))

        // When
        await #expect(throws: NSError.self) {
            try await useCase.sync()
        }

        // Then
        // The stored stats are still the ones from the earlier sync, so they can keep being served as cached data.
        #expect(DashboardTimestampStore.isTimestampFresh(for: .performance, at: .today, store: timestampStore))
    }

    @Test func sync_when_visitor_stats_fail_before_revenue_stats_then_throws_the_revenue_stats_error() async {
        // Given
        let revenueStatsError = NSError(domain: "revenue", code: 1)
        let stores = makeStores(delayedRevenueStatsError: revenueStatsError, visitStatsError: SiteStatsStoreError.unknown)
        let useCase = makeUseCase(stores: stores)

        // When
        let error = await #expect(throws: NSError.self) {
            try await useCase.sync()
        }

        // Then
        // Revenue stats decide whether the card can show anything, so their failure must not be masked.
        #expect(error == revenueStatsError)
    }
}

private extension PerformanceCardDataSyncUseCaseTests {
    typealias CustomStatsRequest = (unit: StatsGranularityV4, earliest: Date, latest: Date)

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        return calendar
    }

    func makeUseCase(stores: MockStoresManager) -> PerformanceCardDataSyncUseCase {
        PerformanceCardDataSyncUseCase(siteID: siteID, siteTimezone: timezone, timeRange: .today, stores: stores, timestampStore: timestampStore)
    }

    /// - Parameter delayedRevenueStatsError: Fails the revenue stats request after the other requests have completed.
    func makeStores(previousPeriodResult: Result<OrderStatsV4, Error> = .success(.fake()),
                    delayedRevenueStatsError: Error? = nil,
                    visitStatsError: Error? = nil) -> MockStoresManager {
        let stores = MockStoresManager(sessionManager: .testingInstance)
        stores.whenReceivingAction(ofType: StatsActionV4.self) { action in
            switch action {
            case let .retrieveStats(_, _, _, _, _, _, _, onCompletion):
                if let delayedRevenueStatsError {
                    DispatchQueue.main.async {
                        onCompletion(.failure(delayedRevenueStatsError))
                    }
                } else {
                    onCompletion(.success(()))
                }
            case let .retrieveSiteVisitStats(_, _, _, _, onCompletion):
                if let visitStatsError {
                    onCompletion(.failure(visitStatsError))
                } else {
                    onCompletion(.success(()))
                }
            case let .retrieveSiteSummaryStats(_, _, _, _, _, _, onCompletion):
                onCompletion(.success(.fake()))
            case let .retrieveCustomStats(_, _, _, _, _, _, _, onCompletion):
                onCompletion(previousPeriodResult)
            default:
                break
            }
        }
        return stores
    }

    func revenueStatsRequestCount(in stores: MockStoresManager) -> Int {
        stores.receivedActions.filter { action in
            guard case .retrieveStats = action as? StatsActionV4 else {
                return false
            }
            return true
        }.count
    }

    func customStatsRequests(in stores: MockStoresManager) -> [CustomStatsRequest] {
        stores.receivedActions.compactMap { action -> CustomStatsRequest? in
            guard case let .retrieveCustomStats(_, unit, _, earliest, latest, _, _, _) = action as? StatsActionV4 else {
                return nil
            }
            return (unit, earliest, latest)
        }
    }
}
