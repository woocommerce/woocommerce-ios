import SwiftUI
import struct WooFoundation.WooAnalyticsEvent
import struct Yosemite.POSOrder
import struct Yosemite.POSOrderCustomAmount
import struct Yosemite.POSOrderItem
import struct Yosemite.POSOrderRefund
import struct Yosemite.POSRefundItem
import enum Yosemite.OrderStatusEnum
import typealias Yosemite.OrderItemAttribute

private enum POSOrderDetailsNavigationDestination: Hashable {
    case refundSelection
}

struct POSOrderDetailsView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posDetailPaneBackgroundColor) private var backgroundColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let order: POSOrder
    let onBack: () -> Void
    @Binding private var detailNavigationPath: NavigationPath
    @Binding private var activeRefundSelectionOrderID: Int64?
    var onRefundSuccess: (() -> Void)? = nil
    var onRefundFailure: ((Error) -> Void)? = nil

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.posHeaderBackButtonPadding) private var backButtonPadding
    @Environment(\.siteTimezone) private var siteTimezone
    @Environment(\.posAccessSession) private var session
    @Environment(POSOrderListModel.self) private var orderListModel
    @Environment(\.posAnalytics) private var analytics
    @Environment(\.posCurrencyProvider) private var currencyProvider
    @State private var isShowingEmailReceiptView = false
    @State private var refundSelectionState: RefundSelectionState?
    @State private var refundModalState: RefundModalState?
    @State private var refundFlowPreparationID: UUID?
    @State private var refundApprovalScope: POSPINSessionTokens.Token?
    @State private var currentRefundReason: String?
    @State private var selectedRefundForDetail: POSOrderRefund?
    @State private var refundOverrideHandler = POSManagerOverrideHandler()
    /// Items last shown for a selected order. On a phone this screen keeps sliding away after its order
    /// is deselected, and the controller has no items for a `nil` selection.
    @State private var lastItemsState: POSOrderDetailsItemsState?
    @State private var lastSelectedOrder: POSOrder?

    private var itemsState: POSOrderDetailsItemsState {
        let controller = orderListModel.ordersController
        guard controller.selectedOrder == nil, let lastItemsState else {
            return controller.orderDetailsItemsState
        }
        return lastItemsState
    }

    private var shouldShowBackButton: Bool {
        horizontalSizeClass == .compact
    }

    private var dateFormatter: DateFormatter {
        DateFormatter.posDateAndTimeFormatter(timeZone: siteTimezone)
    }

    private var isRefundApprovalCurrent: Bool {
        refundApprovalScope.map { session.isCurrent($0) } ?? false
    }

    init(
        order: POSOrder,
        detailNavigationPath: Binding<NavigationPath> = .constant(NavigationPath()),
        activeRefundSelectionOrderID: Binding<Int64?> = .constant(nil),
        onBack: @escaping () -> Void,
        onRefundSuccess: (() -> Void)? = nil,
        onRefundFailure: ((Error) -> Void)? = nil
    ) {
        self.order = order
        self.onBack = onBack
        self._detailNavigationPath = detailNavigationPath
        self._activeRefundSelectionOrderID = activeRefundSelectionOrderID
        self.onRefundSuccess = onRefundSuccess
        self.onRefundFailure = onRefundFailure
    }

    var body: some View {
        // The `order` prop is captured at navigation time and goes stale once the controller
        // refreshes refund details. Prefer the controller's live `selectedOrder` so the view
        // re-renders when refunds are loaded or the order is refetched after a refund.
        let order = orderListModel.ordersController.selectedOrder ?? lastSelectedOrder ?? self.order
        VStack(spacing: metrics.spacing.none) {
            POSPageHeaderView(
                title: POSOrderListView.Localization.orderTitle(order.number),
                backButtonConfiguration: shouldShowBackButton ? .init(state: .enabled, action: onBack) : nil,
                trailingContent: {
                    POSPageHeaderActions(actions: pageActions(for: order))
                },
                bottomContent: {
                    headerBottomContent(for: order)
                }
            )
            .posHeaderBackButtonPadding(horizontalSizeClass == .compact ? backButtonPadding : metrics.padding.none)
            .fixedSize(horizontal: false, vertical: true)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)

            ScrollView {
                VStack(alignment: .leading, spacing: metrics.spacing.medium) {
                    if orderListModel.requiresRefundReview(for: order.id) {
                        Text(POSRefundCardPresentPresentationError.unableToConfirmRefund.localizedDescription)
                            .font(.posBodyMediumRegular())
                            .foregroundStyle(Color.posOnSurface)
                    }
                    switch itemsState {
                    case .loading(let rowCount):
                        ghostItemsSection(rowCount: rowCount)
                        ghostRefundedProductsSection

                    case .loaded(let lineItems, let customAmounts, let refundedItems):
                        if !lineItems.isEmpty || !customAmounts.isEmpty {
                            itemsSection(products: lineItems, customAmounts: customAmounts)
                        }
                        if !refundedItems.isEmpty {
                            refundedProductsSection(refundedItems)
                        }
                    }
                    POSTotalsSectionView(
                        sectionTitle: Localization.totalsTitle,
                        subtotalLabel: Localization.itemsLabel,
                        subtotalAmount: order.formattedSubtotal,
                        customAmountsAmount: order.formattedCustomAmountsTotal,
                        discountAmount: order.formattedDiscountTotal,
                        taxAmount: order.formattedTotalTax,
                        totalAmount: order.formattedTotal,
                        paidAmount: order.formattedPaymentTotal,
                        paymentMethodTitle: order.paymentMethodTitle,
                        refunds: order.refunds,
                        netAmount: order.formattedNetAmount,
                        siteTimezone: siteTimezone,
                        isLoadingRefundDetails: orderListModel.ordersController.isLoadingOrderRefunds,
                        selectedRefundForDetail: $selectedRefundForDetail
                    )
                }
                .padding(.top, metrics.padding.xSmall)
                .posContentPadding(.horizontal, metrics.padding.medium)
                .padding(.bottom, metrics.padding.medium)
            }
        }
        .background(backgroundColor)
        .navigationBarHidden(true)
        .posModal(item: $selectedRefundForDetail,
                  style: POSModalStyle(size: .large,
                                       height: .hug,
                                       header: .shown(title: refundTitle(for: selectedRefundForDetail, in: order)),
                                       compactStyle: .fullScreen())) { refund in
            POSRefundDetailView(
                refund: refund,
                paymentMethodDescription: Localization.viaPaymentMethod(order.paymentMethodTitle),
                onClose: { selectedRefundForDetail = nil }
            )
        }
        .navigationDestination(for: POSOrderDetailsNavigationDestination.self) { destination in
            switch destination {
            case .refundSelection:
                if let refundSelectionState {
                    POSRefundSelectionFlowView(
                        state: refundSelectionState,
                        errorStrings: refundErrorStrings,
                        onDismiss: { dismissRefundFlow() },
                        onRetryLoading: {
                            if orderListModel.hasLoadedRefundableItems {
                                refreshRefundSelection()
                            } else {
                                initiateRefundFlow()
                            }
                        },
                        onRetryPreparation: {
                            self.refundSelectionState = .itemSelection
                        },
                        onContinue: { navigateToRefundReview() },
                        onRefreshItems: { refreshRefundSelection() }
                    )
                }
            }
        }
        .posFullScreenCover(isPresented: isRefundModalPresented) {
            if let state = refundModalState, let refundApprovalScope {
                POSRefundModalContentView(
                    state: state,
                    modalState: $refundModalState,
                    approvalScope: refundApprovalScope,
                    order: order,
                    onDismiss: { dismissRefundFlow() },
                    onReturnToSelection: { returnToRefundSelection() },
                    onRefreshSelection: { refreshRefundSelection() },
                    onNothingToRefund: {
                        refundModalState = nil
                        refundSelectionState = .nothingToRefund
                        presentRefundSelection()
                    },
                    initialRefundReason: currentRefundReason,
                    onRefundReasonChanged: { currentRefundReason = $0 },
                    onRefundSuccess: onRefundSuccess,
                    onRefundFailure: onRefundFailure,
                    errorStrings: refundErrorStrings
                )
            }
        }
        .posFullScreenCover(isPresented: $isShowingEmailReceiptView) {
            POSSendReceiptView(isShowingSendReceiptView: $isShowingEmailReceiptView) { email in
                try await orderListModel.sendReceipt(order: order, email: email)
            }
            .posHeaderBackButtonIcon(systemName: "xmark")
        }
        .posManagerOverrideModal(handler: refundOverrideHandler)
        .onChange(of: refundApprovalScope != nil && !isRefundApprovalCurrent, initial: true) { _, approvalExpired in
            if approvalExpired {
                dismissRefundFlow()
            }
        }
        .onChange(of: orderListModel.ordersController.orderDetailsItemsState, initial: true) { _, newValue in
            guard orderListModel.ordersController.selectedOrder != nil else { return }
            lastItemsState = newValue
        }
        .onChange(of: orderListModel.ordersController.selectedOrder, initial: true) { _, newValue in
            guard let newValue else { return }
            lastSelectedOrder = newValue
        }
        .task {
            await orderListModel.ordersController.loadOrderRefunds()
        }
        .task {
            await orderListModel.preloadRefund()
        }
        .onAppear {
            analytics.track(event: WooAnalyticsEvent.PointOfSale.orderDetailsLoaded(
                orderID: order.id,
                orderStatus: order.status.rawValue,
                orderCreatedDate: order.dateCreated,
                siteTimezone: siteTimezone
            ))
        }
    }
}


