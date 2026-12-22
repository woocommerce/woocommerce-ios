import Testing
@testable import PointOfSale

struct POSCheckoutMessageTests {
    @Test(arguments: [
        ([POSNonCardPaymentMethod.cash, .scanToPay, .markAsPaid], POSCheckoutMessage.Localization.chooseMethodTitle),
        ([.scanToPay, .cash], POSCheckoutMessage.Localization.chooseMethodTitle),
        ([.cash], POSCheckoutMessage.Localization.completePaymentTitle),
        ([.scanToPay], POSCheckoutMessage.Localization.completePaymentTitle),
        ([.markAsPaid], POSNonCardPaymentMethod.markAsPaid.title)
    ])
    func test_init_when_cards_are_off_then_title_matches_available_methods(methods: [POSNonCardPaymentMethod], title: String) {
        // Given
        let choices = POSPaymentChoices.methods(.init(cardPrompt: nil, alternateCardRail: nil, nonCardMethods: methods))

        // When
        let message = POSCheckoutMessage(choices: choices)

        // Then
        #expect(message?.title == title)
    }

    @Test func test_init_when_cards_are_on_then_returns_nil() {
        // Given
        let choices = POSPaymentChoices.methods(.init(cardPrompt: .readerDisconnected, alternateCardRail: nil, nonCardMethods: [.cash]))

        // When / Then
        #expect(POSCheckoutMessage(choices: choices) == nil)
    }
}
