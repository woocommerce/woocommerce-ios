import SwiftUI
import class WooFoundation.KeyboardObserver

struct CartView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.posAnalytics) private var analytics
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.keyboardObserver) private var keyboardObserver
    private let viewHelper = CartViewHelper()

    /// Optional override for triggering the barcode-scanner setup from outside CartView.
    /// On phone this lets the dashboard host the scanner cover *above* the cart sheet (the cart
    /// sheet's POSSheet binding hides itself whenever a descendant cover is presented, which
    /// otherwise tears CartView down and the inner cover with it). On iPad this is nil and
    /// the cover is presented from CartView directly.
    var onPresentBarcodeScannerSetup: (() -> Void)? = nil

    /// Optional override for parking from outside CartView. On phone the dashboard hosts the park cover
    /// above the cart sheet for the same reason as `onPresentBarcodeScannerSetup`.
    var onPresentParkCart: (() -> Void)? = nil

    @Environment(\.dynamicTypeSize) var dynamicTypeSize

    @State private var offSetPosition: CGFloat = 0.0
    @State private var cartContentHeight: CGFloat = 0.0
    @State private var scrollViewHeight: CGFloat = 0.0
    private var shouldApplyHeaderBottomShadow: Bool {
        posModel.cart.isNotEmpty && offSetPosition < 0
    }

    private var shouldApplyFooterTopShadow: Bool {
        let maxOffset = cartContentHeight - scrollViewHeight
        return posModel.cart.isNotEmpty &&
        cartContentHeight > scrollViewHeight &&
        abs(offSetPosition) < maxOffset
    }

    @State private var headerSize: CGSize = .zero
    @State private var showBarcodeScanningModal: Bool = false
    @State private var showParkCart: Bool = false
    @State private var showCartParkedNotice: Bool = false
    @State private var cartWasParked: Bool = false

    var body: some View {
        GeometryReader { _ in
            ZStack {
                VStack(spacing: 0) {
                    CartHeaderView(
                        orderStage: displayedOrderStage,
                        shouldApplyHeaderBottomShadow: shouldApplyHeaderBottomShadow,
                        shouldShowClearCartButton: shouldShowClearCartButton,
                        itemCount: posModel.cart.totalItemCount,
                        backgroundColor: backgroundColor,
                        onParkTapped: {
                            analytics.track(.pointOfSaleParkCartTapped)
                            if let onPresentParkCart {
                                onPresentParkCart()
                            } else {
                                showParkCart = true
                            }
                        }
                    )
                    .zIndex(1)
                    .trackSize(size: $headerSize)

                    // In the layout, not an overlay: on a phone one row is about as tall as a notice,
                    // and the warnings ask the cashier to check the items they would cover.
                    if hasPersistentNotices {
                        persistentNotices
                            .padding(.horizontal, metrics.padding.medium)
                            .padding(.vertical, metrics.padding.small)
                    }

                    if posModel.isSavingCartBeforeResume {
                        // The current cart is saved before a resumed cart replaces it.
                        ProgressView()
                            .progressViewStyle(POSProgressViewStyle())
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityIdentifier("pos-cart-saving-before-resume-indicator")
                    } else if posModel.cart.isNotEmpty {
                        CartScrollViewContent(
                            orderStage: displayedOrderStage,
                            offSetPosition: $offSetPosition,
                            cartContentHeight: $cartContentHeight,
                            scrollViewHeight: $scrollViewHeight
                        )
                    } else {
                        Spacer()
                    }

                    if viewHelper.shouldShowCheckout(orderStage: displayedOrderStage, cart: posModel.cart),
                       !posModel.isSavingCartBeforeResume {
                        checkoutButton
                            .padding(.horizontal, metrics.padding.medium)
                            .padding(.top, metrics.padding.medium)
                            .posFooterBottomPadding()
                            .accessibilityAddTraits(.isHeader)
                            .applyEdgeShadow(backgroundColor: backgroundColor, edges: .top, isVisible: shouldApplyFooterTopShadow)
                            .zIndex(1)
                    }
                }
                // iPad path only — on phone the dashboard hosts the cover above the cart sheet via
                // `onPresentBarcodeScannerSetup`, otherwise POSSheet's coverManager interaction would
                // tear CartView down before the cover fully presents.
                .posModal(isPresented: $showBarcodeScanningModal, style: .barcodeScannerSetup) {
                    POSBarcodeScannerSetup(isPresented: $showBarcodeScanningModal, analytics: analytics)
                }
                // The park screen shows the item count only: the order controller can hold an order from an earlier
                // checkout that no longer matches the cart, and there is no signal that says it is current.
                .posFullScreenCover(isPresented: $showParkCart, onDismiss: {
                    // Shown once the cover has gone, so the notice is not spent behind it.
                    showCartParkedNotice = cartWasParked
                    cartWasParked = false
                }) {
                    POSParkCartView(itemCount: posModel.cart.parkedItemCount, onPark: parkCart, onClose: { showParkCart = false })
                        .background(Color.posSurfaceBright.ignoresSafeArea())
                }
                // The short-lived "Cart saved" notice stays an overlay: it shows on an empty cart, and in the layout
                // it would push down items added while it shows, then pull them back up when it hides.
                .overlay(alignment: .top) {
                    if showCartParkedNotice {
                        POSCartParkedNotice()
                            .padding(metrics.padding.medium)
                            // Keeps the notice below the header so it does not cover the Park and Clear buttons.
                            .padding(.top, headerSize.height)
                    }
                }
                .task(id: posModel.unavailableResumedCouponCodes) {
                    guard posModel.unavailableResumedCouponCodes.isNotEmpty else { return }
                    do {
                        try await Task.sleep(for: Constants.unavailableCouponsNoticeDuration)
                    } catch {
                        return
                    }
                    posModel.dismissUnavailableResumedCouponsNotice()
                }
                .animation(Constants.cartAnimation, value: posModel.unavailableResumedCouponCodes)
                .animation(Constants.cartAnimation, value: posModel.resumedCartNotice)
                .animation(Constants.cartAnimation, value: posModel.isSavingCartBeforeResume)
                .posHidesCartParkedNotice($showCartParkedNotice)
                .animation(Constants.cartAnimation, value: showCartParkedNotice)
                .animation(Constants.cartAnimation, value: posModel.cart.isEmpty)
                // The compact cart keeps its building look while its sheet slides away at checkout,
                // so its buttons must not act on an order that is already finalizing.
                .allowsHitTesting(displayedOrderStage == posModel.orderStage && !posModel.isSavingCartBeforeResume)
                .frame(maxWidth: .infinity)
                .background(content: {
                    if posModel.cart.isEmpty {
                        cartEmptyView
                    }
                })
                .background(backgroundColor.ignoresSafeArea(.all))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("pos-cart-view")
            }
        }
        .ignoresSafeArea(.posBottomRegionsToIgnore(isCompact: horizontalSizeClass == .compact,
                                                 isFullSizeKeyboardVisible: keyboardObserver.isFullSizeKeyboardVisible), edges: .bottom)
    }
}

