import CocoaLumberjackSwift
import SwiftUI
import WooFoundation
import Experiments

struct TotalsView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(POSPaymentModel.self) private var paymentModel
    @EnvironmentObject private var coverManager: POSFullScreenCoverManager
    @Environment(\.posFeatureFlags) private var featureFlags
    @Environment(\.posAnalytics) private var analytics
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.floatingControlAreaSize) private var floatingControlAreaSize: CGSize
    private let viewHelper = POSPaymentViewHelper()
    private let totalsViewHelper = TotalsViewHelper()
    var onOpenPaymentSettings: () -> Void = {}
    var isCoveredBySettings = false

    /// Used together with .matchedGeometryEffect to synchronize the animations of shimmeringLineView and text fields.
    /// This makes SwiftUI treat these views as a single entity in the context of animation.
    /// It allows for a simultaneous transition from the shimmering effect to the text fields,
    /// and movement from the center of the VStack to their respective positions.
    @Namespace private var totalsFieldAnimation
    @Namespace private var paymentMessageNamespace

    // The source of truth for whether totals _are_ showing; separate from whether they
    // _should be_ showing, so that we can animate the change.
    // Default true so totals fields would be included in the view hiearchy on first render and animate with TotalsView
    @State private var isShowingTotalsFields: Bool = true
    @State private var isShowingOtherPaymentMethodsSheet: Bool = false
    /// Closed between the merchant tapping a hero / bottom-strip button and the
    /// payment state machine actually leaving idle. Disables the hero CTA and
    /// the bottom-strip buttons during that brief async window so a quick
    /// double-tap can't kick off two payment flows.
    @State private var paymentStartGate = POSPaymentStartGate()

    @State private var impressionTracker = POSCheckoutImpressionTracker()
    @State private var didFailToCompleteFreeOrder = false

    private var isStartingPayment: Bool {
        paymentStartGate.isClosed(isCardStartPending: paymentModel.isCardPaymentStartPending)
    }

    @State private var checkoutHeight: CGFloat = .infinity

    /// Payment state with in-progress secondary methods neutralized.
    /// `.collectingCash` (cash), `.showingQRCode` (scan-to-pay), and `.confirming`/`.processing`
    /// (mark-as-paid) all live in their own modal/navigation push, so we hide them from TotalsView.
    /// Only success and idle remain visible.
    private var displayPaymentState: PointOfSalePaymentState {
        let cash: PointOfSaleCashPaymentState = paymentModel.paymentState.cash == .collectingCash
            ? .idle : paymentModel.paymentState.cash
        let scanToPay: PointOfSaleScanToPayState = paymentModel.paymentState.scanToPay.isShowingQRCode
            ? .idle : paymentModel.paymentState.scanToPay
        let markAsPaid: PointOfSaleMarkAsPaidState = paymentModel.paymentState.markAsPaid == .confirming
            || paymentModel.paymentState.markAsPaid == .processing
            ? .idle : paymentModel.paymentState.markAsPaid
        var state = PointOfSalePaymentState(card: paymentModel.paymentState.card,
                                            cash: cash,
                                            scanToPay: scanToPay,
                                            markAsPaid: markAsPaid)
        state.freeOrder = paymentModel.paymentState.freeOrder
        return state
    }

    private var shouldShowTotalsFields: Bool {
        viewHelper.shouldShowTotalsFields(for: displayPaymentState)
    }

    var body: some View {
        HStack(spacing: metrics.spacing.none) {
            switch posModel.orderState {
            case .loaded where isShowingPaymentStatusScreen:
                VStack(spacing: 0) {
                    paymentViewContent
                        .id(displayPaymentState.isSuccess)
                        .environment(\.floatingControlAreaSize,
                                     bottomControlState == .hidden ? floatingControlAreaSize : .zero)

                    scrollableBottomControls
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { checkoutHeight = $0 }
            case .idle, .syncing, .loaded:
                VStack(spacing: 0) {
                    VStack(alignment: .center, spacing: metrics.spacing.none) {
                        Spacer()

                        if shouldPrioritizePaymentViewOverHero {
                            PaymentViewContent(
                                paymentState: displayPaymentState,
                                cardReaderViewLayout: cardReaderViewLayout,
                                isShowingTotalsFields: isShowingTotalsFields,
                                backgroundColor: backgroundColor,
                                orderState: posModel.orderState,
                                cardReaderConnectionStatus: paymentModel.cardReaderConnectionStatus,
                                cardPresentPaymentInlineMessage: paymentModel.cardPresentPaymentInlineMessage,
                                connectCardReaderAction: paymentModel.connectCardReader,
                                cancelReconnectionAction: posModel.cancelReconnection,
                                readerDisconnectedInstruction: readerDisconnectedInstruction,
                                paymentMessageNamespace: paymentMessageNamespace
                            )
                        } else if let checkoutMessage {
                            POSCheckoutMessageView(message: checkoutMessage, showsFreeOrderError: didFailToCompleteFreeOrder)
                                .transition(.opacity)
                        } else if useTapToPayHeroLayout {
                            POSTapToPayHeroView()
                        } else if isShowingPaymentView {
                            PaymentViewContent(
                                paymentState: displayPaymentState,
                                cardReaderViewLayout: cardReaderViewLayout,
                                isShowingTotalsFields: isShowingTotalsFields,
                                backgroundColor: backgroundColor,
                                orderState: posModel.orderState,
                                cardReaderConnectionStatus: paymentModel.cardReaderConnectionStatus,
                                cardPresentPaymentInlineMessage: paymentModel.cardPresentPaymentInlineMessage,
                                connectCardReaderAction: paymentModel.connectCardReader,
                                cancelReconnectionAction: posModel.cancelReconnection,
                                readerDisconnectedInstruction: readerDisconnectedInstruction,
                                paymentMessageNamespace: paymentMessageNamespace
                            )
                        }

                        if let cardSwitchRail {
                            cardSwitchButton(to: cardSwitchRail)
                        }

                        if (checkoutMessage != nil || useTapToPayHeroLayout || isShowingPaymentView) && isShowingTotalsFields {
                            Spacer()
                        }

                        if isShowingTotalsFields {
                            TotalsFieldsContent(
                                orderState: posModel.orderState,
                                paymentState: displayPaymentState,
                                cart: posModel.cart,
                                totalsFieldAnimation: totalsFieldAnimation
                            )
                            .opacity(shouldShowTotalsFields ? 1 : 0)
                        }

                        Spacer()
                    }
                    .posScaleToFitHeight()
                    // A completed payment replaces the checkout content. Start the new screen at its top.
                    .id(displayPaymentState.isSuccess)

                    scrollableBottomControls
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { checkoutHeight = $0 }
                .animation(.default, value: isShowingPaymentView)
                .animation(.default, value: useTapToPayHeroLayout)
                .animation(.default, value: bottomControlState)
            case .error(.other(let message), let handler):
                PointOfSaleOrderSyncErrorMessageView(message: message, retryHandler: handler)
                    .transition(.opacity)

            case .error(.orderDoesNotMatchCart, _):
                PointOfSaleOrderSyncErrorMessageView(
                    title: Localization.orderMismatchTitle,
                    message: Localization.orderMismatchMessage,
                    actionTitle: Localization.orderMismatchActionTitle,
                    action: posModel.addMoreToCart
                )
                    .transition(.opacity)

            case .error(.invalidCoupon(let message), let handler):
                PointOfSaleOrderSyncCouponsErrorMessageView(message: message, retryHandler: handler)
                    .transition(.opacity)
            case .error(.missingProducts(let missingProducts), let handler):
                PointOfSaleOrderSyncMissingProductsErrorMessageView(missingProducts: missingProducts, retryHandler: handler)
                    .transition(.opacity)
            }
        }
        .background(backgroundColor)
        .environment(\.floatingControlAreaSize, posModel.orderState.isError ? .zero : floatingControlAreaSize)
        .posIgnoresHiddenKeyboardSafeArea()
        .animation(.default, value: posModel.orderState.isError)
        .animation(.default, value: isShowingPaymentStatusScreen)
        .onAppear {
            isShowingTotalsFields = shouldShowTotalsFields
        }
        .onChange(of: shouldShowTotalsFields) {
            hideTotalsFieldsWithDelay(shouldShowTotalsFields)
        }
        .onChange(of: paymentModel.paymentState) {
            releasePaymentStartGate()
        }
        .onChange(of: paymentModel.isPaymentSessionActive) { _, isActive in
            // The card-state onChange above doesn't always fire when a flow
            // wraps up — TTP filters intermediate states (idle → idle on
            // cancel is a no-op). When the gate closes after a TTP
            // cancel-on-reader, this signals "session ended" — release the
            // double-tap lock so the merchant can tap the hero CTA again.
            if !isActive {
                releasePaymentStartGate()
            }
        }
        .onChange(of: paymentModel.cardPresentPaymentAlertViewModel == nil) { _, becameNil in
            // BT scan cancel doesn't trigger any of the signals above:
            // `currentPaymentMethod` stays `.bluetooth` (we deliberately stopped
            // auto-clearing on `.idle` to avoid racing the reader-reconnection
            // observer), and `paymentState.card` was never non-idle to begin
            // with. The reliable signal there is the scan alert dismissing —
            // when the alert goes from non-nil to nil while card is idle the
            // merchant has stepped out of a connect flow that never reached
            // collect.
            if becameNil && paymentModel.paymentState.card == .idle {
                releasePaymentStartGate()
            }
        }
        .posModal(isPresented: $isShowingOtherPaymentMethodsSheet, style: .paymentMethodsSheet) {
            POSOtherPaymentMethodsSheet(
                isTapToPayAvailable: isTapToPayRowAvailableInOtherMethodsSheet,
                isTapToPayEnabled: isTapToPayRowEnabledInOtherMethodsSheet,
                onTapToPay: { handleTapToPayTapped(source: .sheet) },
                isCardReaderAvailable: isCardReaderRowAvailableInOtherMethodsSheet,
                isCardReaderEnabled: isCardReaderRowEnabledInOtherMethodsSheet,
                onCardReader: {
                    if paymentOptions?.cardPrompt == .orderOnHold {
                        startPaymentWithConnectedReader()
                    } else {
                        startCardPayment(with: .bluetoothReader, source: .sheet)
                    }
                },
                methods: otherMethodsInSheet,
                onSelectMethod: { startPayment(with: $0, source: paymentChoices == nil ? nil : .sheet) }
            )
        }
        .onChange(of: checkoutImpression, initial: true) { _, impression in
            guard let impression, impressionTracker.shouldTrack(impression) else { return }
            analytics.track(event: .PointOfSale.checkoutPaymentMethodsShown(impression))
        }
        .onChange(of: posModel.orderStage) { _, stage in
            guard stage == .building else { return }
            impressionTracker.reset()
            didFailToCompleteFreeOrder = false
        }
    }

    private var backgroundColor: Color {
        viewHelper.paymentBackgroundColor(for: displayPaymentState)
    }
}

private extension TotalsView {
    private func hideTotalsFieldsWithDelay(_ isShowing: Bool) {
        guard !isShowing && paymentModel.paymentState.card == .processingPayment else {
            self.isShowingTotalsFields = isShowing
            return
        }

        withAnimation(.default.delay(Constants.totalsFieldsHideAnimationDelay)) {
            self.isShowingTotalsFields = false
        }
    }
}


private extension TotalsView {
    struct PaymentViewLayout {
        let topPadding: CGFloat?
        let bottomPadding: CGFloat?
        let sidePadding: CGFloat

        init(topPadding: CGFloat?, bottomPadding: CGFloat?, sidePadding: CGFloat) {
            self.topPadding = topPadding
            self.bottomPadding = bottomPadding
            self.sidePadding = sidePadding
        }
    }

    private var isShowingPaymentView: Bool {
        guard posModel.orderState.isLoaded else {
            return false
        }

        switch paymentModel.cardReaderConnectionStatus {
        case .disconnected:
            return true
        case .connected, .disconnecting, .cancellingConnection, .reconnecting:
            switch displayPaymentState.activePaymentMethod {
            case .cash, .scanToPay, .markAsPaid:
                return true
            case .card:
                return paymentModel.cardPresentPaymentInlineMessage != nil ||
                       totalsViewHelper.shouldShowReconnectingMessage(readerConnectionStatus: paymentModel.cardReaderConnectionStatus,
                                                                      paymentState: displayPaymentState)
            }
        }
    }

    private var paymentViewContent: some View {
        PaymentViewContent(
            paymentState: displayPaymentState,
            cardReaderViewLayout: PaymentViewLayout(topPadding: metrics.padding.none,
                                                    bottomPadding: metrics.padding.none,
                                                    sidePadding: metrics.padding.none),
            isShowingTotalsFields: false,
            backgroundColor: backgroundColor,
            orderState: posModel.orderState,
            cardReaderConnectionStatus: paymentModel.cardReaderConnectionStatus,
            cardPresentPaymentInlineMessage: paymentModel.cardPresentPaymentInlineMessage,
            connectCardReaderAction: paymentModel.connectCardReader,
            cancelReconnectionAction: posModel.cancelReconnection,
            readerDisconnectedInstruction: readerDisconnectedInstruction,
            paymentMessageNamespace: paymentMessageNamespace
        )
    }

    private var isShowingPaymentStatusScreen: Bool {
        totalsViewHelper.showsPaymentStatusScreen(paymentState: displayPaymentState,
                                                  readerConnectionStatus: paymentModel.cardReaderConnectionStatus,
                                                  inlineMessage: paymentModel.cardPresentPaymentInlineMessage)
    }

    private var primaryLayout: PaymentViewLayout {
        PaymentViewLayout(topPadding: nil, bottomPadding: metrics.padding.small, sidePadding: metrics.padding.small)
    }

    private var outlinedLayout: PaymentViewLayout {
        PaymentViewLayout(topPadding: metrics.padding.xxLarge,
                          bottomPadding: metrics.padding.xxLarge,
                          sidePadding: metrics.padding.none)
    }

    private var cardReaderViewLayout: PaymentViewLayout {
        guard isShowingPaymentView else {
            return primaryLayout
        }

        switch displayPaymentState.activePaymentMethod {
        case .cash, .scanToPay, .markAsPaid:
            return PaymentViewLayout(topPadding: metrics.padding.none,
                                     bottomPadding: metrics.padding.none,
                                     sidePadding: metrics.padding.none)
        case .card:
            switch displayPaymentState.card {
            case .validatingOrderError,
                    .paymentIntentCreationError:
                return outlinedLayout
            case .paymentError:
                return PaymentViewLayout(topPadding: metrics.padding.none,
                                         bottomPadding: metrics.padding.none,
                                         sidePadding: metrics.padding.none)
            case .cardPaymentSuccessful:
                return PaymentViewLayout(topPadding: metrics.padding.none,
                                         bottomPadding: metrics.padding.none,
                                         sidePadding: metrics.padding.none)
            case .idle,
                    .acceptingCard,
                    .cardInserted,
                    .validatingOrder,
                    .preparingReader,
                    .processingPayment:
                if totalsViewHelper.shouldShowReconnectingMessage(readerConnectionStatus: paymentModel.cardReaderConnectionStatus,
                                                                paymentState: displayPaymentState) {
                    return PaymentViewLayout(topPadding: nil, bottomPadding: metrics.padding.small, sidePadding: metrics.padding.none)
                }
                if viewHelper.shouldShowDisconnectedMessage(readerConnectionStatus: paymentModel.cardReaderConnectionStatus,
                                                          paymentState: displayPaymentState) {
                    // On phone, drop the sidePadding (metrics.padding.small) so the connect-reader
                    // button can anchor to the same metrics.padding.medium screen-edge insets as
                    // the cash button below (which uses .padding(.horizontal, metrics.padding.medium)
                    // directly off the screen).
                    return horizontalSizeClass == .compact
                        ? PaymentViewLayout(topPadding: nil, bottomPadding: metrics.padding.small, sidePadding: metrics.padding.none)
                        : primaryLayout
                }
            }
        }

        return primaryLayout
    }
}

extension TotalsView {
    fileprivate struct PaymentViewPaddingModifier: ViewModifier {
        @Environment(\.dynamicTypeSize) var dynamicTypeSize
        let layout: PaymentViewLayout

        func body(content: Content) -> some View {
            content.padding(
                [.leading, .trailing],
                dynamicTypeSize.isAccessibilitySize ? nil : layout.sidePadding
            )
            .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? nil : layout.bottomPadding)
            .padding(.top, dynamicTypeSize.isAccessibilitySize ? nil : layout.topPadding)
        }
    }
}

