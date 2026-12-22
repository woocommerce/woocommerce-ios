import Fakes
import Foundation
import Testing
import Yosemite
import YosemiteTestHelpers
import enum Networking.DotcomError
@testable import WooCommerce

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct TopPerformersDashboardViewModelSharedRangeTests {
    private let siteID: Int64 = 123
    private let stores = MockStoresManager(sessionManager: .makeForTesting())
    private let analyticsProvider = MockAnalyticsProvider()
    private let storageManager = MockStorageManager()
    private let timestampStore: UserDefaults
    private let topEarnerLoads = TopEarnerLoads()

    init() throws {
        timestampStore = try #require(UserDefaults(suiteName: UUID().uuidString))
        let loads = topEarnerLoads
        stores.whenReceivingAction(ofType: StatsActionV4.self) { action in
            if case let .retrieveTopEarnerStats(_, timeRange, _, _, _, _, _, _, onCompletion) = action {
                loads.pending.append((timeRange, onCompletion))
            }
        }
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            if case let .loadLastSelectedTopPerformersTimeRange(_, onCompletion) = action {
                onCompletion(loads.savedTimeRange)
            }
        }
    }

    @Test func test_init_when_shared_range_is_given_then_starts_on_it_and_never_reads_or_saves_own_range() async throws {
        // Given
        topEarnerLoads.savedTimeRange = .thisWeek

        // When
        let viewModel = makeViewModel(sharedTimeRange: .lastMonth)
        let startingRange = viewModel.timeRange
        changeSharedTimeRange(of: viewModel, to: .thisMonth)
        try await eventually { topEarnerLoads.pending.count == 1 }
        topEarnerLoads.completeAll()

        // Then
        // Reading the card's own saved range would show a stale range before the shared one lands.
        #expect(startingRange == .lastMonth)
        #expect(viewModel.timeRange == .thisMonth)
        #expect(hasLoadedOwnTimeRange == false)
        #expect(savedOwnTimeRanges.isEmpty)
    }

    @Test func test_didChangeSharedTimeRange_when_new_range_is_fresh_during_a_load_then_card_stops_loading() async throws {
        // Given
        let viewModel = makeViewModel(sharedTimeRange: .today)
        let olderLoad = Task { await viewModel.reloadDataIfNeeded(forceRefresh: true) }
        try await eventually { topEarnerLoads.pending.count == 1 }
        DashboardTimestampStore.saveTimestamp(Date(), for: .topPerformers, at: StatsTimeRangeV4.thisMonth.timestampRange, store: timestampStore)

        // When
        changeSharedTimeRange(of: viewModel, to: .thisMonth)
        try await eventually { viewModel.syncingData == false }
        topEarnerLoads.completeAll()
        await olderLoad.value

        // Then
        // The older load no longer owns the state, so the fresh range must end loading or it shimmers forever.
        #expect(viewModel.syncingData == false)
        #expect(topEarnerLoads.pending.count == 1)
    }

    @Test func test_didChangeSharedTimeRange_when_analytics_was_unavailable_and_new_range_is_fresh_then_card_shows_it() async throws {
        // Given
        let viewModel = makeViewModel(sharedTimeRange: .today)
        let load = Task { await viewModel.reloadDataIfNeeded(forceRefresh: true) }
        try await eventually { topEarnerLoads.pending.count == 1 }
        topEarnerLoads.pending[0].complete(.failure(DotcomError.noRestRoute()))
        await load.value
        try #require(viewModel.analyticsEnabled == false)
        DashboardTimestampStore.saveTimestamp(Date(), for: .topPerformers, at: StatsTimeRangeV4.thisMonth.timestampRange, store: timestampStore)

        // When
        changeSharedTimeRange(of: viewModel, to: .thisMonth)

        // Then
        // The unavailable state has no range picker, so the card can't recover on its own.
        try await eventually { viewModel.analyticsEnabled }
    }

    @Test func test_init_when_no_shared_range_then_keeps_its_own_saved_range() async throws {
        // Given
        topEarnerLoads.savedTimeRange = .thisWeek

        // When
        let viewModel = makeViewModel(sharedTimeRange: nil)
        try await eventually { viewModel.timeRange == .thisWeek }
        viewModel.didSelectTimeRange(.thisYear)
        try await eventually { topEarnerLoads.pending.count == 1 }
        topEarnerLoads.completeAll()

        // Then
        // With the flag off the card must behave as it does today.
        #expect(viewModel.timeRange == .thisYear)
        #expect(savedOwnTimeRanges == [.thisYear])
    }

    @Test func test_reloadDataIfNeeded_when_older_load_ends_after_newer_one_then_keeps_newer_state_and_still_reports_end() async throws {
        // Given
        let viewModel = makeViewModel(sharedTimeRange: .today)
        let olderLoad = Task { await viewModel.reloadDataIfNeeded(forceRefresh: true) }
        try await eventually { topEarnerLoads.pending.count == 1 }
        changeSharedTimeRange(of: viewModel, to: .thisMonth)
        try await eventually { topEarnerLoads.pending.count == 2 }

        // When
        topEarnerLoads.pending[1].complete(.success(.fake()))
        try await eventually { viewModel.syncingData == false }
        topEarnerLoads.pending[0].complete(.failure(DotcomError.noRestRoute()))
        await olderLoad.value

        // Then
        // The older range's failure must not replace what the card shows for the range now picked.
        #expect(viewModel.syncingData == false)
        #expect(viewModel.syncingError == nil)
        #expect(viewModel.analyticsEnabled)
        // Every loading-started event still needs its end, or load funnels count it as abandoned.
        try await eventually {
            events(named: "dynamic_dashboard_card_data_loading_failed").count == 1
                && events(named: "dynamic_dashboard_card_data_loading_completed").count == 1
        }
        #expect(events(named: "dynamic_dashboard_card_data_loading_started").count == 2)
        #expect(events(named: "dynamic_dashboard_card_data_loading_completed").count == 1)
        #expect(events(named: "dynamic_dashboard_card_data_loading_failed").count == 1)
    }

    @Test func test_reloadDataIfNeeded_when_older_load_ends_while_newer_one_runs_then_card_keeps_loading() async throws {
        // Given
        let viewModel = makeViewModel(sharedTimeRange: .today)
        let olderLoad = Task { await viewModel.reloadDataIfNeeded(forceRefresh: true) }
        try await eventually { topEarnerLoads.pending.count == 1 }
        changeSharedTimeRange(of: viewModel, to: .thisMonth)
        try await eventually { topEarnerLoads.pending.count == 2 }

        // When
        topEarnerLoads.pending[0].complete(.success(.fake()))
        await olderLoad.value

        // Then
        // The range now picked has no data yet, so the card must not leave its loading state.
        #expect(viewModel.syncingData)
        topEarnerLoads.pending[1].complete(.success(.fake()))
    }

    @Test func test_reloadDataIfNeeded_when_older_load_succeeds_after_range_change_then_loaded_event_has_older_range() async throws {
        // Given
        let viewModel = makeViewModel(sharedTimeRange: .today)
        let olderLoad = Task { await viewModel.reloadDataIfNeeded(forceRefresh: true) }
        try await eventually { topEarnerLoads.pending.count == 1 }
        changeSharedTimeRange(of: viewModel, to: .thisMonth)
        try await eventually { topEarnerLoads.pending.count == 2 }

        // When
        topEarnerLoads.completeAll()
        await olderLoad.value

        // Then
        // Each loaded event describes the data that load fetched, not the range picked since.
        try await eventually { loadedEventRanges.count == 2 }
        #expect(loadedEventRanges.sorted() == ["days", "months"])
    }

    @Test func test_reloadDataIfNeeded_when_storage_holds_more_items_than_the_limit_then_shows_only_the_limit() async throws {
        // Given
        storeTopEarnerStats(itemCount: 5, for: .today)
        DashboardTimestampStore.saveTimestamp(Date(), for: .topPerformers, at: StatsTimeRangeV4.today.timestampRange, store: timestampStore)
        let viewModel = makeViewModel(sharedTimeRange: .today, itemLimit: 2)

        // When
        await viewModel.reloadDataIfNeeded()

        // Then
        // An earlier 5-item request leaves 5 items stored, but the card shows only its limit.
        #expect(viewModel.periodViewModel.rows.count == 2)
    }
}