private extension CartView {
    var hasPersistentNotices: Bool {
        posModel.resumedCartNotice != nil || posModel.unavailableResumedCouponCodes.isNotEmpty
    }

    var persistentNotices: some View {
        VStack(spacing: metrics.spacing.small) {
            if let notice = posModel.resumedCartNotice {
                POSResumedCartNoticeView(notice: notice, onDismiss: { posModel.dismissResumedCartNotice() })
            }
            if posModel.unavailableResumedCouponCodes.isNotEmpty {
                POSNoticeView<EmptyView>(
                    title: String.localizedStringWithFormat(Localization.unavailableCouponsNotice,
                                                            posModel.unavailableResumedCouponCodes.joined(separator: ", ")),
                    icon: Image(systemName: "exclamationmark.triangle"),
                    style: .alertLowest,
                    onDismiss: { posModel.dismissUnavailableResumedCouponsNotice() }
                )
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityIdentifier("pos-cart-unavailable-coupons-notice")
            }
        }
    }
}

private struct CartHeaderView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.posAnalytics) private var analytics
    private let viewHelper = CartViewHelper()

    let orderStage: PointOfSaleOrderStage
    let shouldApplyHeaderBottomShadow: Bool
    let shouldShowClearCartButton: Bool
    let itemCount: Int
    let backgroundColor: Color
    let onParkTapped: () -> Void

    private var shouldPreventCartEditing: Bool {
        viewHelper.shouldPreventCartEditing(paymentState: posModel.paymentState)
    }

    private var backButtonConfiguration: POSPageHeaderBackButtonConfiguration? {
        switch orderStage {
        case .building:
            return nil
        case .finalizing:
            let state: POSPageHeaderBackButtonConfiguration.State = shouldPreventCartEditing ? .shimmering : .enabled
            return .init(state: state, action: {
                analytics.track(.pointOfSaleBackToCartTapped)
                posModel.addMoreToCart()
            }, accessibilityIdentifier: "pos-cart-back-button")
        }
    }

    var body: some View {
        POSPageHeaderView(title: Localization.cartTitle,
                          backButtonConfiguration: backButtonConfiguration,
                          trailingContent: {
            HStack(spacing: metrics.spacing.medium) {
                if let itemsInCartLabel = viewHelper.itemsInCartLabel(for: itemCount) {
                    Text(itemsInCartLabel)
                        .accessibilityIdentifier("pos-cart-item-count-\(itemCount)")
                        .font(Constants.itemsFont)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                        .foregroundColor(Color.posOnSurfaceVariantLowest)
                }

                if posModel.canParkCart {
                    CartMoreActionsMenu(shouldShowClearCartAction: shouldShowClearCartButton,
                                        onParkTapped: onParkTapped,
                                        removeAllItemsFromCart: {
                        posModel.removeAllItemsFromCart()
                    })
                } else {
                    CartClearMenuButton(removeAllItemsFromCart: {
                        posModel.removeAllItemsFromCart()
                    })
                    .renderedIf(shouldShowClearCartButton)
                }
            }
        })
        .applyEdgeShadow(backgroundColor: backgroundColor, edges: .bottom, isVisible: shouldApplyHeaderBottomShadow)
    }

    private enum Localization {
        static let cartTitle = NSLocalizedString(
            "pos.cartView.cartTitle",
            value: "Cart",
            comment: "Title at the header for the Cart view.")
    }
}

