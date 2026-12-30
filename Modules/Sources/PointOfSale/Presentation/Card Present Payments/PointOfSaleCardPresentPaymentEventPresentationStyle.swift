import Foundation
import enum Yosemite.CollectOrderPaymentUseCaseError
import enum Yosemite.CollectOrderPaymentUseCaseNotValidAmountError

enum PointOfSaleCardPresentPaymentEventPresentationStyle {
    case message(PointOfSaleCardPresentPaymentMessageType)
    case alert(PointOfSaleCardPresentPaymentAlertType)

    struct Dependencies {
        let tryPaymentAgainBackToCheckoutAction: () -> Void
        let nonRetryableErrorExitAction: () -> Void
        let formattedOrderTotalPrice: String?
        let paymentCaptureErrorTryAgainAction: () -> Void
        let paymentCaptureErrorNewOrderAction: () -> Void
        let paymentIntentCreationErrorEditOrderAction: () -> Void
        let dismissReaderConnectionModal: () -> Void
    }

    /// Determines the appropriate payment alert/message type and creates its view model.
    /// This init will fail for unsupported `CardPresentPaymentEventDetails` cases.
    ///
    /// - Parameters:
    ///   - cardPresentPaymentEventDetails: Provides the basis for the decision on the presentation style and view model creation.
    ///   In many cases, this is enough. These events are produced by the `CardPresentPaymentService`
    ///
    ///   - dependencies: Additional information which is considered when deciding the presentation style –
    ///   e.g. information about the order, or actions which don't originate from the payments code.
    ///   See `TotalsViewModel.observeCardPresentPaymentEvents` for an example.
    @MainActor
    init?(for cardPresentPaymentEventDetails: CardPresentPaymentEventDetails,
          dependencies: Dependencies) {
        switch cardPresentPaymentEventDetails {
            /// Connection alerts
        case .scanningForReaders(let endSearch):
            self = .alert(.scanningForReaders(
                viewModel: PointOfSaleCardPresentPaymentScanningForReadersAlertViewModel(endSearchAction: {
                    endSearch()
                    dependencies.dismissReaderConnectionModal()
                })))

        case .scanningFailed(let error, let endSearch):
            self = .alert(.scanningFailed(
                viewModel: PointOfSaleCardPresentPaymentScanningFailedAlertViewModel(
                    error: error,
                    endSearchAction: {
                        endSearch()
                        dependencies.dismissReaderConnectionModal()
                    })))

        case .bluetoothRequired(let error, let endSearch):
            self = .alert(.bluetoothRequired(
                viewModel: PointOfSaleCardPresentPaymentBluetoothRequiredAlertViewModel(
                    error: error,
                    endSearch: {
                        endSearch()
                        dependencies.dismissReaderConnectionModal()
                    })))

        case .connectingToReader:
            self = .alert(.connectingToReader(viewModel: PointOfSaleCardPresentPaymentConnectingToReaderAlertViewModel()))

        case .connectingFailed(let error, let retrySearch, let endSearch):
            self = .alert(.connectingFailed(
                viewModel: PointOfSaleCardPresentPaymentConnectingFailedAlertViewModel(
                    error: error,
                    retryButtonAction: retrySearch,
                    cancelButtonAction: {
                        endSearch()
                        dependencies.dismissReaderConnectionModal()
                    })))

        case .connectingFailedNonRetryable(let error, let endSearch):
            self = .alert(.connectingFailedNonRetryable(
                viewModel: PointOfSaleCardPresentPaymentConnectingFailedNonRetryableAlertViewModel(
                    error: error,
                    cancelAction: {
                        endSearch()
                        dependencies.dismissReaderConnectionModal()
                    })))

        case .connectingFailedUpdatePostalCode(let retrySearch, let endSearch):
            self = .alert(.connectingFailedUpdatePostalCode(
                viewModel: PointOfSaleCardPresentPaymentConnectingFailedUpdatePostalCodeAlertViewModel(
                    retryButtonAction: retrySearch,
                    cancelButtonAction: {
                        endSearch()
                        dependencies.dismissReaderConnectionModal()
                    })))

        case .connectingFailedChargeReader(let retrySearch, let endSearch):
            self = .alert(.connectingFailedChargeReader(
                viewModel: PointOfSaleCardPresentPaymentConnectingFailedChargeReaderAlertViewModel(
                    retryButtonAction: retrySearch,
                    cancelButtonAction: {
                        endSearch()
                        dependencies.dismissReaderConnectionModal()
                    })))

        case .connectingFailedUpdateAddress(let wcSettingsAdminURL, let showsInAuthenticatedWebView, let retrySearch, let endSearch):
            self = .alert(.connectingFailedUpdateAddress(
                viewModel: PointOfSaleCardPresentPaymentConnectingFailedUpdateAddressAlertViewModel(
                    settingsAdminUrl: wcSettingsAdminURL,
                    showsInAuthenticatedWebView: showsInAuthenticatedWebView,
                    retrySearchAction: retrySearch,
                    cancelSearchAction: {
                        endSearch()
                        dependencies.dismissReaderConnectionModal()
                    })))

        case .foundReader(let name, let connect, let continueSearch, let endSearch):
            self = .alert(.foundReader(
                viewModel: PointOfSaleCardPresentPaymentFoundReaderAlertViewModel(
                    readerName: name,
                    connectAction: connect,
                    continueSearchAction: continueSearch,
                    endSearchAction: {
                        endSearch()
                        dependencies.dismissReaderConnectionModal()
                    })))

        case .foundMultipleReaders(let readerIDs, let selectionHandler):
            self = .alert(.foundMultipleReaders(
                viewModel: PointOfSaleCardPresentPaymentFoundMultipleReadersAlertViewModel(
                    readerIDs: readerIDs,
                    selectionHandler: selectionHandler)))

        case .updateProgress(let requiredUpdate, let progress, let cancelUpdate):
            if progress == 1.0 {
                self = .alert(.readerUpdateCompletion(
                    viewModel: .init(doneAction: dependencies.dismissReaderConnectionModal)))
            } else {
                self = requiredUpdate ?
                    .alert(.requiredReaderUpdateInProgress(
                        viewModel: PointOfSaleCardPresentPaymentRequiredReaderUpdateInProgressAlertViewModel(
                            progress: progress,
                            cancel: {
                                cancelUpdate?()
                                dependencies.dismissReaderConnectionModal()
                            }))) :
                    .alert(.optionalReaderUpdateInProgress(
                        viewModel: PointOfSaleCardPresentPaymentOptionalReaderUpdateInProgressAlertViewModel(
                            progress: progress,
                            cancel: {
                                cancelUpdate?()
                                dependencies.dismissReaderConnectionModal()
                            })))
            }

        case .updateFailed(let tryAgain, let cancelUpdate):
            self = .alert(.updateFailed(
                viewModel: PointOfSaleCardPresentPaymentReaderUpdateFailedAlertViewModel(
                    retryAction: tryAgain,
                    cancelUpdateAction: {
                        cancelUpdate()
                        dependencies.dismissReaderConnectionModal()
                    })))

        case .updateFailedNonRetryable(let cancelUpdate):
            self = .alert(.updateFailedNonRetryable(
                viewModel: PointOfSaleCardPresentPaymentReaderUpdateFailedNonRetryableAlertViewModel(
                    cancelUpdateAction: {
                        cancelUpdate()
                        dependencies.dismissReaderConnectionModal()
                    })))

        case .updateFailedLowBattery(let batteryLevel, let retrySearch, let cancelUpdate):
            self = .alert(.updateFailedLowBattery(
                viewModel: PointOfSaleCardPresentPaymentReaderUpdateFailedLowBatteryAlertViewModel(
                    batteryLevel: batteryLevel,
                    retrySearchAction: retrySearch,
                    cancelUpdateAction: {
                        cancelUpdate()
                        dependencies.dismissReaderConnectionModal()
                    })))

        case .connectionSuccess(let done):
            self = .alert(.connectionSuccess(
                viewModel: PointOfSaleCardPresentPaymentConnectionSuccessAlertViewModel(
                    doneAction: done)))

            /// Payment messages
        case .validatingOrder:
            self = .message(.validatingOrder(
                viewModel: PointOfSaleCardPresentPaymentValidatingOrderMessageViewModel()))
        case .preparingForPayment:
            self = .message(.preparingForPayment(
                viewModel: PointOfSaleCardPresentPaymentPreparingForPaymentMessageViewModel()))

        case .tapSwipeOrInsertCard(inputMethods: let inputMethods, cancelPayment: _):
            self = .message(.tapSwipeOrInsertCard(
                viewModel: PointOfSaleCardPresentPaymentTapSwipeInsertCardMessageViewModel(
                    inputMethods: inputMethods)))
        case .cardInserted:
            self = .message(.cardInserted(viewModel: PointOfSaleCardPresentPaymentCardInsertedMessageViewModel()))
        case .paymentSuccess:
            self = .message(.paymentSuccess(viewModel: PointOfSalePaymentSuccessViewModel(
                formattedOrderTotal: dependencies.formattedOrderTotalPrice,
                paymentMethod: .card)))
        case .paymentError(error: let error, retryApproach: let retryApproach, _):
            switch error {
            case CollectOrderPaymentUseCaseError.couldNotRefreshOrder,
                CollectOrderPaymentUseCaseError.couldNotCheckOrderBeforeCharge,
                CollectOrderPaymentUseCaseError.orderTotalChanged,
                CollectOrderPaymentUseCaseNotValidAmountError.belowMinimumAmount,
                CollectOrderPaymentUseCaseNotValidAmountError.other:
                self = .message(.validatingOrderError(viewModel: .init(error: error, retryApproach: retryApproach)))
            default:
                switch retryApproach {
                case .tryAnotherPaymentMethod(let retryAction):
                    self = .message(.paymentError(
                        viewModel: PointOfSaleCardPresentPaymentErrorMessageViewModel(
                            error: error,
                            tryAnotherPaymentMethodButtonAction: retryAction)))
                case .tryAgain(let retryAction):
                    self = .message(.paymentError(
                        viewModel: PointOfSaleCardPresentPaymentErrorMessageViewModel(
                            error: error,
                            tryPaymentAgainButtonAction: retryAction,
                            backToCheckoutButtonAction: dependencies.tryPaymentAgainBackToCheckoutAction)))
                case .dontRetry:
                    self = .message(.paymentErrorNonRetryable(
                        viewModel: PointOfSaleCardPresentPaymentNonRetryableErrorMessageViewModel(
                            error: error,
                            tryAnotherPaymentMethodAction: dependencies.nonRetryableErrorExitAction)))
                }
            }

        case .paymentCaptureError:
            self = .message(.paymentCaptureError(
                viewModel: PointOfSaleCardPresentPaymentCaptureErrorMessageViewModel(
                    tryAgainButtonAction: dependencies.paymentCaptureErrorTryAgainAction,
                    newOrderButtonAction: dependencies.paymentCaptureErrorNewOrderAction)))

        case .paymentIntentCreationError(let error, _):
            self = .message(.paymentIntentCreationError(
                viewModel: PointOfSaleCardPresentPaymentIntentCreationErrorMessageViewModel(
                    error: error,
                    tryPaymentAgainButtonAction: dependencies.tryPaymentAgainBackToCheckoutAction,
                    editOrderButtonAction: dependencies.paymentIntentCreationErrorEditOrderAction)))

        case .processing:
            self = .message(.processing(viewModel: PointOfSaleCardPresentPaymentProcessingMessageViewModel()))

        case .displayReaderMessage(.retryPrompt(let prompt, _)):
            self = .message(.tapSwipeOrInsertCard(viewModel: .init(inputMethods: .none, retryPrompt: prompt)))

        case .displayReaderMessage(message: let message):
            self = .message(.displayReaderMessage(
                viewModel: PointOfSaleCardPresentPaymentDisplayReaderMessageMessageViewModel(message: message.text)))

        case .cancelledOnReader:
            self = .message(.cancelledOnReader(
                viewModel: PointOfSaleCardPresentPaymentCancelledOnReaderMessageViewModel(
                    tryPaymentAgainButtonAction: dependencies.tryPaymentAgainBackToCheckoutAction))
            )

        case .paymentCancellationConfirmation(let onDismiss):
            self = .message(.paymentCancellationConfirmation(
                viewModel: PointOfSaleCardPresentPaymentCancelledOnReaderMessageViewModel(
                    paymentCancellationConfirmationAction: onDismiss))
            )

            /// Not-yet supported types
        case .selectSearchType:
            return nil
        case .locationRequestPreAlert(let requestPermission):
            self = .alert(.connectingLocationPreAlert(
                viewModel: PointOfSaleCardPresentPaymentConnectingLocationPreAlertViewModel(
                    requestPermissionAction: requestPermission)))
        case .locationRequired(let cancel):
            self = .alert(.connectingFailedLocationRequired(
                viewModel: PointOfSaleCardPresentPaymentConnectingFailedLocationRequiredAlertViewModel(
                    cancelSearchAction: {
                        cancel()
                        dependencies.dismissReaderConnectionModal()
                    })))
        }
    }
}
