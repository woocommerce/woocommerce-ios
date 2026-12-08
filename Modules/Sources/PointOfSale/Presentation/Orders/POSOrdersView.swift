import SwiftUI
import UIKit
import struct WooFoundation.WooAnalyticsEvent
import struct Yosemite.POSOrder

struct POSOrdersView: View {
    @Binding var isPresented: Bool
    @Binding var restoredRefundOrder: POSOrder?
    @Environment(POSOrderListModel.self) private var orderListModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.posAnalytics) private var analytics
    @State private var isSearching: Bool = false
    @State private var searchTerm: String = ""
    @State private var activeRefundSelectionOrderID: Int64?
    @State private var restoredSelectionID: Int64?
    @State private var pendingOrderSelection: POSOrder?
    @State private var isCancelRefundConfirmationPresented = false

    init(isPresented: Binding<Bool>, restoredRefundOrder: Binding<POSOrder?> = .constant(nil)) {
        _isPresented = isPresented
        _restoredRefundOrder = restoredRefundOrder
    }

    var body: some View {
        contentView
            .task {
                await orderListModel.ordersController.loadOrders()
                guard let restoredRefundOrder, !Task.isCancelled else { return }
                self.restoredRefundOrder = nil
                if orderListModel.ordersController.selectedOrder == nil {
                    restoredSelectionID = restoredRefundOrder.id
                    await orderListModel.restoreRefundOrder(restoredRefundOrder)
                }
            }
    }

    @ViewBuilder
    private var contentView: some View {
        switch (orderListModel.ordersController.ordersViewState, isSearching) {
        case (.error(let error), false):
            errorView(error)
        case (.empty, false):
            emptyView()
        default:
            POSNavigationSplitView(selection: Binding(
                get: { orderListModel.ordersController.selectedOrder },
                set: { selectOrder($0) }
            ), pushedDetailBackgroundColor: .posSurfaceBright) { _ in
                POSOrderListView(
                    isSearching: $isSearching,
                    searchTerm: $searchTerm,
                    onOrderSelected: { handleOrderSelection($0) }
                ) {
                    isPresented = false
                }
                .environment(orderListModel)
            } detail: { selection, detailNavigationPath in
                POSOrderDetailsView(
                    order: selection,
                    detailNavigationPath: detailNavigationPath,
                    activeRefundSelectionOrderID: $activeRefundSelectionOrderID,
                    onBack: {
                        selectOrder(nil)
                    }
                )
                .id(selection.id)
                .environment(orderListModel)
            } detailPlaceholderView: {
                if orderListModel.ordersController.ordersViewState.isLoading {
                    POSOrderDetailsLoadingView()
                } else {
                    POSOrderDetailsEmptyView()
                }
            } setDefaultValue: {
                if restoredRefundOrder == nil,
                   orderListModel.ordersController.selectedOrder == nil,
                   let firstOrder = orderListModel.ordersController.ordersViewState.orders.first {
                    selectOrder(firstOrder)
                }
            }
            .onChange(of: orderListModel.ordersController.ordersViewState.orders) { _, newOrders in
                guard horizontalSizeClass == .regular, restoredRefundOrder == nil else { return }

                guard let firstOrder = newOrders.first else {
                    selectOrder(nil)
                    return
                }

                if let selectedOrder = orderListModel.ordersController.selectedOrder,
                   selectedOrder.id == restoredSelectionID || newOrders.contains(where: { $0.id == selectedOrder.id }) {
                    return
                }

                selectOrder(firstOrder)
            }
            .animation(.default, value: orderListModel.ordersController.ordersViewState.orders.isEmpty)
            .onAppear {
                analytics.track(event: WooAnalyticsEvent.PointOfSale.ordersListLoaded())
            }
            .onDisappear {
                activeRefundSelectionOrderID = nil
                selectOrder(nil)
            }
            .posDialog(isPresented: $isCancelRefundConfirmationPresented,
                       onDismiss: { pendingOrderSelection = nil }) {
                cancelRefundConfirmationDialog
            }
        }
    }

    /// The close button and a tap outside keep editing the refund.
    private var cancelRefundConfirmationDialog: POSDialog {
        POSDialog(title: Localization.cancelRefundAlertTitle,
                  message: Localization.cancelRefundAlertMessage,
                  primaryAction: .init(title: Localization.cancelRefundButton, action: {
                      let order = pendingOrderSelection
                      isCancelRefundConfirmationPresented = false
                      if let order {
                          cancelActiveRefundSelectionAndSelect(order)
                      }
                  }),
                  closeAction: .init(accessibilityLabel: Localization.keepEditingRefundButton, action: {
                      isCancelRefundConfirmationPresented = false
                      pendingOrderSelection = nil
                  }))
    }

    @ViewBuilder
    private func errorView(_ error: PointOfSaleErrorState) -> some View {
        ZStack {
            POSListErrorView(error: error, onAction: {
                Task { @MainActor in
                    await orderListModel.ordersController.loadOrders()
                }
            })

            VStack {
                POSPageHeaderView(
                    title: POSOrderListView.Localization.ordersTitle,
                    backButtonConfiguration: .init(state: .enabled, action: {
                        isPresented = false
                    }))
                .posHeaderBackButtonIcon(systemName: "xmark")
                Spacer()
            }
        }
    }

    @ViewBuilder
    private func emptyView() -> some View {
        ZStack {
            POSListEmptyView(
                viewModel: POSOrderListEmptyViewModel(isSearching: false)
            ) {
                Task { @MainActor in
                    await orderListModel.ordersController.loadOrders()
                }
            }

            VStack {
                POSPageHeaderView(
                    title: POSOrderListView.Localization.ordersTitle,
                    backButtonConfiguration: .init(state: .enabled, action: {
                        isPresented = false
                    }))
                .posHeaderBackButtonIcon(systemName: "xmark")
                Spacer()
            }
        }
    }
}

