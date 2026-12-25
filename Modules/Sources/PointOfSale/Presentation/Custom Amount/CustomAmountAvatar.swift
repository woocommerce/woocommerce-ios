import SwiftUI

/// Square avatar that renders the first letter of a custom amount's name on
/// a muted gray surface, matching the no-image product placeholder so the tile
/// reads as a distinct element against the card. Used in place of the generic
/// `tag` glyph wherever a single custom amount appears as a row, so multiple
/// custom amounts on the same screen are distinct at a glance.
///
/// Callers control the size by applying `.frame(...)` and the corner radius by
/// applying `.clipShape(...)` to match the surrounding row style.
struct CustomAmountAvatar: View {
    let name: String

    var body: some View {
        ZStack {
            Color.posSurfaceDim

            Text(initial)
                .font(.posBodyXLargeBold)
                .foregroundColor(.posOnSurface)
                .minimumScaleFactor(0.4)
                .lineLimit(1)
        }
        .accessibilityHidden(true)
    }

    private var initial: String {
        guard let first = name.trimmingCharacters(in: .whitespacesAndNewlines).first else {
            return "?"
        }
        return String(first).uppercased()
    }
}

#if DEBUG
#Preview("96pt — cart row size", traits: .sizeThatFitsLayout) {
    CustomAmountAvatar(name: "Service fee")
        .frame(width: POSMetrics.regular.cartRowSize, height: POSMetrics.regular.cartRowSize)
        .clipShape(RoundedRectangle(cornerRadius: POSCornerRadiusStyle.medium.value))
        .posPadding(\.medium)
}

#Preview("56pt — refund row size", traits: .sizeThatFitsLayout) {
    CustomAmountAvatar(name: "Tip")
        .frame(width: POSMetrics.regular.rowImageSize, height: POSMetrics.regular.rowImageSize)
        .clipShape(RoundedRectangle(cornerRadius: POSCornerRadiusStyle.small.value))
        .posPadding(\.medium)
}

#Preview("Empty name fallback", traits: .sizeThatFitsLayout) {
    CustomAmountAvatar(name: "")
        .frame(width: POSMetrics.regular.cartRowSize, height: POSMetrics.regular.cartRowSize)
        .clipShape(RoundedRectangle(cornerRadius: POSCornerRadiusStyle.medium.value))
        .posPadding(\.medium)
}
#endif
