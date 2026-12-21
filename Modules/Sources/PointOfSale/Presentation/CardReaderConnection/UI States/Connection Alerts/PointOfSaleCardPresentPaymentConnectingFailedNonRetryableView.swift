import SwiftUI

struct PointOfSaleCardPresentPaymentConnectingFailedNonRetryableView: View {
    @Environment(\.posMetrics) private var metrics
    let viewModel: PointOfSaleCardPresentPaymentConnectingFailedNonRetryableAlertViewModel
    let animation: POSCardPresentPaymentAlertAnimation

    var body: some View {
        VStack(spacing: metrics.spacing.large) {
            Image(decorative: viewModel.imageName, bundle: .module)
                .matchedGeometryEffect(id: animation.iconTransitionId, in: animation.namespace, properties: .position)

            Text(viewModel.errorDetails)
                .font(POSFontStyle.posBodyLargeRegular())
                .fixedSize(horizontal: false, vertical: true)
                .matchedGeometryEffect(id: animation.contentTransitionId, in: animation.namespace, properties: .position)
        }
        .posModalStepTitle(viewModel.title, accessibilityIdentifier: "pos-reader-connection-failed-non-retryable-title")
        .posModalCloseButton(action: viewModel.cancelButtonViewModel.actionHandler,
                             accessibilityLabel: viewModel.cancelButtonViewModel.title)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    @Previewable @Namespace var namespace
    return PointOfSaleCardPresentPaymentConnectingFailedNonRetryableView(
        viewModel: PointOfSaleCardPresentPaymentConnectingFailedNonRetryableAlertViewModel(
            error: NSError(domain: "payments error", code: 1),
            cancelAction: {}),
        animation: .init(namespace: namespace)
    )
}