private extension POSOrdersView {
    func handleOrderSelection(_ order: POSOrder) {
        guard orderListModel.ordersController.selectedOrder?.id != order.id else {
            return
        }

        guard activeRefundSelectionOrderID != nil else {
            selectOrder(order)
            return
        }

        if orderListModel.hasModifiedRefundSelection {
            pendingOrderSelection = order
            isCancelRefundConfirmationPresented = true
        } else {
            cancelActiveRefundSelectionAndSelect(order)
        }
    }

    func cancelActiveRefundSelectionAndSelect(_ order: POSOrder) {
        activeRefundSelectionOrderID = nil
        pendingOrderSelection = nil
        orderListModel.clearRefundSelection()
        selectOrder(order)
    }

    func selectOrder(_ order: POSOrder?) {
        if order?.id != restoredSelectionID {
            restoredSelectionID = nil
        }
        if orderListModel.ordersController.selectedOrder?.id != order?.id {
            activeRefundSelectionOrderID = nil
            pendingOrderSelection = nil
        }
        orderListModel.selectOrder(order)
    }
}

private enum Localization {
    static let cancelRefundAlertTitle = NSLocalizedString(
        "pos.ordersView.cancelRefundAlert.title",
        value: "Cancel this refund?",
        comment: "Title for an alert asking whether to cancel an in-progress POS refund before selecting another order."
    )

    static let cancelRefundAlertMessage = NSLocalizedString(
        "pos.ordersView.cancelRefundAlert.message",
        value: "Your current refund selection will be discarded.",
        comment: "Message for an alert asking whether to cancel an in-progress POS refund before selecting another order."
    )

    static let keepEditingRefundButton = NSLocalizedString(
        "pos.ordersView.cancelRefundAlert.keepEditing.button",
        value: "Keep editing",
        comment: "Button to keep editing the current POS refund selection instead of selecting another order."
    )

    static let cancelRefundButton = NSLocalizedString(
        "pos.ordersView.cancelRefundAlert.cancelRefund.button",
        value: "Cancel refund",
        comment: "Button to cancel the current POS refund selection and select another order."
    )
}

#if DEBUG
#Preview("Orders View List") {
    POSOrdersView(isPresented: .constant(true))
        .environment(POSPreviewHelpers.makePreviewOrdersModel(state: POSPreviewHelpers.loadedState()))
}

#Preview("Orders View Empty") {
    POSOrdersView(isPresented: .constant(true))
        .environment(POSPreviewHelpers.makePreviewOrdersModel(state: .empty))
}

#Preview("Orders View Error") {
    POSOrdersView(isPresented: .constant(true))
        .environment(POSPreviewHelpers.makePreviewOrdersModel(state: .error(.errorOnLoadingOrders())))
}
#endif
