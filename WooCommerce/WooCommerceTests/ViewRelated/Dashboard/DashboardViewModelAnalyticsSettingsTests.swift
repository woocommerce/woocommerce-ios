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
    private let userDefaults: UserDefaults

    private var updateResult: Result<Void, Error> = .success(())
    private var updatedModes: [AnalyticsImportUpdateMode] = []
    private var updatedOrderDateTypes: [AnalyticsOrderDateType] = []

    // When set, update requests wait for `heldUpdateCompletion` so a save stays running.
    private var holdsUpdates = false
    private var heldUpdateCompletion: (@Sendable (Result<Void, Error>) -> Void)?
    private var onUpdateHeld: (() -> Void)?

    // When set, update mode loads wait for `heldUpdateModeRetrievalCompletion` so a load stays in flight.
    private var holdsUpdateModeRetrieval = false
    private var heldUpdateModeRetrievalCompletion: ((Result<AnalyticsImportUpdateMode, Error>) -> Void)?
    private var onUpdateModeRetrievalHeld: (() -> Void)?

    init() throws {
        userDefaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        stores.updateDefaultStore(storeID: siteID)
        stores.whenReceivingAction(ofType: SettingAction.self) { [weak self] action in
            guard let self else { return }
            switch action {
            case let .retrieveAnalyticsOrderDateType(_, onCompletion):
                // Matches the default, so the Performance card's own load leaves the type as it is.
                onCompletion(.success(.paid))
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
        // A saved order date type reloads Performance's stats.
        stores.whenReceivingAction(ofType: StatsActionV4.self) { action in
            switch action {
            case let .retrieveStats(_, _, _, _, _, _, _, onCompletion):
                onCompletion(.success(()))
            case let .retrieveSiteVisitStats(_, _, _, _, onCompletion):
                onCompletion(.success(()))
            case let .retrieveSiteSummaryStats(_, _, _, _, _, _, onCompletion):
                onCompletion(.success(.fake()))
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

    @Test func test_init_when_order_date_type_is_cached_then_menu_shows_it() {
        // Given
        cacheOrderDateType(.allOrders)

        // When
        let viewModel = makeViewModel()

        // Then
        // The menu mirrors the Performance card's value, so both show the saved type at once.
        #expect(viewModel.analyticsOrderDateType == .allOrders)
    }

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

    @Test func test_saveAnalyticsOrderDateType_when_save_succeeds_then_sets_type_on_menu_and_performance_card() async {
        // Given
        let viewModel = makeViewModel()

        // When
        await viewModel.saveAnalyticsOrderDateType(.completed)

        // Then
        #expect(updatedOrderDateTypes == [.completed])
        #expect(viewModel.analyticsOrderDateType == .completed)
        #expect(viewModel.storePerformanceViewModel.orderType == .completed)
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
        #expect(notice.title == StoreAnalyticsUpdateModeSheet.Localization.updateErrorNotice)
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

    @Test func test_loadAnalyticsImportUpdateMode_when_an_order_date_type_save_ends_while_loading_then_keeps_loaded_mode() async {
        // Given
        let viewModel = makeViewModel()
        holdsUpdateModeRetrieval = true
        let load = Task { await viewModel.loadAnalyticsImportUpdateMode() }
        await withCheckedContinuation { continuation in
            onUpdateModeRetrievalHeld = { continuation.resume() }
        }

        // When
        await viewModel.saveAnalyticsOrderDateType(.completed)
        heldUpdateModeRetrievalCompletion?(.success(.scheduled))
        await load.value

        // Then
        // Otherwise Updates stays unknown on a first launch, which hides Top performers' Settings chip.
        #expect(viewModel.analyticsImportUpdateMode == .scheduled)
    }

    @Test func test_loadAnalyticsImportUpdateMode_when_it_ends_during_an_order_date_type_save_then_keeps_loaded_mode() async {
        // Given
        let viewModel = makeViewModel()
        holdsUpdateModeRetrieval = true
        let load = Task { await viewModel.loadAnalyticsImportUpdateMode() }
        await withCheckedContinuation { continuation in
            onUpdateModeRetrievalHeld = { continuation.resume() }
        }
        holdsUpdates = true
        let save = Task { await viewModel.saveAnalyticsOrderDateType(.completed) }
        await withCheckedContinuation { continuation in
            onUpdateHeld = { continuation.resume() }
        }

        // When
        heldUpdateModeRetrievalCompletion?(.success(.scheduled))
        await load.value
        heldUpdateCompletion?(.success(()))
        await save.value

        // Then
        #expect(viewModel.analyticsImportUpdateMode == .scheduled)
    }

    @Test func test_save_when_value_is_current_then_sends_no_request() async {
        // Given
        let viewModel = makeViewModel()
        await viewModel.saveAnalyticsImportUpdateMode(.scheduled)

        // When
        await viewModel.saveAnalyticsImportUpdateMode(.scheduled)
        await viewModel.saveAnalyticsOrderDateType(.paid)

        // Then
        // An order date type save reloads every Performance range, so re-picking must not send one.
        #expect(updatedModes == [.scheduled])
        #expect(updatedOrderDateTypes.isEmpty)
    }

    @Test func test_saveAnalyticsOrderDateType_when_update_mode_save_is_running_then_is_ignored() async {
        // Given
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
}

private extension DashboardViewModelAnalyticsSettingsTests {
    func makeViewModel() -> DashboardViewModel {
        DashboardViewModel(siteID: siteID,
                           stores: stores,
                           storageManager: storageManager,
                           userDefaults: userDefaults,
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

    func complete(_ onCompletion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        guard holdsUpdates else {
            return onCompletion(updateResult)
        }
        heldUpdateCompletion = onCompletion
        onUpdateHeld?()
    }
}