private struct ScrollOffSetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat { .zero }

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        // No-op
    }
}

private struct ContentHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat { .zero }

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        // No-op
    }
}

private struct ScrollViewHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat { .zero }

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        // No-op
    }
}

private extension CartView {
    /// iOS 26 NavigationStack introduces container insets that shift the checkout button up.
    static var containerRegionToIgnore: SafeAreaRegions {
        if #available(iOS 26, *) {
            return .container
        } else {
            return []
        }
    }

    var backgroundColor: Color {
        .posSurfaceBright
    }

    var shouldShowClearCartButton: Bool {
        viewHelper.shouldShowClearCartButton(
            cart: posModel.cart,
            orderStage: displayedOrderStage)
    }

    var displayedOrderStage: PointOfSaleOrderStage {
        viewHelper.displayedOrderStage(orderStage: posModel.orderStage, isCompact: horizontalSizeClass == .compact)
    }
}

private extension CartView {
    enum Localization {
        static let barcodeScanningSetup = NSLocalizedString(
            "pos.cartView.cartTitle.barcodeScanningSetup.button",
            value: "Scan barcode",
            comment: "The title of the menu button to start a barcode scanner setup flow."
        )
        static let addItemsToCartOrScanHint = NSLocalizedString(
            "pos.cartView.addItemsToCartOrScanHint",
            value: "Tap on a product to \n add it to the cart, or ",
            comment: "Hint to add products to the Cart when this is empty.")
        static let checkoutButtonTitle = NSLocalizedString(
            "pos.cartView.checkoutButtonTitle",
            value: "Check out",
            comment: "Title for the 'Checkout' button to process the Order.")
        static let unavailableCouponsNotice = NSLocalizedString(
            "pos.savedCarts.unavailableCouponsNotice",
            value: "Some coupons are no longer available: %1$@",
            comment: "Notice shown in the Point of Sale cart after resuming a saved cart whose coupons could not be applied. " +
            "%1$@ is the list of coupon codes, separated by commas.")
    }
}