fileprivate extension View {
    func paymentViewPadding(layout: TotalsView.PaymentViewLayout) -> some View {
        modifier(TotalsView.PaymentViewPaddingModifier(layout: layout))
    }

    /// Keeps the view at its own height up to `maxHeight`, and scrolls it inside `maxHeight` above that.
    func scrollVerticallyWhenTaller(than maxHeight: CGFloat) -> some View {
        MaxHeightProposalLayout(maxHeight: maxHeight) {
            ViewThatFits(in: .vertical) {
                // An empty `self` leaves `ViewThatFits` without a first candidate, and it would pick the scroll view,
                // which takes all of `maxHeight`. The stack is a candidate of zero height in that case.
                VStack(spacing: 0) {
                    self
                }
                ScrollView(.vertical) {
                    self
                }
            }
        }
    }
}

/// Offers its content `maxHeight` at most and takes the height the content asks for.
/// `frame(maxHeight:)` would grow to `maxHeight` even when the content is shorter.
private struct MaxHeightProposalLayout: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else {
            return .zero
        }
        let height = min(proposal.height ?? maxHeight, maxHeight)
        return subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Shared with the order details totals and the payments settings, so they use the same labels.
extension TotalsView {
    enum SharedLocalization {
        static let otherPaymentMethods = NSLocalizedString(
            "pos.totalsView.otherPaymentMethods.button.title",
            value: "Other payment methods",
            comment: "Title for the Point of Sale checkout button that opens additional payment methods, such as Scan to Pay or Mark order as paid.")
        static let connectCardReader = NSLocalizedString(
            "pos.totalsView.connectCardReader.button.title.1",
            value: "Connect card reader",
            comment: "Title for the primary Point of Sale checkout button that starts the card reader connection flow.")
        static let useCardReader = NSLocalizedString(
            "pos.totalsView.cardSwitch.useCardReader",
            value: "Use card reader",
            comment: "Button on the Point of Sale checkout that switches card payments from Tap to Pay on iPhone to an external card reader.")
        static let cashPaymentTitle = NSLocalizedString(
            "pos.totalsView.cash.button.title",
            value: "Cash payment",
            comment: "Title for the cash payment button title")
        static let customAmountsTotal = NSLocalizedString(
            "pos.totalsView.customAmountsTotal",
            value: "Custom amounts",
            comment: "Title for the custom amounts total amount field in the Point of Sale totals breakdown")
    }
}