private extension TopPerformersDashboardViewModelSharedRangeTests {
    func makeViewModel(sharedTimeRange: StatsTimeRangeV4?,
                       itemLimit: Int = TopPerformersCardDataSyncUseCase.topEarnerStatsLimit) -> TopPerformersDashboardViewModel {
        TopPerformersDashboardViewModel(siteID: siteID,
                                        siteTimezone: .current,
                                        stores: stores,
                                        storageManager: storageManager,
                                        usageTracksEventEmitter: .init(),
                                        itemLimit: itemLimit,
                                        analytics: WooAnalytics(analyticsProvider: analyticsProvider),
                                        sharedTimeRange: sharedTimeRange,
                                        timestampStore: timestampStore)
    }

    func storeTopEarnerStats(itemCount: Int, for timeRange: StatsTimeRangeV4) {
        let latestDate = timeRange.latestDate(currentDate: Date(), siteTimezone: .current)
        let stats = TopEarnerStats.fake().copy(siteID: siteID,
                                               date: StatsStoreV4.buildDateString(from: latestDate, timeRange: timeRange),
                                               granularity: timeRange.topEarnerStatsGranularity,
                                               items: (1...itemCount).map { TopEarnerStatsItem.fake().copy(productID: Int64($0), quantity: $0) })
        storageManager.performAndSave({ storage in
            let storedStats = storage.insertNewObject(ofType: StorageTopEarnerStats.self)
            storedStats.update(with: stats)
            stats.items?.forEach { item in
                let storedItem = storage.insertNewObject(ofType: StorageTopEarnerStatsItem.self)
                storedItem.update(with: item)
                storedStats.addToItems(storedItem)
            }
        }, completion: nil, on: .main)
    }

