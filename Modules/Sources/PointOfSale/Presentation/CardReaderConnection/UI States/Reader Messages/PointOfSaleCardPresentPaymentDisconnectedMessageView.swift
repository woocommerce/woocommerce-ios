import SwiftUI

/// Reader-not-connected message shown in the totals view's payment area.
///
/// Quieter "no reader" state — the merchant's actual call to action lives in the
/// bottom payment-method row (`POSCheckoutPaymentButtonsRow`), which renders a
/// "Card reader" entry that triggers the connect flow when no reader is connected.
/// This view used to host its own "Connect your reader" CTA, but moving it into
/// the row keeps method selection in one place and avoids two competing CTAs.
struct PointOfSaleCardPresentPaymentReaderDisconnectedMessageView: View {
    @Environment(\.posMetrics) private var metrics
    private let viewModel: PointOfSaleCardPresentPaymentReaderDisconnectedMessageViewModel
    private let animation: POSCardPresentPaymentInLineMessageAnimation
    private let isCondensed: Bool
    @AccessibilityFocusState private var isTitleFocused: Bool
    @ScaledMetric private var scale: CGFloat = 1.0

    init(viewModel: PointOfSaleCardPresentPaymentReaderDisconnectedMessageViewModel = .init(),
         animation: POSCardPresentPaymentInLineMessageAnimation,
         isCondensed: Bool = false) {
        self.viewModel = viewModel
        self.isCondensed = isCondensed
        self.animation = animation
    }

    var body: some View {
        Group {
            if isCondensed {
                ViewThatFits(in: .horizontal) {
                    condensedLayout
                    stackedLayout
                }
            } else {
                stackedLayout
            }
        }
        .onAppear {
            isTitleFocused = true
        }
    }

    private var condensedLayout: some View {
        HStack(spacing: metrics.spacing.large) {
            PointOfSaleAssets.readerDisconnected.decorativeImage
                .resizable()
                .scaledToFit()
                .frame(width: Constants.condensedImageSize, height: Constants.condensedImageSize)
                .matchedGeometryEffect(id: animation.iconTransitionId, in: animation.namespace, properties: .position)

            VStack(alignment: .leading, spacing: metrics.spacing.xSmall) {
                Text(viewModel.title)
                    .font(.posBodyXLargeBold)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isTitleFocused)
                    .matchedGeometryEffect(id: animation.titleTransitionId, in: animation.namespace, properties: .position)

                Text(viewModel.instruction)
                    .font(.posBodyMediumRegular())
                    .matchedGeometryEffect(id: animation.messageTransitionId, in: animation.namespace, properties: .position)
            }
            .foregroundStyle(Color.posOnSurface)
            .lineLimit(1)
        }
    }

    private var stackedLayout: some View {
        VStack(alignment: .center, spacing: metrics.spacing.none) {
            POSCardPresentPaymentMessageViewImage(imageName: PointOfSaleAssets.readerDisconnected.imageName)
                .matchedGeometryEffect(id: animation.iconTransitionId, in: animation.namespace, properties: .position)

            Spacer()
                .frame(height: dynamicSpacing(metrics.spacing.large))

            VStack(alignment: .center, spacing: dynamicSpacing(metrics.spacing.small)) {
                Text(viewModel.title)
                    .font(.posHeadingBold)
                    .foregroundStyle(Color.posOnSurface)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isTitleFocused)
                    .matchedGeometryEffect(id: animation.titleTransitionId, in: animation.namespace, properties: .position)

                Text(viewModel.instruction)
                    .font(.posBodyLargeRegular())
                    .foregroundStyle(Color.posOnSurface)
                    .matchedGeometryEffect(id: animation.messageTransitionId, in: animation.namespace, properties: .position)
            }
            .padding(.horizontal, metrics.padding.xxLarge)
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }

    private func dynamicSpacing(_ spacing: CGFloat) -> CGFloat {
        guard scale > 1 else {
            return spacing
        }

        return spacing * (1 / scale)
    }

    private enum Constants {
        static let condensedImageSize: CGFloat = 106
    }
}

#if DEBUG
#Preview("Condensed") {
    @Previewable @Namespace var namespace
    PointOfSaleCardPresentPaymentReaderDisconnectedMessageView(
        viewModel: .init(instruction: POSCheckoutMessage.Localization.chooseDifferentMethod),
        animation: .init(namespace: namespace),
        isCondensed: true)
}

#Preview {
    @Previewable @Namespace var namespace
    PointOfSaleCardPresentPaymentReaderDisconnectedMessageView(
        animation: .init(namespace: namespace))
}
#endif