private struct POSRefundNothingToRefundError: LocalizedError {
    var errorDescription: String? {
        "Nothing to refund. Order lineItems may be empty."
    }
}

// MARK: - Main Sections

private extension POSOrderDetailsView {
    /// "Refund #N", where N is the refund's position by ID among the order's refunds.
    func refundTitle(for refund: POSOrderRefund?, in order: POSOrder) -> String {
        let sortedRefunds = order.refunds.sorted(by: { $0.refundID < $1.refundID })
        let index = (sortedRefunds.firstIndex(where: { $0.refundID == refund?.refundID }) ?? 0) + 1
        return Localization.refundTitle(index)
    }

    @ViewBuilder
    func itemsSection(products: [POSOrderItem], customAmounts: [POSOrderCustomAmount]) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.medium) {
            Text(Localization.itemsTitle)
                .font(.posBodyXLargeRegular)
                .foregroundStyle(Color.posOnSurface)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: metrics.spacing.small) {
                ForEach(Array(products.enumerated()), id: \.element.itemID) { index, item in
                    productRow(item: item)

                    if index < products.count - 1 || !customAmounts.isEmpty {
                        divider
                    }
                }

                ForEach(Array(customAmounts.enumerated()), id: \.element.id) { index, customAmount in
                    customAmountRow(customAmount: customAmount)

                    if index < customAmounts.count - 1 {
                        divider
                    }
                }
            }
        }
        .padding(metrics.padding.medium)
        .background(Color.posSurfaceContainerLowest)
        .posItemCardBorderStyles()
    }

    @ViewBuilder
    func customAmountRow(customAmount: POSOrderCustomAmount) -> some View {
        HStack(alignment: .center, spacing: metrics.spacing.medium) {
            CustomAmountAvatar(name: customAmount.name)
                .frame(width: Constants.productImageSize, height: Constants.productImageSize)
                .clipShape(RoundedRectangle(cornerRadius: POSCornerRadiusStyle.small.value))
                .posItemCardImage()

            let layout = AnyLayout.posItemRowDetails(stacked: dynamicTypeSize.isAccessibilitySize, metrics: metrics)
            layout {
                Text(customAmount.name)
                    .font(.posBodyLargeBold)
                    .foregroundStyle(Color.posOnSurface)
                    .fixedSize(horizontal: false, vertical: true)

                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer()
                }

                Text(customAmount.formattedTotal)
                    .font(.posBodyMediumRegular())
                    .foregroundStyle(Color.posOnSurface)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Localization.customAmountRowAccessibilityLabel(name: customAmount.name, total: customAmount.formattedTotal))
    }

    @ViewBuilder
    func ghostItemsSection(rowCount: Int) -> some View {
        // Pre-load we know the order's items count from `order.lineItems` + `order.customAmounts`,
        // so render exactly that many placeholder rows. The layout doesn't shrink/grow when the
        // refund details finish loading and the real rows replace the skeleton.
        let count = max(1, rowCount)
        VStack(alignment: .leading, spacing: metrics.spacing.medium) {
            Text(Localization.itemsTitle)
                .font(.posBodyXLargeRegular)
                .foregroundStyle(Color.posOnSurface)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: metrics.spacing.small) {
                ForEach(0..<count, id: \.self) { index in
                    ghostRefundedProductRow

                    if index < count - 1 {
                        divider
                    }
                }
            }
        }
        .padding(metrics.padding.medium)
        .background(Color.posSurfaceContainerLowest)
        .posItemCardBorderStyles()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Localization.loadingItemsAccessibilityLabel)
    }

    @ViewBuilder
    var ghostRefundedProductsSection: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.medium) {
            Text(Localization.refundedItemsTitle)
                .font(.posBodyXLargeRegular)
                .foregroundStyle(Color.posOnSurface)
                .accessibilityAddTraits(.isHeader)

            ghostRefundedProductRow
        }
        .padding(metrics.padding.medium)
        .background(Color.posSurfaceContainerLowest)
        .posItemCardBorderStyles()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Localization.loadingRefundedItemsAccessibilityLabel)
    }

    @ViewBuilder
    var ghostRefundedProductRow: some View {
        HStack(alignment: .center, spacing: metrics.spacing.medium) {
            Rectangle()
                .fill(Color.posOnSurfaceVariantLowest.opacity(POSLoadingPlaceholderStyle.imageBaseOpacity))
                .frame(width: Constants.productImageSize, height: Constants.productImageSize)
                .clipShape(RoundedRectangle(cornerRadius: POSCornerRadiusStyle.small.value))
                .shimmering(gradient: POSLoadingPlaceholderStyle.shimmerGradient)
                .posItemCardImage()

            VStack(alignment: .leading, spacing: metrics.spacing.xSmall) {
                POSPlaceholderText(.redactedPlaceholder(length: 8), font: .posBodyLargeBold)
                POSPlaceholderText(.redactedPlaceholder(length: 6), font: .posBodyMediumRegular())
            }

            Spacer()

            POSPlaceholderText(.redactedPlaceholder(length: 4), font: .posBodyMediumRegular())
        }
    }

    @ViewBuilder
    func refundedProductsSection(_ items: [POSRefundItem]) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.medium) {
            Text(Localization.refundedItemsTitle)
                .font(.posBodyXLargeRegular)
                .foregroundStyle(Color.posOnSurface)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: metrics.spacing.small) {
                ForEach(items) { item in
                    refundedProductRow(item: item)

                    if item.id != items.last?.id {
                        divider
                    }
                }
            }
        }
        .padding(metrics.padding.medium)
        .background(Color.posSurfaceContainerLowest)
        .posItemCardBorderStyles()
    }
}


