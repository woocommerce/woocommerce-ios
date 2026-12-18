import Fakes
import Foundation
import Testing
import UIKit
import Yosemite
import YosemiteTestHelpers
@testable import WooCommerce

@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
final class DashboardViewModelAnalyticsSettingsTests {
    private let siteID: Int64 = 122
    private let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
    private let storageManager = MockStorageManager()
    private let timestampStore: UserDefaults

    private var orderDateTypeResult: Result<AnalyticsOrderDateType, Error> = .success(.completed)
    private var orderDateTypeRetrievalCount = 0
    private var updateResult: Result<Void, Error> = .success(())
    private var updatedModes: [AnalyticsImportUpdateMode] = []
    private var updatedOrderDateTypes: [AnalyticsOrderDateType] = []

    // When set, update requests wait for `heldUpdateCompletion` so a save stays running.
    private var holdsUpdates = false
    private var heldUpdateCompletion: (@Sendable (Result<Void, Error>) -> Void)?
    private var onUpdateHeld: (() -> Void)?

    // When set, order date type loads wait for `heldRetrievalCompletion` so a load stays in flight.
    private var holdsOrderDateTypeRetrieval = false
    private var heldRetrievalCompletion: ((Result<AnalyticsOrderDateType, Error>) -> Void)?
    private var onRetrievalHeld: (() -> Void)?

    // When set, update mode loads wait for `heldUpdateModeRetrievalCompletion` so a load stays in flight.
    private var holdsUpdateModeRetrieval = false
    private var heldUpdateModeRetrievalCompletion: ((Result<AnalyticsImportUpdateMode, Error>) -> Void)?
    private var onUpdateModeRetrievalHeld: (() -> Void)?

