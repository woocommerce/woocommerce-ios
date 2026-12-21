import Foundation
import Testing
import enum WooFoundationCore.CurrencyCode
import Yosemite
@testable import PointOfSale

struct PointOfSaleDashboardViewHelperTests {
    @Test(arguments: [PointOfSaleDashboardView.ViewState.loading(), .ineligible(reason: .siteSettingsNotAvailable)], [false, true])
    func test_pin_reminder_when_pos_not_ready_then_defers_without_consuming(viewState: PointOfSaleDashboardView.ViewState, hasAdminPIN: Bool) {
        // Given / When
        let action = PointOfSaleDashboardViewHelper.pinSetupReminderAction(
            viewState: viewState, isLocked: false, isPending: true, hasAdminPIN: hasAdminPIN,
            isSecurityVisible: true, isPresentationBlocked: false)

        // Then
        #expect(action == .none)
    }

    @Test(arguments: [
        (false, true, false, true, false, PointOfSaleDashboardViewHelper.PINSetupReminderAction.show),
        (true, true, false, true, false, .none),
        (false, false, false, true, false, .none),
        (false, true, true, true, false, .acknowledge),
        (false, true, false, false, false, .none),
        (false, true, false, true, true, .none),
        (false, true, true, true, true, .acknowledge)
    ])
    func test_pin_reminder_when_ready_then_applies_access_and_presentation_policy(
        isLocked: Bool, isPending: Bool, hasAdminPIN: Bool, isSecurityVisible: Bool, isPresentationBlocked: Bool,
        expectedAction: PointOfSaleDashboardViewHelper.PINSetupReminderAction
    ) {
        // Given / When
        let action = PointOfSaleDashboardViewHelper.pinSetupReminderAction(
            viewState: .content, isLocked: isLocked, isPending: isPending, hasAdminPIN: hasAdminPIN,
            isSecurityVisible: isSecurityVisible, isPresentationBlocked: isPresentationBlocked)

        // Then
        #expect(action == expectedAction)
    }

    // MARK: - Eligibility State Tests

    @Test func determineViewState_when_eligibilityState_is_nil_returns_loading() async throws {
        // Given
        let eligibilityState: POSEligibilityState? = nil
        let itemsContainerState: ItemsContainerState = .content

        // When
        let result = PointOfSaleDashboardViewHelper.determineViewState(
            eligibilityState: eligibilityState,
            itemsContainerState: itemsContainerState
        )

        // Then
        #expect(result == .loading())
    }

    @Test(arguments: [
        POSIneligibleReason.unsupportedWooCommerceVersion(minimumVersion: "9.6.0"),
        POSIneligibleReason.unsupportedCurrency(countryCode: .US, supportedCurrencies: [.USD, .GBP]),
        POSIneligibleReason.siteSettingsNotAvailable,
        POSIneligibleReason.wooCommercePluginNotFound,
        POSIneligibleReason.featureSwitchDisabled
    ])
    func determineViewState_when_ineligible_returns_ineligible(reason: POSIneligibleReason) async throws {
        // Given
        let eligibilityState: POSEligibilityState = .ineligible(reason: reason)
        let itemsContainerState: ItemsContainerState = .content

        // When
        let result = PointOfSaleDashboardViewHelper.determineViewState(
            eligibilityState: eligibilityState,
            itemsContainerState: itemsContainerState
        )

        // Then
        #expect(result == .ineligible(reason: reason))
    }

    // MARK: - Eligible State Tests

    @Test func determineViewState_when_eligible_and_loading_returns_loading() async throws {
        // Given
        let eligibilityState: POSEligibilityState = .eligible
        let itemsContainerState: ItemsContainerState = .loading()

        // When
        let result = PointOfSaleDashboardViewHelper.determineViewState(
            eligibilityState: eligibilityState,
            itemsContainerState: itemsContainerState
        )

        // Then
        #expect(result == .loading())
    }

    @Test func determineViewState_when_eligible_and_content_returns_content() async throws {
        // Given
        let eligibilityState: POSEligibilityState = .eligible
        let itemsContainerState: ItemsContainerState = .content

        // When
        let result = PointOfSaleDashboardViewHelper.determineViewState(
            eligibilityState: eligibilityState,
            itemsContainerState: itemsContainerState
        )

        // Then
        #expect(result == .content)
    }

    // MARK: - Error State Tests

