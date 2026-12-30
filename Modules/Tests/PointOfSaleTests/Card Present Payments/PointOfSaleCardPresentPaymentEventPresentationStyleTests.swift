import XCTest
import enum Yosemite.CollectOrderPaymentUseCaseError
@testable import PointOfSale

final class PointOfSaleCardPresentPaymentEventPresentationStyleTests: XCTestCase {

    @MainActor
    func test_presentationStyle_for_paymentError_tryAnotherPaymentMethod_is_message_paymentError_with_correctActions() {
        // Given
        var spyRetryCalled = false
        let eventDetails = CardPresentPaymentEventDetails.paymentError(
            error: NSError(domain: "test", code: 1),
            retryApproach: .tryAnotherPaymentMethod(retryAction: { spyRetryCalled = true }),
            cancelPayment: {})
        let dependencies = createPresentationStyleDependencies()

        // When
        let presentationStyle =  PointOfSaleCardPresentPaymentEventPresentationStyle(
            for: eventDetails,
            dependencies: dependencies)

        // Then
        guard case .message(.paymentError(let viewModel)) = presentationStyle else {
            return XCTFail("Expected payment error message not found")
        }

        viewModel.tryAgainButtonViewModel.actionHandler()
        XCTAssertTrue(spyRetryCalled)

        XCTAssertNil(viewModel.backToCheckoutButtonViewModel)
    }

    @MainActor
    func test_presentationStyle_for_paymentError_tryPaymentAgain_is_message_paymentError_with_correctActions() {
        // Given
        var spyRetryCalled = false
        let eventDetails = CardPresentPaymentEventDetails.paymentError(
            error: NSError(domain: "test", code: 1),
            retryApproach: .tryAgain(retryAction: { spyRetryCalled = true }),
            cancelPayment: {})
        var spyBackToCheckoutCalled = false
        let dependencies = createPresentationStyleDependencies(tryPaymentAgainBackToCheckoutAction: { spyBackToCheckoutCalled = true })

        // When
        let presentationStyle =  PointOfSaleCardPresentPaymentEventPresentationStyle(
            for: eventDetails,
            dependencies: dependencies)

        // Then
        guard case .message(.paymentError(let viewModel)) = presentationStyle else {
            return XCTFail("Expected payment error message not found")
        }

        viewModel.tryAgainButtonViewModel.actionHandler()
        XCTAssertTrue(spyRetryCalled)

        viewModel.backToCheckoutButtonViewModel?.actionHandler()
        XCTAssertTrue(spyBackToCheckoutCalled)
    }

    @MainActor
    func test_presentationStyle_for_paymentError_dontRetry_is_message_paymentErrorNonRetryable_with_correctActions() {
        // Given
        let eventDetails = CardPresentPaymentEventDetails.paymentError(
            error: NSError(domain: "test", code: 1),
            retryApproach: .dontRetry,
            cancelPayment: {})
        var spyTryAnotherPaymentMethod = false
        let dependencies = createPresentationStyleDependencies(nonRetryableErrorExitAction: { spyTryAnotherPaymentMethod = true })

        // When
        let presentationStyle = PointOfSaleCardPresentPaymentEventPresentationStyle(
            for: eventDetails,
            dependencies: dependencies)

        // Then
        guard case .message(.paymentErrorNonRetryable(let viewModel)) = presentationStyle else {
            return XCTFail("Expected payment error message not found")
        }

        viewModel.tryAnotherPaymentMethodButtonViewModel.actionHandler()
        XCTAssertTrue(spyTryAnotherPaymentMethod)
    }

    @MainActor
    func test_presentationStyle_for_paymentSuccess_is_message_paymentSuccess_with_order_total() {
        // Given
        let eventDetails = CardPresentPaymentEventDetails.paymentSuccess(done: {})
        let dependencies = createPresentationStyleDependencies(formattedOrderTotalPrice: "$200.50")

        // When
        let presentationStyle = PointOfSaleCardPresentPaymentEventPresentationStyle(
            for: eventDetails,
            dependencies: dependencies)

        // Then
        guard case .message(.paymentSuccess(let viewModel)) = presentationStyle else {
            return XCTFail("Expected payment success message not found")
        }

        XCTAssertEqual(viewModel.message, "A card payment of $200.50 was successfully made.")
    }