private extension TotalsView {
    enum Constants {
        /// With very large text the payment buttons would cover the whole screen.
        /// Above this share of the checkout height they scroll, so the totals stay visible.
        static let bottomControlsMaxHeightRatio: CGFloat = 0.5

        static let subtotalTitleFont: POSFontStyle = .posBodyLargeRegular()
        static let subtotalAmountFont: POSFontStyle = .posBodyLargeRegular()
        static let totalTitleFont: POSFontStyle = .posHeadingBold
        static let totalAmountFont: POSFontStyle = .posHeadingBold

        static let shimmeringCornerRadius: CGFloat = POSCornerRadiusStyle.medium.value
        static let shimmeringWidth: CGFloat = 342
        static let subtotalsShimmeringHeight: CGFloat = 36
        static let totalShimmeringHeight: CGFloat = 46

        static let totalsFieldsHideAnimationDelay: CGFloat = 0.3
    }

    enum Localization {
        static let useTapToPay = NSLocalizedString(
            "pos.totalsView.cardSwitch.useTapToPay",
            value: "Use Tap to Pay",
            comment: "Button on the Point of Sale checkout that switches card payments from an external card reader to Tap to Pay on iPhone.")
        static let total = NSLocalizedString(
            "pos.totalsView.total",
            value: "Total",
            comment: "Title for total amount field")
        static let subtotal = NSLocalizedString(
            "pos.totalsView.subtotal",
            value: "Subtotal",
            comment: "Title for subtotal amount field")
        static let taxes = NSLocalizedString(
            "pos.totalsView.taxes",
            value: "Taxes",
            comment: "Title for taxes amount field")
        static let discountTotal = NSLocalizedString(
            "pos.totalsView.discountTotal2",
            value: "Discount total",
            comment: "Title for discount total amount field")
        static let orderMismatchTitle = NSLocalizedString(
            "pos.totalsView.orderMismatch.error.title",
            value: "Couldn't check out",
            comment: "Title shown when the POS order created by the server does not match the cart contents.")
        static let orderMismatchMessage = NSLocalizedString(
            "pos.totalsView.orderMismatch.error.message",
            value: "There was a problem creating this order, the items don't match your selection. Check the cart contents and try again.",
            comment: "Message shown when the POS order created by the server does not match the cart contents.")
        static let orderMismatchActionTitle = NSLocalizedString(
            "pos.totalsView.orderMismatch.error.editOrder",
            value: "Edit order",
            comment: "Button to return to item selection when the POS order created by the server does not match the cart contents.")
    }
}

