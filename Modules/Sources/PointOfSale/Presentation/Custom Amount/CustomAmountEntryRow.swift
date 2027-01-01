import SwiftUI

struct CustomAmountEntryRow: View {
    let onTap: () -> Void

    @ScaledMetric private var scale: CGFloat = 1.0
    @Environment(\.posMetrics) private var metrics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var dimension: CGFloat {
        min(metrics.productCardSize * scale, metrics.productCardSize * Constants.maximumCardSizeMultiplier)
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: metrics.spacing.none) {
                ZStack {
                    Color.posSurfaceDim

                    // Composite of `tag` + a `plus.circle.fill` badge to convey "add a custom amount".
                    // Keeps the existing custom layout instead of switching to the SF Symbols badge variant.
                    Image(systemName: "tag")
                        .font(.posButtonSymbolMedium)
                        .foregroundColor(.posOnSurface)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "plus.circle.fill")
                                .font(.posBodyLargeBold)
                                .foregroundStyle(Color.posOnSurface, Color.posSurfaceContainerLow)
                                .offset(x: 8, y: 6)
                        }
                }
                .frame(width: dimension, height: dimension)
                .posItemCardImage()

                VStack(alignment: .leading, spacing: metrics.spacing.xSmall) {
                    Text(Localization.title)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .foregroundStyle(Constants.titleColor)
                        .multilineTextAlignment(.leading)
                        .font(Constants.itemTitleFont)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(Localization.subtitle)
                        .foregroundStyle(Constants.detailColor)
                        .font(Constants.itemDetailFont)
                }
                .posItemCardTextPadding()
                Spacer()
            }
            .frame(maxWidth: .infinity, idealHeight: dynamicTypeSize.isAccessibilitySize ? nil : dimension)
            .background(Constants.backgroundColor)
            .posItemCardBorderStyles()
        }
        .buttonStyle(.posPlain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Localization.title))
        .accessibilityHint(Text(Localization.subtitle))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("pos-custom-amount-entry-row")
    }
}

private extension CustomAmountEntryRow {
    typealias Constants = PointOfSaleItemListCardConstants

    enum Localization {
        static let title = NSLocalizedString(
            "pos.itemList.customAmountEntryRow.title",
            value: "Custom amount",
            comment: "Title for the row in the Point of Sale products list that opens the custom amount form.")
        static let subtitle = NSLocalizedString(
            "pos.itemList.customAmountEntryRow.subtitle",
            value: "Add a one-off charge.",
            comment: "Subtitle for the row in the Point of Sale products list that opens the custom amount form.")
    }
}

#if DEBUG
#Preview("iPad") {
    CustomAmountEntryRow(onTap: {})
        .posPadding(\.medium)
        .frame(maxWidth: 320) // swiftlint:disable:this pos_hardcoded_frame_size
}

#Preview("iPad — Accessibility XL") {
    CustomAmountEntryRow(onTap: {})
        .posPadding(\.medium)
        .frame(maxWidth: 320) // swiftlint:disable:this pos_hardcoded_frame_size
        .dynamicTypeSize(.accessibility3)
}
#endif
