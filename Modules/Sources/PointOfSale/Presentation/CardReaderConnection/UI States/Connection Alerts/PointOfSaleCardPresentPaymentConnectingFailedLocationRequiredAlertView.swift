import SwiftUI

struct PointOfSaleCardPresentPaymentConnectingFailedLocationRequiredAlertView: View {
    @Environment(\.posMetrics) private var metrics
    let viewModel: PointOfSaleCardPresentPaymentConnectingFailedLocationRequiredAlertViewModel
    let animation: POSCardPresentPaymentAlertAnimation

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: metrics.spacing.large) {
                PointOfSaleAssets.location.image
                    .matchedGeometryEffect(id: animation.iconTransitionId, in: animation.namespace, properties: .position)

                VStack(spacing: metrics.spacing.medium) {
                    Text(viewModel.subtitle)
                        .font(POSFontStyle.posBodyLargeRegular())
                        .fixedSize(horizontal: false, vertical: true)
                        .matchedGeometryEffect(id: animation.contentTransitionId, in: animation.namespace, properties: .position)
                }
            }
            .frame(maxWidth: .infinity)
            .scrollVerticallyIfNeeded()

            Spacer(minLength: metrics.spacing.large)

            Button(viewModel.primaryButtonViewModel.title,
                   action: viewModel.primaryButtonViewModel.actionHandler)
            .buttonStyle(POSFilledButtonStyle(size: .normal))
            .accessibilityIdentifier("pos-reader-location-settings-button")
            .matchedGeometryEffect(id: animation.buttonsTransitionId, in: animation.namespace, properties: .position)
        }
        .frame(maxHeight: .infinity)
        .posModalCloseButton(action: viewModel.cancelButtonViewModel.actionHandler,
                             accessibilityLabel: viewModel.cancelButtonViewModel.title)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    @Previewable @Namespace var namespace
    PointOfSaleCardPresentPaymentConnectingFailedLocationRequiredAlertView(
        viewModel: PointOfSaleCardPresentPaymentConnectingFailedLocationRequiredAlertViewModel(cancelSearchAction: {}),
        animation: .init(namespace: namespace)
    )
}