    @MainActor
    func test_presentationStyle_for_paymentCaptureError_is_message_paymentCaptureError_with_correctActions() {
        // Given
        let eventDetails = CardPresentPaymentEventDetails.paymentCaptureError(cancelPayment: {})
        var spyPaymentCaptureErrorTryAgainCalled = false
        var spyPaymentCaptureErrorNewOrderCalled = false
        let dependencies = createPresentationStyleDependencies(
            paymentCaptureErrorTryAgainAction: {
                spyPaymentCaptureErrorTryAgainCalled = true
            },
            paymentCaptureErrorNewOrderAction: {
                spyPaymentCaptureErrorNewOrderCalled = true
            }
        )

        // When
        let presentationStyle = PointOfSaleCardPresentPaymentEventPresentationStyle(
            for: eventDetails,
            dependencies: dependencies)

        // Then
        guard case .message(.paymentCaptureError(let viewModel)) = presentationStyle else {
            return XCTFail("Expected payment capture error message not found")
        }

        viewModel.tryAgainButtonViewModel.actionHandler()
        viewModel.newOrderButtonViewModel.actionHandler()
        XCTAssertTrue(spyPaymentCaptureErrorTryAgainCalled)
        XCTAssertTrue(spyPaymentCaptureErrorNewOrderCalled)
    }

    @MainActor
    func test_presentationStyle_for_paymentCancellationConfirmation_is_message_with_dismiss_action() {
        // Given
        var spyDismissCalled = false
        let eventDetails = CardPresentPaymentEventDetails.paymentCancellationConfirmation {
            spyDismissCalled = true
        }
        let dependencies = createPresentationStyleDependencies()

        // When
        let presentationStyle = PointOfSaleCardPresentPaymentEventPresentationStyle(
            for: eventDetails,
            dependencies: dependencies)

        // Then
        guard case .message(.paymentCancellationConfirmation(let viewModel)) = presentationStyle else {
            return XCTFail("Expected payment cancellation confirmation message not found")
        }
        XCTAssertEqual(viewModel.title, "Payment canceled")
        XCTAssertEqual(viewModel.message,
                       "No payment was taken. The Tap to Pay checkmark and sound only confirmed that the card was read.")

        viewModel.tryAgainButtonViewModel.actionHandler()
        XCTAssertTrue(spyDismissCalled)
    }

    @MainActor
    func test_presentationStyle_for_scanningForReader_is_alert_scanningForReader_with_correctActions() {
        // Given
        let eventDetails = CardPresentPaymentEventDetails.scanningForReaders(endSearch: {})
        var spyDismissReaderConnectionModalActionCalled = false
        let dependencies = createPresentationStyleDependencies(
            dismissReaderConnectionModalAction: {
                spyDismissReaderConnectionModalActionCalled = true
            }
        )

        // When
        let presentationStyle = PointOfSaleCardPresentPaymentEventPresentationStyle(
            for: eventDetails,
            dependencies: dependencies)

        // Then
        guard case .alert(.scanningForReaders(let viewModel)) = presentationStyle else {
            return XCTFail("Expected scanning for readers alert not found")
        }

        viewModel.buttonViewModel.actionHandler()
        XCTAssertTrue(spyDismissReaderConnectionModalActionCalled)
    }

    @MainActor
    func test_presentationStyle_when_order_check_before_charge_fails_then_is_validatingOrderError_with_retry() {
        // Given
        var didRetry = false
        let eventDetails = CardPresentPaymentEventDetails.paymentError(
            error: CollectOrderPaymentUseCaseError.couldNotCheckOrderBeforeCharge(URLError(.timedOut)),
            retryApproach: .tryAgain(retryAction: { didRetry = true }),
            cancelPayment: {})

        // When
        let presentationStyle = PointOfSaleCardPresentPaymentEventPresentationStyle(
            for: eventDetails,
            dependencies: createPresentationStyleDependencies())

        // Then
        guard case .message(.validatingOrderError(let viewModel)) = presentationStyle else {
            return XCTFail("Expected validating order error message not found")
        }
        viewModel.tryAgainButtonViewModel?.actionHandler()
        XCTAssertTrue(didRetry)
    }

    func createPresentationStyleDependencies(
        tryPaymentAgainBackToCheckoutAction: @escaping () -> Void = {},
        nonRetryableErrorExitAction: @escaping () -> Void = {},
        formattedOrderTotalPrice: String? = nil,
        paymentCaptureErrorTryAgainAction: @escaping () -> Void = {},
        paymentCaptureErrorNewOrderAction: @escaping () -> Void = {},
        paymentIntentCreationErrorEditOrderAction: @escaping () -> Void = {},
        dismissReaderConnectionModalAction: @escaping () -> Void = {}) -> PointOfSaleCardPresentPaymentEventPresentationStyle.Dependencies {
            PointOfSaleCardPresentPaymentEventPresentationStyle.Dependencies(
                tryPaymentAgainBackToCheckoutAction: tryPaymentAgainBackToCheckoutAction,
                nonRetryableErrorExitAction: nonRetryableErrorExitAction,
                formattedOrderTotalPrice: formattedOrderTotalPrice,
                paymentCaptureErrorTryAgainAction: paymentCaptureErrorTryAgainAction,
                paymentCaptureErrorNewOrderAction: paymentCaptureErrorNewOrderAction,
                paymentIntentCreationErrorEditOrderAction: paymentIntentCreationErrorEditOrderAction,
                dismissReaderConnectionModal: dismissReaderConnectionModalAction
            )
        }
}
