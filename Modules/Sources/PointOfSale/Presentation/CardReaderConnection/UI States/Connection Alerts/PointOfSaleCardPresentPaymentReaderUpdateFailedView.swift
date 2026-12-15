import SwiftUI

struct PointOfSaleCardPresentPaymentReaderUpdateFailedView: View {
    private let viewModel: PointOfSaleCardPresentPaymentReaderUpdateFailedAlertViewModel
    private let animation: POSCardPresentPaymentAlertAnimation

    init(viewModel: PointOfSaleCardPresentPaymentReaderUpdateFailedAlertViewModel,
         animation: POSCardPresentPaymentAlertAnimation) {
        self.viewModel = viewModel
        self.animation = animation
    }

    var body: some View {
        POSModalStatusContent(title: viewModel.title) {
            Image(decorative: viewModel.imageName, bundle: .module)
                .matchedGeometryEffect(id: animation.iconTransitionId, in: animation.namespace, properties: .position)
        } message: {
            EmptyView()
        } actions: {
            Button(viewModel.retryButtonViewModel.title, action: viewModel.retryButtonViewModel.actionHandler)
                .buttonStyle(POSFilledButtonStyle(size: .normal))
                .matchedGeometryEffect(id: animation.buttonsTransitionId, in: animation.namespace, properties: .position)
        }
        .posModalCloseButton(action: viewModel.cancelButtonViewModel.actionHandler,
                             accessibilityLabel: viewModel.cancelButtonViewModel.title)
    }
}

#Preview {
    @Previewable @Namespace var namespace
    return PointOfSaleCardPresentPaymentReaderUpdateFailedView(
        viewModel: .init(retryAction: {}, cancelUpdateAction: {}),
        animation: .init(namespace: namespace)
    )
}
