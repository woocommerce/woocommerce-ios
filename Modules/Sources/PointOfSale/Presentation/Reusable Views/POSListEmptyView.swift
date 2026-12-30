import SwiftUI
import WooFoundation

protocol POSListEmptyViewModelProtocol {
    var title: String { get }
    var subtitle: String { get }
    var hint: String? { get }
    var buttonTitle: String? { get }
    var icon: Image { get }
}

extension POSListEmptyViewModelProtocol {
    var hint: String? { nil }
}

struct POSListEmptyView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let viewModel: any POSListEmptyViewModelProtocol

    private let secondaryAction: (title: String, action: () -> Void)?
    private let onAction: (() -> Void)?
    private let actionAccessibilityIdentifier: String?

    @Environment(\.keyboardObserver) private var keyboard

    init(viewModel: any POSListEmptyViewModelProtocol,
         actionAccessibilityIdentifier: String? = nil,
         secondaryAction: (title: String, action: () -> Void)? = nil,
         onAction: (() -> Void)? = nil) {
        self.viewModel = viewModel
        self.actionAccessibilityIdentifier = actionAccessibilityIdentifier
        self.secondaryAction = secondaryAction
        self.onAction = onAction
    }

    var body: some View {
        POSStatusScreenLayout(buttonsWidth: .capped) {
            VStack(alignment: .center, spacing: metrics.spacing.none) {
                if !dynamicTypeSize.isAccessibilitySize {
                    icon

                    Spacer().frame(height: metrics.spacing.medium)
                }

                Text(viewModel.title)
                    .accessibilityAddTraits(.isHeader)
                    .foregroundStyle(Color.posOnSurface)
                    .font(.posHeadingBold)
                    .multilineTextAlignment(.center)

                Spacer().frame(height: metrics.spacing.small)

                Text(viewModel.subtitle)
                    .foregroundStyle(Color.posOnSurface)
                    .font(.posBodyLargeRegular())
                    .posPadding(.horizontal, \.medium)
                    .multilineTextAlignment(.center)

                if let hint = viewModel.hint {
                    Spacer().frame(height: metrics.spacing.small)
                    Text(hint)
                        .foregroundStyle(Color.posOnSurfaceVariantHighest)
                        .font(.posBodyLargeRegular())
                        .posPadding(.horizontal, \.medium)
                        .multilineTextAlignment(.center)
                }
            }
            .multilineTextAlignment(.center)
        } buttons: {
            if let secondaryAction {
                VStack(spacing: metrics.spacing.small) {
                    primaryButton
                    Button(secondaryAction.title, action: secondaryAction.action)
                        .buttonStyle(POSOutlinedButtonStyle(size: .normal))
                }
            } else {
                primaryButton
            }
        }
        .animation(.default, value: keyboard.keyboardHeight)
    }

    @ViewBuilder
    private var primaryButton: some View {
        if let onAction, let buttonTitle = viewModel.buttonTitle {
            let button = Button(buttonTitle, action: onAction)
                .buttonStyle(POSFilledButtonStyle(size: .normal))
            if let actionAccessibilityIdentifier {
                button.accessibilityIdentifier(actionAccessibilityIdentifier)
            } else {
                button
            }
        }
    }

    @ViewBuilder
    private var icon: some View {
        viewModel.icon
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: metrics.statusIllustrationSize, height: metrics.statusIllustrationSize)
            .foregroundColor(.posOnSurfaceVariantHighest)
    }
}

struct POSListEmptyViewModel: POSListEmptyViewModelProtocol {
    let itemListType: ItemListType
    let baseItem: ItemListBaseItem

    var title: String {
        switch (baseItem, itemListType) {
        case (.root, .products(search: true)):
            return Localization.emptyProductsSearchTitle
        case (.root, .products(search: false)):
            return Localization.emptyProductsTitle
        case (.root, .coupons):
            return Localization.emptyCouponsTitle
        case (.parent, .products):
            return Localization.emptyVariableParentProductTitle
        default:
            assertionFailure("No title defined for \(baseItem)")
            return Localization.emptyProductsTitle
        }
    }

    var subtitle: String {
        switch (baseItem, itemListType) {
        case (.root, .products(search: true)):
            return Localization.emptyProductsSearchSubtitle
        case (.root, .products(search: false)):
            return Localization.emptyProductsSubtitle
        case (.root, .coupons(search: false)):
            return Localization.emptyCouponsSubtitle
        case (.root, .coupons(search: true)):
            return Localization.emptyCouponSearchSubtitle
        case (.parent, .products):
            return Localization.emptyVariableParentProductSubtitle
        default:
            assertionFailure("No subtitle defined for \(baseItem)")
            return Localization.emptyProductsTitle
        }
    }