private struct TotalsFieldsContent: View {
    @Environment(\.posMetrics) private var metrics
    let orderState: PointOfSaleOrderState
    let paymentState: PointOfSalePaymentState
    let cart: Cart
    let totalsFieldAnimation: Namespace.ID
    private let paymentViewHelper = POSPaymentViewHelper()
    private let viewHelper = TotalsViewHelper()
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// Used for synchronizing animations of shimmeringLine and textField
    static let matchedGeometryId: String = "pos_totals_view_matched_geometry_id"

    var body: some View {
        HStack(alignment: .center, spacing: metrics.spacing.none) {
            Spacer()
            switch orderState {
            case .idle, .syncing, .error:
                totalsFields(orderTotals: nil)
            case .loaded(let orderTotals):
                totalsFields(orderTotals: orderTotals)
            }
            Spacer()
        }
        .transition(.opacity)
        .animation(.default, value: orderState.isSyncing)
        .opacity(paymentViewHelper.shouldShowTotalsFields(for: paymentState) ? 1 : 0)
        .layoutPriority(1)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder func totalsFields(orderTotals: PointOfSaleOrderTotals?) -> some View {
        let totalsLoading = orderTotals == nil
        VStack(spacing: metrics.spacing.none) {
            SubtotalFieldView(
                title: TotalsView.Localization.subtotal,
                formattedPrice: orderTotals?.cartTotal,
                shimmeringActive: totalsLoading
            )
            Spacer().frame(height: metrics.spacing.medium)

            if viewHelper.shouldShowCustomAmountsField(cart: cart, orderTotals: orderTotals) {
                SubtotalFieldView(
                    title: TotalsView.SharedLocalization.customAmountsTotal,
                    formattedPrice: orderTotals?.customAmountsTotal,
                    shimmeringActive: totalsLoading
                )
                Spacer().frame(height: metrics.spacing.medium)
            }

            if viewHelper.shouldShowTotalDiscountField(cart: cart, orderTotals: orderTotals) {
                SubtotalFieldView(
                    title: TotalsView.Localization.discountTotal,
                    formattedPrice: orderTotals?.discountTotal,
                    shimmeringActive: totalsLoading
                )
                Spacer().frame(height: metrics.spacing.medium)
            }

            SubtotalFieldView(
                title: TotalsView.Localization.taxes,
                formattedPrice: orderTotals?.taxTotal,
                shimmeringActive: totalsLoading
            )
            Spacer().frame(height: metrics.spacing.medium)
            POSDivider()
                .renderedIf(!totalsLoading)
            Spacer().frame(height: metrics.spacing.medium)
            TotalFieldView(
                formattedPrice: orderTotals?.orderTotal,
                shimmeringActive: totalsLoading
            )
        }
        .posContentPadding(EdgeInsets(top: metrics.padding.medium,
                                       leading: metrics.padding.large,
                                       bottom: metrics.padding.medium,
                                       trailing: metrics.padding.large))
        .if(horizontalSizeClass == .compact) {
            $0.frame(maxWidth: .infinity)
        }
        .if(horizontalSizeClass != .compact) { content in
            ViewThatFits(in: .horizontal) {
                content
                    .frame(minWidth: POSMetrics.totalsMinWidth)
                    .fixedSize(horizontal: true, vertical: false)
                content.frame(maxWidth: .infinity)
            }
        }
        .matchedGeometryEffect(id: Self.matchedGeometryId, in: totalsFieldAnimation)
    }
}

private struct SubtotalFieldView: View {
    let title: String
    let formattedPrice: String?
    let shimmeringActive: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        content
            .opacity(shimmeringActive ? 0.6 : 1.0)
            .animation(.easeInOut(duration: 0.2), value: shimmeringActive)
    }

    @ViewBuilder
    private var content: some View {
        if shimmeringActive {
            ShimmeringLineView(
                width: horizontalSizeClass == .compact ? nil : TotalsView.Constants.shimmeringWidth,
                height: TotalsView.Constants.subtotalsShimmeringHeight
            )
        } else {
            HStack(alignment: .top, spacing: .zero) {
                Text(title)
                    .font(TotalsView.Constants.subtotalTitleFont)
                Spacer()
                Text(formattedPrice ?? "")
                    .font(TotalsView.Constants.subtotalAmountFont)
            }
            .accessibilityElement(children: .combine)
            .foregroundColor(Color.posOnSurface)
        }
    }
}