// MARK: - Header Components

private extension POSOrderDetailsView {
    @ViewBuilder
    func headerBottomContent(for order: POSOrder) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xSmall) {
            Text(dateFormatter.string(from: order.dateCreated))
                .font(.posBodyMediumRegular())
                .foregroundStyle(Color.posOnSurfaceVariantHighest)
                .fixedSize(horizontal: false, vertical: true)

            if let customerEmail = order.customerEmail, customerEmail.isNotEmpty {
                Text(customerEmail)
                    .font(.posBodyMediumRegular())
                    .foregroundStyle(Color.posOnSurfaceVariantHighest)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer().frame(height: metrics.spacing.xSmall)
            POSOrderBadgeView(order: order)
        }
        .padding(.top, metrics.spacing.xSmall)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(headerBottomContentAccessibilityLabel(for: order))
    }

    func headerBottomContentAccessibilityLabel(for order: POSOrder) -> String {
        let date = dateFormatter.string(from: order.dateCreated)
        let email = order.customerEmail
        let status = order.status.localizedName

        return Localization.headerBottomContentAccessibilityLabel(
            date: date,
            email: email,
            status: status
        )
    }
}

// MARK: - Product Components

private extension POSOrderDetailsView {
    @ViewBuilder
    func productRow(item: POSOrderItem) -> some View {
        HStack(alignment: .center, spacing: metrics.spacing.medium) {
            productImageView(item: item)
            let layout = AnyLayout.posItemRowDetails(stacked: dynamicTypeSize.isAccessibilitySize, metrics: metrics)
            layout {
                productDetailsView(item: item)
                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer()
                }
                productTotalView(item: item)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(productRowAccessibilityLabel(for: item))
    }

    func productRowAccessibilityLabel(for item: POSOrderItem) -> String {
        let attributesText = item.attributes.isEmpty ? nil : item.attributes.map { "\($0.name): \($0.value)" }.joined(separator: ", ")
        return Localization.productRowAccessibilityLabel(
            name: item.name,
            attributes: attributesText,
            quantity: String(item.quantity.intValue),
            unitPrice: item.formattedPrice,
            total: item.formattedTotal
        )
    }

    @ViewBuilder

    func productImageView(item: POSOrderItem) -> some View {
        POSItemImageView(imageSource: item.imageSrc, imageSize: Constants.productImageSize, scale: 1)
            .frame(width: Constants.productImageSize, height: Constants.productImageSize)
            .clipShape(RoundedRectangle(cornerRadius: POSCornerRadiusStyle.small.value))
            .posItemCardImage()
    }

    @ViewBuilder
    func productDetailsView(item: POSOrderItem) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xSmall) {
            Text(item.name)
                .font(.posBodyLargeBold)
                .foregroundStyle(Color.posOnSurface)
                .fixedSize(horizontal: false, vertical: true)

            if !item.attributes.isEmpty {
                productAttributesView(item.attributes)
            }

            Text(Localization.quantityLabel(item.quantity.intValue,
                                            item.formattedPrice))
            .font(.posBodyMediumRegular())
                .foregroundStyle(Color.posOnSurfaceVariantHighest)
        }
    }

    @ViewBuilder
    func productAttributesView(_ attributes: [OrderItemAttribute]) -> some View {
        let attributeText = attributes.map { "\($0.name): \($0.value)" }.joined(separator: ", ")
        Text(attributeText)
            .font(.posBodyMediumRegular())
            .foregroundStyle(Color.posOnSurfaceVariantHighest)
    }

    @ViewBuilder
    func productTotalView(item: POSOrderItem) -> some View {
        Text(item.formattedTotal)
            .font(.posBodyMediumRegular())
            .foregroundStyle(Color.posOnSurface)
    }
}

