import SwiftUI

struct PointOfSaleCardPresentPaymentConnectingFailedChargeReaderView: View {
    let viewModel: PointOfSaleCardPresentPaymentConnectingFailedChargeReaderAlertViewModel
    let animation: POSCardPresentPaymentAlertAnimation

    var body: some View {
        POSModalStatusContent(title: viewModel.title, titleAccessibilityIdentifier: "pos-reader-connection-failed-title") {
            Image(decorative: viewModel.imageName, bundle: .module)
                .matchedGeometryEffect(id: animation.iconTransitionId, in: animation.namespace, properties: .position)
        } message: {
            Text(viewModel.errorDetails)
                .font(POSFontStyle.posBodyLargeRegular())
                .fixedSize(horizontal: false, vertical: true)
                .matchedGeometryEffect(id: animation.contentTransitionId, in: animation.namespace, properties: .position)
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
    return PointOfSaleCardPresentPaymentConnectingFailedChargeReaderView(
        viewModel: PointOfSaleCardPresentPaymentConnectingFailedChargeReaderAlertViewModel(
            retryButtonAction: {},
            cancelButtonAction: {}),
        animation: .init(namespace: namespace)
    )
}