    @Test(arguments: [
        PointOfSaleErrorState.errorOnLoadingProducts(),
        PointOfSaleErrorState.errorOnLoadingVariations(),
        PointOfSaleErrorState.errorOnLoadingCoupons(),
        PointOfSaleErrorState.errorCouponsDisabled,
        PointOfSaleErrorState.errorOnLoadingProductsNextPage(),
        PointOfSaleErrorState.errorOnLoadingVariationsNextPage(),
        PointOfSaleErrorState.errorOnLoadingCouponsNextPage(),
        PointOfSaleErrorState.errorOnRefreshingCoupons(),
        PointOfSaleErrorState.errorOnEnablingCoupons()
    ])
    func determineViewState_when_eligible_and_error_returns_error(errorState: PointOfSaleErrorState) async throws {
        // Given
        let eligibilityState: POSEligibilityState = .eligible
        let itemsContainerState: ItemsContainerState = .error(errorState)

        // When
        let result = PointOfSaleDashboardViewHelper.determineViewState(
            eligibilityState: eligibilityState,
            itemsContainerState: itemsContainerState
        )

        // Then
        #expect(result == .error(errorState))
    }

    // MARK: - Priority Tests

    @Test func determineViewState_nil_eligibilityState_takes_priority_over_containerState() async throws {
        // Given - nil eligibility should return loading regardless of container state
        let eligibilityState: POSEligibilityState? = nil
        let itemsContainerState: ItemsContainerState = .content

        // When
        let result = PointOfSaleDashboardViewHelper.determineViewState(
            eligibilityState: eligibilityState,
            itemsContainerState: itemsContainerState
        )

        // Then
        #expect(result == .loading())
    }

    @Test func determineViewState_ineligible_state_takes_priority_over_containerState() async throws {
        // Given - ineligible state should return ineligible regardless of container state
        let eligibilityState: POSEligibilityState = .ineligible(reason: .featureSwitchDisabled)
        let itemsContainerState: ItemsContainerState = .content

        // When
        let result = PointOfSaleDashboardViewHelper.determineViewState(
            eligibilityState: eligibilityState,
            itemsContainerState: itemsContainerState
        )

        // Then
        #expect(result == .ineligible(reason: .featureSwitchDisabled))
    }

    // MARK: - Floating Control Tests

    @Test(arguments: [
        (PointOfSaleDashboardView.ViewState.content, true),
        (PointOfSaleDashboardView.ViewState.error(PointOfSaleErrorState.errorOnLoadingProducts()), true)
    ])
    func showsFloatingControl_when_content_or_error_returns_true(viewState: PointOfSaleDashboardView.ViewState, expected: Bool) async throws {
        // When & Then
        #expect(viewState.showsFloatingControl == expected)
    }

    @Test(arguments: [
        (PointOfSaleDashboardView.ViewState.loading(), false),
        (PointOfSaleDashboardView.ViewState.ineligible(reason: .featureSwitchDisabled), false)
    ])
    func showsFloatingControl_when_loading_or_ineligible_returns_false(viewState: PointOfSaleDashboardView.ViewState, expected: Bool) async throws {
        // When & Then
        #expect(viewState.showsFloatingControl == expected)
    }

    // MARK: - Compact Cart Button

    @Test func showsCompactCartButton_when_cart_is_empty_returns_false() async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.showsCompactCartButton(
            cartIsEmpty: true,
            floatingControlSuppressed: false,
            isFullSizeKeyboardVisible: false,
            itemListHidesCartButton: false
        )

