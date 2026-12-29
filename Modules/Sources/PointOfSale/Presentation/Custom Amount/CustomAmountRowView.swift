import SwiftUI
import class WooFoundation.CurrencyFormatter
import struct Yosemite.POSCustomAmount

struct CustomAmountRowView: View {
    @Environment(\.posMetrics) private var metrics
    private let customAmount: POSCustomAmount
    private let showsDiscountNotAppliedNote: Bool
    private let onEdit: (() -> Void)?
    private let onRemove: (() -> Void)?

    @ScaledMetric private var scale: CGFloat = 1.0
    @Environment(\.posCurrencyProvider) private var currencyProvider

    init(customAmount: POSCustomAmount,
         showsDiscountNotAppliedNote: Bool = false,
         onEdit: (() -> Void)? = nil,
         onRemove: (() -> Void)? = nil) {
        self.customAmount = customAmount
        self.showsDiscountNotAppliedNote = showsDiscountNotAppliedNote
        self.onEdit = onEdit
        self.onRemove = onRemove
    }

    private var dimension: CGFloat {
        min(metrics.cartRowSize * scale, metrics.cartRowSize * Constants.maximumCardSizeMultiplier)
    }

    var body: some View {
        HStack(spacing: 0) {
            if let onEdit {
                Button(action: onEdit) {
                    rowContent
                }
                .buttonStyle(.posPlain)
                .accessibilityHint(Localization.editAccessibilityHint)
                .accessibilityIdentifier("pos-custom-amount-row")
            } else {
                rowContent
                    .accessibilityIdentifier("pos-custom-amount-row")
            }

            if let onRemove {
                CartRowRemoveButton(accessibilityIdentifier: "pos-custom-amount-remove-button", action: onRemove)
            }
        }
        .padding(.trailing, metrics.padding.medium)
        .frame(maxWidth: .infinity, idealHeight: metrics.cartRowSize * scale)
        .background(Color.posSurfaceContainerLowest)
        .posItemCardBorderStyles()
        .padding(.horizontal, metrics.padding.medium)
    }

    private var rowContent: some View {
        HStack(spacing: metrics.spacing.medium) {
            CustomAmountAvatar(name: customAmount.name)
                .frame(width: dimension, height: dimension)

            VStack(alignment: .leading, spacing: metrics.spacing.xSmall * (1 / scale)) {
                Text(customAmount.name)
                    .foregroundColor(PointOfSaleItemListCardConstants.titleColor)
                    .font(Constants.titleFont)
                    .lineLimit(2)

                Text(formattedAmount)
                    .foregroundColor(PointOfSaleItemListCardConstants.detailColor)
                    .font(Constants.amountFont)

                if showsDiscountNotAppliedNote {
                    Text(Localization.discountNotApplied)
                        .foregroundColor(.posAlert)
                        .font(Constants.amountFont)
                }
            }
            .animation(.default, value: showsDiscountNotAppliedNote)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .padding(.trailing, onRemove != nil ? metrics.spacing.medium : 0)
        .frame(maxWidth: .infinity, idealHeight: metrics.cartRowSize * scale)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var formattedAmount: String {
        let formatter = CurrencyFormatter(currencySettings: currencyProvider.currencySettings)
        return formatter.formatAmount(customAmount.amount) ?? customAmount.amount
    }
}

private extension CustomAmountRowView {
    enum Localization {
        static let editAccessibilityHint = NSLocalizedString(
            "pointOfSale.customAmountRow.edit.accessibilityHint",
            value: "Edit custom amount",
            comment: "Accessibility hint for a custom amount row in the Point of Sale cart. Activating the row opens the edit form.")

        static let discountNotApplied = NSLocalizedString(
            "pointOfSale.customAmountRow.discountNotApplied",
            value: "Discount not applied",
            comment: "Note shown on a custom amount row in the Point of Sale cart at checkout "
                + "when a coupon is applied, since coupons never discount custom amounts.")
    }

    enum Constants {
        static let maximumCardSizeMultiplier: CGFloat = 1.5
        static let titleFont: POSFontStyle = .posBodySmallBold()
        static let amountFont: POSFontStyle = .posBodySmallRegular()
    }
}

#if DEBUG
#Preview(traits: .sizeThatFitsLayout) {
    CustomAmountRowView(
        customAmount: POSCustomAmount(name: "Service fee", amount: "12.50", isTaxable: true),
        onEdit: {},
        onRemove: {}
    )
}

#Preview("Read-only", traits: .sizeThatFitsLayout) {
    CustomAmountRowView(
        customAmount: POSCustomAmount(name: "Service fee", amount: "12.50", isTaxable: true)
    )
}

#Preview("Discount not applied", traits: .sizeThatFitsLayout) {
    CustomAmountRowView(
        customAmount: POSCustomAmount(name: "Service fee", amount: "12.50", isTaxable: true),
        showsDiscountNotAppliedNote: true
    )
}
#endif
