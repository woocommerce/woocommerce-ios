import Foundation

struct PointOfSaleDashboardViewHelper {
    enum PINSetupReminderAction {
        case none, show, acknowledge
    }

    static func pinSetupReminderAction(viewState: PointOfSaleDashboardView.ViewState, isLocked: Bool,
                                      isPending: Bool, hasAdminPIN: Bool, isSecurityVisible: Bool,
                                      isPresentationBlocked: Bool) -> PINSetupReminderAction {
        guard viewState == .content, !isLocked, isPending else { return .none }
        if hasAdminPIN { return .acknowledge }
        guard isSecurityVisible, !isPresentationBlocked else { return .none }
        return .show
    }

    static func determineViewState(
        eligibilityState: POSEligibilityState?,
        itemsContainerState: ItemsContainerState
    ) -> PointOfSaleDashboardView.ViewState {

        guard let eligibilityState else {
            return .loading(catalogSyncState: itemsContainerState.catalogSyncState)
        }

        switch eligibilityState {
        case .eligible:
            // Check items container state
            switch itemsContainerState {
            case let .loading(catalogSyncState):
                return .loading(catalogSyncState: catalogSyncState)
            case .error(let error):
                return .error(error)
            case .content:
                return .content
            }
        case .ineligible(let reason):
            return .ineligible(reason: reason)
        }
    }

    /// Whether the compact-layout cart button should be shown below the item list.
    ///
    /// The dashboard does not move up for a full keyboard, so the button would sit under it
    /// and show through the translucent keyboard.
    static func showsCompactCartButton(cartIsEmpty: Bool,
                                       floatingControlSuppressed: Bool,
                                       isFullSizeKeyboardVisible: Bool,
                                       itemListHidesCartButton: Bool) -> Bool {
        !cartIsEmpty && !floatingControlSuppressed && !isFullSizeKeyboardVisible && !itemListHidesCartButton
    }

    /// Whether a barcode scan should auto-open the compact-layout cart sheet.
    ///
    /// On compact layout (ie Phone POS) the cart is a sheet, so a scan's outcome (loading row,
    /// resolved product, or error row) is invisible until the sheet opens. On regular layout
    /// the cart pane is always visible.
    static func shouldAutoOpenCartOnScan(isPhoneLayout: Bool, orderStage: PointOfSaleOrderStage) -> Bool {
        isPhoneLayout && orderStage == .building
    }

    /// Whether the compact-layout cart sheet should close after a cart change.
    ///
    /// On phone the products sit behind the cart sheet, so an empty cart left open would make the
    /// merchant close it by hand before adding anything. The regular layout keeps its empty cart pane.
    static func shouldDismissCompactCartSheet(isPhoneLayout: Bool, cartIsEmpty: Bool) -> Bool {
        isPhoneLayout && cartIsEmpty
    }

    /// Whether `pos_loaded` should be tracked when the dashboard appears, as it may already show content.
    /// Later appearances, e.g. after full-screen Tap to Pay, are not a new POS load.
    static func tracksLoadedOnAppear(isFirstAppearance: Bool, viewState: PointOfSaleDashboardView.ViewState) -> Bool {
        isFirstAppearance && viewState == .content
    }

    /// Cleared on entry rather than exit, so the cash screen keeps its amount while it slides away.
    static func shouldResetCashAmountInput(oldValue: PointOfSaleCashPaymentState, newValue: PointOfSaleCashPaymentState) -> Bool {
        newValue == .collectingCash && oldValue != .collectingCash
    }
}

extension PointOfSaleDashboardView.ViewState {
    var showsFloatingControl: Bool {
        switch self {
        case .content:
            return true
        case .error(let error):
            // Hide floating controls for initial catalog sync errors
            // TODO: WOOMOB-1692 remove specialisation of errors if possible
            return error.errorType != .initialCatalogSyncError
        case .loading, .ineligible:
            return false
        }
    }
}
