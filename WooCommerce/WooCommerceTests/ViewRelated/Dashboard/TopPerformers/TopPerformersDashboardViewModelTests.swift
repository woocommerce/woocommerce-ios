import XCTest
import Yosemite
import enum Networking.DotcomError
import enum Networking.NetworkError
@testable import WooCommerce

final class TopPerformersDashboardViewModelTests: XCTestCase {
    private let itemLimit = TopPerformersCardDataSyncUseCase.topEarnerStatsLimit

    @MainActor
    func test_dates_for_custom_range_are_correct_for_non_custom_time_range() throws {
        // Given
        let viewModel = TopPerformersDashboardViewModel(siteID: 123, siteTimezone: .current, usageTracksEventEmitter: .init(), itemLimit: itemLimit)

        // When
        viewModel.didSelectTimeRange(.thisWeek)

        // Then
        let now = Date()
        let startDateForCustomRange = viewModel.startDateForCustomRange
        let endDateForCustomRange = viewModel.endDateForCustomRange
        XCTAssertTrue(now.isSameDay(as: endDateForCustomRange))
        XCTAssertTrue(try XCTUnwrap(now.adding(days: -30)).isSameDay(as: startDateForCustomRange))
    }

    @MainActor
    func test_dates_for_custom_range_are_correct_for_custom_time_range() throws {
        // Given
        let viewModel = TopPerformersDashboardViewModel(siteID: 123, usageTracksEventEmitter: .init(), itemLimit: itemLimit)

        // When
        let startDate = try XCTUnwrap(Date().adding(days: -100))
        let endDate = try XCTUnwrap(Date().adding(days: -10))
        viewModel.didSelectTimeRange(.custom(from: startDate, to: endDate))

        // Then
        XCTAssertEqual(viewModel.startDateForCustomRange, startDate)
        XCTAssertEqual(viewModel.endDateForCustomRange, endDate)
    }

    @MainActor
    func test_loadLastTimeRange_is_fetched_upon_initialization() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            switch action {
            case let .loadLastSelectedTopPerformersTimeRange(_, onCompletion):
                onCompletion(StatsTimeRangeV4.thisWeek)
            default:
                break
            }
        }

        // When
        let viewModel = TopPerformersDashboardViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init(), itemLimit: itemLimit)

        // Then
        XCTAssertEqual(viewModel.timeRange, .today) // initial value
        waitUntil {
            viewModel.timeRange == .thisWeek
        }
    }

    @MainActor
    func test_saveLastTimeRange_is_triggered_when_updating_time_range() {
        // Given
        var savedTimeRange: StatsTimeRangeV4?
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            switch action {
            case let .setLastSelectedTopPerformersTimeRange(_, timeRange):
                savedTimeRange = timeRange
            default:
                break
            }
        }
        let viewModel = TopPerformersDashboardViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init(), itemLimit: itemLimit)

        // When
        viewModel.didSelectTimeRange(.thisYear)

        // Then
        XCTAssertEqual(savedTimeRange, .thisYear)
    }

    @MainActor
    func test_analyticsEnabled_is_updated_correctly_when_sync_stats_failed_with_noRestRoute_error() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockTopPerformersStats(with: stores, error: DotcomError.noRestRoute())

        // When
        let viewModel = TopPerformersDashboardViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init(), itemLimit: itemLimit)
        XCTAssertTrue(viewModel.analyticsEnabled) // Initial value

        // When
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertFalse(viewModel.analyticsEnabled)
    }

    @MainActor
    func test_analyticsEnabled_is_updated_correctly_when_sync_stats_failed_with_notFound_error() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockTopPerformersStats(with: stores, error: NetworkError.notFound(response: nil))

        // When
        let viewModel = TopPerformersDashboardViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init(), itemLimit: itemLimit)
        XCTAssertTrue(viewModel.analyticsEnabled) // Initial value

        // When
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertFalse(viewModel.analyticsEnabled)
    }

    @MainActor
    func test_reloadDataIfNeeded_when_data_is_fresh_after_a_failed_sync_then_clears_syncingError() async {
        // Given — a previous sync failed, and the range now has fresh cached data.
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockTopPerformersStats(with: stores, error: NetworkError.timeout())
        let viewModel = TopPerformersDashboardViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init(), itemLimit: itemLimit)
        await viewModel.reloadDataIfNeeded(forceRefresh: true)
        XCTAssertNotNil(viewModel.syncingError)
        DashboardTimestampStore.saveTimestamp(.now, for: .topPerformers, at: viewModel.timeRange.timestampRange)

        // When — non-forced reload serves the cached data.
        await viewModel.reloadDataIfNeeded(forceRefresh: false)

        // Then
        XCTAssertNil(viewModel.syncingError)

        DashboardTimestampStore.removeTimestamp(for: .topPerformers, at: viewModel.timeRange.timestampRange)
    }

    @MainActor
    func test_dismissTopPerformers_triggers_onDismiss() {
        // Given
        let viewModel = TopPerformersDashboardViewModel(siteID: 123, usageTracksEventEmitter: .init(), itemLimit: itemLimit)
        var onDismissTriggered = false
        viewModel.onDismiss = {
            onDismissTriggered = true
        }

        // When
        viewModel.dismissTopPerformers()

        // Then
        XCTAssertTrue(onDismissTriggered)
    }

    @MainActor
    func test_dismissTopPerformers_triggers_tracking_event() throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        let viewModel = TopPerformersDashboardViewModel(siteID: 123, usageTracksEventEmitter: .init(), itemLimit: itemLimit, analytics: analytics)

        // When
        viewModel.dismissTopPerformers()

        // Then
        let index = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(where: { $0 == "dynamic_dashboard_hide_card_tapped" }))
        let properties = analyticsProvider.receivedProperties[index] as? [String: AnyHashable]
        XCTAssertEqual(properties?["type"], "top_performers")
    }

    @MainActor
    func test_shouldShowAnalyticsImportUpdateModeInfoButton_when_setting_has_not_loaded_then_returns_false() {
        // Given
        let viewModel = TopPerformersDashboardViewModel(siteID: 123, usageTracksEventEmitter: .init(), itemLimit: itemLimit)

        // Then
        XCTAssertFalse(viewModel.shouldShowAnalyticsImportUpdateModeInfoButton)
    }

    @MainActor
    func test_shouldShowAnalyticsImportUpdateModeInfoButton_when_setting_has_loaded_then_returns_true() {
        // Given
        let viewModel = TopPerformersDashboardViewModel(siteID: 123, usageTracksEventEmitter: .init(), itemLimit: itemLimit)

        // When
        viewModel.setAnalyticsImportUpdateMode(.immediate)

        // Then
        XCTAssertTrue(viewModel.shouldShowAnalyticsImportUpdateModeInfoButton)
    }
}

private extension TopPerformersDashboardViewModelTests {
    func mockTopPerformersStats(with stores: MockStoresManager,
                                error: Error? = nil) {
        stores.whenReceivingAction(ofType: StatsActionV4.self) { action in
            switch action {
            case let .retrieveTopEarnerStats(_, _, _, _, _, _, _, _, completion):
                if let error {
                    completion(.failure(error))
                } else {
                    completion(.success(.fake()))
                }
            default:
                break
            }
        }
    }
}
