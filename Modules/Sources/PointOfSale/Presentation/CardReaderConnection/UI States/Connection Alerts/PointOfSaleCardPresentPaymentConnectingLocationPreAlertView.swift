import SwiftUI

struct PointOfSaleCardPresentPaymentConnectingLocationPreAlertView: View {
    @Environment(\.posMetrics) private var metrics
    let viewModel: PointOfSaleCardPresentPaymentConnectingLocationPreAlertViewModel
    let animation: POSCardPresentPaymentAlertAnimation

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: metrics.spacing.large) {
                PointOfSaleAssets.location.decorativeImage
                    .matchedGeometryEffect(id: animation.iconTransitionId, in: animation.namespace, properties: .position)

                VStack(spacing: metrics.spacing.medium) {
                    VStack(spacing: metrics.spacing.medium) {
                        Text(viewModel.subtitle)
                            .font(POSFontStyle.posBodyLargeRegular())
                            .fixedSize(horizontal: false, vertical: true)

                        Text(viewModel.detail)
                            .font(POSFontStyle.posBodyLargeRegular())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .matchedGeometryEffect(id: animation.contentTransitionId, in: animation.namespace, properties: .position)
                }
            }
            .frame(maxWidth: .infinity)
            .scrollVerticallyIfNeeded()

            Spacer(minLength: metrics.spacing.large)

            Button(viewModel.primaryButtonViewModel.title,
                   action: viewModel.primaryButtonViewModel.actionHandler)
            .buttonStyle(POSFilledButtonStyle(size: .normal))
            .accessibilityIdentifier("pos-reader-location-continue-button")
            .matchedGeometryEffect(id: animation.buttonsTransitionId, in: animation.namespace, properties: .position)
        }
        .frame(maxHeight: .infinity)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    @Previewable @Namespace var namespace
    PointOfSaleCardPresentPaymentConnectingLocationPreAlertView(
        viewModel: PointOfSaleCardPresentPaymentConnectingLocationPreAlertViewModel(requestPermissionAction: {}),
        animation: .init(namespace: namespace)
    )
}