// MARK: - Refunded Product Components

private extension POSOrderDetailsView {
    func refundedProductRow(item: POSRefundItem) -> some View {
        POSRefundedProductRowView(item: item)
    }
}

// MARK: - Actions
private extension POSOrderDetailsView {
    enum OrderDetailsAction: Identifiable, CaseIterable {
        case issueRefund
        case emailReceipt

        var id: String { title }

        var title: String {
            switch self {
            case .issueRefund:  Localization.issueRefundActionTitle
            case .emailReceipt: Localization.emailReceiptActionTitle
            }
        }

        var accessibilityHint: String {
            switch self {
            case .issueRefund:  Localization.issueRefundAccessibilityHint
            case .emailReceipt: Localization.emailReceiptAccessibilityHint
            }
        }

        var priority: Int {
            switch self {
            case .issueRefund:  100
            case .emailReceipt: 50
            }
        }
    }

    func handler(for action: OrderDetailsAction) -> @MainActor () -> Void {
        switch action {
        case .emailReceipt:
            return {
                analytics.track(event: WooAnalyticsEvent.PointOfSale.orderDetailsEmailReceiptTapped())
                isShowingEmailReceiptView = true
            }
        case .issueRefund:
            return { requestRefundPermission() }
        }
    }

    /// Gates the refund flow on `.issueRefunds`. When the operator already holds it the flow starts
    /// immediately; otherwise the manager-override modal is presented and the flow starts once an
    /// authorized staff member approves.
    func requestRefundPermission() {
        guard orderListModel.canStartRefund(for: order.id) else { return }
        let scope = session.accessScope
        refundOverrideHandler.gate(.issueRefunds, reason: Localization.refundOverrideDescription(order.number)) { _ in
            guard session.isCurrent(scope) else { return }
            refundApprovalScope = scope
            initiateRefundFlow()
        }
    }

