import SwiftUI

struct POSSuccessIcon: View {
    enum Size {
        case large
        case medium
    }

    @Environment(\.posLayoutScale) private var layoutScale

    private let size: Size

    init(size: Size = .large) {
        self.size = size
    }

    var body: some View {
        ZStack {
            Circle()
                .frame(width: iconSize, height: iconSize)
                .foregroundColor(.posSuccess)

            // Phone uses the SF Symbol checkmark to match the rest of the
            // phone-prototype iconography. iPad keeps the brand asset (its
            // glyph weight + proportions are what the design ships) — gating
            // the swap on `.phone` so this PR stays scoped to phone polish.
            if layoutScale == .compact {
                Image(systemName: "checkmark")
                    .font(.system(size: Constants.phoneCheckmarkSize, weight: .bold))
                    .foregroundColor(.posOnSuccess)
                    .accessibilityHidden(true)
            } else {
                tabletCheckmark
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var tabletCheckmark: some View {
        let checkmark = PointOfSaleAssets.successCheck.image
            .renderingMode(.template)
        switch size {
        case .large:
            checkmark
                .foregroundColor(.posOnSuccess)
                .frame(width: Constants.tabletLargeCheckmarkSize)
        case .medium:
            checkmark
                .resizable()
                .frame(width: Constants.tabletMediumCheckmarkSize, height: Constants.tabletMediumCheckmarkSize)
                .foregroundColor(.posOnSuccess)
        }
    }

    private var iconSize: CGFloat {
        if layoutScale == .compact {
            return Constants.phoneIconSize
        }
        switch size {
        case .large:
            return Constants.tabletLargeIconSize
        case .medium:
            return Constants.tabletMediumIconSize
        }
    }
}

private extension POSSuccessIcon {
    enum Constants {
        static let tabletLargeIconSize: CGFloat = 165
        static let tabletLargeCheckmarkSize: CGFloat = 52
        static let tabletMediumIconSize: CGFloat = 88
        static let tabletMediumCheckmarkSize: CGFloat = 36
        static let phoneIconSize: CGFloat = POSMetrics.compactStatusIconSize
        static let phoneCheckmarkSize: CGFloat = 36
    }
}

#if DEBUG
#Preview {
    HStack {
        POSSuccessIcon()
        POSSuccessIcon(size: .medium)
    }
}
#endif