    init() throws {
        timestampStore = try #require(UserDefaults(suiteName: UUID().uuidString))
        stores.updateDefaultStore(storeID: siteID)
        stores.whenReceivingAction(ofType: SettingAction.self) { [weak self] action in
            guard let self else { return }
            switch action {
            case let .retrieveAnalyticsOrderDateType(_, onCompletion):
                orderDateTypeRetrievalCount += 1
                guard holdsOrderDateTypeRetrieval else {
                    return onCompletion(orderDateTypeResult)
                }
                heldRetrievalCompletion = onCompletion
                let held = onRetrievalHeld
                onRetrievalHeld = nil
                held?()
            case let .retrieveAnalyticsImportUpdateMode(_, onCompletion):
                guard holdsUpdateModeRetrieval else {
                    return onCompletion(.success(.immediate))
                }
                heldUpdateModeRetrievalCompletion = onCompletion
                let held = onUpdateModeRetrievalHeld
                onUpdateModeRetrievalHeld = nil
                held?()
            case let .updateAnalyticsImportUpdateMode(_, mode, onCompletion):
                updatedModes.append(mode)
                complete(onCompletion)
            case let .updateAnalyticsOrderDateType(_, type, onCompletion):
                updatedOrderDateTypes.append(type)
                complete(onCompletion)
            default:
                break
            }
        }
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            switch action {
            case let .loadLastSelectedAnalyticsTimeRange(_, onCompletion):
                onCompletion(.today)
            case let .loadLastSelectedPerformanceTimeRange(_, onCompletion):
                onCompletion(nil)
            case let .loadLastSelectedTopPerformersTimeRange(_, onCompletion):
                onCompletion(nil)
            case let .loadLastSelectedMostActiveCouponsTimeRange(_, onCompletion):
                onCompletion(nil)
            case let .loadLastSelectedStockType(_, onCompletion):
                onCompletion(nil)
            case let .loadLastSelectedOrderStatus(_, onCompletion):
                onCompletion(nil)
            case let .getPOSSurveyPotentialMerchantNotificationScheduled(onCompletion):
                onCompletion(false)
            case let .getPOSSurveyCurrentMerchantNotificationScheduled(onCompletion):
                onCompletion(false)
            default:
                break
            }
        }
        stores.whenReceivingAction(ofType: OrderAction.self) { action in
            if case let .checkIfStoreHasOrders(_, onCompletion) = action {
                onCompletion(.success(false))
            }
        }
    }

    // MARK: - Loading

    @Test func test_init_when_redesign_is_on_then_seeds_order_date_type_from_cache() {
        // Given
        cacheOrderDateType(.allOrders)

        // When
        let viewModel = makeViewModel()

        // Then
        // The menu shows the saved type at once instead of an unknown value until the request lands.
        #expect(viewModel.analyticsOrderDateType == .allOrders)
    }

    @Test func test_loadAnalyticsOrderDateType_when_redesign_is_on_then_publishes_store_value() async {
        // Given
        cacheOrderDateType(.paid)
        orderDateTypeResult = .success(.completed)
        let viewModel = makeViewModel()

        // When
        await viewModel.loadAnalyticsOrderDateType()

        // Then
        // The store wins over the cache, which is stale after a change on another device.
        #expect(viewModel.analyticsOrderDateType == .completed)
    }

    @Test func test_loadAnalyticsOrderDateType_when_request_fails_then_keeps_cached_value() async {
        // Given
        cacheOrderDateType(.paid)
        orderDateTypeResult = .failure(NSError(domain: "test", code: 1))
        let viewModel = makeViewModel()

        // When
        await viewModel.loadAnalyticsOrderDateType()

        // Then
        #expect(viewModel.analyticsOrderDateType == .paid)
    }

    @Test(arguments: [(storeType: AnalyticsOrderDateType.completed, clearsTimestamps: true),
                      (storeType: AnalyticsOrderDateType.paid, clearsTimestamps: false)] as [(AnalyticsOrderDateType, Bool)])
    func test_loadAnalyticsOrderDateType_when_store_value_loads_then_clears_performance_cache_only_if_type_changed(
        storeType: AnalyticsOrderDateType,
        clearsTimestamps: Bool
    ) async {
        // Given
        cacheOrderDateType(.paid)
        orderDateTypeResult = .success(storeType)
        savePerformanceTimestamps()
        let viewModel = makeViewModel()

        // When
        await viewModel.loadAnalyticsOrderDateType()

        // Then
        // A type changed on another device makes cached numbers wrong; an unchanged one keeps them valid.
        #expect(performanceTimestampCount() == (clearsTimestamps ? 0 : DashboardTimestampStore.TimeRange.allCases.count))
    }

    @Test func test_init_when_redesign_is_on_then_order_date_type_is_requested_once() async {
        // Given
        let viewModel = makeViewModel()

        // When
        await viewModel.loadAnalyticsOrderDateType()
        // Lets the tasks queued in init run, so a second request from the legacy card would be counted.
        await Task.yield()

        // Then
        #expect(orderDateTypeRetrievalCount == 1)
    }

    // MARK: - Saving

    @Test func test_saveAnalyticsImportUpdateMode_when_save_succeeds_then_updates_mode_for_both_cards() async {
        // Given
        let viewModel = makeViewModel()

        // When
        await viewModel.saveAnalyticsImportUpdateMode(.scheduled)

        // Then
        #expect(updatedModes == [.scheduled])
        #expect(viewModel.analyticsImportUpdateMode == .scheduled)
        // The cards show the scheduled-updates info from their own view models.
        #expect(viewModel.storePerformanceViewModel.analyticsImportUpdateMode == .scheduled)
        #expect(viewModel.topPerformersViewModel.analyticsImportUpdateMode == .scheduled)
        #expect(viewModel.isSavingAnalyticsSettings == false)
    }

    @Test func test_saveAnalyticsOrderDateType_when_save_succeeds_then_sets_type() async {
        // Given
        cacheOrderDateType(.paid)
        let viewModel = makeViewModel()

        // When
        await viewModel.saveAnalyticsOrderDateType(.completed)

        // Then
        #expect(updatedOrderDateTypes == [.completed])
        #expect(viewModel.analyticsOrderDateType == .completed)
        #expect(viewModel.isSavingAnalyticsSettings == false)
    }

    @Test func test_saveAnalyticsImportUpdateMode_when_save_fails_then_keeps_mode_and_retry_saves_it_again() async throws {
        // Given
        let viewModel = makeViewModel()
        await viewModel.saveAnalyticsImportUpdateMode(.scheduled)
        updateResult = .failure(NSError(domain: "test", code: 1))

        // When
        await viewModel.saveAnalyticsImportUpdateMode(.immediate)

        // Then
        // Pessimistic save: the menu never shows a mode the store does not have.
        #expect(viewModel.analyticsImportUpdateMode == .scheduled)
        #expect(viewModel.storePerformanceViewModel.analyticsImportUpdateMode == .scheduled)
        #expect(viewModel.isSavingAnalyticsSettings == false)
        let notice = try #require(viewModel.notice)
        #expect(notice.title == AnalyticsUpdateModeBottomSheet.updateErrorNotice)
        #expect(notice.feedbackType == .error)

        updateResult = .success(())
        let retry = try #require(notice.actionHandler)
        retry()
        for await mode in viewModel.$analyticsImportUpdateMode.values where mode == .immediate {
            break
        }
        #expect(updatedModes == [.scheduled, .immediate, .immediate])
    }

    @Test func test_saveAnalyticsOrderDateType_when_save_fails_then_keeps_type_and_retry_saves_it_again() async throws {
        // Given
        cacheOrderDateType(.paid)
        updateResult = .failure(NSError(domain: "test", code: 1))
        let viewModel = makeViewModel()

        // When
        await viewModel.saveAnalyticsOrderDateType(.completed)

        // Then
        #expect(viewModel.analyticsOrderDateType == .paid)
        #expect(viewModel.isSavingAnalyticsSettings == false)
        let notice = try #require(viewModel.notice)
        #expect(notice.title == PerformanceCardOrderTypeBottomSheet.Localization.updateError)
        #expect(notice.feedbackType == .error)

        updateResult = .success(())
        let retry = try #require(notice.actionHandler)
        retry()
        for await type in viewModel.$analyticsOrderDateType.values where type == .completed {
            break
        }
        #expect(updatedOrderDateTypes == [.completed, .completed])
    }

    @Test func test_saveAnalyticsOrderDateType_when_save_succeeds_then_clears_every_performance_cache() async {
        // Given
        cacheOrderDateType(.paid)
        savePerformanceTimestamps()
        let viewModel = makeViewModel()

        // When
        await viewModel.saveAnalyticsOrderDateType(.completed)

        // Then
        // Cached numbers were counted by the old type, so every range must load again.
        #expect(performanceTimestampCount() == 0)
    }

    @Test func test_saveAnalyticsOrderDateType_when_save_fails_then_keeps_performance_caches() async {
        // Given
        cacheOrderDateType(.paid)
        savePerformanceTimestamps()
        updateResult = .failure(NSError(domain: "test", code: 1))
        let viewModel = makeViewModel()

        // When
        await viewModel.saveAnalyticsOrderDateType(.completed)

        // Then
        #expect(performanceTimestampCount() == DashboardTimestampStore.TimeRange.allCases.count)
    }

    @Test func test_loadAnalyticsOrderDateType_when_a_save_succeeds_while_loading_then_keeps_saved_type() async {
        // Given
        cacheOrderDateType(.paid)
        let viewModel = makeViewModel()
        holdsOrderDateTypeRetrieval = true
        let load = Task { await viewModel.loadAnalyticsOrderDateType() }
        await withCheckedContinuation { continuation in
            onRetrievalHeld = { continuation.resume() }
        }

        // When
        await viewModel.saveAnalyticsOrderDateType(.completed)
        heldRetrievalCompletion?(.success(.paid))
        await load.value

        // Then
        // The load left before the save, so its answer is older than the saved value.
        #expect(viewModel.analyticsOrderDateType == .completed)
    }

    @Test func test_loadAnalyticsOrderDateType_when_it_starts_during_a_save_and_ends_after_it_then_keeps_saved_type() async {
        // Given
        cacheOrderDateType(.paid)
        let viewModel = makeViewModel()
        holdsUpdates = true
        let save = Task { await viewModel.saveAnalyticsOrderDateType(.completed) }
        await withCheckedContinuation { continuation in
            onUpdateHeld = { continuation.resume() }
        }
        holdsOrderDateTypeRetrieval = true
        let load = Task { await viewModel.loadAnalyticsOrderDateType() }
        await withCheckedContinuation { continuation in
            onRetrievalHeld = { continuation.resume() }
        }

        // When
        heldUpdateCompletion?(.success(()))
        await save.value
        heldRetrievalCompletion?(.success(.paid))
        await load.value

        // Then
        // The server may have answered before the save committed, so the saved value wins.
        #expect(viewModel.analyticsOrderDateType == .completed)
    }

    @Test func test_loadAnalyticsImportUpdateMode_when_a_save_succeeds_while_loading_then_keeps_saved_mode() async {
        // Given
        let viewModel = makeViewModel()
        holdsUpdateModeRetrieval = true
        let load = Task { await viewModel.loadAnalyticsImportUpdateMode() }
        await withCheckedContinuation { continuation in
            onUpdateModeRetrievalHeld = { continuation.resume() }
        }

        // When
        await viewModel.saveAnalyticsImportUpdateMode(.scheduled)
        heldUpdateModeRetrievalCompletion?(.success(.immediate))
        await load.value

        // Then
        // The load left before the save, so its answer is older than the saved mode.
        #expect(viewModel.analyticsImportUpdateMode == .scheduled)
        #expect(viewModel.storePerformanceViewModel.analyticsImportUpdateMode == .scheduled)
    }

    @Test func test_save_when_value_is_current_then_sends_no_request() async {
        // Given
        cacheOrderDateType(.paid)
        let viewModel = makeViewModel()
        await viewModel.saveAnalyticsImportUpdateMode(.scheduled)

        // When
        await viewModel.saveAnalyticsImportUpdateMode(.scheduled)
        await viewModel.saveAnalyticsOrderDateType(.paid)

        // Then
        // An order date type save clears every Performance cache, so re-picking must not send one.
        #expect(updatedModes == [.scheduled])
        #expect(updatedOrderDateTypes.isEmpty)
    }

    @Test func test_saveAnalyticsOrderDateType_when_update_mode_save_is_running_then_is_ignored() async {
        // Given
        cacheOrderDateType(.paid)
        holdsUpdates = true
        let viewModel = makeViewModel()
        let modeSave = Task { await viewModel.saveAnalyticsImportUpdateMode(.scheduled) }
        await withCheckedContinuation { continuation in
            onUpdateHeld = { continuation.resume() }
        }

        // When
        await viewModel.saveAnalyticsOrderDateType(.completed)

        // Then
        // One save at a time across both settings; the chips are disabled while it runs.
        #expect(viewModel.isSavingAnalyticsSettings)
        #expect(updatedOrderDateTypes.isEmpty)
        #expect(viewModel.analyticsOrderDateType == .paid)

        heldUpdateCompletion?(.success(()))
        await modeSave.value
        #expect(viewModel.analyticsImportUpdateMode == .scheduled)
        #expect(viewModel.isSavingAnalyticsSettings == false)
    }

    @Test func test_saveAnalyticsOrderDateType_when_type_is_unknown_then_saves_and_sets_it() async {
        // Given
        let viewModel = makeViewModel()
        #expect(viewModel.analyticsOrderDateType == nil)

        // When
        await viewModel.saveAnalyticsOrderDateType(.paid)

        // Then
        // An unknown value must not block a choice, even of the server default.
        #expect(updatedOrderDateTypes == [.paid])
        #expect(viewModel.analyticsOrderDateType == .paid)
    }
}