private struct TotalFieldView: View {
    @Environment(\.posMetrics) private var metrics
    let formattedPrice: String?
    let shimmeringActive: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        content
            .opacity(shimmeringActive ? 0.6 : 1.0)
            .animation(.easeInOut(duration: 0.2), value: shimmeringActive)
    }

    @ViewBuilder
    private var content: some View {
        if shimmeringActive {
            ShimmeringLineView(
                width: horizontalSizeClass == .compact ? nil : TotalsView.Constants.shimmeringWidth,
                height: TotalsView.Constants.totalShimmeringHeight
            )
        } else {
            HStack(alignment: .top, spacing: .zero) {
                Text(TotalsView.Localization.total)
                    .font(TotalsView.Constants.totalTitleFont)
                    .fontWeight(.semibold)
                Spacer(minLength: metrics.spacing.large)
                Text(formattedPrice ?? "")
                    .font(TotalsView.Constants.totalAmountFont)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("pos-total-field")
            .foregroundColor(Color.posOnSurface)
        }
    }
}

private struct ShimmeringLineView: View {
    @Environment(\.posMetrics) private var metrics
    /// When nil, the bar stretches to the available container width (used on phone, where the
    /// fixed iPad-tuned width would render asymmetrically inside a centered HStack).
    let width: CGFloat?
    let height: CGFloat

    var body: some View {
        POSPlaceholderBar(width: width, height: height, cornerRadius: TotalsView.Constants.shimmeringCornerRadius)
            .padding(.horizontal, width == nil ? metrics.padding.medium : 0)
    }
}

private struct PaymentViewContent: View {
    let paymentState: PointOfSalePaymentState
    let cardReaderViewLayout: TotalsView.PaymentViewLayout
    let isShowingTotalsFields: Bool
    let backgroundColor: Color
    let orderState: PointOfSaleOrderState
    let cardReaderConnectionStatus: CardPresentPaymentReaderConnectionStatus
    let cardPresentPaymentInlineMessage: PointOfSaleCardPresentPaymentMessageType?
    let connectCardReaderAction: () -> Void
    let cancelReconnectionAction: () -> Void
    let readerDisconnectedInstruction: String?
    let paymentMessageNamespace: Namespace.ID

    private let viewHelper = POSPaymentViewHelper()

    var body: some View {
        paymentView
            .animation(.default, value: paymentState.card)
            .font(.title)
            .if(viewHelper.shouldApplyPadding(paymentState: paymentState)) {
                $0.paymentViewPadding(layout: cardReaderViewLayout)
            }
            .transition(.opacity)
            .accessibilityShowsLargeContentViewer()
            .background(backgroundColor.ignoresSafeArea(.all))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .minimumScaleFactor(isShowingTotalsFields ? 0.5 : 1)
    }

    @ViewBuilder private var paymentView: some View {
        if paymentState.freeOrder == .completed {
            PointOfSaleCardPresentPaymentInLineMessage(messageType: .paymentSuccess(viewModel: .freeOrder),
                                                       animation: .init(namespace: paymentMessageNamespace))
        } else if paymentState.cash == .paymentSuccess, case .loaded(let total) = orderState {
            PointOfSaleCardPresentPaymentInLineMessage(
                messageType: .paymentSuccess(
                    viewModel: .init(formattedOrderTotal: total.orderTotal,
                                     paymentMethod: .cash)),
                animation: .init(namespace: paymentMessageNamespace))
        } else if case .paymentSuccess = paymentState.scanToPay,
                  case .loaded(let total) = orderState {
            PointOfSaleCardPresentPaymentInLineMessage(
                messageType: .paymentSuccess(
                    viewModel: .init(formattedOrderTotal: total.orderTotal,
                                     paymentMethod: .scanToPay)),
                animation: .init(namespace: paymentMessageNamespace))
        } else if paymentState.markAsPaid == .paymentSuccess, case .loaded(let total) = orderState {
            PointOfSaleCardPresentPaymentInLineMessage(
                messageType: .paymentSuccess(
                    viewModel: .init(formattedOrderTotal: total.orderTotal,
                                     paymentMethod: .markAsPaid)),
                animation: .init(namespace: paymentMessageNamespace))
        } else {
            POSCardPaymentContentView(
                cardReaderConnectionStatus: cardReaderConnectionStatus,
                paymentState: paymentState,
                cardPresentPaymentInlineMessage: cardPresentPaymentInlineMessage,
                connectCardReaderAction: connectCardReaderAction,
                cancelReconnectionAction: cancelReconnectionAction,
                readerDisconnectedInstruction: readerDisconnectedInstruction,
                messageNamespace: paymentMessageNamespace)
        }
    }
}

private extension TotalsView {
    func handlePaymentMethodSelection(_ method: POSCheckoutPaymentMethod) {
        switch method {
        case .tapToPay:
            handleTapToPayTapped(source: .cardPrompt)
        case .cardReader:
            guard paymentModel.isCompactCardPaymentSelectionEnabled else {
                startPayment {
                    paymentModel.connectCardReader()
                }
                return
            }
            startCardPayment(with: .bluetoothReader, source: .cardPrompt)
        case .cashPayment:
            handleCashPaymentTapped()
        }
    }

    /// True when the card payment has reached a state that should take over
    /// the hero immediately: a terminal state (success / error), or the
    /// `.processingPayment` window between Apple's TTP modal closing and the
    /// success card rendering. The default hero → PaymentViewContent priority
    /// order is fine for every other transition; this short-circuits those
    /// specific cases so the merchant sees the inline "Processing payment" /
    /// success / error UI immediately rather than the hero fading out + the
    /// Checkout chrome ghosting through.
    private var shouldPrioritizePaymentViewOverHero: Bool {
        switch displayPaymentState.card {
        case .processingPayment,
                .cardPaymentSuccessful,
                .paymentError,
                .validatingOrderError,
                .paymentIntentCreationError:
            return true
        case .idle,
                .acceptingCard,
                .cardInserted,
                .validatingOrder,
                .preparingReader:
            return false
        }
    }

    /// Shows the Tap to Pay hero when Tap to Pay is available and no payment is in progress.
    var useTapToPayHeroLayout: Bool {
        guard isTapToPayAvailable else { return false }
        // The merchant can turn off card payments.
        guard paymentChoices?.allowsCardCollection != false else { return false }
        if paymentModel.isCompactCardPaymentSelectionEnabled {
            guard paymentModel.selectedCardPaymentRail == .tapToPay else { return false }
        }
        // Keep method-specific success UI visible instead of returning to the hero.
        guard displayPaymentState.card == .idle && displayPaymentState.cash == .idle else { return false }
        guard displayPaymentState.scanToPay == .idle && displayPaymentState.markAsPaid == .idle else { return false }
        guard case .loaded(let totals) = posModel.orderState else { return false }
        guard !totals.orderTotalDecimal.isZero else { return false }
        // Hide the hero only while Bluetooth is the active connected path.
        return !isBluetoothReaderInUse
    }

