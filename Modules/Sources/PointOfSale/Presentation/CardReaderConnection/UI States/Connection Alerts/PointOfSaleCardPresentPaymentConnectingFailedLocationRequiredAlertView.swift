import SwiftUI

struct PointOfSaleCardPresentPaymentConnectingFailedLocationRequiredAlertView: View {
    let viewModel: PointOfSaleCardPresentPaymentConnectingFailedLocationRequiredAlertViewModel
    let animation: POSCardPresentPaymentAlertAnimation

    var body: some View {
        POSModalStatusContent(title: viewModel.title) {
            PointOfSaleAssets.location.image
                .matchedGeometryEffect(id: animation.iconTransitionId, in: animation.namespace, properties: .position)
        } message: {
            Text(viewModel.subtitle)
                .font(POSFontStyle.posBodyLargeRegular())
                .fixedSize(horizontal: false, vertical: true)
                .matchedGeometryEffect(id: animation.contentTransitionId, in: animation.namespace, properties: .position)
        } actions: {
            Button(viewModel.primaryButtonViewModel.title, action: viewModel.primaryButtonViewModel.actionHandler)
                .buttonStyle(POSFilledButtonStyle(size: .normal))
                .accessibilityIdentifier("pos-reader-location-settings-button")
                .matchedGeometryEffect(id: animation.buttonsTransitionId, in: animation.namespace, properties: .position)
        }
        .posModalCloseButton(action: viewModel.cancelButtonViewModel.actionHandler,
                             accessibilityLabel: viewModel.cancelButtonViewModel.title)
    }
}

#Preview {
    @Previewable @Namespace var namespace
    PointOfSaleCardPresentPaymentConnectingFailedLocationRequiredAlertView(
        viewModel: PointOfSaleCardPresentPaymentConnectingFailedLocationRequiredAlertViewModel(cancelSearchAction: {}),
        animation: .init(namespace: namespace)
    )
}