private extension DashboardViewModelAnalyticsSettingsTests {
    func makeViewModel() -> DashboardViewModel {
        DashboardViewModel(siteID: siteID,
                           stores: stores,
                           storageManager: storageManager,
                           userDefaults: timestampStore,
                           blazeEligibilityChecker: MockBlazeEligibilityChecker(isSiteEligible: true),
                           googleAdsEligibilityChecker: MockGoogleAdsEligibilityChecker(isEligible: false),
                           analyticsCardsRedesignChecker: MockAnalyticsCardsRedesignChecker(isEnabled: true))
    }

    func cacheOrderDateType(_ type: AnalyticsOrderDateType) {
        storageManager.insertSampleSiteSetting(readOnlySiteSetting: SiteSetting.fake().copy(siteID: siteID,
                                                                                            settingID: "woocommerce_date_type",
                                                                                            value: type.rawValue,
                                                                                            settingGroupKey: "wc_admin"))
    }

    func savePerformanceTimestamps() {
        for range in DashboardTimestampStore.TimeRange.allCases {
            DashboardTimestampStore.saveTimestamp(.now, for: .performance, at: range, store: timestampStore)
        }
    }

    func performanceTimestampCount() -> Int {
        DashboardTimestampStore.TimeRange.allCases.filter {
            DashboardTimestampStore.loadTimestamp(for: .performance, at: $0, store: timestampStore) != nil
        }.count
    }

    func complete(_ onCompletion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        guard holdsUpdates else {
            return onCompletion(updateResult)
        }
        heldUpdateCompletion = onCompletion
        onUpdateHeld?()
    }
}
