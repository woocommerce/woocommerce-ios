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

    @Test func sync_when_previous_period_not_requested_then_makes_no_extra_request() async throws {
        // Given
        let stores = makeStores(previousPeriodResult: .success(.fake()))
        let useCase = PerformanceCardDataSyncUseCase(siteID: siteID, siteTimezone: timezone, timeRange: .today, stores: stores)

        // When
        let previousPeriodStats = try await withRestoredTimestamp(for: .today) {
            try await useCase.sync()
        }

        // Then
        #expect(previousPeriodStats == nil)
        #expect(customStatsRequests(in: stores).isEmpty)
    }

    @Test func sync_when_previous_period_requested_then_returns_stats_from_before_the_current_period() async throws {
        // Given
        let expectedStats = OrderStatsV4.fake().copy(siteID: siteID, granularity: .hourly)
        let stores = makeStores(previousPeriodResult: .success(expectedStats))
        let useCase = PerformanceCardDataSyncUseCase(siteID: siteID, siteTimezone: timezone, timeRange: .today, stores: stores)

        // When
        let previousPeriodStats = try await withRestoredTimestamp(for: .today) {
            try await useCase.sync(includingPreviousPeriod: true, currentDate: fixedDate)
        }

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
        let useCase = PerformanceCardDataSyncUseCase(siteID: siteID, siteTimezone: timezone, timeRange: .today, stores: stores)

        // When
        _ = try await withRestoredTimestamp(for: .today) {
            try await useCase.sync(includingPreviousPeriod: true, currentDate: fixedDate)
        }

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
        let useCase = PerformanceCardDataSyncUseCase(siteID: siteID, siteTimezone: timezone, timeRange: .today, stores: stores)

        // When
        let (previousPeriodStats, isCurrentStatsFresh) = try await withRestoredTimestamp(for: .today) {
            let stats = try await useCase.sync(includingPreviousPeriod: true)
            return (stats, DashboardTimestampStore.isTimestampFresh(for: .performance, at: .today))
        }

        // Then
        // A missing comparison should only hide the comparison, not fail the card.
        #expect(previousPeriodStats == nil)
        #expect(isCurrentStatsFresh)
    }
}

private extension PerformanceCardDataSyncUseCaseTests {
    typealias CustomStatsRequest = (unit: StatsGranularityV4, earliest: Date, latest: Date)

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        return calendar
    }

    func makeStores(previousPeriodResult: Result<OrderStatsV4, Error>) -> MockStoresManager {
        let stores = MockStoresManager(sessionManager: .testingInstance)
        stores.whenReceivingAction(ofType: StatsActionV4.self) { action in
            switch action {
            case let .retrieveStats(_, _, _, _, _, _, _, onCompletion),
                let .retrieveSiteVisitStats(_, _, _, _, onCompletion):
                onCompletion(.success(()))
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

    func customStatsRequests(in stores: MockStoresManager) -> [CustomStatsRequest] {
        stores.receivedActions.compactMap { action -> CustomStatsRequest? in
            guard case let .retrieveCustomStats(_, unit, _, earliest, latest, _, _, _) = action as? StatsActionV4 else {
                return nil
            }
            return (unit, earliest, latest)
        }
    }

    /// `sync` saves a "Last updated" timestamp to shared defaults; put back whatever was there.
    func withRestoredTimestamp<T>(for range: DashboardTimestampStore.TimeRange, _ body: () async throws -> T) async rethrows -> T {
        let original = DashboardTimestampStore.loadTimestamp(for: .performance, at: range)
        defer {
            if let original {
                DashboardTimestampStore.saveTimestamp(original, for: .performance, at: range)
            } else {
                DashboardTimestampStore.removeTimestamp(for: .performance, at: range)
            }
        }
        return try await body()
    }
}