private enum Constants {
    static let secondaryFont: POSFontStyle = .posBodyMediumRegular()
    static let itemsFont: POSFontStyle = .posBodySmallRegular()
    static let shoppingBagImageSize: CGFloat = 104
    static let scrollViewCoordinateSpaceIdentifier: String = "CartScrollView"
    static let cartAnimation: Animation = .spring(duration: 0.2)
    static let unavailableCouponsNoticeDuration: Duration = .seconds(6)
}

/// View sub-components
///
private extension CartView {
    var checkoutButton: some View {
        Button {
            Task { @MainActor in
                trackCheckoutTapped()
                await posModel.checkOut()
            }
        } label: {
            Text(Localization.checkoutButtonTitle)
        }
        .buttonStyle(POSFilledButtonStyle(size: .normal))
        .disabled(CartViewHelper().hasUnresolvedItems(cart: posModel.cart))
        .accessibilityIdentifier("pos-checkout-button")
    }

    // This should be 40 by designs, but the overlay technique means we have to tweak it
    private var emptyViewImageTextSpacing: CGFloat {
        metrics.spacing.xLarge
    }

    var cartEmptyView: some View {
        VStack(spacing: metrics.spacing.none) {
            Spacer(minLength: headerSize.height + Constants.shoppingBagImageSize + emptyViewImageTextSpacing)
            // By designs, the text should be vertically centred with the image 40px above it.
            // SwiftUI doesn't allow us to absolutely pin a view to the centre then position other views relative to it
            // Instead, we can centre the text, and then put the image in an offset overlay. Offsetting from the top
            // avoids issues when the text size is changed through dynamic type.
            Text(Localization.addItemsToCartOrScanHint)
                .font(Constants.secondaryFont)
                .foregroundColor(Color.posOnSurfaceVariantLowest)
                .multilineTextAlignment(.center)
                .overlay(alignment: .top) {
                    PointOfSaleAssets.shoppingBags.decorativeImage
                        .resizable()
                        .frame(width: Constants.shoppingBagImageSize, height: Constants.shoppingBagImageSize, alignment: .bottom)
                        .offset(y: -(Constants.shoppingBagImageSize + emptyViewImageTextSpacing))
                        .aspectRatio(contentMode: .fit)
                }
                Button(action: {
                    analytics.track(.pointOfSaleEmptyCartSetupScannerTapped)
                    if let onPresentBarcodeScannerSetup {
                        onPresentBarcodeScannerSetup()
                    } else {
                        showBarcodeScanningModal = true
                    }
                }, label: {
                    HStack(spacing: metrics.spacing.small) {
                        Text(Localization.barcodeScanningSetup)
                            .font(Constants.secondaryFont)
                            .foregroundColor(Color.posOnSurfaceVariantLowest)
                        Image(systemName: "barcode.viewfinder")
                            .foregroundStyle(Color.posLink)
                    }
                })
                .buttonStyle(.posPlain)
            Spacer()
        }
        .background(backgroundColor.ignoresSafeArea(.all))
    }
}

/// Groups the cart actions behind one menu, with labels that say what each does, once parking adds a second action.
private struct CartMoreActionsMenu: View {
    @Environment(\.posAnalytics) private var analytics
    let shouldShowClearCartAction: Bool
    let onParkTapped: () -> Void
    let removeAllItemsFromCart: () -> Void

