import SwiftUI

struct POSSuccessIcon: View {
    @Environment(\.posLayoutScale) private var layoutScale
    @Environment(\.posMetrics) private var metrics

    var body: some View {
        ZStack {
            Circle()
                .frame(width: circleSize, height: circleSize)
                .foregroundColor(.posSuccess)

            if layoutScale == .compact {
                Image(systemName: "checkmark")
                    .font(.system(size: checkmarkSize, weight: .bold))
                    .foregroundColor(.posOnSuccess)
                    .accessibilityHidden(true)
            } else {
                PointOfSaleAssets.successCheck.image
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: checkmarkSize)
                    .foregroundColor(.posOnSuccess)
                    .accessibilityHidden(true)
            }
        }
    }

    private var circleSize: CGFloat {
        metrics.statusIconSize.fullScreen
    }

    private var checkmarkSize: CGFloat {
        let ratio = layoutScale == .compact ? Constants.symbolCheckmarkRatio : Constants.assetCheckmarkRatio
        return (circleSize * ratio).rounded()
    }
}

private extension POSSuccessIcon {
    enum Constants {
        static let symbolCheckmarkRatio: CGFloat = 36 / 96
        static let assetCheckmarkRatio: CGFloat = 52 / 165
    }
}

#if DEBUG
#Preview {
    POSSuccessIcon()
}
#endif
