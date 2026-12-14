import SwiftUI

struct PointOfSaleCardPresentPaymentConnectionSuccessAlertView: View {
    @Environment(\.posMetrics) private var metrics
    private let viewModel: PointOfSaleCardPresentPaymentConnectionSuccessAlertViewModel
    private let animation: POSCardPresentPaymentAlertAnimation

    init(viewModel: PointOfSaleCardPresentPaymentConnectionSuccessAlertViewModel,
         animation: POSCardPresentPaymentAlertAnimation) {
        self.viewModel = viewModel
        self.animation = animation
    }

    var body: some View {
        VStack(spacing: metrics.spacing.large) {
            Image(decorative: viewModel.imageName, bundle: .module)
                .matchedGeometryEffect(id: animation.iconTransitionId, in: animation.namespace, properties: .position)

        }
        .posModalCloseButton(action: viewModel.buttonViewModel.actionHandler,
                             accessibilityIdentifier: "pos-reader-connection-success-close-button")
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    @Previewable @Namespace var namespace
    return PointOfSaleCardPresentPaymentConnectionSuccessAlertView(
        viewModel: PointOfSaleCardPresentPaymentConnectionSuccessAlertViewModel(doneAction: {}),
        animation: .init(namespace: namespace)
    )
}