    var body: some View {
        POSMenu {
            POSMenuButton(action: onParkTapped) {
                Label(Localization.parkCart, systemImage: "cart.badge.clock")
            }
            .accessibilityIdentifier("pos-cart-park-button")

            if shouldShowClearCartAction {
                POSMenuButton(role: .destructive, action: {
                    removeAllItemsFromCart()
                    analytics.track(.pointOfSaleClearCartTapped)
                }) {
                    Label(CartClearMenuButton.Localization.clearButtonTitle, systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.posButtonSymbolMedium)
                .foregroundStyle(Color.posOnSurface)
                .dynamicTypeSize(...POSHeaderLayoutConstants.maximumDynamicTypeSize)
        }
        .accessibilityLabel(POSMenuAccessibility.moreActions)
        .accessibilityIdentifier("pos-cart-more-actions-button")
    }

    enum Localization {
        static let parkCart = NSLocalizedString(
            "pos.savedCarts.cartMenu.saveCart",
            value: "Save cart",
            comment: "Menu item in the Point of Sale cart that opens the screen to save the cart.")
    }
}

private struct CartClearMenuButton: View {
    @Environment(\.posAnalytics) private var analytics
    let removeAllItemsFromCart: () -> Void

    var body: some View {
        POSMenu {
            POSMenuButton(role: .destructive,
                   action: {
                removeAllItemsFromCart()
                analytics.track(.pointOfSaleClearCartTapped)
            }) {
                Text(Localization.clearButtonTitle)
            }
        } label: {
            Image(systemName: "trash")
                .font(.posButtonSymbolMedium)
                .foregroundStyle(Color.posOnSurface)
                .dynamicTypeSize(...POSHeaderLayoutConstants.maximumDynamicTypeSize)
        }
        .accessibilityLabel(Localization.clearButtonTitle)
    }

    enum Localization {
        static let clearButtonTitle = NSLocalizedString(
            "pos.cartView.clearButtonTitle.1",
            value: "Clear cart",
            comment: "Title for the 'Clear cart' confirmation button to remove all products from the Cart.")
    }
}

private struct CartScrollViewContent: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.floatingControlAreaSize) private var floatingControlAreaSize: CGSize
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let orderStage: PointOfSaleOrderStage
    @Binding var offSetPosition: CGFloat
    @Binding var cartContentHeight: CGFloat
    @Binding var scrollViewHeight: CGFloat

    @State private var shouldShowItemImages: Bool = false

    private var coordinateSpace: CoordinateSpace {
        .named(Constants.scrollViewCoordinateSpaceIdentifier)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: metrics.spacing.medium) {
                    if posModel.cart.customAmounts.isNotEmpty {
                        CustomAmountsCartSection(orderStage: orderStage)
                    }

                    if posModel.cart.coupons.isNotEmpty {
                        CouponsCartSection(orderStage: orderStage, shouldShowItemImages: $shouldShowItemImages)
                    }

                    PurchasableItemsCartSection(orderStage: orderStage, shouldShowItemImages: $shouldShowItemImages)
                }
                .padding(.bottom, metrics.padding.large)
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: ScrollOffSetPreferenceKey.self,
                                           value: geometry.frame(in: coordinateSpace).origin.y)
                    .preference(key: ContentHeightPreferenceKey.self, value: geometry.size.height)
                    .onAppear {
                        updateItemImageVisibility(cartListWidth: geometry.size.width)
                    }
                    .onChange(of: geometry.size.width) { _, newValue in
                        updateItemImageVisibility(cartListWidth: newValue)
                    }
                    .onChange(of: dynamicTypeSize) { _, newValue in
                        updateItemImageVisibility(dynamicTypeSize: newValue, cartListWidth: geometry.size.width)
                    }
                })
                .onPreferenceChange(ScrollOffSetPreferenceKey.self) { position in
                    offSetPosition = position
                }
                .onPreferenceChange(ContentHeightPreferenceKey.self) { height in
                    cartContentHeight = height
                }

                Spacer()
                    .frame(height: floatingControlAreaSize.height)
                    .renderedIf(orderStage == .finalizing)
            }
            .background {
                GeometryReader() { proxy in
                    Color.clear.preference(key: ScrollViewHeightPreferenceKey.self, value: proxy.size.height)
                }
            }
            .onPreferenceChange(ScrollViewHeightPreferenceKey.self) { height in
                scrollViewHeight = height
            }
            .coordinateSpace(name: Constants.scrollViewCoordinateSpaceIdentifier)
            .onChange(of: posModel.cart.purchasableItems.first?.id) { _, itemToScrollTo in
                if orderStage == .building {
                    withAnimation {
                        proxy.scrollTo(itemToScrollTo)
                    }
                }
            }
        }
        .animation(Constants.cartAnimation, value: posModel.cart.purchasableItems.map(\.id))
        .animation(Constants.cartAnimation, value: posModel.cart.coupons.map(\.id))
        .animation(Constants.cartAnimation, value: posModel.cart.customAmounts.map(\.id))
        .geometryGroup()
    }


    private func updateItemImageVisibility(dynamicTypeSize: DynamicTypeSize? = nil, cartListWidth: CGFloat) {
        let newVisibility = cartListWidth >= minimumWidthToShowItemImages(with: dynamicTypeSize ?? self.dynamicTypeSize)
        guard newVisibility != shouldShowItemImages else {
            return
        }
        shouldShowItemImages = newVisibility
    }

    private func minimumWidthToShowItemImages(with dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        switch dynamicTypeSize {
        case .xSmall, .small:
            240
        case .medium:
            260
        case .large:
            270
        case .xLarge:
            280
        case .xxLarge, .xxxLarge:
            300
        case .accessibility1:
            320
        case .accessibility2:
            400
        case .accessibility3, .accessibility4:
            420
        case .accessibility5:
            450
        @unknown default:
            450
        }
    }
}