    var isTapToPayAvailable: Bool {
        posModel.tapToPayAvailabilityController?.state.isAvailable == true
    }

    /// Tap to Pay also reports a connected reader, so the connection status alone is not enough.
    var isBluetoothReaderInUse: Bool {
        guard case .connected = paymentModel.cardReaderConnectionStatus else { return false }
        return paymentModel.currentPaymentMethod == .bluetooth || paymentModel.lastConnectedMethod == .bluetooth
    }

    @ViewBuilder
    var scrollableBottomControls: some View {
        // ViewThatFits drops EmptyView, leaving its fallback ScrollView to reserve space for hidden controls.
        if bottomControlState != .hidden {
            bottomControls
                .scrollVerticallyWhenTaller(than: checkoutHeight * Constants.bottomControlsMaxHeightRatio)
                .layoutPriority(1)
        }
    }

    @ViewBuilder
    var bottomControls: some View {
        switch bottomControlState {
        case .readerAndOtherMethods:
            bottomStrip {
                cardReaderButton
                cashAndOtherPaymentMethodsButtons
            }
        case .readerAndCash:
            bottomStrip {
                cardReaderButton
                cashPaymentButton()
            }
        case .cashAndOtherMethods:
            bottomStrip {
                if useTapToPayHeroLayout {
                    POSTapToPayHeroPayButton(onPayTapped: { handleTapToPayTapped(source: .cardPrompt) },
                                             isPayDisabled: isStartingPayment)
                }
                cashAndOtherPaymentMethodsButtons
            }
        case .checkoutMethods(let methods):
            POSCheckoutPaymentButtonsRow(
                methods: methods,
                onSelect: handlePaymentMethodSelection
            )
        case .choices(let choices):
            bottomStrip {
                POSPaymentChoicesButtons(choices: choices,
                                         showsTapToPayButton: useTapToPayHeroLayout,
                                         isCompletingFreeOrder: paymentModel.paymentState.freeOrder == .processing,
                                         isDisabled: isStartingPayment,
                                         onAction: handlePaymentChoicesAction)
            }
        case .hidden:
            EmptyView()
        }
    }

