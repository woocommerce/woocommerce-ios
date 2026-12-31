import struct Yosemite.POSCoupon
import SwiftUI

struct CouponCardView: View {
    private let coupon: POSCoupon
    private let isApplied: Bool

    @ScaledMetric private var scale: CGFloat = 1.0
    @Environment(\.posMetrics) private var metrics
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.posHidesItemCardImage) private var hidesImage

    private var dimension: CGFloat {
        min(metrics.productCardSize * scale, metrics.productCardSize * Constants.maximumCardSizeMultiplier)
    }

    init(coupon: POSCoupon, isApplied: Bool = false) {
        self.coupon = coupon
        self.isApplied = isApplied
    }

    var body: some View {
        HStack(spacing: metrics.spacing.none) {
            POSCouponImageView(size: dimension,
                               state: imageState)
            .posItemCardImage()

            VStack(alignment: .leading, spacing: metrics.spacing.xSmall) {
                Text(coupon.code)
                    .foregroundStyle(titleColor)
                    .font(Constants.itemTitleFont)

                if imageState == .applied && hidesImage {
                    Label(Localization.appliedAccessibilityValue, systemImage: "checkmark")
                        .foregroundStyle(Color.posSuccess)
                        .font(Constants.itemDetailFont)
                        .accessibilityHidden(true)
                }

                Text(coupon.summary)
                    .foregroundStyle(summaryColor)
                    .font(Constants.itemDetailFont)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)

                if coupon.isExpired, let expirationDate = coupon.dateExpires {
                    Text(formattedExpirationText(date: expirationDate))
                        .foregroundStyle(expirationTextColor)
                        .font(Constants.itemDetailFont)
                        .lineLimit(1)
                }
            }
            .multilineTextAlignment(.leading)
            .posItemCardTextPadding()
            Spacer()
        }
        .frame(maxWidth: .infinity, minHeight: dynamicTypeSize.isAccessibilitySize ? nil : dimension)
        .background(cardBackgroundColor)
        .posItemCardBorderStyles()
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(accessibilityHint)
    }
}

private extension CouponCardView {
    typealias Constants = PointOfSaleItemListCardConstants

    enum Localization {
        static let expirationText = NSLocalizedString(
            "couponCardView.expirationText",
            value: "Expired on %@",
            comment: "Expiration date for a given coupon, displayed in the coupon card. Reads as 'Expired · 18 April 2025'."
        )

        static let appliedAccessibilityValue = NSLocalizedString(
            "couponCardView.appliedAccessibilityValue",
            value: "Applied",
            comment: "Accessibility value read for a coupon card in the coupon list when the coupon is already applied to the cart. " +
            "Also shown on the card at large text sizes."
        )

        static let appliedAccessibilityHint = NSLocalizedString(
            "couponCardView.appliedAccessibilityHint",
            value: "Removes the coupon from the cart",
            comment: "Accessibility hint for an applied coupon card in the coupon list. Activating the card removes the coupon from the cart."
        )
    }

    var imageState: POSCouponImageState {
        if coupon.isExpired {
            return .expired
        }
        return isApplied ? .applied : .normal
    }

    var accessibilityValue: String {
        imageState == .applied ? Localization.appliedAccessibilityValue : ""
    }

    var accessibilityHint: String {
        imageState == .applied ? Localization.appliedAccessibilityHint : ""
    }

    func formattedExpirationText(date: Date) -> String {
        String(format: Localization.expirationText,
               DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none))
    }

    var titleColor: Color {
        coupon.isExpired ? Constants.disabledTitleColor : Constants.titleColor
    }

    var summaryColor: Color {
        coupon.isExpired ? Constants.disabledTitleColor : Constants.detailColor
    }

    var expirationTextColor: Color {
        Constants.disabledTitleColor
    }

    var cardBackgroundColor: Color {
        coupon.isExpired ? Constants.disabledBackgroundColor : Constants.backgroundColor
    }
}

#if DEBUG
#Preview("Coupon states") {
    VStack(spacing: POSMetrics.regular.spacing.medium) {
        VStack(alignment: .leading, spacing: POSMetrics.regular.spacing.small) {
            Text("Active Coupon")
                .font(.caption)
                .foregroundStyle(.secondary)
            CouponCardView(coupon: .init(
                id: .init(underlyingType: .coupon, itemID: 1),
                code: "Coupon-123",
                summary: "10% off - All Products"
            ))
        }

        VStack(alignment: .leading, spacing: POSMetrics.regular.spacing.small) {
            Text("Applied Coupon")
                .font(.caption)
                .foregroundStyle(.secondary)
            CouponCardView(coupon: .init(
                id: .init(underlyingType: .coupon, itemID: 3),
                code: "Applied-Coupon-123",
                summary: "10% off - All Products"
            ), isApplied: true)
        }

        VStack(alignment: .leading, spacing: POSMetrics.regular.spacing.small) {
            Text("Expired Coupon")
                .font(.caption)
                .foregroundStyle(.secondary)
            CouponCardView(coupon: .init(
                id: .init(underlyingType: .coupon, itemID: 2),
                code: "Old-Coupon-123",
                summary: "10% off - All Products",
                dateExpires: Calendar.current.date(byAdding: .month, value: -1, to: Date())
            ))
        }
    }
    .posPadding(\.medium)
}
#endif
