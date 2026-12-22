import XCTest
import Yosemite
import enum Storage.StatsVersion
import protocol WooFoundation.Analytics
import protocol Storage.StorageManagerType
import protocol Storage.StorageType
import enum Networking.DotcomError
import enum Networking.NetworkError
import YosemiteTestHelpers
@testable import WooCommerce


final class StorePerformanceViewModelTests: XCTestCase {
    private var storageManager: MockStorageManager!
    private var storage: StorageType {
        storageManager.viewStorage
    }

    override func setUp() {
        super.setUp()
        storageManager = MockStorageManager()
    }

    override func tearDown() {
        storageManager = nil
        super.tearDown()
    }

    @MainActor
    func test_dates_for_custom_range_are_correct_for_non_custom_time_range() throws {
        // Given
        let viewModel = StorePerformanceViewModel(siteID: 123, siteTimezone: .current, usageTracksEventEmitter: .init())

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
        let viewModel = StorePerformanceViewModel(siteID: 123, usageTracksEventEmitter: .init())

        // When
        let startDate = try XCTUnwrap(Date().adding(days: -100))
        let endDate = try XCTUnwrap(Date().adding(days: -10))
        viewModel.didSelectTimeRange(.custom(from: startDate, to: endDate))

        // Then
        XCTAssertEqual(viewModel.startDateForCustomRange, startDate)
        XCTAssertEqual(viewModel.endDateForCustomRange, endDate)
    }

    @MainActor
    func test_granularityText_is_nil_for_non_custom_time_range() {
        // Given
        let viewModel = StorePerformanceViewModel(siteID: 123, usageTracksEventEmitter: .init())

        // When
        viewModel.didSelectTimeRange(.thisWeek)

        // Then
        XCTAssertNil(viewModel.granularityText)
    }

    @MainActor
    func test_granularityText_is_not_nil_for_custom_time_range() throws {
        // Given
        let viewModel = StorePerformanceViewModel(siteID: 123, usageTracksEventEmitter: .init())

        // When
        let startDate = try XCTUnwrap(Date().adding(days: -100))
        let endDate = try XCTUnwrap(Date().adding(days: -10))
        viewModel.didSelectTimeRange(.custom(from: startDate, to: endDate))

        // Then
        XCTAssertNotNil(viewModel.granularityText)
    }

