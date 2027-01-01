import Testing
import WooFoundationCore
@testable import PointOfSale

struct POSCheckoutImpressionTests {
    @Test func test_checkoutPaymentMethodsShown_when_a_method_is_off_then_sends_eligible_enabled_and_layout() throws {
        // Given
        let preferences = POSPaymentMethodPreferences(nonCardMethodOrder: [.scanToPay, .cash, .markAsPaid])
        let impression = try #require(makeImpression(preferences: preferences.setting(.card, isEnabled: false)))

        // When
        let event = WooAnalyticsEvent.PointOfSale.checkoutPaymentMethodsShown(impression)

        // Then
        #expect(event.statName.rawValue == "checkout_payment_methods_shown")
        #expect(event.properties["order_id"] as? Int64 == 7)
        #expect(event.properties["eligible_methods"] as? String == "card,scan_to_pay,cash,mark_as_paid")
        #expect(event.properties["enabled_methods"] as? String == "scan_to_pay,cash,mark_as_paid")
        #expect(event.properties["card_state"] as? String == "off")
        #expect(event.properties["first_button"] as? String == "scan_to_pay")
        #expect(event.properties["second_button"] as? String == "other_payment_methods")
        #expect(event.properties["sheet_methods"] as? String == "cash,mark_as_paid")
    }

    @Test func test_init_when_only_cards_are_on_and_reader_is_disconnected_then_first_button_connects_reader() throws {
        // Given
        let preferences = POSPaymentMethodPreferences(disabledNonCardMethods: Set(POSNonCardPaymentMethod.allCases))

        // When
        let impression = try #require(makeImpression(preferences: preferences))

        // Then
        #expect(impression.firstButton == "connect_reader")
        #expect(impression.secondButton == "none")
        #expect(impression.cardState == "reader_disconnected")
    }

    @Test func test_init_when_connect_button_is_next_to_other_methods_then_reports_the_method_buttons() throws {
        // Given
        let options = POSPaymentOptions(cardPrompt: .readerDisconnected, alternateCardRail: nil, nonCardMethods: [.scanToPay, .cash],
                                        hasReaderControlOutsideCheckout: false)

        // When
        let impression = try #require(POSCheckoutImpression(orderID: 7, choices: .methods(options), preferences: .init()))

        // Then
        #expect(impression.firstButton == "scan_to_pay")
        #expect(impression.secondButton == "cash")
        #expect(impression.cardState == "reader_disconnected")
    }

    @Test(arguments: [(POSPaymentSelectionSource?.some(.cardPrompt), String?.some("card_prompt")), (.some(.sheet), "sheet"), (nil, nil)])
    func test_checkoutTapToPayTapped_then_sends_where_it_was_picked(source: POSPaymentSelectionSource?, expected: String?) {
        // When
        let event = WooAnalyticsEvent.PointOfSale.checkoutTapToPayTapped(source: source)

        // Then
        #expect(event.statName.rawValue == "checkout_tap_to_pay_tapped")
        #expect(event.properties["selection_source"] as? String == expected)
    }

    @Test func test_init_when_order_is_on_hold_then_reports_the_same_as_a_connected_reader() {
        // Given
        let onHold = POSPaymentOptions(cardPrompt: .orderOnHold, alternateCardRail: nil, nonCardMethods: [.cash])
        let connected = POSPaymentOptions(cardPrompt: .readerConnected, alternateCardRail: nil, nonCardMethods: [.cash])

        // When / Then
        #expect(POSCheckoutImpression(orderID: 7, choices: .methods(onHold), preferences: .init())
                == POSCheckoutImpression(orderID: 7, choices: .methods(connected), preferences: .init()))
    }

    @Test func test_init_when_every_method_is_off_then_reports_no_enabled_methods() throws {
        // Given
        let preferences = POSPaymentMethodPreferences(isCardEnabled: false, disabledNonCardMethods: Set(POSNonCardPaymentMethod.allCases))

        // When
        let impression = try #require(makeImpression(preferences: preferences))

        // Then
        #expect(impression.enabledMethods.isEmpty)
        #expect(impression.firstButton == "none")
    }

    @Test func test_init_when_total_is_zero_then_returns_nil() {
        #expect(makeImpression(preferences: .init(), isZeroTotal: true) == nil)
    }

    @Test func test_shouldTrack_when_choices_repeat_then_tracks_once_until_reset() throws {
        // Given
        let impression = try #require(makeImpression(preferences: .init()))
        let changed = try #require(makeImpression(preferences: .init(isCardEnabled: false)))
        var sut = POSCheckoutImpressionTracker()

        // When
        var results = [sut.shouldTrack(impression), sut.shouldTrack(impression), sut.shouldTrack(changed)]
        sut.reset()
        results.append(sut.shouldTrack(changed))

        // Then
        #expect(results == [true, false, true, true])
    }

    private func makeImpression(preferences: POSPaymentMethodPreferences, isZeroTotal: Bool = false) -> POSCheckoutImpression? {
        let choices = POSPaymentChoices(isZeroTotal: isZeroTotal,
                                        preferences: preferences,
                                        eligibleNonCardMethods: Set(POSNonCardPaymentMethod.allCases),
                                        cardState: .init(supportedRails: [.bluetoothReader], selectedRail: .bluetoothReader, isReaderConnected: false))
        return POSCheckoutImpression(orderID: 7, choices: choices, preferences: preferences)
    }
}
