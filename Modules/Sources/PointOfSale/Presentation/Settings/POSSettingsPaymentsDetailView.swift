import SwiftUI

struct POSSettingsPaymentsDetailView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posDetailPaneBackgroundColor) private var backgroundColor
    @Environment(\.posFeatureFlags) private var featureFlags
    @State private var methodsApproval = POSManagerOverrideHandler()
    private let viewModel: POSSettingsPaymentsViewModel

    init(viewModel: POSSettingsPaymentsViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        VStack(spacing: metrics.spacing.none) {
            POSPageHeaderView(title: Localization.paymentsTitle)
                .foregroundColor(.posSurface)

            ScrollView {
                VStack(spacing: metrics.spacing.medium) {
                    if showsPaymentMethods {
                        POSSettingsPaymentMethodsCard(viewModel: viewModel, approvalHandler: methodsApproval)
                    }
                    POSInformationCard {
                        VStack(alignment: .leading, spacing: metrics.spacing.medium) {
                            if showsPaymentMethods {
                                Text(Localization.otherSettingsTitle)
                                    .font(.posBodyLargeBold)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            POSInformationCardFieldRowWithToggle(
                                label: Localization.paymentSuccessSoundTitle,
                                value: Localization.paymentSuccessSoundSubtitle,
                                showSeparator: false,
                                isOn: paymentSuccessSoundBinding
                            )
                        }
                    }
                }
                .posContentPadding(.horizontal, metrics.padding.medium)
            }
        }
        .background(backgroundColor)
        .posManagerOverrideModal(handler: methodsApproval)
    }

    private var showsPaymentMethods: Bool {
        featureFlags.isFeatureFlagEnabled(.pointOfSaleOtherPaymentMethods)
    }

    private var paymentSuccessSoundBinding: Binding<Bool> {
        Binding(
            get: { viewModel.isPaymentSuccessSoundEnabled },
            set: { newValue in
                viewModel.setPaymentSuccessSoundEnabled(newValue)
            }
        )
    }
}

private extension POSSettingsPaymentsDetailView {
    enum Localization {
        static let paymentsTitle = NSLocalizedString(
            "posSettingsPaymentsDetailView.title",
            value: "Payments",
            comment: "Navigation title for the payments settings in Point of Sale settings."
        )

        static let otherSettingsTitle = NSLocalizedString(
            "posSettingsPaymentsDetailView.otherSettings.title",
            value: "Other settings",
            comment: "Heading above the settings that are not payment methods in the Point of Sale payments settings."
        )

        static let paymentSuccessSoundTitle = NSLocalizedString(
            "posSettingsPaymentsDetailView.paymentSuccessSound.title",
            value: "Payment success sound",
            comment: "Title of the toggle that turns the sound played after a successful payment on or off in Point of Sale settings."
        )

        static let paymentSuccessSoundSubtitle = NSLocalizedString(
            "posSettingsPaymentsDetailView.paymentSuccessSound.subtitle",
            value: "Play a sound when a payment completes",
            comment: "Description of the toggle that turns the sound played after a successful payment on or off in Point of Sale settings."
        )
    }
}

#if DEBUG
#Preview {
    POSSettingsPaymentsDetailView(viewModel: POSSettingsPreviewController().paymentsViewModel)
}
#endif
