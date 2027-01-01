import SwiftUI
import class WooFoundation.KeyboardObserver
import enum Yosemite.POSItem
import struct Yosemite.POSCoupon

/// Displays a list of POS items or placeholder card based on the given state.
struct ItemList<HeaderView: View>: View {
    @Environment(\.floatingControlAreaSize) private var floatingControlAreaSize: CGSize
    @Environment(\.keyboardObserver) private var keyboardObserver
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posHidesItemCardImage) private var hidesItemCardImage
    @StateObject private var infiniteScrollTriggerDeterminer = ThresholdInfiniteScrollTriggerDeterminer()

    var state: ItemListState? {
        switch node {
        case .root:
            itemsController.itemsViewState.itemsStack.root
        case .parent(let posItem):
            itemsController.itemsViewState.itemsStack.itemStates[posItem]
        }
    }

    private let itemsController: PointOfSaleItemsControllerProtocol
    private let node: ItemListBaseItem
    private let headerView: HeaderView
    private let itemActionHandler: POSItemActionHandler
    private let onItemSelected: (() -> Void)?
    private let willLoadMore: (() -> Void)?

    /// - Parameter onItemSelected: Called when a tap adds an item to the cart or removes it, before the tap is handled.
    init(itemsController: PointOfSaleItemsControllerProtocol,
         node: ItemListBaseItem,
         itemActionHandler: POSItemActionHandler,
         onItemSelected: (() -> Void)? = nil,
         willLoadMore: (() -> Void)? = nil,
         @ViewBuilder headerView: () -> HeaderView = { EmptyView() }) {
        self.itemsController = itemsController
        self.node = node
        self.itemActionHandler = itemActionHandler
        self.onItemSelected = onItemSelected
        self.willLoadMore = willLoadMore
        self.headerView = headerView()
    }

    var body: some View {
        InfiniteScrollView(
            triggerDeterminer: infiniteScrollTriggerDeterminer,
            loadMore: {
                guard case .loaded(_, let hasMoreItems) = state,
                      hasMoreItems
                else { return }
                willLoadMore?()
                await itemsController.loadNextItems(base: node)
            },
            content: {
                LazyVStack(spacing: metrics.spacing.medium) {
                    headerView

                    headerRows

                    if let state {
                        ForEach(Array(state.items.enumerated()), id: \.element.id) { index, item in
                            ItemListRow(item: item, position: index, itemActionHandler: itemActionHandler, onItemSelected: onItemSelected)
                        }
                    }

                    footerRows
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, metrics.padding.medium)
                .padding(.bottom, keyboardObserver.isFullSizeKeyboardVisible ? metrics.padding.medium : floatingControlAreaSize.height)
                .animation(.default, value: state?.items)
            }
        )
    }

    @ViewBuilder var footerRows: some View {
        switch state {
        case .loading(let items):
            if items.isEmpty {
                ForEach(0..<8) { _ in
                    GhostItemCardView(showProductImage: .constant(!hidesItemCardImage))
                }
            } else {
                GhostItemCardView(showProductImage: .constant(!hidesItemCardImage))
            }
        case .inlineError(_, let errorState, .pagination):
            POSListInlineErrorView(errorState: errorState,
                                  buttonAction: { [itemsController, node] in
                await itemsController.loadNextItems(base: node)
            })
        case .initial, .loaded, .error, .empty, .none, .inlineError(_, _, .refresh):
            EmptyView()
        }
    }

    @ViewBuilder var headerRows: some View {
        switch state {
        case .inlineError(_, let errorState, .refresh):
            POSListInlineErrorView(errorState: errorState,
                                  buttonAction: { [itemsController] in
                await itemsController.loadItems(base: .root)
            })
        case .initial, .loaded, .error, .empty, .none, .loading, .inlineError(_, _, .pagination):
            EmptyView()
        }
    }
}

struct ItemListRow: View {
    let item: POSItem
    let position: Int
    let itemActionHandler: POSItemActionHandler
    var onItemSelected: (() -> Void)?

    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.posLayoutScale) private var layoutScale

    var body: some View {
        switch item {
        case let .simpleProduct(product):
            Button(action: {
                onItemSelected?()
                itemActionHandler.handleTap(item, position: position)
            }, label: {
                SimpleProductCardView(product: product)
            })
            .buttonStyle(.posPlain)
            .accessibilityIdentifier("pos-product-card-\(product.productID)")
        case let .variableParentProduct(parentProduct):
            NavigationLink(value: item) {
                ParentProductCardView(name: parentProduct.name,
                                      imageSource: parentProduct.productImageSource,
                                      detailText: Localization.variationsAvailable)
            }
            .buttonStyle(.posPlain)
            .accessibilityIdentifier("pos-variable-product-card-\(parentProduct.productID)")
            .simultaneousGesture(TapGesture().onEnded {
                UIApplication.shared.posDismissKeyboard()
            })
        case let .variation(variation):
            Button(action: {
                onItemSelected?()
                itemActionHandler.handleTap(item, position: position)
            }, label: {
                VariationCardView(variation: variation)
            })
            .buttonStyle(.posPlain)
            .accessibilityIdentifier("pos-variation-card-\(variation.productVariationID)")
        case let .searchResultVariation(variation, parentProduct):
            Button(action: {
                onItemSelected?()
                itemActionHandler.handleTap(item, position: position)
            }, label: {
                SearchResultVariationCardView(variation: variation, parentProduct: parentProduct)
            })
            .buttonStyle(.posPlain)
            .accessibilityIdentifier("pos-search-variation-card-\(variation.productVariationID)")
        case let .coupon(coupon):
            Button(action: {
                // Only compact layouts show the applied state on the card, so only there a tap unselects it.
                if isApplied(coupon) {
                    onItemSelected?()
                    itemActionHandler.handleTapOnAppliedCoupon(item)
                } else if !coupon.isExpired {
                    onItemSelected?()
                    itemActionHandler.handleTap(item, position: position)
                }
            }, label: {
                CouponCardView(coupon: coupon, isApplied: isApplied(coupon))
            })
            .buttonStyle(.posPlain)
            .accessibilityIdentifier("pos-coupon-card-\(coupon.id.itemID)")
        }
    }
}

private extension ItemListRow {
    func isApplied(_ coupon: POSCoupon) -> Bool {
        ItemListViewHelper().shouldShowAppliedCouponIndicator(coupon: coupon,
                                                              cartCoupons: posModel.cart.coupons,
                                                              layoutScale: layoutScale)
    }

    enum Localization {
        static let variationsAvailable = NSLocalizedString(
            "pos.parentProductCard.optionsAvailable",
            value: "Options available",
            comment: "Text indicating that there are options available for a parent product"
        )
    }
}

#if DEBUG
#Preview("Loaded with items") {
    ItemList(
        itemsController: PointOfSalePreviewItemsController(),
        node: .root,
        itemActionHandler: PointOfSalePreviewItemActionHandler()
    )
    .environment(POSPreviewHelpers.makePreviewAggregateModel())
}

#Preview("Loading") {
    ItemList(itemsController: PointOfSalePreviewItemsController(),
             node: .root,
             itemActionHandler: PointOfSalePreviewItemActionHandler())
        .environment(POSPreviewHelpers.makePreviewAggregateModel())
}

#endif