    @MainActor
    func test_loadLastTimeRange_is_fetched_upon_initialization() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            switch action {
            case let .loadLastSelectedPerformanceTimeRange(_, onCompletion):
                onCompletion(StatsTimeRangeV4.thisWeek)
            default:
                break
            }
        }

        // When
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())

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
            case let .setLastSelectedPerformanceTimeRange(_, timeRange):
                savedTimeRange = timeRange
            default:
                break
            }
        }
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())

        // When
        viewModel.didSelectTimeRange(.thisYear)

        // Then
        XCTAssertEqual(savedTimeRange, .thisYear)
    }

    @MainActor
    func test_shouldHighlightStats_is_updated_correctly() {
        // Given
        let viewModel = StorePerformanceViewModel(siteID: 123, usageTracksEventEmitter: .init())

        // When
        viewModel.didSelectStatsInterval(at: 1)

        // Then
        waitUntil {
            viewModel.shouldHighlightStats == true
        }

        // When
        viewModel.didSelectStatsInterval(at: nil)

        // Then
        waitUntil {
            viewModel.shouldHighlightStats == false
        }

        // When
        viewModel.didSelectStatsInterval(at: 2)

        // Then
        waitUntil {
            viewModel.shouldHighlightStats == true
        }

        // When
        viewModel.didSelectTimeRange(.thisMonth)

        // Then
        waitUntil {
            viewModel.shouldHighlightStats == false
        }
    }

    @MainActor
    func test_analyticsEnabled_is_updated_correctly_when_sync_stats_failed_with_noRestRoute_error() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores, retrieveStatsError: DotcomError.noRestRoute())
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
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores, retrieveStatsError: NetworkError.notFound(response: nil))
        XCTAssertTrue(viewModel.analyticsEnabled) // Initial value

        // When
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertFalse(viewModel.analyticsEnabled)
    }

    @MainActor
    func test_siteVisitStatMode_is_default_if_syncing_stats_succeeds_for_non_custom_time_range() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores)

        // When
        viewModel.didSelectTimeRange(.thisMonth)
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertEqual(viewModel.siteVisitStatMode, .default)
    }

    @MainActor
    func test_siteVisitStatMode_is_default_if_syncing_stats_succeeds_with_custom_time_range_of_same_day_for_jetpack_site() async throws {
        // Given
        let defaultSite = Site.fake().copy(isJetpackThePluginInstalled: true,
                                           isJetpackConnected: true)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: defaultSite))
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores)

        // When
        let endDate = Date().endOfDay(timezone: .current)
        let startDate = Date().startOfDay(timezone: .current)
        viewModel.didSelectTimeRange(.custom(from: startDate, to: endDate))
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertEqual(viewModel.siteVisitStatMode, .default)
    }

    @MainActor
    func test_siteVisitStatMode_is_redactedDueToCustomRange_if_syncing_stats_succeeds_with_custom_time_range_longer_than_1_day_for_jetpack_site() async throws {
        // Given
        let defaultSite = Site.fake().copy(isJetpackThePluginInstalled: true,
                                           isJetpackConnected: true)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: defaultSite))
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores)

        // When
        let endDate = Date()
        let startDate = try XCTUnwrap(endDate.adding(days: -10))
        viewModel.didSelectTimeRange(.custom(from: startDate, to: endDate))
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertEqual(viewModel.siteVisitStatMode, .redactedDueToCustomRange)
    }

    @MainActor
    func test_siteVisitStatMode_is_redactedDueToJetpack_if_syncing_stats_succeeds_with_custom_time_range_for_jcp_site() async throws {
        // Given
        let defaultSite = Site.fake().copy(isJetpackThePluginInstalled: false,
                                           isJetpackConnected: true)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: defaultSite))
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores)

        // When
        let endDate = Date()
        let startDate = try XCTUnwrap(endDate.adding(days: -10))
        viewModel.didSelectTimeRange(.custom(from: startDate, to: endDate))
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertEqual(viewModel.siteVisitStatMode, .redactedDueToJetpack)
    }

    @MainActor
    func test_siteVisitStatMode_is_hidden_if_syncing_stats_succeeds_with_custom_time_range_for_non_jetpack_site() async throws {
        // Given
        let defaultSite = Site.fake().copy(isJetpackThePluginInstalled: false,
                                           isJetpackConnected: false)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: defaultSite))
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores)

        // When
        let endDate = Date()
        let startDate = try XCTUnwrap(endDate.adding(days: -10))
        viewModel.didSelectTimeRange(.custom(from: startDate, to: endDate))
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertEqual(viewModel.siteVisitStatMode, .hidden)
    }

    @MainActor
    func test_siteVisitStatMode_is_hidden_if_syncing_stats_failed_with_noPermission_error() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores, visitorStatsError: SiteStatsStoreError.noPermission)

        // When
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertEqual(viewModel.siteVisitStatMode, .hidden)
    }

    @MainActor
    func test_siteVisitStatMode_is_hidden_if_syncing_stats_failed_with_statsModuleDisabled_error_for_non_JCP_site() async {
        // Given
        let defaultSite = Site.fake().copy(isJetpackThePluginInstalled: false,
                                           isJetpackConnected: false)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: defaultSite))
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores, visitorStatsError: SiteStatsStoreError.statsModuleDisabled)

        // When
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertEqual(viewModel.siteVisitStatMode, .hidden)
    }

    @MainActor
    func test_siteVisitStatMode_is_redactedDueToJetpack_if_syncing_stats_failed_with_statsModuleDisabled_error_for_JCP_site() async {
        // Given
        let defaultSite = Site.fake().copy(isJetpackThePluginInstalled: false,
                                           isJetpackConnected: true)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: defaultSite))
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores, visitorStatsError: SiteStatsStoreError.statsModuleDisabled)

        // When
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertEqual(viewModel.siteVisitStatMode, .redactedDueToJetpack)
    }

    @MainActor
    func test_reloadDataIfNeeded_when_only_visitor_stats_fail_then_hides_visit_stats_without_loadingError() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores)
        await viewModel.reloadDataIfNeeded(forceRefresh: true)
        XCTAssertEqual(viewModel.siteVisitStatMode, .default)
        mockSyncAllStats(with: stores, visitorStatsError: SiteStatsStoreError.unknown)

        // When
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertNil(viewModel.loadingError)
        XCTAssertTrue(viewModel.analyticsEnabled)
        XCTAssertEqual(viewModel.siteVisitStatMode, .hidden)
    }

    @MainActor
    func test_reloadDataIfNeeded_when_only_site_summary_stats_fail_then_hides_visit_stats_without_loadingError() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores)
        await viewModel.reloadDataIfNeeded(forceRefresh: true)
        XCTAssertEqual(viewModel.siteVisitStatMode, .default)
        mockSyncAllStats(with: stores, siteSummaryStatsError: SiteStatsStoreError.jetpackNotConnected)

        // When
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertNil(viewModel.loadingError)
        XCTAssertEqual(viewModel.siteVisitStatMode, .hidden)
    }

    @MainActor
    func test_reloadDataIfNeeded_when_revenue_and_visitor_stats_fail_then_sets_loadingError_from_revenue_stats() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores, retrieveStatsError: NetworkError.timeout(), visitorStatsError: SiteStatsStoreError.unknown)

        // When
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        let error = try XCTUnwrap(viewModel.loadingError)
        XCTAssertTrue(error is NetworkError)
    }

    @MainActor
    func test_reloadDataIfNeeded_when_visitor_stats_recover_after_failing_then_siteVisitStatMode_is_default() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores, visitorStatsError: SiteStatsStoreError.unknown)
        await viewModel.reloadDataIfNeeded(forceRefresh: true)
        XCTAssertEqual(viewModel.siteVisitStatMode, .hidden)
        mockSyncAllStats(with: stores)

        // When
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then
        XCTAssertEqual(viewModel.siteVisitStatMode, .default)
    }

    @MainActor
    func test_reloadDataIfNeeded_when_visitor_stats_failed_after_a_fresh_sync_then_syncs_again_instead_of_showing_cached_visit_stats() async {
        // Given — a full sync leaves a fresh timestamp, then a forced refresh fails to load visitor stats.
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores)
        await viewModel.reloadDataIfNeeded(forceRefresh: true)
        XCTAssertTrue(DashboardTimestampStore.isTimestampFresh(for: .performance, at: viewModel.timeRange.timestampRange))
        mockSyncAllStats(with: stores, visitorStatsError: SiteStatsStoreError.unknown)
        await viewModel.reloadDataIfNeeded(forceRefresh: true)
        let requestCountAfterFailure = visitStatsRequestCount(in: stores)

        // When — visitor stats keep failing on a non-forced reload.
        await viewModel.reloadDataIfNeeded(forceRefresh: false)

        // Then
        XCTAssertEqual(visitStatsRequestCount(in: stores), requestCountAfterFailure + 1)
        XCTAssertEqual(viewModel.siteVisitStatMode, .hidden)

        // When — visitor stats load again on the next non-forced reload.
        mockSyncAllStats(with: stores)
        await viewModel.reloadDataIfNeeded(forceRefresh: false)

        // Then
        XCTAssertEqual(visitStatsRequestCount(in: stores), requestCountAfterFailure + 2)
        XCTAssertEqual(viewModel.siteVisitStatMode, .default)

        DashboardTimestampStore.removeTimestamp(for: .performance, at: viewModel.timeRange.timestampRange)
    }

    @MainActor
    func test_reloadDataIfNeeded_when_returning_to_a_range_whose_visitor_stats_failed_then_syncs_that_range_again() async {
        // Given — Today has a fresh full sync, then its visitor stats fail on a forced refresh.
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores)
        await viewModel.reloadDataIfNeeded(forceRefresh: true)
        mockSyncAllStats(with: stores, visitorStatsError: SiteStatsStoreError.unknown)
        await viewModel.reloadDataIfNeeded(forceRefresh: true)
        XCTAssertEqual(viewModel.siteVisitStatMode, .hidden)

        // Another range loads fine in the meantime.
        mockSyncAllStats(with: stores)
        viewModel.didSelectTimeRange(.thisWeek)
        await viewModel.reloadDataIfNeeded()
        XCTAssertEqual(viewModel.siteVisitStatMode, .default)
        let todayRequestCount = visitStatsRequestCount(in: stores, timeRange: .today)

        // When
        mockSyncAllStats(with: stores, visitorStatsError: SiteStatsStoreError.unknown)
        viewModel.didSelectTimeRange(.today)
        await viewModel.reloadDataIfNeeded()

        // Then
        XCTAssertGreaterThan(visitStatsRequestCount(in: stores, timeRange: .today), todayRequestCount)
        XCTAssertEqual(viewModel.siteVisitStatMode, .hidden)

        DashboardTimestampStore.removeTimestamp(for: .performance, at: .today)
        DashboardTimestampStore.removeTimestamp(for: .performance, at: .week)
    }

    @MainActor
    func test_didSelectStatsInterval_when_visitor_stats_failed_for_custom_range_then_visit_stats_stay_hidden() async throws {
        // Given
        let defaultSite = Site.fake().copy(isJetpackThePluginInstalled: true,
                                           isJetpackConnected: true)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: defaultSite))
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        mockSyncAllStats(with: stores, visitorStatsError: SiteStatsStoreError.unknown)
        let endDate = Date()
        let startDate = try XCTUnwrap(endDate.adding(days: -10))
        viewModel.didSelectTimeRange(.custom(from: startDate, to: endDate))
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // When
        viewModel.didSelectStatsInterval(at: 1)
        let modeWhenSelected = viewModel.siteVisitStatMode
        viewModel.didSelectStatsInterval(at: nil)

        // Then
        XCTAssertEqual(modeWhenSelected, .hidden)
        XCTAssertEqual(viewModel.siteVisitStatMode, .hidden)
    }

    @MainActor
    func test_hideStorePerformance_triggers_onDismiss() {
        // Given
        let viewModel = StorePerformanceViewModel(siteID: 123, usageTracksEventEmitter: .init())
        var onDismissTriggered = false
        viewModel.onDismiss = {
            onDismissTriggered = true
        }

        // When
        viewModel.hideStorePerformance()

        // Then
        XCTAssertTrue(onDismissTriggered)
    }

    @MainActor
    func test_hideStorePerformance_triggers_tracking_event() throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        let viewModel = StorePerformanceViewModel(siteID: 123, usageTracksEventEmitter: .init(), analytics: analytics)

        // When
        viewModel.hideStorePerformance()

        // Then
        let index = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(where: { $0 == "dynamic_dashboard_hide_card_tapped" }))
        let properties = analyticsProvider.receivedProperties[index] as? [String: AnyHashable]
        XCTAssertEqual(properties?["type"], "performance")
    }

    @MainActor
    func test_shouldShowAnalyticsImportUpdateModeInfoButton_when_setting_has_not_loaded_then_returns_false() {
        // Given
        let viewModel = StorePerformanceViewModel(siteID: 123, usageTracksEventEmitter: .init())

        // Then
        XCTAssertFalse(viewModel.shouldShowAnalyticsImportUpdateModeInfoButton)
    }

    @MainActor
    func test_shouldShowAnalyticsImportUpdateModeInfoButton_when_setting_has_loaded_then_returns_true() {
        // Given
        let viewModel = StorePerformanceViewModel(siteID: 123, usageTracksEventEmitter: .init())

        // When
        viewModel.setAnalyticsImportUpdateMode(.immediate)

        // Then
        XCTAssertTrue(viewModel.shouldShowAnalyticsImportUpdateModeInfoButton)
    }

    // MARK: - Order type bottom sheet

    @MainActor
    func test_orderType_when_cached_SiteSetting_exists_then_seeded_synchronously_on_init() {
        // Given — a previously persisted analytics order date type for this site.
        let cachedSetting = SiteSetting.fake().copy(siteID: 123,
                                                    settingID: "woocommerce_date_type",
                                                    value: AnalyticsOrderDateType.allOrders.rawValue,
                                                    settingGroupKey: "wc_admin")
        storageManager.insertSampleSiteSetting(readOnlySiteSetting: cachedSetting)
        let stores = MockStoresManager(sessionManager: .makeForTesting())

        // When
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())

        // Then — the cached value seeds `orderType` synchronously, before any network round-trip.
        XCTAssertEqual(viewModel.orderType, .allOrders)
    }

    @MainActor
    func test_orderType_when_loadOrderType_succeeds_then_value_is_published() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsOrderDateType(_, onCompletion):
                onCompletion(.success(.completed))
            default:
                break
            }
        }

        // When
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())

        // Then
        XCTAssertEqual(viewModel.orderType, .paid) // initial fallback (no cached SiteSetting)
        waitUntil {
            viewModel.orderType == .completed
        }
    }

    @MainActor
    func test_orderType_when_loadOrderType_fails_then_value_falls_back_to_paid() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsOrderDateType(_, onCompletion):
                onCompletion(.failure(NetworkError.unacceptableStatusCode(statusCode: 500)))
            default:
                break
            }
        }

        // When
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())

        // Then — orderType remains the default `.paid` after failed fetch
        XCTAssertEqual(viewModel.orderType, .paid)
    }

    @MainActor
    func test_handleOrderTypeSelection_when_value_matches_current_then_no_action_dispatched_and_returns_true() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        var updateActionDispatched = false
        mockOrderTypeSettings(with: stores, onUpdate: { _ in updateActionDispatched = true })
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())

        // When
        let shouldDismiss = await viewModel.handleOrderTypeSelection(.paid)

        // Then
        XCTAssertTrue(shouldDismiss)
        XCTAssertFalse(updateActionDispatched)
        XCTAssertNil(viewModel.orderTypeUpdateError)
    }

    @MainActor
    func test_handleOrderTypeSelection_when_save_succeeds_then_orderType_is_updated_and_returns_true() async {
        // Given
        var receivedValue: AnalyticsOrderDateType?
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockOrderTypeSettings(with: stores, onUpdate: { receivedValue = $0 })
        // Stub stats actions so reloadDataIfNeeded(forceRefresh:) doesn't hang.
        mockSyncAllStats(with: stores)
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())

        // When
        let shouldDismiss = await viewModel.handleOrderTypeSelection(.completed)

        // Then
        XCTAssertTrue(shouldDismiss)
        XCTAssertEqual(receivedValue, .completed)
        XCTAssertEqual(viewModel.orderType, .completed)
        XCTAssertNil(viewModel.orderTypeUpdateError)
        XCTAssertNil(viewModel.updatingOrderType)
    }

    @MainActor
    func test_handleOrderTypeSelection_when_save_fails_then_error_is_set_and_returns_false() async {
        // Given
        let expectedError = NetworkError.unacceptableStatusCode(statusCode: 500)
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockOrderTypeSettings(with: stores, updateError: expectedError)
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())

        // When
        let shouldDismiss = await viewModel.handleOrderTypeSelection(.allOrders)

        // Then
        XCTAssertFalse(shouldDismiss)
        XCTAssertEqual(viewModel.orderType, .paid)
        XCTAssertEqual(viewModel.orderTypeUpdateError as? NetworkError, expectedError)
        XCTAssertNil(viewModel.updatingOrderType)
    }

    @MainActor
    func test_handleOrderTypeSelection_while_save_is_in_flight_then_updatingOrderType_reflects_new_type() async {
        // Given — hold the update-action completion so the save suspends mid-flight.
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        var pendingUpdateCompletion: ((Result<Void, Error>) -> Void)?
        let updateActionDispatched = expectation(description: "update action dispatched")
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case .retrieveAnalyticsOrderDateType(_, let onCompletion):
                onCompletion(.success(.paid))
            case let .updateAnalyticsOrderDateType(_, _, onCompletion):
                pendingUpdateCompletion = onCompletion
                updateActionDispatched.fulfill()
            default:
                break
            }
        }
        // Stub stats actions so the post-save reload doesn't hang.
        mockSyncAllStats(with: stores)
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())
        XCTAssertNil(viewModel.updatingOrderType)

        // When — kick off the selection; it suspends waiting on `pendingUpdateCompletion`.
        let task = Task { @MainActor in
            await viewModel.handleOrderTypeSelection(.completed)
        }
        await fulfillment(of: [updateActionDispatched], timeout: 1)

        // Then — while the save is in flight, the in-flight type is exposed for the bottom sheet row spinner.
        XCTAssertEqual(viewModel.updatingOrderType, .completed)

        // Cleanup — release the suspended save and verify the in-flight state clears.
        pendingUpdateCompletion?(.success(()))
        _ = await task.value
        XCTAssertNil(viewModel.updatingOrderType)
    }

    @MainActor
    func test_handleOrderTypeSelection_when_save_succeeds_then_tracks_selected_event_with_type_and_option() async throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockOrderTypeSettings(with: stores)
        mockSyncAllStats(with: stores)
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init(),
                                                  analytics: analytics)

        // When
        _ = await viewModel.handleOrderTypeSelection(.allOrders)

        // Then
        let index = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(where: { $0 == "dashboard_stats_order_date_type_selected" }))
        let properties = analyticsProvider.receivedProperties[index] as? [String: AnyHashable]
        XCTAssertEqual(properties?["type"], "dashboard_stats")
        XCTAssertEqual(properties?["option"], "date_created")
    }

    @MainActor
    func test_handleOrderTypeSelection_when_save_fails_then_does_not_track_selected_event() async {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockOrderTypeSettings(with: stores, updateError: NetworkError.unacceptableStatusCode(statusCode: 500))
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init(),
                                                  analytics: analytics)

        // When
        _ = await viewModel.handleOrderTypeSelection(.completed)

        // Then
        XCTAssertFalse(analyticsProvider.receivedEvents.contains("dashboard_stats_order_date_type_selected"))
        XCTAssertTrue(analyticsProvider.receivedEvents.contains("dashboard_stats_order_date_type_update_failed"))
    }

    @MainActor
    func test_trackOrderDateTypeSelectorTapped_tracks_selector_event_with_type_property() throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        let viewModel = StorePerformanceViewModel(siteID: 123, usageTracksEventEmitter: .init(), analytics: analytics)

        // When
        viewModel.trackOrderDateTypeSelectorTapped()

        // Then
        let index = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(where: { $0 == "dashboard_stats_order_date_type_selector_tapped" }))
        let properties = analyticsProvider.receivedProperties[index] as? [String: AnyHashable]
        XCTAssertEqual(properties?["type"], "dashboard_stats")
    }

    @MainActor
    func test_given_existing_cached_data_when_timestamp_is_fresh_then_cached_data_is_shown() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let siteID: Int64 = 123
        let currentDate = Date()
        let dateFormatter = DateFormatter.Stats.statsDayFormatter
        let timeRange: StatsTimeRangeV4 = .today

        // Set up timestamp for .today time range since viewModel defaults to .today
        DashboardTimestampStore.saveTimestamp(currentDate,
                                            for: .performance,
                                            at: .today)

        let viewModel = StorePerformanceViewModel(
            siteID: siteID,
            stores: stores,
            storageManager: storageManager,
            usageTracksEventEmitter: .init()
        )

        // Populate sample data
        let siteVisitStats = Yosemite.SiteVisitStats.fake().copy(siteID: siteID, items: [ .fake().copy(visitors: 17) ])
        insertSiteVisitStats(siteVisitStats, timeRange: timeRange)

        let orderStats = OrderStatsV4(siteID: siteID,
                                      granularity: .daily,
                                      totals: .fake().copy(totalOrders: 3, grossRevenue: 6220.7),
                                      intervals: [
                                          OrderStatsV4Interval(
                                              interval: dateFormatter.string(from: currentDate),
                                              dateStart: dateFormatter.string(from: currentDate) + " 00:00:00",
                                              dateEnd: dateFormatter.string(from: currentDate) + " 23:59:59",
                                              subtotals: OrderStatsV4Totals(
                                                  totalOrders: 3,
                                                  totalItemsSold: 5,
                                                  grossRevenue: 800,
                                                  grossSales: 0,
                                                  netRevenue: 800,
                                                  averageOrderValue: 266
                                              )
                                          )
                                      ])
        insertOrderStats(orderStats, timeRange: timeRange)


        let dateString = StatsStoreV4.buildDateString(from: Date(), timeRange: .today)
        let siteSummaryStats = Yosemite.SiteSummaryStats.fake().copy(siteID: siteID, date: dateString, visitors: 22)
        insertSiteSummaryStats(siteSummaryStats, timeRange: timeRange)

        // When
        XCTAssertEqual(viewModel.siteVisitStatMode, .hidden)
        await viewModel.reloadDataIfNeeded(forceRefresh: false)

        // Then
        XCTAssertEqual(viewModel.siteVisitStatMode, .default) // Should be changed from `.hidden`

        // Cleanup
        DashboardTimestampStore.removeTimestamp(for: .performance, at: .today)
    }

    // MARK: Revenue type segmented control

    @MainActor
    func test_revenueType_when_load_returns_value_then_published() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            switch action {
            case let .loadLastSelectedDashboardRevenueStatsType(_, onCompletion):
                onCompletion(.gross)
            default:
                break
            }
        }

        // When
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())

        // Then
        XCTAssertEqual(viewModel.revenueType, .total) // initial fallback
        waitUntil {
            viewModel.revenueType == .gross
        }
    }

    @MainActor
    func test_revenueStatsText_when_saved_revenue_type_loads_then_shows_that_type() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            guard case let .loadLastSelectedDashboardRevenueStatsType(_, onCompletion) = action else { return }
            onCompletion(.net)
        }
        let viewModel = makeSharedRangeViewModel(stores: stores, timeRange: .lastYear)
        waitUntil { viewModel.revenueType == .net }

        // When
        insertOrderStats(OrderStatsV4(siteID: 123,
                                      granularity: .monthly,
                                      totals: .fake().copy(grossRevenue: 500, netRevenue: 450),
                                      intervals: []),
                         timeRange: .lastYear)
        waitUntil { viewModel.revenueStatsText != "-" }

        // Then: the number must match the type selected above it.
        XCTAssertTrue(viewModel.revenueStatsText.contains("450"), viewModel.revenueStatsText)
    }

    @MainActor
    func test_didSelectRevenueType_when_new_type_then_persists_and_clears_chart_selection() {
        // Given
        var savedRevenueType: DashboardRevenueStatsType?
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            switch action {
            case let .setLastSelectedDashboardRevenueStatsType(_, revenueType):
                savedRevenueType = revenueType
            default:
                break
            }
        }
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        viewModel.didSelectStatsInterval(at: 1)

        // When
        viewModel.didSelectRevenueType(.net)

        // Then
        XCTAssertEqual(viewModel.revenueType, .net)
        XCTAssertEqual(savedRevenueType, .net)
        // Switching the metric clears the highlighted chart point so the card header reverts to the period total.
        waitUntil {
            viewModel.shouldHighlightStats == false
        }
    }

    @MainActor
    func test_didSelectRevenueType_when_same_type_then_noop() {
        // Given
        var saveCallCount = 0
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            switch action {
            case .setLastSelectedDashboardRevenueStatsType:
                saveCallCount += 1
            default:
                break
            }
        }
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        XCTAssertEqual(viewModel.revenueType, .total)

        // When
        viewModel.didSelectRevenueType(.total)

        // Then — no save dispatched, no event tracked.
        XCTAssertEqual(saveCallCount, 0)
    }

    @MainActor
    func test_didSelectRevenueType_after_async_loaders_resolve_then_chart_data_persists_for_new_metric() {
        // Given — the user has saved `.thisMonth` as the last range, so init creates two
        // period view models: one for the initial `.today`, then one for `.thisMonth`. Without the
        // periodViewModelSubscriptions cleanup, the initial `.today` VM's chart pipeline leaks and
        // overwrites `$statsIntervalData` with empty data on every metric switch.
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            switch action {
            case let .loadLastSelectedPerformanceTimeRange(_, onCompletion):
                onCompletion(.thisMonth)
            case let .loadLastSelectedDashboardRevenueStatsType(_, onCompletion):
                onCompletion(.total) // user starts on .total
            default:
                break
            }
        }

        // Insert stats so .thisMonth has non-zero values for ALL three metrics in subtotals.
        let interval = OrderStatsV4Interval(interval: "2025-04-01",
                                            dateStart: "2025-04-01 00:00:00",
                                            dateEnd: "2025-04-30 23:59:59",
                                            subtotals: .fake().copy(grossRevenue: 500,
                                                                    grossSales: 480,
                                                                    netRevenue: 450))
        let orderStats = OrderStatsV4(siteID: 123,
                                      granularity: .monthly,
                                      totals: .fake().copy(grossRevenue: 500, grossSales: 480, netRevenue: 450),
                                      intervals: [interval])

        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())

        // Wait for the async timeRange load to settle, then insert the .thisMonth stats so
        // the period view model's results controller picks them up.
        waitUntil { viewModel.timeRange == .thisMonth }
        insertOrderStats(orderStats, timeRange: .thisMonth)

        // Confirm initial state: `.total` shows data.
        waitUntil { viewModel.hasRevenue == true }
        XCTAssertEqual(viewModel.revenueType, .total)
        XCTAssertTrue(viewModel.hasRevenue, "Initial .total should show data")

        // When — switch to `.net`.
        viewModel.didSelectRevenueType(.net)

        // Then — chart data should still be present (subtotals.netRevenue = 450).
        XCTAssertEqual(viewModel.revenueType, .net)
        XCTAssertTrue(viewModel.hasRevenue, "After switching to .net, chart should still show data — netRevenue=450 is non-zero")
    }

    @MainActor
    func test_didSelectRevenueType_then_tracks_event_with_option_property() throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  usageTracksEventEmitter: .init(),
                                                  analytics: analytics)

        // When
        viewModel.didSelectRevenueType(.gross)

        // Then
        XCTAssertTrue(analyticsProvider.receivedEvents.contains("dashboard_stats_revenue_type_selected"))
        let properties = try XCTUnwrap(analyticsProvider.receivedProperties.last as? [String: AnyHashable])
        XCTAssertEqual(properties["option"] as? String, "gross")
        XCTAssertEqual(properties["type"] as? String, "dashboard_stats")
    }

    @MainActor
    func test_didSelectStatsInterval_emits_chart_selection_reset_signal_only_when_index_is_nil() {
        // Given
        let viewModel = StorePerformanceViewModel(siteID: 123, usageTracksEventEmitter: .init())
        var resetCount = 0
        let cancellable = viewModel.chartSelectionResetPublisher.sink { resetCount += 1 }

        // When — selecting a point should not fire the signal.
        viewModel.didSelectStatsInterval(at: 1)

        // Then
        XCTAssertEqual(resetCount, 0)

        // When — clearing the selection should fire it.
        viewModel.didSelectStatsInterval(at: nil)

        // Then
        XCTAssertEqual(resetCount, 1)

        cancellable.cancel()
    }

    @MainActor
    func test_reloadDataIfNeeded_when_forceRefresh_then_clears_chart_selection() async {
        // Given — a chart point is selected (PTR baseline).
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockSyncAllStats(with: stores)
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        viewModel.didSelectStatsInterval(at: 1)
        XCTAssertTrue(viewModel.shouldHighlightStats)
        var resetCount = 0
        let cancellable = viewModel.chartSelectionResetPublisher.sink { resetCount += 1 }

        // When
        await viewModel.reloadDataIfNeeded(forceRefresh: true)

        // Then — header reverts and the chart reset signal fired exactly once.
        XCTAssertFalse(viewModel.shouldHighlightStats)
        XCTAssertEqual(resetCount, 1)

        cancellable.cancel()
    }

    @MainActor
    func test_reloadDataIfNeeded_when_data_is_fresh_then_does_not_clear_chart_selection() async {
        // Given — a chart point is selected and the cached timestamp is fresh.
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockSyncAllStats(with: stores)
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        viewModel.didSelectStatsInterval(at: 1)
        XCTAssertTrue(viewModel.shouldHighlightStats)
        DashboardTimestampStore.saveTimestamp(.now, for: .performance, at: viewModel.timeRange.timestampRange)
        var resetCount = 0
        let cancellable = viewModel.chartSelectionResetPublisher.sink { resetCount += 1 }

        // When — non-forced reload short-circuits.
        await viewModel.reloadDataIfNeeded(forceRefresh: false)

        // Then — selection preserved; only forced refreshes invalidate it.
        XCTAssertTrue(viewModel.shouldHighlightStats)
        XCTAssertEqual(resetCount, 0)

        cancellable.cancel()
        DashboardTimestampStore.removeTimestamp(for: .performance, at: viewModel.timeRange.timestampRange)
    }

    @MainActor
    func test_reloadDataIfNeeded_when_data_is_fresh_after_a_failed_sync_then_clears_loadingError() async {
        // Given — a previous sync failed, and the range now has fresh cached data.
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockSyncAllStats(with: stores, retrieveStatsError: NetworkError.timeout())
        let viewModel = StorePerformanceViewModel(siteID: 123, stores: stores, usageTracksEventEmitter: .init())
        await viewModel.reloadDataIfNeeded(forceRefresh: true)
        XCTAssertNotNil(viewModel.loadingError)
        DashboardTimestampStore.saveTimestamp(.now, for: .performance, at: viewModel.timeRange.timestampRange)

        // When — non-forced reload serves the cached data.
        await viewModel.reloadDataIfNeeded(forceRefresh: false)

        // Then
        XCTAssertNil(viewModel.loadingError)

        DashboardTimestampStore.removeTimestamp(for: .performance, at: viewModel.timeRange.timestampRange)
    }

    @MainActor
    func test_didSelectTimeRange_when_new_range_has_no_stats_then_timeRangeText_describes_the_new_range() throws {
        // Given
        let viewModel = StorePerformanceViewModel(siteID: 123, siteTimezone: .current, usageTracksEventEmitter: .init())

        // When
        viewModel.didSelectTimeRange(.thisYear)

        // Then
        let expectedText = try XCTUnwrap(StatsTimeRangeBarViewModel(timeRange: .thisYear, timezone: .current)).timeRangeText
        XCTAssertEqual(viewModel.timeRangeText, expectedText)
    }

    @MainActor
    func test_handleOrderTypeSelection_when_save_succeeds_then_clears_chart_selection() async {
        // Given — a chart point is selected before the merchant changes the order type.
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockOrderTypeSettings(with: stores)
        mockSyncAllStats(with: stores)
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())
        viewModel.didSelectStatsInterval(at: 1)
        XCTAssertTrue(viewModel.shouldHighlightStats)
        var resetCount = 0
        let cancellable = viewModel.chartSelectionResetPublisher.sink { resetCount += 1 }

        // When
        let shouldDismiss = await viewModel.handleOrderTypeSelection(.completed)

        // Then — successful save triggers the post-save force refresh, which clears selection.
        XCTAssertTrue(shouldDismiss)
        XCTAssertFalse(viewModel.shouldHighlightStats)
        XCTAssertEqual(resetCount, 1)

        cancellable.cancel()
    }

    @MainActor
    func test_handleOrderTypeSelection_when_save_succeeds_then_other_time_ranges_are_no_longer_fresh() async {
        // Given — every range was synced recently under the old order type.
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockOrderTypeSettings(with: stores)
        mockSyncAllStats(with: stores)
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())
        let ranges = DashboardTimestampStore.TimeRange.allCases
        ranges.forEach { DashboardTimestampStore.saveTimestamp(.now, for: .performance, at: $0) }

        // When
        _ = await viewModel.handleOrderTypeSelection(.completed)

        // Then — their cached stats use the old order type, so switching to them must refetch.
        for range in ranges where range != viewModel.timeRange.timestampRange {
            XCTAssertFalse(DashboardTimestampStore.isTimestampFresh(for: .performance, at: range), "\(range) is still fresh")
        }

        ranges.forEach { DashboardTimestampStore.removeTimestamp(for: .performance, at: $0) }
    }

    @MainActor
    func test_loadOrderType_when_server_type_differs_then_cached_ranges_are_dropped_and_current_range_reloads() {
        // Given — cached stats for every range, and the type was changed outside the app since.
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockOrderTypeSettings(with: stores, retrieved: .completed)
        var statsRequests = 0
        stores.whenReceivingAction(ofType: StatsActionV4.self) { action in
            if case let .retrieveStats(_, _, _, _, _, _, _, onCompletion) = action {
                statsRequests += 1
                onCompletion(.success(()))
            }
        }
        let ranges = DashboardTimestampStore.TimeRange.allCases
        ranges.forEach { DashboardTimestampStore.saveTimestamp(.now, for: .performance, at: $0) }

        // When
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())

        // Then — the shown range refetches, and the others refetch when selected.
        waitUntil { statsRequests > 0 }
        XCTAssertEqual(viewModel.orderType, .completed)
        for range in ranges where range != viewModel.timeRange.timestampRange {
            XCTAssertFalse(DashboardTimestampStore.isTimestampFresh(for: .performance, at: range), "\(range) is still fresh")
        }

        ranges.forEach { DashboardTimestampStore.removeTimestamp(for: .performance, at: $0) }
    }

    @MainActor
    func test_loadOrderType_when_server_type_matches_then_cached_ranges_stay_fresh() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockOrderTypeSettings(with: stores, retrieved: .paid)
        let statsRequested = expectation(description: "stats requested")
        statsRequested.isInverted = true
        stores.whenReceivingAction(ofType: StatsActionV4.self) { _ in statsRequested.fulfill() }
        let ranges = DashboardTimestampStore.TimeRange.allCases
        ranges.forEach { DashboardTimestampStore.saveTimestamp(.now, for: .performance, at: $0) }

        // When
        let viewModel = StorePerformanceViewModel(siteID: 123,
                                                  stores: stores,
                                                  storageManager: storageManager,
                                                  usageTracksEventEmitter: .init())

        // Then — the cache still matches the server, so launch costs no extra stats requests.
        wait(for: [statsRequested], timeout: 0.5)
        XCTAssertEqual(viewModel.orderType, .paid)
        XCTAssertTrue(stores.receivedActions.contains { $0 is SettingAction })
        for range in ranges {
            XCTAssertTrue(DashboardTimestampStore.isTimestampFresh(for: .performance, at: range), "\(range) was dropped")
        }

        ranges.forEach { DashboardTimestampStore.removeTimestamp(for: .performance, at: $0) }
    }

    @MainActor
    func test_didChangeSharedTimeRange_when_shared_range_is_given_then_card_never_reads_or_saves_its_own_range() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        mockSyncAllStats(with: stores)

        // When
        let viewModel = makeSharedRangeViewModel(stores: stores, timeRange: .lastMonth)
        let startingRange = viewModel.timeRange
        viewModel.didChangeSharedTimeRange(.lastWeek)

        // Then — turning the flag off must bring back the range the merchant last picked on this card.
        XCTAssertEqual(startingRange, .lastMonth)
        XCTAssertEqual(viewModel.timeRange, .lastWeek)
        XCTAssertFalse(stores.receivedActions.contains { action in
            switch action as? AppSettingsAction {
            case .loadLastSelectedPerformanceTimeRange, .setLastSelectedPerformanceTimeRange: true
            default: false
            }
        })
    }

    @MainActor
    func test_reloadDataIfNeeded_when_older_range_fails_after_newer_one_loads_then_card_keeps_newer_state_and_both_loads_report() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let analyticsProvider = MockAnalyticsProvider()
        let viewModel = makeSharedRangeViewModel(stores: stores, timeRange: .lastMonth, analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        let failOlderLoad = holdOrderStatsRequest(with: stores)
        let olderLoad = Task { await viewModel.reloadDataIfNeeded(forceRefresh: true) }
        await waitForRequest(failOlderLoad)

        // When
        mockSyncAllStats(with: stores)
        viewModel.didChangeSharedTimeRange(.lastWeek)
        await viewModel.reloadDataIfNeeded(forceRefresh: true)
        failOlderLoad.completion?(.failure(NetworkError.notFound()))
        await olderLoad.value

        // Then — the failure belongs to a range the merchant already left.
        XCTAssertNil(viewModel.loadingError)
        XCTAssertTrue(viewModel.analyticsEnabled)
        XCTAssertFalse(viewModel.syncingData)
        let bothReported = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            analyticsProvider.receivedEvents.filter { $0.hasPrefix("dynamic_dashboard_card_data_loading_") }.count == 4
        }, object: nil)
        // The events are sent on a background queue, which can wait long on a busy machine.
        await fulfillment(of: [bothReported], timeout: 30)
        XCTAssertEqual(analyticsProvider.receivedEvents.filter { $0 == "dynamic_dashboard_card_data_loading_failed" }.count, 1)

        DashboardTimestampStore.removeTimestamp(for: .performance, at: .lastWeek)
    }

    @MainActor
    func test_reloadDataIfNeeded_when_new_range_is_fresh_during_a_load_then_card_stops_loading() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let viewModel = makeSharedRangeViewModel(stores: stores, timeRange: .lastMonth)
        let endOlderLoad = holdOrderStatsRequest(with: stores)
        let olderLoad = Task { await viewModel.reloadDataIfNeeded(forceRefresh: true) }
        await waitForRequest(endOlderLoad)
        DashboardTimestampStore.saveTimestamp(.now, for: .performance, at: .lastWeek)

        // When
        viewModel.didChangeSharedTimeRange(.lastWeek)
        await viewModel.reloadDataIfNeeded()

        // Then — nothing else ends the loading state, so the card would shimmer until the next reload.
        XCTAssertFalse(viewModel.syncingData)

        endOlderLoad.completion?(.success(()))
        await olderLoad.value
        DashboardTimestampStore.removeTimestamp(for: .performance, at: .lastWeek)
        DashboardTimestampStore.removeTimestamp(for: .performance, at: .lastMonth)
    }

    @MainActor
    func test_didChangeSharedTimeRange_when_analytics_was_unavailable_and_new_range_is_fresh_then_card_shows_it() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        let viewModel = makeSharedRangeViewModel(stores: stores, timeRange: .lastMonth)
        let failLoad = holdOrderStatsRequest(with: stores)
        let load = Task { await viewModel.reloadDataIfNeeded(forceRefresh: true) }
        await waitForRequest(failLoad)
        failLoad.completion?(.failure(NetworkError.notFound()))
        await load.value
        XCTAssertFalse(viewModel.analyticsEnabled)
        DashboardTimestampStore.saveTimestamp(.now, for: .performance, at: .lastWeek)

        // When
        viewModel.didChangeSharedTimeRange(.lastWeek)
        await viewModel.reloadDataIfNeeded()

        // Then — the unavailable state has no range picker, so the card can't recover on its own.
        XCTAssertTrue(viewModel.analyticsEnabled)

        DashboardTimestampStore.removeTimestamp(for: .performance, at: .lastWeek)
    }
}