    func pageActions(for order: POSOrder) -> POSPageActions {
        let email = pageAction(for: .emailReceipt)

        switch order.status {
        case .refunded:
            return .init(primary: email)
        case .completed:
            guard orderListModel.canStartRefund(for: order.id) else { return .init(primary: email) }
            switch order.refundActionAvailability {
            case .available:
                return .init(primary: pageAction(for: .issueRefund), secondary: [email])
            case .unavailable:
                return .init(primary: email)
            }
        default:
            return .empty
        }
    }

    func pageAction(for action: OrderDetailsAction) -> POSPageAction {
        POSPageAction(id: action.id,
                      title: action.title,
                      accessibilityHint: action.accessibilityHint,
                      action: handler(for: action))
    }
}

private extension POSOrderDetailsView {
    @ViewBuilder
    var divider: some View {
        POSDivider()
            .padding(.vertical, metrics.spacing.small)
    }
}

// MARK: - Refund Flow Helpers

private extension POSOrderDetailsView {
    var isRefundModalPresented: Binding<Bool> {
        Binding(
            get: { refundModalState != nil },
            set: { isPresented in
                if !isPresented {
                    if refundModalState == nil, refundSelectionState != nil {
                        return
                    }
                    dismissRefundFlow()
                }
            }
        )
    }

