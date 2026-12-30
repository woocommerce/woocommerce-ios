import Testing
@testable import PointOfSale

struct POSCheckoutMessageTests {
    @Test(arguments: [
        ([POSNonCardPaymentMethod.cash, .scanToPay, .markAsPaid], POSCheckoutMessage.Localization.chooseMethodTitle),
        ([.scanToPay, .cash], POSCheckoutMessage.Localization.chooseMethodTitle),
        ([.cash], POSCheckoutMessage.Localization.collectPaymentTitle),
        ([.scanToPay], POSCheckoutMessage.Localization.collectPaymentTitle),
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

    @Test(arguments: [[], [POSNonCardPaymentMethod.cash, .scanToPay, .markAsPaid]])
    func test_init_when_order_is_on_hold_then_uses_scan_to_pay_texts(methods: [POSNonCardPaymentMethod]) {
        // Given
        let choices = POSPaymentChoices.methods(.init(cardPrompt: .orderOnHold, alternateCardRail: nil, nonCardMethods: methods))

        // When
        let message = POSCheckoutMessage(choices: choices)

        // Then
        #expect(message?.title == PointOfSaleScanToPayView.Localization.statusOnHoldTitle)
        #expect(message?.message == PointOfSaleScanToPayView.Localization.statusOnHoldMessage)
    }
}
