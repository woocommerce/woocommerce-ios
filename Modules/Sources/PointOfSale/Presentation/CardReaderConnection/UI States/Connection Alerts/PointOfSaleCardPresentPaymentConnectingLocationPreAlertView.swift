import SwiftUI

struct PointOfSaleCardPresentPaymentConnectingLocationPreAlertView: View {
    @Environment(\.posMetrics) private var metrics
    let viewModel: PointOfSaleCardPresentPaymentConnectingLocationPreAlertViewModel
    let animation: POSCardPresentPaymentAlertAnimation

    var body: some View {
        POSModalStatusContent(title: viewModel.title) {
            PointOfSaleAssets.location.decorativeImage
                .matchedGeometryEffect(id: animation.iconTransitionId, in: animation.namespace, properties: .position)
        } message: {
            VStack(spacing: metrics.spacing.medium) {
                Text(viewModel.subtitle)
                    .font(POSFontStyle.posBodyLargeRegular())
                    .fixedSize(horizontal: false, vertical: true)
                Text(viewModel.detail)
                    .font(POSFontStyle.posBodyLargeRegular())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .matchedGeometryEffect(id: animation.contentTransitionId, in: animation.namespace, properties: .position)
        } actions: {
            Button(viewModel.primaryButtonViewModel.title, action: viewModel.primaryButtonViewModel.actionHandler)
                .buttonStyle(POSFilledButtonStyle(size: .normal))
                .accessibilityIdentifier("pos-reader-location-continue-button")
                .matchedGeometryEffect(id: animation.buttonsTransitionId, in: animation.namespace, properties: .position)
        }
    }
}

#Preview {
    @Previewable @Namespace var namespace
    PointOfSaleCardPresentPaymentConnectingLocationPreAlertView(
        viewModel: PointOfSaleCardPresentPaymentConnectingLocationPreAlertViewModel(requestPermissionAction: {}),
        animation: .init(namespace: namespace)
    )
}
