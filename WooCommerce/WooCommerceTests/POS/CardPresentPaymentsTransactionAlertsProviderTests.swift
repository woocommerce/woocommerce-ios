import PointOfSale
import Testing
@testable import WooCommerce

@MainActor
struct CardPresentPaymentsTransactionAlertsProviderTests {
    @Test func test_displayReaderMessage_when_reader_requests_another_card_then_preserves_retry_prompt() {
        // Given
        let provider = CardPresentPaymentsTransactionAlertsProvider()

        // When
        let event = provider.displayReaderMessage(message: .retryPrompt(.anotherCard, "Another card"))

        // Then
        guard case .displayReaderMessage(let message) = event else {
            Issue.record("Expected a reader message")
            return
        }
        #expect(message == .retryPrompt(.anotherCard, "Another card"))
    }

    @Test @MainActor func test_paymentCancellationConfirmation_confirmationDisabled_returnsNil() {
        // Given
        let provider = CardPresentPaymentsTransactionAlertsProvider()

        // When
        let confirmation = provider.paymentCancellationConfirmation(onDismiss: {})

        // Then
        #expect(confirmation == nil)
    }

    @Test @MainActor func test_paymentCancellationConfirmation_confirmationEnabled_returnsConfirmationWithDismissAction() {
        // Given
        let provider = CardPresentPaymentsTransactionAlertsProvider(showsTapToPayCancellationConfirmation: true)
        var didDismiss = false

        // When
        let confirmation = provider.paymentCancellationConfirmation {
            didDismiss = true
        }

        // Then
        guard case .paymentCancellationConfirmation(let onDismiss) = confirmation else {
            Issue.record("Expected a payment cancellation confirmation")
            return
        }
        onDismiss()
        #expect(didDismiss)
    }
}