private struct CustomAmountsCartSection: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.posAnalytics) private var analytics

    private let viewHelper = CartViewHelper()

    let orderStage: PointOfSaleOrderStage

    var body: some View {
        let showsDiscountNotAppliedNote = viewHelper.shouldShowCustomAmountDiscountNotAppliedNote(
            orderStage: orderStage,
            orderState: posModel.orderState,
            cart: posModel.cart
        )
        LazyVStack(spacing: metrics.spacing.medium) {
            ForEach(posModel.cart.customAmounts, id: \.id) { customAmount in
                let isInteractive = orderStage == .building
                CustomAmountRowView(
                    customAmount: customAmount,
                    showsDiscountNotAppliedNote: showsDiscountNotAppliedNote,
                    onEdit: isInteractive ? { posModel.customAmountFlow = .edit(customAmount) } : nil,
                    onRemove: isInteractive ? {
                        analytics.track(
                            event: .PointOfSale.itemRemovedFromCart(
                                sourceView: .cart,
                                itemType: .customAmount
                            )
                        )
                        posModel.removeCustomAmount(id: customAmount.id)
                    } : nil
                )
                .id(customAmount.id)
                .transition(.opacity)
            }
        }
    }
}

private struct CouponsCartSection: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.posAnalytics) private var analytics

    let orderStage: PointOfSaleOrderStage
    @Binding var shouldShowItemImages: Bool

    private let viewHelper = CartViewHelper()

    var body: some View {
        LazyVStack(spacing: metrics.spacing.medium) {
            ForEach(posModel.cart.coupons, id: \.id) { couponItem in
                CouponRowView(
                    couponItem: couponItem,
                    couponRowState: viewHelper.couponRowState(
                        orderStage: orderStage,
                        orderState: posModel.orderState,
                        couponItem: couponItem,
                        cart: posModel.cart
                    ),
                    showImage: $shouldShowItemImages,
                    onItemRemoveTapped: orderStage == .building ? {
                        analytics.track(
                            event: .PointOfSale.itemRemovedFromCart(
                                sourceView: .cart,
                                itemType: .coupon
                            )
                        )
                        posModel.remove(cartItem: couponItem)
                    } : nil
                )
                .id(couponItem.id)
                .transition(.opacity)
            }
        }
    }
}

private struct PurchasableItemsCartSection: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.posAnalytics) private var analytics
    let orderStage: PointOfSaleOrderStage
    @Binding var shouldShowItemImages: Bool
    @AccessibilityFocusState private var accessibilityFocusedItem: UUID?

    private let viewHelper = CartViewHelper()

    var body: some View {
        LazyVStack(spacing: metrics.spacing.medium) {
            ForEach(posModel.cart.purchasableItems, id: \.id) { cartItem in
                ItemRowView(
                    cartItem: cartItem,
                    showsDiscountedNote: viewHelper.shouldShowItemDiscountedNote(
                        orderStage: orderStage,
                        orderState: posModel.orderState,
                        cartItem: cartItem
                    ),
                    showImage: $shouldShowItemImages,
                    onItemRemoveTapped: itemRemoveCallback(for: cartItem),
                    onCancelLoading: cancelLoadingCallback(for: cartItem)
                )
                .id(cartItem.id)
                .transition(.opacity)
                .accessibilityFocused($accessibilityFocusedItem, equals: cartItem.id)
            }
            .onChange(of: posModel.cart.accessibilityFocusedItemID) { _, itemID in
                 if let itemID {
                     Task { @MainActor in
                         accessibilityFocusedItem = itemID
                     }
                 }
             }
        }
    }

    private func itemRemoveCallback(for cartItem: Cart.PurchasableItem) -> (() -> Void)? {
        guard orderStage == .building else { return nil }

        return {
            analytics.track(
                event: .PointOfSale.itemRemovedFromCart(
                    sourceView: .cart,
                    itemType: .init(cartItem: cartItem),
                    productType: .init(cartItem: cartItem)
                )
            )
            posModel.remove(cartItem: cartItem)
        }
    }

    private func cancelLoadingCallback(for cartItem: Cart.PurchasableItem) -> () -> Void {
        return {
            analytics.track(
                event: .PointOfSale.itemRemovedFromCart(
                    sourceView: .cart,
                    itemType: .loading
                )
            )
            posModel.cancelLoadingItem(id: cartItem.id)
        }
    }
}

