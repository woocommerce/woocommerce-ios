import SwiftUI

struct PointOfSaleCardPresentPaymentConnectionSuccessAlertView: View {
    private let viewModel: PointOfSaleCardPresentPaymentConnectionSuccessAlertViewModel
    private let animation: POSCardPresentPaymentAlertAnimation

    init(viewModel: PointOfSaleCardPresentPaymentConnectionSuccessAlertViewModel,
         animation: POSCardPresentPaymentAlertAnimation) {
        self.viewModel = viewModel
        self.animation = animation
    }

    var body: some View {
        Image(decorative: viewModel.imageName, bundle: .module)
            .matchedGeometryEffect(id: animation.iconTransitionId, in: animation.namespace, properties: .position)
            .posModalStepTitle(viewModel.title)
            .posModalCloseButton(action: viewModel.buttonViewModel.actionHandler,
                                 accessibilityIdentifier: "pos-reader-connection-success-close-button")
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