    func initiateRefundFlow() {
        guard isRefundApprovalCurrent else { return }
        analytics.track(event: WooAnalyticsEvent.PointOfSale.refundFlowStarted())
        let preparationID = UUID()
        refundFlowPreparationID = preparationID
        refundModalState = nil
        refundSelectionState = .loading
        presentRefundSelection()
        Task { @MainActor in
            let result = await orderListModel.startRefundFlow()
            guard refundFlowPreparationID == preparationID else {
                return
            }
            refundFlowPreparationID = nil
            switch result {
            case .hasItemsToRefund:
                refundSelectionState = .itemSelection
            case .nothingToRefund:
                refundSelectionState = .nothingToRefund
            case .ineligible(let eligibilityFailure):
                refundSelectionState = .ineligible(eligibilityFailure)
            case .failed:
                refundSelectionState = .loadingError
            }
        }
    }

    func navigateToRefundReview() {
        guard let approvalScope = refundApprovalScope, session.isCurrent(approvalScope) else { return }
        Task { @MainActor in
            let result = await orderListModel.prepareRefundReview()
            guard approvalScope == refundApprovalScope, session.isCurrent(approvalScope) else { return }
            switch result {
            case .ready(var reviewData):
                reviewData.refundReason = currentRefundReason
                refundModalState = .review(reviewData)
            case .preparationError:
                refundSelectionState = .preparationError
            case .nothingToRefund:
                refundModalState = nil
                refundSelectionState = .nothingToRefund
            case .previewError, .superseded:
                break
            }
        }
    }

    func returnToRefundSelection() {
        refundSelectionState = .itemSelection
        refundModalState = nil
    }

    /// Reloads the refundable items after the store rejected the preview or the create because the
    /// order changed since the flow was opened, then returns to the selection with the remaining
    /// quantities. The flow is already running, so unlike `initiateRefundFlow()` this does not
    /// report a refund flow start.
    func refreshRefundSelection() {
        guard isRefundApprovalCurrent else { return }
        let preparationID = UUID()
        refundFlowPreparationID = preparationID
        refundModalState = nil
        refundSelectionState = .loading
        presentRefundSelection()
        Task { @MainActor in
            let result = await orderListModel.refreshRefundableItems()
            guard refundFlowPreparationID == preparationID else {
                return
            }
            refundFlowPreparationID = nil
            switch result {
            case .hasItemsToRefund:
                refundSelectionState = .itemSelection
            case .nothingToRefund:
                refundSelectionState = .nothingToRefund
            case .ineligible(let eligibilityFailure):
                refundSelectionState = .ineligible(eligibilityFailure)
            case .failed:
                refundSelectionState = .loadingError
            }
        }
    }

    func dismissRefundFlow() {
        let abortStep: WooAnalyticsEvent.PointOfSale.RefundStep?
        if let refundModalState {
            abortStep = refundModalState.abortStep
        } else {
            abortStep = refundSelectionState?.abortStep
        }

        if let step = abortStep {
            analytics.track(event: WooAnalyticsEvent.PointOfSale.refundFlowAborted(step: step))
        }
        refundFlowPreparationID = nil
        refundApprovalScope = nil
        refundSelectionState = nil
        refundModalState = nil
        currentRefundReason = nil
        orderListModel.clearRefundSelection()
        dismissRefundSelectionIfNeeded()
    }

    func presentRefundSelection() {
        guard activeRefundSelectionOrderID != order.id else {
            return
        }
        activeRefundSelectionOrderID = order.id
        detailNavigationPath.append(POSOrderDetailsNavigationDestination.refundSelection)
    }

    func dismissRefundSelectionIfNeeded() {
        guard activeRefundSelectionOrderID == order.id else {
            return
        }
        activeRefundSelectionOrderID = nil
        if !detailNavigationPath.isEmpty {
            detailNavigationPath.removeLast()
        }
    }