    func bottomStrip(@ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: metrics.spacing.medium) {
            content()
        }
        .if(horizontalSizeClass == .compact) {
            $0.posBottomButtonPadding()
        }
        .if(horizontalSizeClass != .compact) {
            $0
                .posContentPadding(.horizontal, metrics.padding.medium)
                .posFooterBottomPadding()
        }
    }

    var bottomControlState: TotalsViewHelper.BottomControlState {
        if let paymentChoices {
            return totalsViewHelper.bottomControlState(choices: paymentChoices,
                                                       orderState: posModel.orderState,
                                                       paymentState: displayPaymentState,
                                                       cardReaderConnectionStatus: paymentModel.cardReaderConnectionStatus,
                                                       isTapToPayHeroVisible: useTapToPayHeroLayout)
        }
        return totalsViewHelper.bottomControlState(
            orderState: posModel.orderState,
            paymentState: displayPaymentState,
            cardReaderConnectionStatus: paymentModel.cardReaderConnectionStatus,
            tapToPayAvailabilityState: posModel.tapToPayAvailabilityController?.state,
            hasOtherPaymentMethodsAvailable: hasOtherPaymentMethodsAvailable,
            isTapToPayHeroVisible: useTapToPayHeroLayout,
            isBluetoothReaderSelected: paymentModel.isBluetoothReaderSelected
        )
    }

    var hasOtherPaymentMethodsAvailable: Bool {
        featureFlags.isFeatureFlagEnabled(.pointOfSaleOtherPaymentMethods)
    }

    /// The merchant's payment choices for the current order.
    var paymentChoices: POSPaymentChoices? {
        guard hasOtherPaymentMethodsAvailable,
              case .loaded(let totals) = posModel.orderState else {
            return nil
        }
        let isReaderConnected = switch paymentModel.cardReaderConnectionStatus {
        case .connected, .reconnecting: true
        case .disconnected, .disconnecting, .cancellingConnection: false
        }
        return POSPaymentChoices(isZeroTotal: totals.orderTotalDecimal.isZero,
                                 preferences: paymentMethodPreferences,
                                 eligibleNonCardMethods: Set(POSNonCardPaymentMethod.allCases),
                                 cardState: POSCardCollectionState(supportedRails: isTapToPayAvailable ? [.bluetoothReader, .tapToPay] : [.bluetoothReader],
                                                                   selectedRail: selectedCardPaymentRail,
                                                                   isReaderConnected: isReaderConnected,
                                                                   isOrderOnHold: isWaitingForCardChoice),
                                 hasReaderControlOutsideCheckout: horizontalSizeClass != .compact)
    }

    var isWaitingForCardChoice: Bool {
        totalsViewHelper.isWaitingForCardChoice(isOrderOnHold: paymentModel.isOrderOnHold,
                                                paymentState: displayPaymentState,
                                                cardReaderConnectionStatus: paymentModel.cardReaderConnectionStatus,
                                                inlineMessage: paymentModel.cardPresentPaymentInlineMessage)
    }

    /// Only compact layouts keep a selection. Large ones use Tap to Pay until a Bluetooth reader connects.
    var selectedCardPaymentRail: POSCardPaymentRail {
        guard !paymentModel.isCompactCardPaymentSelectionEnabled else { return paymentModel.selectedCardPaymentRail }
        return isBluetoothReaderInUse ? .bluetoothReader : .tapToPay
    }

    var paymentMethodPreferences: POSPaymentMethodPreferences {
        posModel.settingsController.paymentMethodPreferences.preferences
    }

    var paymentOptions: POSPaymentOptions? {
        guard case .methods(let options) = paymentChoices else { return nil }
        return options
    }

    var checkoutMessage: POSCheckoutMessage? {
        guard case .choices(let choices) = bottomControlState else { return nil }
        return POSCheckoutMessage(choices: choices)
    }

    var readerDisconnectedInstruction: String? {
        guard let paymentOptions else { return nil }
        guard paymentOptions.directMethods.isNotEmpty else { return POSCheckoutMessage.Localization.connectReader }
        return paymentOptions.showsConnectReaderButton
            ? POSCheckoutMessage.Localization.connectReaderOrChooseMethod
            : POSCheckoutMessage.Localization.chooseDifferentMethod
    }

    var cardSwitchRail: POSCardPaymentRail? {
        guard let paymentOptions else { return nil }
        return totalsViewHelper.cardSwitchRail(options: paymentOptions,
                                               orderState: posModel.orderState,
                                               paymentState: displayPaymentState,
                                               cardReaderConnectionStatus: paymentModel.cardReaderConnectionStatus,
                                               isTapToPayHeroVisible: useTapToPayHeroLayout)
    }

    var checkoutImpression: POSCheckoutImpression? {
        // Checkout stays active behind Settings and other full-screen covers, where the cashier can't see the choices change.
        guard !isCoveredBySettings,
              !coverManager.isPresented,
              posModel.orderStage == .finalizing,
              paymentModel.paymentState.activePaymentMethod == .card,
              !paymentModel.paymentState.isSuccess,
              let paymentChoices,
              let orderID = posModel.orderID else {
            return nil
        }
        return POSCheckoutImpression(orderID: orderID, choices: paymentChoices, preferences: paymentMethodPreferences)
    }

    var otherMethodsInSheet: [POSNonCardPaymentMethod] {
        if let paymentOptions {
            return paymentOptions.otherMethods
        }
        return hasOtherPaymentMethodsAvailable ? [.scanToPay, .markAsPaid] : []
    }

    var isTapToPayRowAvailableInOtherMethodsSheet: Bool {
        paymentOptions.map { $0.alternateCardRail != nil } ?? isTapToPayAvailable
    }

    var isTapToPayRowEnabledInOtherMethodsSheet: Bool {
        guard paymentModel.isCompactCardPaymentSelectionEnabled else { return true }
        return paymentModel.selectedCardPaymentRail != .tapToPay
    }

    var isCardReaderRowAvailableInOtherMethodsSheet: Bool {
        // With the reader as the only card option, checkout itself connects it.
        paymentOptions.map { $0.alternateCardRail != nil } ?? totalsViewHelper.shouldShowCardReaderInOtherPaymentMethods(bottomControlState: bottomControlState)
    }

    /// Card reader is disabled only while Bluetooth is the active payment method.
    /// `cardReaderConnectionStatus` is not enough because Tap to Pay pre-connects can also report `.connected`.
    var isCardReaderRowEnabledInOtherMethodsSheet: Bool {
        paymentModel.currentPaymentMethod != .bluetooth
    }

    /// Runs a payment start behind the double-tap gate.
    func startPayment(_ start: @escaping @MainActor () async -> Void) {
        paymentStartGate.run(start, isCardStartPending: paymentModel.isCardPaymentStartPending)
    }

    /// Opens the gate unless the model is still starting a card payment, e.g. a reader scan alert
    /// can go away while its connection is still running.
    func releasePaymentStartGate() {
        paymentStartGate.release(isStillPending: paymentModel.isCardPaymentStartPending)
    }

    func startCardPayment(with rail: POSCardPaymentRail, source: POSPaymentSelectionSource) {
        let source = paymentChoices == nil ? nil : source
        startPayment {
            await paymentModel.startCardPayment(with: rail, source: source)
        }
    }

    func startPaymentWithConnectedReader() {
        startPayment {
            await paymentModel.startPaymentWithConnectedReader()
        }
    }

    func handleTapToPayTapped(source: POSPaymentSelectionSource) {
        startCardPayment(with: .tapToPay, source: source)
    }

    func handleCashPaymentTapped() {
        startPayment(with: .cash, source: nil)
    }

    func handleOtherPaymentMethodsTapped() {
        if let paymentOptions, let orderID = posModel.orderID {
            analytics.track(event: .PointOfSale.otherPaymentMethodsTapped(orderID: orderID, sheetMethods: paymentOptions.otherMethods))
        }
        isShowingOtherPaymentMethodsSheet = true
    }

    func startPayment(with method: POSNonCardPaymentMethod, source: POSPaymentSelectionSource?) {
        startPayment {
            switch method {
            case .cash:
                paymentModel.startCashPayment(source: source)
            case .scanToPay:
                await paymentModel.startScanToPayPayment(source: source)
            case .markAsPaid:
                paymentModel.startMarkAsPaidPayment(source: source)
            }
        }
    }

    func handlePaymentChoicesAction(_ action: POSPaymentChoicesButtons.Action) {
        switch action {
        case .payWithTapToPay:
            handleTapToPayTapped(source: .cardPrompt)
        case .connectReader:
            handlePaymentMethodSelection(.cardReader)
        case .useConnectedReader:
            startPaymentWithConnectedReader()
        case .pay(let method, let source):
            startPayment(with: method, source: source)
        case .showOtherMethods:
            handleOtherPaymentMethodsTapped()
        case .completeFreeOrder:
            completeFreeOrder()
        case .openPaymentSettings:
            onOpenPaymentSettings()
        case .backToCart:
            analytics.track(.pointOfSaleBackToCartTapped)
            posModel.addMoreToCart()
        }
    }

    func completeFreeOrder() {
        didFailToCompleteFreeOrder = false
        startPayment {
            do {
                try await paymentModel.completeFreeOrder()
            } catch {
                DDLogError("⛔️ [FreeOrder] failed to complete the order: \(error)")
                didFailToCompleteFreeOrder = true
            }
        }
    }

    @ViewBuilder
    var cashAndOtherPaymentMethodsButtons: some View {
        if horizontalSizeClass == .compact {
            VStack(spacing: metrics.spacing.medium) {
                cashPaymentButton()
                otherPaymentMethodsButton()
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: metrics.spacing.medium) {
                    cashPaymentButton(lineLimit: 1)
                    otherPaymentMethodsButton(lineLimit: 1)
                }

                VStack(spacing: metrics.spacing.medium) {
                    cashPaymentButton()
                    otherPaymentMethodsButton()
                }
            }
        }
    }

    /// Switches the card option when checkout has no Other payment methods button to do it.
    func cardSwitchButton(to rail: POSCardPaymentRail) -> some View {
        Button {
            startCardPayment(with: rail, source: .cardPrompt)
        } label: {
            Text(rail == .tapToPay ? Localization.useTapToPay : SharedLocalization.useCardReader)
                .font(.posBodyMediumBold)
                .foregroundStyle(isStartingPayment ? Color.posOnDisabledContainer : Color.posPrimary)
        }
        .buttonStyle(POSTextButtonStyle(size: .compact))
        .disabled(isStartingPayment)
        .accessibilityIdentifier("pos-card-switch-button")
    }

    var cardReaderButton: some View {
        Button {
            handlePaymentMethodSelection(.cardReader)
        } label: {
            Text(SharedLocalization.connectCardReader)
                .font(POSFontStyle.posBodyLargeBold)
        }
        .buttonStyle(POSFilledButtonStyle(size: .normal))
        .disabled(isStartingPayment)
        .accessibilityIdentifier("pos-card-reader-button")
    }

    func cashPaymentButton(lineLimit: Int? = nil) -> some View {
        Button(action: handleCashPaymentTapped) {
            Text(SharedLocalization.cashPaymentTitle)
                .font(secondaryPaymentButtonFont)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: lineLimit != nil, vertical: false)
        }
        .buttonStyle(POSOutlinedButtonStyle(size: .normal))
        .frame(maxWidth: .infinity)
        .disabled(isStartingPayment)
        .accessibilityIdentifier("pos-cash-payment-button")
    }

    /// Shared trigger for the Other payment methods sheet.
    @ViewBuilder
    func otherPaymentMethodsButton(lineLimit: Int? = nil) -> some View {
        Button(action: handleOtherPaymentMethodsTapped) {
            Text(SharedLocalization.otherPaymentMethods)
                .font(secondaryPaymentButtonFont)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: lineLimit != nil, vertical: false)
        }
        .buttonStyle(POSOutlinedButtonStyle(size: .normal))
        .frame(maxWidth: .infinity)
        .disabled(isStartingPayment)
        .accessibilityIdentifier("pos-other-payment-methods-button")
    }

    var secondaryPaymentButtonFont: POSFontStyle {
        horizontalSizeClass == .compact ? .posBodyLargeBold : .posBodyMediumBold
    }
}

