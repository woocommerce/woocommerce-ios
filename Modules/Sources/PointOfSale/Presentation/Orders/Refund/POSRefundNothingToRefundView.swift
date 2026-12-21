import SwiftUI

struct POSRefundNothingToRefundView: View {
    @Environment(\.posMetrics) private var metrics
    let onClose: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        POSStatusScreenLayout(buttonsWidth: .capped) {
            contentView
        } buttons: {
            buttonsSection
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.posSurfaceBright)
        .posRefundModalFrame(horizontalSizeClass: horizontalSizeClass)
        .posModalFlowBackAction(enabled: true, action: onClose)
        .posModalHeader(.shown(title: Localization.title), dismissAction: nil)
    }
}

// MARK: - Subviews

private extension POSRefundNothingToRefundView {
    var contentView: some View {
        Text(Localization.message)
            .font(.posBodyLargeRegular())
            .foregroundColor(Color.posOnSurface)
            .multilineTextAlignment(.center)
            .padding(.horizontal, metrics.padding.xLarge)
            .frame(maxWidth: POSRefundModalLayout.fullScreenContentMaxWidth)
    }

    var buttonsSection: some View {
        Button(Localization.doneButton, action: onClose)
            .buttonStyle(POSFilledButtonStyle(size: .normal))
    }
}

// MARK: - Localization

private extension POSRefundNothingToRefundView {
    enum Localization {
        static let title = NSLocalizedString(
            "pos.refundNothingToRefundView.title",
            value: "Nothing to refund",
            comment: "Title shown when there are no items available to refund"
        )

        static let message = NSLocalizedString(
            "pos.refundNothingToRefundView.message",
            value: "All items in this order have already been refunded.",
            comment: "Message explaining why there are no items to refund"
        )

        static let doneButton = NSLocalizedString(
            "pos.refundNothingToRefundView.doneButton",
            value: "Done",
            comment: "Button to dismiss the nothing to refund screen"
        )
    }
}

#if DEBUG
#Preview("POSRefundNothingToRefundView") {
    POSRefundNothingToRefundView(
        onClose: {}
    )
    .posPreviewModalParentSize()
}
#endif