    var hint: String? {
        switch (baseItem, itemListType) {
        case (.root, .products(search: true)):
            return Localization.emptyProductsSearchHint
        case (.root, .products(search: false)):
            return Localization.emptyProductsHint
        case (.root, .coupons):
            return nil
        case (.parent, .products):
            return Localization.emptyVariableParentProductHint
        default:
            assertionFailure("No hint defined for \(baseItem)")
            return Localization.emptyProductsTitle
        }
    }

    var buttonTitle: String? {
        switch (baseItem, itemListType) {
        case (.root, .coupons(search: false)):
            return Localization.emptyCouponsButtonTitle
        case (.root, .products(search: false)):
            return Localization.emptyProductsButtonTitle
        case (.parent, .products):
            return Localization.emptyProductsButtonTitle
        default:
            return nil
        }
    }

    var icon: Image {
        switch itemListType {
        case .coupons(search: false):
            PointOfSaleAssets.coupons.decorativeImage
        default:
            PointOfSaleAssets.magnifierNotFound.decorativeImage
        }
    }

    enum Localization {
        static let emptyProductsTitle = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyProductsTitle.2",
            value: "No supported products found",
            comment: "Text appearing on screen when there are no products to load."
        )
        static let emptyProductsSubtitle = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyProductsSubtitle.1",
            value: "POS currently only supports simple and variable products.",
            comment: "Subtitle text on screen when there are no products to load."
        )
        static let emptyProductsHint = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyProductsHint.1",
            value: "To add one, exit POS and go to Products.",
            comment: "Text hinting the merchant to create a product."
        )
        static let emptyProductsSearchTitle = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyProductsSearchTitle.2",
            value: "No products found",
            comment: "Text appearing on screen when a POS product search returns no results."
        )
        static let emptyProductsSearchSubtitle = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyProductsSearchSubtitle.4",
            value: "Try a different search.",
            comment: "Subtitle text suggesting to modify search terms when no products are found in the POS product search."
        )
        static let emptyProductsSearchHint = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyProductsSearchHint.2",
            value: "To find a variation, search for its parent product.",
            comment: "Text providing additional search tips when no products are found in the POS product search."
        )
        static let emptyVariableParentProductTitle = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyVariableParentProductTitle.2",
            value: "No supported variations found",
            comment: "Text appearing on screen when there are no variations to load."
        )
        static let emptyVariableParentProductSubtitle = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyVariableParentProductSubtitle",
            value: "POS only supports enabled, non-downloadable variations.",
            comment: "Subtitle text on screen when there are no products to load."
        )
        static let emptyVariableParentProductHint = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyVariableParentProductHint",
            value: "To add one, exit POS and edit this product in the Products tab.",
            comment: "Text hinting the merchant to create a product."
        )
        static let emptyCouponsTitle = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyCouponsTitle2",
            value: "No coupons found",
            comment: "Text appearing on the coupon list screen when there's no coupons found."
        )
        static let emptyCouponsSubtitle = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyCouponsSubtitle.2",
            value: "Coupons can be an effective way to drive business. Would you like to create one?",
            comment: "Text appearing on the coupons list screen as subtitle when there's no coupons found."
        )
        static let emptyCouponsButtonTitle = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.noCouponsFoundButtonTitleButtonTitle",
            value: "Create coupon",
            comment: "Text for the button appearing on the coupons list screen when there's no coupons found."
        )
        static let emptyCouponSearchSubtitle = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyCouponSearchSubtitle.3",
            value: "We couldn’t find any coupons with that name. Try adjusting your search term.",
            comment: "Text appearing on the coupons list screen as subtitle when there's no coupons found."
        )
        static let emptyProductsButtonTitle = NSLocalizedString(
            "pos.pointOfSaleItemListEmptyView.emptyProductsButtonTitle",
            value: "Refresh",
            comment: "Text for the button appearing on the products list screen when there are no products found."
        )
    }
}

// MARK: - Preview

#Preview {
    POSListEmptyView(
        viewModel: POSListEmptyViewModel(
            itemListType: .coupons(search: false),
            baseItem: .root
        )
    ) {}
}

#Preview {
    POSListEmptyView(
        viewModel: POSListEmptyViewModel(
            itemListType: .products(search: true),
            baseItem: .root
        )
    ) {}
}