// MARK: - Private helpers
//
private extension StorePerformanceViewModelTests {
    final class HeldRequest {
        var completion: ((Result<Void, Error>) -> Void)?
    }

    @MainActor
    func makeSharedRangeViewModel(stores: MockStoresManager,
                                  timeRange: StatsTimeRangeV4,
                                  analytics: Analytics = WooAnalytics(analyticsProvider: MockAnalyticsProvider())) -> StorePerformanceViewModel {
        StorePerformanceViewModel(siteID: 123,
                                  stores: stores,
                                  storageManager: storageManager,
                                  usageTracksEventEmitter: .init(),
                                  analytics: analytics,
                                  sharedTimeRange: timeRange)
    }

    @MainActor
    func waitForRequest(_ request: HeldRequest) async {
        while request.completion == nil {
            await Task.yield()
        }
    }

    /// Keeps the order stats request open so a test decides when the load ends.
    func holdOrderStatsRequest(with stores: MockStoresManager) -> HeldRequest {
        let request = HeldRequest()
        stores.whenReceivingAction(ofType: StatsActionV4.self) { action in
            switch action {
            case let .retrieveStats(_, _, _, _, _, _, _, onCompletion):
                request.completion = onCompletion
            case let .retrieveSiteVisitStats(_, _, _, _, onCompletion):
                onCompletion(.success(()))
            case let .retrieveSiteSummaryStats(_, _, _, _, _, _, onCompletion):
                onCompletion(.success(.fake()))
            default:
                break
            }
        }
        return request
    }