private extension CartView {
    func parkCart(name: String?) async -> Bool {
        do {
            try await posModel.parkCart(name: name)
            cartWasParked = true
            return true
        } catch {
            return false
        }
    }

    func trackCheckoutTapped() {
        let purchasableItems = posModel.cart.purchasableItems.count
        let coupons = posModel.cart.coupons.count
        analytics.track(
            event: .PointOfSale.checkoutTapped(
                purchasableItemsInCart: purchasableItems,
                couponsInCart: coupons
            )
        )
    }
}

#if DEBUG
#Preview {
    CartView()
        .environment(POSPreviewHelpers.makePreviewAggregateModel())
}

#Preview("Cart with one item") {
    let posModel = POSPreviewHelpers.makePreviewAggregateModel()
    posModel.addToCart(.simpleProduct(.init(id: .init(underlyingType: .product, itemID: 6),
                                            name: "Sample Product",
                                            formattedPrice: "$10.00",
                                            productID: 6,
                                            price: "10",
                                            manageStock: false,
                                            stockQuantity: nil,
                                            stockStatusKey: "")))
    return CartView()
        .environment(posModel)
}

#Preview("Cart with Park button", traits: .landscapeLeft) {
    CartView()
        .environment(makeParkableCartModel())
        .posRootModal()
        .environmentObject(POSModalManager())
        .environmentObject(POSFullScreenCoverManager())
}

#Preview("Cart with Park button (iPhone)") {
    CartView()
        .environment(makeParkableCartModel())
        .posRootModal()
        .environment(\.horizontalSizeClass, .compact)
        .environment(\.posLayoutScale, .compact)
        .environmentObject(POSModalManager())
        .environmentObject(POSFullScreenCoverManager())
}

#Preview("Cart with a warning and one item (iPhone)") {
    CartWithResumeWarningPreview()
        .environment(\.horizontalSizeClass, .compact)
        .environment(\.posLayoutScale, .compact)
}

#Preview("Cart with a warning and one item (iPad portrait)") {
    CartWithResumeWarningPreview()
        // swiftlint:disable:next pos_hardcoded_frame_size
        .frame(width: 280)
}

/// Resumes a one-item cart whose background step fails, so the cart shows its warning.
private struct CartWithResumeWarningPreview: View {
    @State private var posModel: PointOfSaleAggregateModel = {
        let source = makeParkableCartModel()
        let controller = POSParkedCartsPreviewController(resumedCart: source.cart, finishResumeError: .alreadyResumed)
        return POSPreviewHelpers.makePreviewAggregateModel(parkedCartsController: controller)
    }()

    var body: some View {
        CartView()
            .environment(posModel)
            .posRootModal()
            .environmentObject(POSModalManager())
            .environmentObject(POSFullScreenCoverManager())
            .task {
                guard let cart = POSParkedCartsPreviewController.sampleCarts.first else { return }
                do {
                    try await posModel.resumeParkedCart(cart).value
                } catch {
                    return
                }
            }
    }
}

@MainActor
private func makeParkableCartModel() -> PointOfSaleAggregateModel {
    let posModel = POSPreviewHelpers.makePreviewAggregateModel(parkedCartsController: POSParkedCartsPreviewController())
    posModel.addToCart(.simpleProduct(.init(id: .init(underlyingType: .product, itemID: 6),
                                            name: "Sample Product",
                                            formattedPrice: "$10.00",
                                            productID: 6,
                                            price: "10",
                                            manageStock: false,
                                            stockQuantity: nil,
                                            stockStatusKey: "")))
    return posModel
}
#endif
