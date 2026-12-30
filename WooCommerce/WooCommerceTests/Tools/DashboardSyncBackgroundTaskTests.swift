import Foundation
import Testing
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct DashboardSyncBackgroundTaskTests {
    private let siteID: Int64 = 123
    /// A private suite keeps "Last updated" timestamps away from tests using the standard defaults.
    private let timestampStore: UserDefaults

    init() throws {
        let suiteName = "DashboardSyncBackgroundTaskTests"
        timestampStore = try #require(UserDefaults(suiteName: suiteName))
        timestampStore.removePersistentDomain(forName: suiteName)
    }

    @Test(arguments: [
        (true, Ranges.shared, Ranges.shared),
        (false, Ranges.performance, Ranges.topPerformers)
    ])
    func test_dispatch_when_analytics_cards_redesign_toggles_then_syncs_the_matching_ranges(
        isRedesignEnabled: Bool,
        expectedPerformanceRange: StatsTimeRangeV4,
        expectedTopPerformersRange: StatsTimeRangeV4
    ) async throws {
        // Given
        let stores = makeStores()
        let redesignChecker = MockAnalyticsCardsRedesignChecker(isEnabled: isRedesignEnabled)
        let task = makeTask(stores: stores, redesignChecker: redesignChecker)

        // When
        try await task.dispatch()

        // Then
        // The redesigned cards share one range, so syncing the old per-card ranges would leave them stale.
        #expect(performanceRanges(in: stores) == [expectedPerformanceRange])
        #expect(topPerformersRanges(in: stores) == [expectedTopPerformersRange])
        // Background time is short, so the task uses the saved flag instead of waiting on a fetch.
        #expect(redesignChecker.refreshCallCount == 0)
    }

    @Test func test_dispatch_when_cards_without_background_sync_come_first_then_still_syncs_the_analytics_cards() async throws {
        // Given
        // The default card order puts these cards before the analytics ones.
        let stores = makeStores(cards: [.aiAssistant, .onboarding, .performance, .topPerformers])
        let task = makeTask(stores: stores, redesignChecker: MockAnalyticsCardsRedesignChecker(isEnabled: false))

        // When
        try await task.dispatch()

        // Then
        #expect(performanceRanges(in: stores) == [Ranges.performance])
        #expect(topPerformersRanges(in: stores) == [Ranges.topPerformers])
    }

    @Test(arguments: [(true, 7), (false, 5)])
    func test_dispatch_when_analytics_cards_redesign_toggles_then_requests_the_matching_top_performers_count(
        isRedesignEnabled: Bool,
        expectedQuantity: Int
    ) async throws {
        // Given
        let stores = makeStores()
        let task = makeTask(stores: stores,
                            redesignChecker: MockAnalyticsCardsRedesignChecker(isEnabled: isRedesignEnabled),
                            remoteConfig: MockRemoteConfig(values: ["analytics_top_performers_count": .int(7)]))

        // When
        try await task.dispatch()

        // Then
        // A fresh background sync stops the card from syncing, so it must fetch the count the card shows.
        #expect(topPerformersQuantities(in: stores) == [expectedQuantity])
    }
}

private extension DashboardSyncBackgroundTaskTests {
    enum Ranges {
        static let shared = StatsTimeRangeV4.thisYear
        static let performance = StatsTimeRangeV4.thisWeek
        static let topPerformers = StatsTimeRangeV4.thisMonth
    }

    func makeTask(stores: MockStoresManager,
                  redesignChecker: MockAnalyticsCardsRedesignChecker,
                  remoteConfig: RemoteConfigProviding = MockRemoteConfig()) -> DashboardSyncBackgroundTask {
        DashboardSyncBackgroundTask(siteID: siteID,
                                    siteTimezone: .gmt,
                                    stores: stores,
                                    timestampStore: timestampStore,
                                    analyticsCardsRedesignChecker: redesignChecker,
                                    remoteConfig: remoteConfig)
    }

    func makeStores(cards: [DashboardCard.CardType] = [.performance, .topPerformers]) -> MockStoresManager {
        let stores = MockStoresManager(sessionManager: .testingInstance)
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            switch action {
            case let .loadDashboardCards(_, onCompletion):
                onCompletion(cards.map { DashboardCard(type: $0, availability: .show, enabled: true) })
            case let .loadLastSelectedAnalyticsTimeRange(_, onCompletion):
                onCompletion(Ranges.shared)
            case let .loadLastSelectedPerformanceTimeRange(_, onCompletion):
                onCompletion(Ranges.performance)
            case let .loadLastSelectedTopPerformersTimeRange(_, onCompletion):
                onCompletion(Ranges.topPerformers)
            default:
                break
            }
        }
        stores.whenReceivingAction(ofType: StatsActionV4.self) { action in
            switch action {
            case let .retrieveStats(_, _, _, _, _, _, _, onCompletion),
                let .retrieveSiteVisitStats(_, _, _, _, onCompletion):
                onCompletion(.success(()))
            case let .retrieveSiteSummaryStats(_, _, _, _, _, _, onCompletion):
                onCompletion(.success(.fake()))
            case let .retrieveTopEarnerStats(_, _, _, _, _, _, _, _, onCompletion):
                onCompletion(.success(.fake()))
            default:
                break
            }
        }
        return stores
    }

    func performanceRanges(in stores: MockStoresManager) -> [StatsTimeRangeV4] {
        stores.receivedActions.compactMap { action in
            guard case let .retrieveStats(_, timeRange, _, _, _, _, _, _) = action as? StatsActionV4 else {
                return nil
            }
            return timeRange
        }
    }

    func topPerformersRanges(in stores: MockStoresManager) -> [StatsTimeRangeV4] {
        stores.receivedActions.compactMap { action in
            guard case let .retrieveTopEarnerStats(_, timeRange, _, _, _, _, _, _, _) = action as? StatsActionV4 else {
                return nil
            }
            return timeRange
        }
    }

    func topPerformersQuantities(in stores: MockStoresManager) -> [Int] {
        stores.receivedActions.compactMap { action in
            guard case let .retrieveTopEarnerStats(_, _, _, _, _, quantity, _, _, _) = action as? StatsActionV4 else {
                return nil
            }
            return quantity
        }
    }
}
