import SwiftUI

struct POSRefundReaderDisconnectedView: View {
    @Environment(\.posMetrics) private var metrics
    let onConnect: () -> Void
    let onCancel: () -> Void
    let onBack: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        POSStatusScreenLayout(buttonsWidth: .capped) {
            messageView
        } buttons: {
            buttonsSection
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.posSurfaceBright)
        .posRefundModalFrame(horizontalSizeClass: horizontalSizeClass)
        .posModalFlowBackAction(enabled: true, action: onBack)
        .posModalHeader(.shown(title: Localization.title), dismissAction: nil)
        .posEdgeSwipeBackAction(onBack: onBack)
    }
}

private extension POSRefundReaderDisconnectedView {
    var messageView: some View {
        VStack(spacing: metrics.spacing.large) {
            POSCardPresentPaymentMessageViewImage(imageName: PointOfSaleAssets.readerDisconnected.imageName)

            Text(Localization.instruction)
                .font(.posBodyLargeRegular())
                .foregroundStyle(Color.posOnSurface)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, metrics.padding.xxLarge)
        .frame(maxWidth: .infinity)
    }

    var buttonsSection: some View {
        VStack(spacing: metrics.spacing.medium) {
            Button(Localization.connectButton, action: onConnect)
                .buttonStyle(POSFilledButtonStyle(size: .normal))

            Button(Localization.cancelButton, action: onCancel)
                .buttonStyle(POSOutlinedButtonStyle(size: .normal))
        }
    }
}

private extension POSRefundReaderDisconnectedView {
    enum Localization {
        static let title = NSLocalizedString(
            "pos.refundReaderDisconnectedView.title",
            value: "Reader not connected",
            comment: "Title shown when an in-person refund needs a card reader, but no reader is connected."
        )

        static let instruction = NSLocalizedString(
            "pos.refundReaderDisconnectedView.instruction",
            value: "To process this refund, please connect your reader.",
            comment: "Instruction shown when an in-person refund needs a card reader, but no reader is connected."
        )

        static let connectButton = NSLocalizedString(
            "pos.refundReaderDisconnectedView.connectButton.title",
            value: "Connect your reader",
            comment: "Button to connect to a card reader before processing an in-person refund."
        )

        static let cancelButton = NSLocalizedString(
            "pos.refundReaderDisconnectedView.cancelButton.title",
            value: "Cancel",
            comment: "Button to cancel a refund when no card reader is connected."
        )
    }
}

#if DEBUG
#Preview("POSRefundReaderDisconnectedView") {
    POSRefundReaderDisconnectedView(onConnect: {},
                                    onCancel: {},
                                    onBack: {})
    .posPreviewModalParentSize()
}
#endif