        // Then
        #expect(result == false)
    }

    @Test func showsCompactCartButton_when_cart_has_items_returns_true() async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.showsCompactCartButton(
            cartIsEmpty: false,
            floatingControlSuppressed: false,
            isFullSizeKeyboardVisible: false,
            itemListHidesCartButton: false
        )

        // Then
        #expect(result == true)
    }

    @Test func showsCompactCartButton_when_cart_has_items_but_floating_control_is_suppressed_returns_false() async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.showsCompactCartButton(
            cartIsEmpty: false,
            floatingControlSuppressed: true,
            isFullSizeKeyboardVisible: false,
            itemListHidesCartButton: false
        )

        // Then
        #expect(result == false)
    }

    @Test func showsCompactCartButton_when_cart_is_empty_and_floating_control_is_suppressed_returns_false() async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.showsCompactCartButton(
            cartIsEmpty: true,
            floatingControlSuppressed: true,
            isFullSizeKeyboardVisible: false,
            itemListHidesCartButton: false
        )

        // Then
        #expect(result == false)
    }

    @Test func showsCompactCartButton_when_cart_has_items_but_full_size_keyboard_is_visible_returns_false() async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.showsCompactCartButton(
            cartIsEmpty: false,
            floatingControlSuppressed: false,
            isFullSizeKeyboardVisible: true,
            itemListHidesCartButton: false
        )

        // Then
        #expect(result == false)
    }

    @Test func showsCompactCartButton_when_cart_has_items_but_item_list_hides_cart_button_returns_false() async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.showsCompactCartButton(
            cartIsEmpty: false,
            floatingControlSuppressed: false,
            isFullSizeKeyboardVisible: false,
            itemListHidesCartButton: true
        )

        // Then
        #expect(result == false)
    }

    // MARK: - Auto-open Cart On Scan

    @Test func shouldAutoOpenCartOnScan_when_phone_layout_and_building_returns_true() async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.shouldAutoOpenCartOnScan(
            isPhoneLayout: true,
            orderStage: .building
        )

        // Then
        #expect(result == true)
    }

    @Test func shouldAutoOpenCartOnScan_when_phone_layout_and_finalizing_returns_false() async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.shouldAutoOpenCartOnScan(
            isPhoneLayout: true,
            orderStage: .finalizing
        )

        // Then
        #expect(result == false)
    }

    @Test(arguments: [PointOfSaleOrderStage.building, PointOfSaleOrderStage.finalizing])
    func shouldAutoOpenCartOnScan_when_not_phone_layout_returns_false(orderStage: PointOfSaleOrderStage) async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.shouldAutoOpenCartOnScan(
            isPhoneLayout: false,
            orderStage: orderStage
        )

        // Then
        #expect(result == false)
    }

    // MARK: - Dismiss Cart Sheet

    @Test func shouldDismissCompactCartSheet_when_phone_layout_and_cart_is_empty_returns_true() async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.shouldDismissCompactCartSheet(
            isPhoneLayout: true,
            cartIsEmpty: true
        )

        // Then
        #expect(result == true)
    }

    @Test func shouldDismissCompactCartSheet_when_phone_layout_and_cart_has_items_returns_false() async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.shouldDismissCompactCartSheet(
            isPhoneLayout: true,
            cartIsEmpty: false
        )

        // Then
        #expect(result == false)
    }

    @Test(arguments: [true, false])
    func shouldDismissCompactCartSheet_when_not_phone_layout_returns_false(cartIsEmpty: Bool) async throws {
        // When
        let result = PointOfSaleDashboardViewHelper.shouldDismissCompactCartSheet(
            isPhoneLayout: false,
            cartIsEmpty: cartIsEmpty
        )

        // Then
        #expect(result == false)
    }

    // MARK: - Reset Cash Amount Input

    @Test(arguments: [PointOfSaleCashPaymentState.idle, .paymentSuccess])
    func shouldResetCashAmountInput_when_entering_collectingCash_returns_true(oldValue: PointOfSaleCashPaymentState) {
        // When
        let result = PointOfSaleDashboardViewHelper.shouldResetCashAmountInput(oldValue: oldValue, newValue: .collectingCash)

        // Then
        #expect(result == true)
    }

    @Test func shouldResetCashAmountInput_when_staying_in_collectingCash_returns_false() {
        // When
        let result = PointOfSaleDashboardViewHelper.shouldResetCashAmountInput(oldValue: .collectingCash, newValue: .collectingCash)

        // Then
        #expect(result == false)
    }

    @Test(arguments: [PointOfSaleCashPaymentState.idle, .paymentSuccess])
    func shouldResetCashAmountInput_when_leaving_collectingCash_returns_false(newValue: PointOfSaleCashPaymentState) {
        // When
        let result = PointOfSaleDashboardViewHelper.shouldResetCashAmountInput(oldValue: .collectingCash, newValue: newValue)

        // Then
        #expect(result == false)
    }

    // MARK: - Track Loaded On Appear

    @Test func tracksLoadedOnAppear_when_first_appearance_shows_content_returns_true() {
        // When
        let result = PointOfSaleDashboardViewHelper.tracksLoadedOnAppear(isFirstAppearance: true, viewState: .content)

        // Then
        #expect(result == true)
    }

    @Test(arguments: [PointOfSaleDashboardView.ViewState.loading(catalogSyncState: nil), .ineligible(reason: .featureSwitchDisabled)])
    func tracksLoadedOnAppear_when_first_appearance_does_not_show_content_returns_false(viewState: PointOfSaleDashboardView.ViewState) {
        // When
        let result = PointOfSaleDashboardViewHelper.tracksLoadedOnAppear(isFirstAppearance: true, viewState: viewState)

        // Then
        #expect(result == false)
    }

    @Test func tracksLoadedOnAppear_when_appearing_again_with_content_returns_false() {
        // When
        let result = PointOfSaleDashboardViewHelper.tracksLoadedOnAppear(isFirstAppearance: false, viewState: .content)

        // Then
        #expect(result == false)
    }
}