    /// Mirrors My store, which moves the card to the new range and reloads it when the card shows.
    func changeSharedTimeRange(of viewModel: TopPerformersDashboardViewModel, to timeRange: StatsTimeRangeV4) {
        viewModel.didChangeSharedTimeRange(timeRange)
        Task { await viewModel.reloadDataIfNeeded() }
    }

    var hasLoadedOwnTimeRange: Bool {
        stores.receivedActions.contains { action in
            guard case .loadLastSelectedTopPerformersTimeRange = action as? AppSettingsAction else { return false }
            return true
        }
    }

    var savedOwnTimeRanges: [StatsTimeRangeV4] {
        stores.receivedActions.compactMap { action in
            guard case let .setLastSelectedTopPerformersTimeRange(_, timeRange) = action as? AppSettingsAction else { return nil }
            return timeRange
        }
    }

    func events(named name: String) -> [String] {
        analyticsProvider.receivedEvents.filter { $0 == name }
    }

    var loadedEventRanges: [String] {
        zip(analyticsProvider.receivedEvents, analyticsProvider.receivedProperties)
            .filter { $0.0 == "dashboard_top_performers_loaded" }
            .compactMap { $0.1["range"] as? String }
    }

    // Completion events are tracked on a background queue, so they land a little after the load returns.
    func eventually(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(2)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(condition())
    }
}

/// Holds top earner requests open so a test decides when, and in which order, each load ends.
private final class TopEarnerLoads {
    var pending: [(timeRange: StatsTimeRangeV4, complete: (Result<TopEarnerStats, Error>) -> Void)] = []
    var savedTimeRange: StatsTimeRangeV4?

    func completeAll() {
        pending.forEach { $0.complete(.success(.fake())) }
    }
}