#if DEBUG
#Preview("Card Reader Not Connected") {
    let model = POSPreviewHelpers.makePreviewAggregateModel(
        cardPresentPaymentService: CardPresentPaymentPreviewService(connectionStatus: .disconnected)
    )
    TotalsView()
        .environment(model)
        .environment(model.paymentModel)
}

#Preview("Card Reader Connected") {
    let model = POSPreviewHelpers.makePreviewAggregateModel(
        cardPresentPaymentService: CardPresentPaymentPreviewService(
            connectionStatus: .connected(CardPresentPaymentCardReader(name: "Reader", batteryLevel: 0.85))
        )
    )
    TotalsView()
        .environment(model)
        .environment(model.paymentModel)
}

#Preview("Validating Order") {
    let model = POSPreviewHelpers.makePreviewAggregateModel(
        cardPresentPaymentService: CardPresentPaymentPreviewService(
            connectionStatus: .connected(CardPresentPaymentCardReader(name: "Reader", batteryLevel: 0.85))
        )
    )
    Task { @MainActor in
        model.setPreviewState(
            paymentState: PointOfSalePaymentState(card: .validatingOrder, cash: .idle),
            inlineMessage: .validatingOrder(viewModel: PointOfSaleCardPresentPaymentValidatingOrderMessageViewModel())
        )
    }
    return TotalsView()
        .environment(model)
        .environment(model.paymentModel)
}

#Preview("Accepting Card") {
    let model = POSPreviewHelpers.makePreviewAggregateModel(
        cardPresentPaymentService: CardPresentPaymentPreviewService(
            connectionStatus: .connected(CardPresentPaymentCardReader(name: "Reader", batteryLevel: 0.85))
        )
    )
    Task { @MainActor in
        model.setPreviewState(
            paymentState: PointOfSalePaymentState(card: .acceptingCard, cash: .idle),
            inlineMessage: .tapSwipeOrInsertCard(viewModel: PointOfSaleCardPresentPaymentTapSwipeInsertCardMessageViewModel(inputMethods: []))
        )
    }
    return TotalsView()
        .environment(model)
        .environment(model.paymentModel)
}

#Preview("Processing Payment") {
    let model = POSPreviewHelpers.makePreviewAggregateModel(
        cardPresentPaymentService: CardPresentPaymentPreviewService(
            connectionStatus: .connected(CardPresentPaymentCardReader(name: "Reader", batteryLevel: 0.85))
        )
    )
    Task { @MainActor in
        model.setPreviewState(
            paymentState: PointOfSalePaymentState(card: .processingPayment, cash: .idle),
            inlineMessage: .processing(viewModel: PointOfSaleCardPresentPaymentProcessingMessageViewModel())
        )
    }
    return TotalsView()
        .environment(model)
        .environment(model.paymentModel)
}

#Preview("Card Payment Successful") {
    let model = POSPreviewHelpers.makePreviewAggregateModel(
        cardPresentPaymentService: CardPresentPaymentPreviewService(
            connectionStatus: .connected(CardPresentPaymentCardReader(name: "Reader", batteryLevel: 0.85))
        )
    )
    Task { @MainActor in
        model.setPreviewState(
            paymentState: PointOfSalePaymentState(card: .cardPaymentSuccessful, cash: .idle),
            inlineMessage: .paymentSuccess(viewModel: PointOfSalePaymentSuccessViewModel(formattedOrderTotal: "$12.00", paymentMethod: .card))
        )
    }
    return TotalsView()
        .environment(model)
        .environment(model.paymentModel)
}

#Preview("Display Reader Message") {
    let model = POSPreviewHelpers.makePreviewAggregateModel(
        cardPresentPaymentService: CardPresentPaymentPreviewService(
            connectionStatus: .connected(CardPresentPaymentCardReader(name: "Reader", batteryLevel: 0.85))
        )
    )
    Task { @MainActor in
        model.setPreviewState(
            paymentState: PointOfSalePaymentState(card: .processingPayment, cash: .idle),
            inlineMessage: .displayReaderMessage(viewModel: PointOfSaleCardPresentPaymentDisplayReaderMessageMessageViewModel(message: "Remove card"))
        )
    }
    return TotalsView()
        .environment(model)
        .environment(model.paymentModel)
}

#Preview("Payment Error") {
    let model = POSPreviewHelpers.makePreviewAggregateModel(
        cardPresentPaymentService: CardPresentPaymentPreviewService(
            connectionStatus: .connected(CardPresentPaymentCardReader(name: "Reader", batteryLevel: 0.85))
        )
    )
    Task { @MainActor in
        model.setPreviewState(
            paymentState: PointOfSalePaymentState(card: .paymentError, cash: .idle),
            inlineMessage: .paymentError(viewModel: PointOfSaleCardPresentPaymentErrorMessageViewModel(
                error: NSError(domain: "CardPaymentError", code: 1001, userInfo: [NSLocalizedDescriptionKey: "Card declined"]),
                tryPaymentAgainButtonAction: {},
                backToCheckoutButtonAction: {}
            ))
        )
    }
    return TotalsView()
        .environment(model)
        .environment(model.paymentModel)
}

#endif