    func mockOrderTypeSettings(with stores: MockStoresManager,
                               retrieved: AnalyticsOrderDateType = .paid,
                               updateError: Error? = nil,
                               onUpdate: ((AnalyticsOrderDateType) -> Void)? = nil) {
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsOrderDateType(_, onCompletion):
                onCompletion(.success(retrieved))
            case let .updateAnalyticsOrderDateType(_, value, onCompletion):
                onUpdate?(value)
                if let updateError {
                    onCompletion(.failure(updateError))
                } else {
                    onCompletion(.success(()))
                }
            default:
                break
            }
        }
    }

    func mockSyncAllStats(with stores: MockStoresManager,
                          retrieveStatsError: Error? = nil,
                          visitorStatsError: Error? = nil,
                          siteSummaryStatsError: Error? = nil) {
        stores.whenReceivingAction(ofType: StatsActionV4.self) { action in
            switch action {
            case let .retrieveStats(_, _, _, _, _, _, _, onCompletion):
                if let retrieveStatsError {
                    onCompletion(.failure(retrieveStatsError))
                } else {
                    onCompletion(.success(()))
                }
            case let .retrieveSiteVisitStats(_, _, _, _, onCompletion):
                if let visitorStatsError {
                    onCompletion(.failure(visitorStatsError))
                } else {
                    onCompletion(.success(()))
                }
            case let .retrieveSiteSummaryStats(_, _, _, _, _, _, onCompletion):
                if let siteSummaryStatsError {
                    onCompletion(.failure(siteSummaryStatsError))
                } else {
                    onCompletion(.success(.fake()))
                }
            default:
                break
            }
        }
    }

    func visitStatsRequestCount(in stores: MockStoresManager, timeRange: StatsTimeRangeV4? = nil) -> Int {
        stores.receivedActions.filter { action in
            guard case let .retrieveSiteVisitStats(_, _, requestedTimeRange, _, _) = action as? StatsActionV4 else {
                return false
            }
            return timeRange == nil || requestedTimeRange == timeRange
        }.count
    }

    func insertOrderStats(_ readonlyOrderStats: Yosemite.OrderStatsV4, timeRange: StatsTimeRangeV4) {
        let storageOrderStats = storage.insertNewObject(ofType: StorageOrderStatsV4.self)
        storageOrderStats.timeRange = timeRange.rawValue
        storageOrderStats.totals = storage.insertNewObject(ofType: StorageOrderStatsV4Totals.self)
        storageOrderStats.update(with: readonlyOrderStats)
        readonlyOrderStats.intervals.forEach { readOnlyInterval in
            let newStorageInterval = storage.insertNewObject(ofType: StorageOrderStatsV4Interval.self)
            newStorageInterval.subtotals = storage.insertNewObject(ofType: StorageOrderStatsV4Totals.self)
            newStorageInterval.update(with: readOnlyInterval)
            storageOrderStats.addToIntervals(newStorageInterval)
        }
        storage.saveIfNeeded()
    }

    func insertSiteVisitStats(_ readonlySiteVisitStats: Yosemite.SiteVisitStats, timeRange: StatsTimeRangeV4) {
        let storageSiteVisitStats = storage.insertNewObject(ofType: StorageSiteVisitStats.self)
        storageSiteVisitStats.timeRange = timeRange.rawValue
        storageSiteVisitStats.update(with: readonlySiteVisitStats)
        readonlySiteVisitStats.items?.forEach { readOnlyItem in
            let newStorageItem = storage.insertNewObject(ofType: StorageSiteVisitStatsItem.self)
            newStorageItem.update(with: readOnlyItem)
            storageSiteVisitStats.addToItems(newStorageItem)
        }
        storage.saveIfNeeded()
    }

    func insertSiteSummaryStats(_ readOnlySiteSummaryStats: Yosemite.SiteSummaryStats, timeRange: StatsTimeRangeV4) {
        let storageSiteSummaryStats = storage.insertNewObject(ofType: StorageSiteSummaryStats.self)
        storageSiteSummaryStats.period = timeRange.summaryStatsGranularity.rawValue
        storageSiteSummaryStats.update(with: readOnlySiteSummaryStats)
        storage.saveIfNeeded()
    }
}