    var refundErrorStrings: POSRefundErrorStrings {
        .init(
            loadTitle: Localization.loadRefundErrorTitle,
            loadSubtitle: Localization.loadRefundErrorSubtitle,
            prepareTitle: Localization.prepareRefundErrorTitle,
            prepareSubtitle: Localization.prepareRefundErrorSubtitle,
            createTitle: Localization.createRefundErrorTitle,
            createSubtitle: Localization.createRefundErrorSubtitle
        )
    }
}


// MARK: - Constants

private enum Constants {
    static let productImageSize: CGFloat = 56
}

// MARK: - Localization

private enum Localization {
    static let itemsTitle = NSLocalizedString(
        "pos.orderDetailsView.itemsTitle",
        value: "Items",
        comment: "Section title for the order items list (products and custom amounts) in order details"
    )

    static let refundedItemsTitle = NSLocalizedString(
        "pos.orderDetailsView.refundedItemsTitle",
        value: "Refunded items",
        comment: "Section title for the refunded items list (products and custom amounts) in order details"
    )

    static let loadingItemsAccessibilityLabel = NSLocalizedString(
        "pos.orderDetailsView.loadingItems.accessibilityLabel",
        value: "Loading items",
        comment: "Accessibility label for the order items section while refund details are loading."
    )

    static let loadingRefundedItemsAccessibilityLabel = NSLocalizedString(
        "pos.orderDetailsView.loadingRefundedItems.accessibilityLabel",
        value: "Loading refunded items",
        comment: "Accessibility label for the refunded items section while refund details are loading."
    )

    static func customAmountRowAccessibilityLabel(name: String, total: String) -> String {
        let format = NSLocalizedString(
            "pos.orderDetailsView.customAmountRow.accessibilityLabel",
            value: "%1$@, %2$@",
            comment: "Accessibility label for a custom amount row. %1$@ is the name, %2$@ is the formatted total."
        )
        return String(format: format, name, total)
    }

    static func refundTitle(_ number: Int) -> String {
        let format = NSLocalizedString(
            "pos.orderDetailsView.refundTitle",
            value: "Refund #%1$d",
            comment: "Title for refund detail dialog header. %1$d is the refund number."
        )
        return String(format: format, number)
    }

    static func quantityLabel(_ quantity: Int, _ unitPrice: String) -> String {
        let format = NSLocalizedString(
            "pos.orderDetailsView.quantityLabel",
            value: "%1$d × %2$@",
            comment: "Product quantity and price label. %1$d is the quantity, %2$@ is the unit price."
        )
        return String(format: format, quantity, unitPrice)
    }

    static let totalsTitle = NSLocalizedString(
        "pos.orderDetailsView.totalsTitle",
        value: "Totals",
        comment: "Section title for the order totals breakdown"
    )

    static let itemsLabel = NSLocalizedString(
        "pos.orderDetailsView.itemsLabel",
        value: "Items",
        comment: "Label for items subtotal (products and custom amounts) in the totals section"
    )

    static func viaPaymentMethod(_ method: String) -> String {
        let format = NSLocalizedString(
            "pos.orderDetailsView.viaPaymentMethod",
            value: "Via %1$@",
            comment: "Payment method description shown in refund detail dialog. %1$@ is the payment method name."
        )
        return String(format: format, method)
    }

    static let emailReceiptActionTitle = NSLocalizedString(
        "pos.orderDetailsView.emailReceiptAction.title",
        value: "Email receipt",
        comment: "Label for email receipt action on order details view"
    )

    static let emailReceiptAccessibilityHint = NSLocalizedString(
        "pos.orderDetailsView.emailReceiptAction.accessibilityHint",
        value: "Tap to send order receipt via email",
        comment: "Accessibility hint for email receipt button on order details view"
    )

    static let issueRefundActionTitle = NSLocalizedString(
            "pos.orderDetailsView.issueRefundAction.title",
            value: "Issue refund",
            comment: "Primary action button to start issuing a refund on the order details view"
        )

    static func refundOverrideDescription(_ orderNumber: String) -> String {
        let format = NSLocalizedString(
            "pos.orderDetailsView.refundApproval.description",
            value: "Enter the Admin PIN to issue a refund for order #%1$@.",
            comment: "Message shown in the manager-override PIN prompt when a staff member without the "
                + "issue-refunds permission tries to start a refund. %1$@ is the order number."
        )
        return String(format: format, orderNumber)
    }

    static let issueRefundAccessibilityHint = NSLocalizedString(
        "pos.orderDetailsView.issueRefundAction.accessibilityHint",
        value: "Start refund flow for this order",
        comment: "Accessibility hint for issue refund button"
    )

