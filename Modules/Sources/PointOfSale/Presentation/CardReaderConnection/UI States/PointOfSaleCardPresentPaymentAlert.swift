import SwiftUI

struct PointOfSaleCardPresentPaymentAlert: View {
    private let alertType: PointOfSaleCardPresentPaymentAlertType

    init(alertType: PointOfSaleCardPresentPaymentAlertType) {
        self.alertType = alertType
    }

    var body: some View {
        alertContent
            .posModalPadding()
    }

    @ViewBuilder
    private var alertContent: some View {
        switch alertType {
        case .scanningForReaders(let alertViewModel):
            PointOfSaleCardPresentPaymentScanningForReadersView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .scanningFailed(let alertViewModel):
            PointOfSaleCardPresentPaymentScanningForReadersFailedView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .bluetoothRequired(let alertViewModel):
            PointOfSaleCardPresentPaymentBluetoothRequiredAlertView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .foundReader(let alertViewModel):
            PointOfSaleCardPresentPaymentFoundReaderView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .foundMultipleReaders(let alertViewModel):
            PointOfSaleCardPresentPaymentFoundMultipleReadersView(viewModel: alertViewModel)
        case .requiredReaderUpdateInProgress(let alertViewModel):
            PointOfSaleCardPresentPaymentRequiredReaderUpdateInProgressView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .optionalReaderUpdateInProgress(let alertViewModel):
            PointOfSaleCardPresentPaymentOptionalReaderUpdateInProgressView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .readerUpdateCompletion(let alertViewModel):
            PointOfSaleCardPresentPaymentReaderUpdateCompletionView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .updateFailed(let alertViewModel):
            PointOfSaleCardPresentPaymentReaderUpdateFailedView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .updateFailedNonRetryable(let alertViewModel):
            PointOfSaleCardPresentPaymentReaderUpdateFailedNonRetryableView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .updateFailedLowBattery(let alertViewModel):
            PointOfSaleCardPresentPaymentReaderUpdateFailedLowBatteryView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .connectingToReader(let alertViewModel):
            PointOfSaleCardPresentPaymentConnectingToReaderView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .connectingFailed(let alertViewModel):
            PointOfSaleCardPresentPaymentConnectingFailedView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title, accessibilityIdentifier: "pos-reader-connection-failed-title")
        case .connectingFailedNonRetryable(let alertViewModel):
            PointOfSaleCardPresentPaymentConnectingFailedNonRetryableView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title, accessibilityIdentifier: "pos-reader-connection-failed-non-retryable-title")
        case .connectingFailedChargeReader(let alertViewModel):
            PointOfSaleCardPresentPaymentConnectingFailedChargeReaderView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title, accessibilityIdentifier: "pos-reader-connection-failed-title")
        case .connectingFailedUpdateAddress(let alertViewModel):
            PointOfSaleCardPresentPaymentConnectingFailedUpdateAddressView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .connectingFailedUpdatePostalCode(let alertViewModel):
            PointOfSaleCardPresentPaymentConnectingFailedUpdatePostalCodeView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .connectingLocationPreAlert(let alertViewModel):
            PointOfSaleCardPresentPaymentConnectingLocationPreAlertView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        case .connectingFailedLocationRequired(viewModel: let viewModel):
            PointOfSaleCardPresentPaymentConnectingFailedLocationRequiredAlertView(viewModel: viewModel, animation: animation)
                .posModalStepTitle(viewModel.title)
        case .connectionSuccess(let alertViewModel):
            PointOfSaleCardPresentPaymentConnectionSuccessAlertView(viewModel: alertViewModel, animation: animation)
                .posModalStepTitle(alertViewModel.title)
        }
    }

    // MARK: - Animations

    /// Used together with .matchedGeometryEffect
    /// This makes SwiftUI treat different messages as a single view in the context of animation.
    /// Allows to smoothly transition from one view to another while also transitioning to full-screen
    @Namespace private var namespace
    private var animation: POSCardPresentPaymentAlertAnimation { .init(namespace: namespace) }
}

extension POSModalStyle {
    static var cardReaderConnection: POSModalStyle {
        POSModalStyle(size: .medium, height: .fixed, header: .untitled, compactStyle: .fullScreen(preservesOnLock: true))
    }
}

struct POSCardPresentPaymentAlertAnimation {
    let namespace: Namespace.ID
    let iconTransitionId: String = "pos_card_present_payment_payment_alert_icon_matched_geometry_id"
    let titleTransitionId: String = "pos_card_present_payment_payment_alert_title_matched_geometry_id"
    let contentTransitionId: String = "pos_card_present_payment_payment_alert_content_matched_geometry_id"
    let buttonsTransitionId: String = "pos_card_present_payment_payment_alert_buttons_matched_geometry_id"
}