    static let moreActionsA11yLabel = NSLocalizedString(
        "pos.orderDetailsView.moreActions.label",
        value: "More actions",
        comment: "Accessibility label for the overflow actions menu button (three dots)"
    )

    static func headerBottomContentAccessibilityLabel(date: String, email: String?, status: String) -> String {
        let baseFormat = NSLocalizedString(
            "pos.orderDetailsView.headerBottomContent.accessibilityLabel",
            value: "Order date: %1$@, Status: %2$@",
            comment: "Accessibility label for order header bottom content. %1$@ is order date and time, %2$@ is order status."
        )
        var label = String(format: baseFormat, date, status)

        if let email, email.isNotEmpty {
            let emailFormat = NSLocalizedString(
                "pos.orderDetailsView.headerBottomContent.accessibilityLabel.email",
                value: "Customer email: %1$@",
                comment: "Email portion of order header accessibility label. %1$@ is customer email address."
            )
            label += ", " + String(format: emailFormat, email)
        }

        return label
    }

    static func productRowAccessibilityLabel(name: String, attributes: String?, quantity: String, unitPrice: String, total: String) -> String {
        var label = name
        if let attributes {
            label += ", \(attributes)"
        }
        let format = NSLocalizedString(
            "pos.orderDetailsView.productRow.accessibilityLabel",
            value: "Quantity: %1$@ at %2$@ each, Total %3$@",
            comment: "Accessibility label for product row. %1$@ is quantity, %2$@ is unit price, %3$@ is total price."
        )
        label += ", " + String(format: format, quantity, unitPrice, total)
        return label
    }

    // MARK: - Refund Error Messages

    static let createRefundErrorTitle = NSLocalizedString(
        "pos.orderDetailsView.createRefundError.title",
        value: "Failed to create refund",
        comment: "Title shown when a refund creation has failed"
    )

    static let createRefundErrorSubtitle = NSLocalizedString(
        "pos.orderDetailsView.createRefundError.subtitle",
        value: "Please try again.",
        comment: "Subtitle shown when a refund creation has failed"
    )

    static let loadRefundErrorTitle = NSLocalizedString(
        "pos.orderDetailsView.loadRefundError.title",
        value: "Couldn't load refund details",
        comment: "Title shown when loading refund information has failed"
    )

    static let loadRefundErrorSubtitle = NSLocalizedString(
        "pos.orderDetailsView.loadRefundError.subtitle",
        value: "Please try again.",
        comment: "Subtitle shown when loading refund information has failed"
    )

    static let prepareRefundErrorTitle = NSLocalizedString(
        "pos.orderDetailsView.prepareRefundError.title",
        value: "Couldn't prepare refund",
        comment: "Title shown when refund data preparation fails"
    )

    static let prepareRefundErrorSubtitle = NSLocalizedString(
        "pos.orderDetailsView.prepareRefundError.subtitle",
        value: "Please try again.",
        comment: "Subtitle shown when refund data preparation fails"
    )
}

#if DEBUG
#Preview("Order Details - Completed") {
    POSOrderDetailsView(
        order: POSPreviewHelpers.makePreviewOrder(),
        onBack: {}
    )
    .environment(POSPreviewHelpers.makePreviewOrdersModel(state: .empty))
}

#Preview("Order Details - Refunded") {
    POSOrderDetailsView(
        order: POSPreviewHelpers.makePreviewOrderWithRefund(),
        onBack: {}
    )
    .environment(POSPreviewHelpers.makePreviewOrdersModel(state: .empty))
}

#Preview("Order Details - Failed") {
    POSOrderDetailsView(
        order: POSPreviewHelpers.makePreviewFailedOrder(),
        onBack: {}
    )
    .environment(POSPreviewHelpers.makePreviewOrdersModel(state: .empty))
}

#Preview("Order Details - Without Email") {
    POSOrderDetailsView(
        order: POSPreviewHelpers.makePreviewOrderWithoutEmail(),
        onBack: {}
    )
    .environment(POSPreviewHelpers.makePreviewOrdersModel(state: .empty))
}

#Preview("Order Details - With Net Payment") {
    POSOrderDetailsView(
        order: POSPreviewHelpers.makePreviewOrderWithNetPayment(),
        onBack: {}
    )
    .environment(POSPreviewHelpers.makePreviewOrdersModel(state: .empty))
}
#endif
