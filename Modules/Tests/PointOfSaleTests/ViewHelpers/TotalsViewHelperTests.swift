import Testing
@testable import PointOfSale
import struct Yosemite.POSItemIdentifier
import struct Yosemite.POSCustomAmount
import enum Yosemite.CardReaderServiceError

struct TotalsViewHelperTests {
    // MARK: - Merchant payment choices

    @Test(arguments: [CardPresentPaymentReaderConnectionStatus.disconnected, .connected(.init(name: "", batteryLevel: nil))])
    func test_bottomControlState_when_cards_are_off_then_shows_methods_with_any_reader_state(status: CardPresentPaymentReaderConnectionStatus) {
        // Given
        let choices = POSPaymentChoices.methods(.init(cardPrompt: nil, alternateCardRail: nil, nonCardMethods: [.scanToPay]))

        // When / Then
        #expect(choicesState(choices, paymentState: .idle, status: status) == .choices(choices))
    }

    @Test(arguments: [PointOfSaleCardPaymentState.cardInserted, .processingPayment, .paymentError])
    func test_bottomControlState_when_cards_turn_off_after_a_card_was_read_then_hides_methods(card: PointOfSaleCardPaymentState) {
        // Given
        let choices = POSPaymentChoices.methods(.init(cardPrompt: nil, alternateCardRail: nil, nonCardMethods: [.cash]))

        // When / Then
        #expect(choicesState(choices, paymentState: .init(card: card, cash: .idle)) == .hidden)
    }

    @Test func test_bottomControlState_when_connected_reader_is_the_only_method_then_shows_no_buttons() {
        // Given
        let choices = POSPaymentChoices.methods(.init(cardPrompt: .readerConnected, alternateCardRail: nil, nonCardMethods: []))
        let connected = CardPresentPaymentReaderConnectionStatus.connected(.init(name: "", batteryLevel: nil))

        // When / Then
        #expect(choicesState(choices, paymentState: .init(card: .acceptingCard, cash: .idle), status: connected) == .hidden)
    }

    @Test func test_bottomControlState_when_reader_is_required_and_disconnected_then_shows_connect_button() {
        // Given
        let choices = POSPaymentChoices.methods(.init(cardPrompt: .readerDisconnected, alternateCardRail: nil, nonCardMethods: []))

        // When / Then
        #expect(choicesState(choices, paymentState: .idle) == .choices(choices))
    }

    @Test func test_bottomControlState_when_free_order_completes_then_hides_button_only_after_completion() {
        // Given
        var processing = PointOfSalePaymentState.idle
        processing.freeOrder = .processing
        var completed = PointOfSalePaymentState.idle
        completed.freeOrder = .completed

        // When / Then
        #expect(choicesState(.completeFreeOrder, paymentState: processing) == .choices(.completeFreeOrder))
        #expect(choicesState(.completeFreeOrder, paymentState: completed) == .hidden)
    }

    @Test func test_bottomControlState_when_tap_to_pay_is_the_only_method_then_shows_buttons_only_with_its_prompt() {
        // Given
        let choices = POSPaymentChoices.methods(.init(cardPrompt: .tapToPay, alternateCardRail: .bluetoothReader, nonCardMethods: []))

        // When / Then
        #expect(choicesState(choices, paymentState: .idle, isTapToPayHeroVisible: true) == .choices(choices))
        #expect(choicesState(choices, paymentState: .init(card: .preparingReader, cash: .idle)) == .hidden)
    }

    @Test(arguments: [
        (PointOfSaleCardPaymentState.acceptingCard, POSCardPaymentRail?.some(.tapToPay)),
        (.processingPayment, nil),
        (.cardPaymentSuccessful, nil)
    ])
    func test_cardSwitchRail_when_reader_is_connected_then_switches_only_before_processing(card: PointOfSaleCardPaymentState,
                                                                                         expected: POSCardPaymentRail?) {
        // Given
        let options = POSPaymentOptions(cardPrompt: .readerConnected, alternateCardRail: .tapToPay, nonCardMethods: [.scanToPay, .cash])

        // When
        let rail = cardSwitchRail(options, paymentState: .init(card: card, cash: .idle), isTapToPayHeroVisible: false)

        // Then
        #expect(rail == expected)
    }

    @Test func test_cardSwitchRail_when_tap_to_pay_prompt_is_visible_then_depends_on_the_sheet() {
        // Given
        let withoutSheet = POSPaymentOptions(cardPrompt: .tapToPay, alternateCardRail: .bluetoothReader, nonCardMethods: [.scanToPay, .cash])
        let withSheet = POSPaymentOptions(cardPrompt: .tapToPay, alternateCardRail: .bluetoothReader, nonCardMethods: [.scanToPay, .cash, .markAsPaid])

        // When / Then
        #expect(cardSwitchRail(withoutSheet, paymentState: .idle, isTapToPayHeroVisible: true) == .bluetoothReader)
        #expect(cardSwitchRail(withSheet, paymentState: .idle, isTapToPayHeroVisible: true) == nil)
    }

    @Test(arguments: [[], [POSNonCardPaymentMethod.cash], [.cash, .scanToPay, .markAsPaid]])
    func test_bottomControlState_when_order_is_on_hold_then_shows_buttons(methods: [POSNonCardPaymentMethod]) {
        // Given
        let choices = POSPaymentChoices.methods(.init(cardPrompt: .orderOnHold, alternateCardRail: nil, nonCardMethods: methods))

        // When / Then
        #expect(choicesState(choices, paymentState: .idle, status: connectedReader) == .choices(choices))
    }

    @Test func test_bottomControlState_when_connected_reader_is_idle_and_order_is_not_on_hold_then_shows_no_buttons() {
        // Given
        let choices = POSPaymentChoices.methods(.init(cardPrompt: .readerConnected, alternateCardRail: nil, nonCardMethods: [.cash]))

        // When / Then
        #expect(choicesState(choices, paymentState: .idle, status: connectedReader) == .hidden)
    }

    @Test func test_cardSwitchRail_when_order_is_on_hold_then_offers_tap_to_pay() {
        // Given
        let options = POSPaymentOptions(cardPrompt: .orderOnHold, alternateCardRail: .tapToPay, nonCardMethods: [.cash])

        // When / Then
        #expect(cardSwitchRail(options, paymentState: .idle, isTapToPayHeroVisible: false) == .tapToPay)
    }

    @Test(arguments: [
        (true, PointOfSaleCardPaymentState.idle, CardPresentPaymentReaderConnectionStatus.connected(.init(name: "", batteryLevel: nil)), true),
        (false, .idle, .connected(.init(name: "", batteryLevel: nil)), false),
        (true, .acceptingCard, .connected(.init(name: "", batteryLevel: nil)), false),
        (true, .idle, .disconnected, false),
        (true, .idle, .disconnecting, false)
    ])
    func test_isWaitingForCardChoice_then_needs_order_on_hold_and_idle_connected_reader(isOrderOnHold: Bool,
                                                                                       card: PointOfSaleCardPaymentState,
                                                                                       status: CardPresentPaymentReaderConnectionStatus,
                                                                                       expected: Bool) {
        // When
        let isWaiting = TotalsViewHelper().isWaitingForCardChoice(isOrderOnHold: isOrderOnHold,
                                                                  paymentState: .init(card: card, cash: .idle),
                                                                  cardReaderConnectionStatus: status,
                                                                  inlineMessage: nil)

        // Then
        #expect(isWaiting == expected)
    }

    private let connectedReader = CardPresentPaymentReaderConnectionStatus.connected(.init(name: "", batteryLevel: nil))
    private let loadedOrder = PointOfSaleOrderState.loaded(.init(cartTotal: "10", orderTotal: "10", taxTotal: "0", orderTotalDecimal: 10))

    private func cardSwitchRail(_ options: POSPaymentOptions,
                                paymentState: PointOfSalePaymentState,
                                isTapToPayHeroVisible: Bool) -> POSCardPaymentRail? {
        TotalsViewHelper().cardSwitchRail(options: options,
                                          orderState: loadedOrder,
                                          paymentState: paymentState,
                                          cardReaderConnectionStatus: .connected(.init(name: "", batteryLevel: nil)),
                                          isTapToPayHeroVisible: isTapToPayHeroVisible)
    }

    private func choicesState(_ choices: POSPaymentChoices,
                              paymentState: PointOfSalePaymentState,
                              status: CardPresentPaymentReaderConnectionStatus = .disconnected,
                              isTapToPayHeroVisible: Bool = false) -> TotalsViewHelper.BottomControlState {
        TotalsViewHelper().bottomControlState(choices: choices,
                                              orderState: loadedOrder,
                                              paymentState: paymentState,
                                              cardReaderConnectionStatus: status,
                                              isTapToPayHeroVisible: isTapToPayHeroVisible)
    }

    // MARK: - Existing layout

    @Test(arguments: [
        (PointOfSaleCardPaymentState.validatingOrderError),
        (PointOfSaleCardPaymentState.acceptingCard),
        (PointOfSaleCardPaymentState.cardInserted),
        (PointOfSaleCardPaymentState.paymentIntentCreationError)
    ])
    func test_shouldShowCollectCashPaymentButton_returns_true_for_supported_states(
        cardPaymentState: PointOfSaleCardPaymentState) {
            #expect(TotalsViewHelper().shouldShowCollectCashPaymentButton(orderState: .loaded(.init(cartTotal: "10",
                                                                                                    orderTotal: "10",
                                                                                                    taxTotal: "10",
                                                                                                    orderTotalDecimal: 0)),
                                                                          paymentState: PointOfSalePaymentState(card: cardPaymentState, cash: .idle),
                                                                          cardReaderConnectionStatus: .connected(.init(name: "", batteryLevel: nil))))
    }

    @Test
    func test_shouldShowCollectCashPaymentButton_returns_true_for_idle_when_reader_disconnected() {
            #expect(TotalsViewHelper().shouldShowCollectCashPaymentButton(orderState: .loaded(.init(cartTotal: "10",
                                                                                                    orderTotal: "10",
                                                                                                    taxTotal: "10",
                                                                                                    orderTotalDecimal: 0)),
                                                                          paymentState: PointOfSalePaymentState(card: .idle, cash: .idle),
                                                                          cardReaderConnectionStatus: .disconnected))
    }

    @Test
    func test_shouldShowCollectCashPaymentButton_returns_true_for_idle_when_reader_connected_but_order_zero() {
            #expect(TotalsViewHelper().shouldShowCollectCashPaymentButton(orderState: .loaded(.init(cartTotal: "0",
                                                                                                    orderTotal: "0",
                                                                                                    taxTotal: "0",
                                                                                                    orderTotalDecimal: 0)),
                                                                          paymentState: PointOfSalePaymentState(card: .idle, cash: .idle),
                                                                          cardReaderConnectionStatus: .connected(.init(name: "", batteryLevel: nil))))
    }

    @Test
    func test_shouldShowCollectCashPaymentButton_returns_false_for_idle_when_reader_connected_but_order_not_zero() {
            #expect(TotalsViewHelper().shouldShowCollectCashPaymentButton(orderState: .loaded(.init(cartTotal: "10",
                                                                                                    orderTotal: "10",
                                                                                                    taxTotal: "10",
                                                                                                    orderTotalDecimal: 10)),
                                                                          paymentState: PointOfSalePaymentState(card: .idle, cash: .idle),
                                                                          cardReaderConnectionStatus: .connected(.init(name: "", batteryLevel: nil))) == false)
    }

    @Test(arguments: [PointOfSaleCardPaymentState.cardInserted,
                      PointOfSaleCardPaymentState.validatingOrder,
                      PointOfSaleCardPaymentState.preparingReader,
                      PointOfSaleCardPaymentState.processingPayment,
                      PointOfSaleCardPaymentState.paymentError,
                      PointOfSaleCardPaymentState.cardPaymentSuccessful])
    func test_shouldShowCollectCashPaymentButton_returns_false_when_reader_disconnected_for_unsupported_states(
        cardPaymentState: PointOfSaleCardPaymentState) {
            #expect(TotalsViewHelper().shouldShowCollectCashPaymentButton(orderState: .loaded(.init(cartTotal: "10",
                                                                                                    orderTotal: "10",
                                                                                                    taxTotal: "10",
                                                                                                    orderTotalDecimal: 10)),
                                                                          paymentState: PointOfSalePaymentState(card: cardPaymentState, cash: .idle),
                                                                          cardReaderConnectionStatus: .disconnected) == false)
    }

    @Test(arguments: [
        (PointOfSaleCardPaymentState.validatingOrderError),
        (PointOfSaleCardPaymentState.acceptingCard),
        (PointOfSaleCardPaymentState.cardInserted)
    ])
    func test_shouldShowCollectCashPaymentButton_returns_false_when_order_syncing(
        cardPaymentState: PointOfSaleCardPaymentState) {
            #expect(TotalsViewHelper().shouldShowCollectCashPaymentButton(orderState: .syncing,
                                                                         paymentState: PointOfSalePaymentState(card: cardPaymentState, cash: .idle),
                                                                          cardReaderConnectionStatus: .connected(.init(name: "", batteryLevel: nil))) == false)
    }

    @Test func test_shouldShowCollectCashPaymentButton_returns_false_when_cash_collecting() {
            #expect(TotalsViewHelper().shouldShowCollectCashPaymentButton(orderState: .loaded(.init(cartTotal: "10",
                                                                                                    orderTotal: "10",
                                                                                                    taxTotal: "10",
                                                                                                    orderTotalDecimal: 0)),
                                                                          paymentState: PointOfSalePaymentState(card: .idle, cash: .collectingCash),
                                                                          cardReaderConnectionStatus: .connected(.init(name: "", batteryLevel: nil))) == false)
    }

    @Test func test_shouldShowCollectCashPaymentButton_returns_false_when_cash_payment_success() {
            #expect(TotalsViewHelper().shouldShowCollectCashPaymentButton(orderState: .loaded(.init(cartTotal: "10",
                                                                                                    orderTotal: "10",
                                                                                                    taxTotal: "10",
                                                                                                    orderTotalDecimal: 0)),
                                                                          paymentState: PointOfSalePaymentState(card: .idle, cash: .paymentSuccess),
                                                                          cardReaderConnectionStatus: .connected(.init(name: "", batteryLevel: nil))) == false)
    }

    @Test
    func test_shouldShowTotalDiscountField_returns_false_when_cart_has_no_coupons() {
        let cart = Cart()
        let orderTotals = PointOfSaleOrderTotals(cartTotal: "10",
                                                 orderTotal: "10",
                                                 taxTotal: "0",
                                                 orderTotalDecimal: 10,
                                                 discountTotal: "2")

        #expect(TotalsViewHelper().shouldShowTotalDiscountField(cart: cart, orderTotals: orderTotals) == false)
    }

    @Test
    func test_shouldShowTotalDiscountField_returns_true_when_cart_has_coupons_order_syncing() {
        var cart = Cart()
        cart.add(.coupon(.init(id: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "TEST10", summary: "")))

        #expect(TotalsViewHelper().shouldShowTotalDiscountField(cart: cart, orderTotals: nil))
    }

    @Test
    func test_shouldShowTotalDiscountField_returns_true_when_cart_has_coupons_and_orderTotals_with_discount() {
        var cart = Cart()
        cart.add(.coupon(.init(id: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "TEST10", summary: "")))
        let orderTotals = PointOfSaleOrderTotals(cartTotal: "10",
                                                 orderTotal: "8",
                                                 taxTotal: "0",
                                                 orderTotalDecimal: 8,
                                                 discountTotal: "2")

        #expect(TotalsViewHelper().shouldShowTotalDiscountField(cart: cart, orderTotals: orderTotals))
    }

    @Test
    func test_shouldShowTotalDiscountField_returns_false_when_cart_has_coupons_and_orderTotals_without_discount() {
        var cart = Cart()
        cart.add(.coupon(.init(id: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "TEST10", summary: "")))
        let orderTotals = PointOfSaleOrderTotals(cartTotal: "10",
                                                 orderTotal: "10",
                                                 taxTotal: "0",
                                                 orderTotalDecimal: 10)

        #expect(TotalsViewHelper().shouldShowTotalDiscountField(cart: cart, orderTotals: orderTotals) == false)
    }

    // MARK: - shouldShowCustomAmountsField tests

    @Test
    func test_shouldShowCustomAmountsField_returns_false_when_cart_has_no_custom_amounts() {
        // Given
        let cart = Cart()
        let orderTotals = PointOfSaleOrderTotals(cartTotal: "10",
                                                 orderTotal: "10",
                                                 taxTotal: "0",
                                                 orderTotalDecimal: 10,
                                                 customAmountsTotal: nil)

        // When / Then
        #expect(TotalsViewHelper().shouldShowCustomAmountsField(cart: cart, orderTotals: orderTotals) == false)
    }

    @Test
    func test_shouldShowCustomAmountsField_returns_true_when_cart_has_custom_amounts_and_order_syncing() {
        // Given
        var cart = Cart()
        cart.upsertCustomAmount(POSCustomAmount(name: "Service fee", amount: "25", isTaxable: true))

        // When / Then
        #expect(TotalsViewHelper().shouldShowCustomAmountsField(cart: cart, orderTotals: nil))
    }

    @Test
    func test_shouldShowCustomAmountsField_returns_true_when_cart_has_custom_amounts_and_orderTotals_with_custom_amounts() {
        // Given
        var cart = Cart()
        cart.upsertCustomAmount(POSCustomAmount(name: "Service fee", amount: "25", isTaxable: true))
        let orderTotals = PointOfSaleOrderTotals(cartTotal: "0",
                                                 orderTotal: "26.25",
                                                 taxTotal: "1.25",
                                                 orderTotalDecimal: 26.25,
                                                 customAmountsTotal: "25")

        // When / Then
        #expect(TotalsViewHelper().shouldShowCustomAmountsField(cart: cart, orderTotals: orderTotals))
    }

    @Test
    func test_shouldShowCustomAmountsField_returns_false_when_cart_has_custom_amounts_but_orderTotals_without_custom_amounts() {
        // Given
        var cart = Cart()
        cart.upsertCustomAmount(POSCustomAmount(name: "Service fee", amount: "25", isTaxable: true))
        let orderTotals = PointOfSaleOrderTotals(cartTotal: "0",
                                                 orderTotal: "0",
                                                 taxTotal: "0",
                                                 orderTotalDecimal: 0,
                                                 customAmountsTotal: nil)

        // When / Then
        #expect(TotalsViewHelper().shouldShowCustomAmountsField(cart: cart, orderTotals: orderTotals) == false)
    }

    // MARK: - shouldShowReconnectingMessage tests

    @Test(arguments: [
        (CardPresentPaymentReaderConnectionStatus.reconnecting(.init(name: "", batteryLevel: nil)), PointOfSaleCardPaymentState.idle),
        (CardPresentPaymentReaderConnectionStatus.reconnecting(.init(name: "", batteryLevel: nil)), PointOfSaleCardPaymentState.acceptingCard),
        (CardPresentPaymentReaderConnectionStatus.reconnecting(.init(name: "", batteryLevel: nil)), PointOfSaleCardPaymentState.preparingReader)
    ])
    func test_shouldShowReconnectingMessage_returns_true_when_reconnecting_and_payment_not_actively_processing(
        readerConnectionStatus: CardPresentPaymentReaderConnectionStatus,
        paymentState: PointOfSaleCardPaymentState) {
            #expect(TotalsViewHelper().shouldShowReconnectingMessage(readerConnectionStatus: readerConnectionStatus,
                                                                     paymentState: PointOfSalePaymentState(card: paymentState, cash: .idle)))
    }

    @Test(arguments: [
        (CardPresentPaymentReaderConnectionStatus.reconnecting(.init(name: "", batteryLevel: nil)), PointOfSaleCardPaymentState.cardPaymentSuccessful),
        (CardPresentPaymentReaderConnectionStatus.reconnecting(.init(name: "", batteryLevel: nil)), PointOfSaleCardPaymentState.paymentError),
        (CardPresentPaymentReaderConnectionStatus.reconnecting(.init(name: "", batteryLevel: nil)), PointOfSaleCardPaymentState.processingPayment),
        (CardPresentPaymentReaderConnectionStatus.reconnecting(.init(name: "", batteryLevel: nil)), PointOfSaleCardPaymentState.validatingOrder),
        (CardPresentPaymentReaderConnectionStatus.reconnecting(.init(name: "", batteryLevel: nil)), PointOfSaleCardPaymentState.validatingOrderError)
    ])
    func test_shouldShowReconnectingMessage_returns_false_when_card_payment_ongoing(
        readerConnectionStatus: CardPresentPaymentReaderConnectionStatus,
        paymentState: PointOfSaleCardPaymentState) {
            #expect(TotalsViewHelper().shouldShowReconnectingMessage(readerConnectionStatus: readerConnectionStatus,
                                                                     paymentState: PointOfSalePaymentState(card: paymentState, cash: .idle)) == false)
    }

    @Test(arguments: [
        (CardPresentPaymentReaderConnectionStatus.connected(.init(name: "", batteryLevel: nil)), PointOfSaleCardPaymentState.idle),
        (CardPresentPaymentReaderConnectionStatus.connected(.init(name: "", batteryLevel: nil)), PointOfSaleCardPaymentState.acceptingCard),
        (CardPresentPaymentReaderConnectionStatus.connected(.init(name: "", batteryLevel: nil)), PointOfSaleCardPaymentState.preparingReader)
    ])
    func test_shouldShowReconnectingMessage_returns_false_when_reader_connected(
        readerConnectionStatus: CardPresentPaymentReaderConnectionStatus,
        paymentState: PointOfSaleCardPaymentState) {
            #expect(TotalsViewHelper().shouldShowReconnectingMessage(readerConnectionStatus: readerConnectionStatus,
                                                                     paymentState: PointOfSalePaymentState(card: paymentState, cash: .idle)) == false)
    }

    @Test(arguments: [
        (CardPresentPaymentReaderConnectionStatus.disconnected, PointOfSaleCardPaymentState.idle),
        (CardPresentPaymentReaderConnectionStatus.disconnected, PointOfSaleCardPaymentState.acceptingCard),
        (CardPresentPaymentReaderConnectionStatus.disconnected, PointOfSaleCardPaymentState.preparingReader)
    ])
    func test_shouldShowReconnectingMessage_returns_false_when_reader_disconnected(
        readerConnectionStatus: CardPresentPaymentReaderConnectionStatus,
        paymentState: PointOfSaleCardPaymentState) {
            #expect(TotalsViewHelper().shouldShowReconnectingMessage(readerConnectionStatus: readerConnectionStatus,
                                                                     paymentState: PointOfSalePaymentState(card: paymentState, cash: .idle)) == false)
    }

    // MARK: - shouldShowCollectCashPaymentButton reconnecting tests

    @Test(arguments: [
        PointOfSaleCardPaymentState.idle,
        PointOfSaleCardPaymentState.acceptingCard,
        PointOfSaleCardPaymentState.validatingOrderError,
        PointOfSaleCardPaymentState.paymentIntentCreationError
    ])
    func test_shouldShowCollectCashPaymentButton_returns_false_when_reconnecting(
        cardPaymentState: PointOfSaleCardPaymentState) {
            #expect(TotalsViewHelper().shouldShowCollectCashPaymentButton(orderState: .loaded(.init(cartTotal: "10",
                                                                                                    orderTotal: "10",
                                                                                                    taxTotal: "10",
                                                                                                    orderTotalDecimal: 10)),
                                                                          paymentState: PointOfSalePaymentState(card: cardPaymentState, cash: .idle),
                                                                          cardReaderConnectionStatus: .reconnecting(.init(name: "", batteryLevel: nil))) == false)
    }

    // MARK: - Bottom control state tests

    @Test
    func test_bottomControlState_when_tapToPay_unknown_and_reader_disconnected_then_returns_checkout_methods() {
        // Given
        let helper = TotalsViewHelper()

        // When
        let state = helper.bottomControlState(orderState: loadedOrderState,
                                              paymentState: idlePaymentState,
                                              cardReaderConnectionStatus: .disconnected,
                                              tapToPayAvailabilityState: .unknown,
                                              hasOtherPaymentMethodsAvailable: true,
                                              isTapToPayHeroVisible: false,
                                              isBluetoothReaderSelected: false)

        // Then
        #expect(state == .checkoutMethods([.cardReader, .cashPayment]))
    }

    @Test
    func test_bottomControlState_when_tapToPay_unavailable_and_reader_disconnected_then_returns_reader_and_other_methods() {
        // Given
        let helper = TotalsViewHelper()

        // When
        let state = helper.bottomControlState(orderState: loadedOrderState,
                                              paymentState: idlePaymentState,
                                              cardReaderConnectionStatus: .disconnected,
                                              tapToPayAvailabilityState: .unavailable(reason: .deviceNotSupported),
                                              hasOtherPaymentMethodsAvailable: true,
                                              isTapToPayHeroVisible: false,
                                              isBluetoothReaderSelected: false)

        // Then
        #expect(state == .readerAndOtherMethods)
    }

    @Test
    func test_bottomControlState_when_tapToPay_unavailable_and_reader_disconnected_without_other_methods_then_returns_reader_and_cash() {
        // Given
        let helper = TotalsViewHelper()

        // When
        let state = helper.bottomControlState(orderState: loadedOrderState,
                                              paymentState: idlePaymentState,
                                              cardReaderConnectionStatus: .disconnected,
                                              tapToPayAvailabilityState: .unavailable(reason: .deviceNotSupported),
                                              hasOtherPaymentMethodsAvailable: false,
                                              isTapToPayHeroVisible: false,
                                              isBluetoothReaderSelected: false)

        // Then
        #expect(state == .readerAndCash)
    }

    @Test
    func test_bottomControlState_when_tapToPay_state_missing_and_reader_disconnected_without_other_methods_then_returns_reader_and_cash() {
        // Given
        let helper = TotalsViewHelper()

        // When
        let state = helper.bottomControlState(orderState: loadedOrderState,
                                              paymentState: idlePaymentState,
                                              cardReaderConnectionStatus: .disconnected,
                                              tapToPayAvailabilityState: nil,
                                              hasOtherPaymentMethodsAvailable: false,
                                              isTapToPayHeroVisible: false,
                                              isBluetoothReaderSelected: false)

        // Then
        #expect(state == .readerAndCash)
    }

    @Test
    func test_bottomControlState_when_tapToPay_unavailable_and_reader_connected_accepting_card_without_other_methods_then_returns_cash_method() {
        // Given
        let helper = TotalsViewHelper()

        // When
        let state = helper.bottomControlState(orderState: loadedOrderState,
                                              paymentState: PointOfSalePaymentState(card: .acceptingCard, cash: .idle),
                                              cardReaderConnectionStatus: .connected(.init(name: "Reader", batteryLevel: 0.5)),
                                              tapToPayAvailabilityState: .unavailable(reason: .deviceNotSupported),
                                              hasOtherPaymentMethodsAvailable: false,
                                              isTapToPayHeroVisible: false,
                                              isBluetoothReaderSelected: false)

        // Then
        #expect(state == .checkoutMethods([.cashPayment]))
    }

    @Test
    func test_bottomControlState_when_tapToPay_available_and_hero_visible_then_returns_cash_and_other_methods() {
        // Given
        let helper = TotalsViewHelper()

        // When
        let state = helper.bottomControlState(orderState: loadedOrderState,
                                              paymentState: idlePaymentState,
                                              cardReaderConnectionStatus: .disconnected,
                                              tapToPayAvailabilityState: .available,
                                              hasOtherPaymentMethodsAvailable: true,
                                              isTapToPayHeroVisible: true,
                                              isBluetoothReaderSelected: false)

        // Then
        #expect(state == .cashAndOtherMethods)
    }

    @Test
    func test_bottomControlState_when_order_syncing_then_returns_hidden() {
        // Given
        let helper = TotalsViewHelper()

        // When
        let state = helper.bottomControlState(orderState: .syncing,
                                              paymentState: idlePaymentState,
                                              cardReaderConnectionStatus: .disconnected,
                                              tapToPayAvailabilityState: .unavailable(reason: .deviceNotSupported),
                                              hasOtherPaymentMethodsAvailable: true,
                                              isTapToPayHeroVisible: false,
                                              isBluetoothReaderSelected: false)

        // Then
        #expect(state == .hidden)
    }

    @Test
    func test_shouldShowCardReaderInOtherPaymentMethods_when_reader_button_on_strip_then_returns_false() {
        // Given
        let helper = TotalsViewHelper()

        // When / Then
        #expect(helper.shouldShowCardReaderInOtherPaymentMethods(bottomControlState: .readerAndOtherMethods) == false)
        #expect(helper.shouldShowCardReaderInOtherPaymentMethods(bottomControlState: .readerAndCash) == false)
    }

    @Test
    func test_shouldShowCardReaderInOtherPaymentMethods_when_reader_button_not_on_strip_then_returns_true() {
        // Given
        let helper = TotalsViewHelper()

        // When / Then
        #expect(helper.shouldShowCardReaderInOtherPaymentMethods(bottomControlState: .cashAndOtherMethods))
        #expect(helper.shouldShowCardReaderInOtherPaymentMethods(bottomControlState: .checkoutMethods([.cardReader, .cashPayment])))
        #expect(helper.shouldShowCardReaderInOtherPaymentMethods(bottomControlState: .hidden))
    }

    private var loadedOrderState: PointOfSaleOrderState {
        .loaded(.init(cartTotal: "10",
                      orderTotal: "10",
                      taxTotal: "0",
                      orderTotalDecimal: 10))
    }

    private var idlePaymentState: PointOfSalePaymentState {
        PointOfSalePaymentState(card: .idle, cash: .idle)
    }
}

extension TotalsViewHelperTests {
    @Test
    func test_showsPaymentStatusScreen_when_cash_payment_succeeded_then_returns_true() {
        let sut = TotalsViewHelper()

        let result = sut.showsPaymentStatusScreen(paymentState: PointOfSalePaymentState(card: .idle, cash: .paymentSuccess),
                                                  readerConnectionStatus: .disconnected,
                                                  inlineMessage: nil)

        #expect(result)
    }

    @MainActor
    @Test
    func test_showsPaymentStatusScreen_when_payment_is_cancelled_on_reader_then_returns_true() {
        let sut = TotalsViewHelper()

        let result = sut.showsPaymentStatusScreen(paymentState: PointOfSalePaymentState(card: .acceptingCard, cash: .idle),
                                                  readerConnectionStatus: .connected(Self.reader),
                                                  inlineMessage: Self.cancelledOnReaderMessage)

        #expect(result)
    }

    @MainActor
    @Test
    func test_showsPaymentStatusScreen_when_error_is_shown_with_order_totals_then_returns_false() {
        let sut = TotalsViewHelper()
        let message = PointOfSaleCardPresentPaymentMessageType.paymentIntentCreationError(
            viewModel: PointOfSaleCardPresentPaymentIntentCreationErrorMessageViewModel(error: CardReaderServiceError.paymentCapture(),
                                                                                        tryPaymentAgainButtonAction: {},
                                                                                        editOrderButtonAction: {}))

        let result = sut.showsPaymentStatusScreen(paymentState: PointOfSalePaymentState(card: .paymentIntentCreationError, cash: .idle),
                                                  readerConnectionStatus: .connected(Self.reader),
                                                  inlineMessage: message)

        #expect(!result)
    }

    @MainActor
    @Test
    func test_showsPaymentStatusScreen_when_reader_is_reconnecting_then_returns_false() {
        let sut = TotalsViewHelper()

        let result = sut.showsPaymentStatusScreen(paymentState: PointOfSalePaymentState(card: .acceptingCard, cash: .idle),
                                                  readerConnectionStatus: .reconnecting(Self.reader),
                                                  inlineMessage: Self.cancelledOnReaderMessage)

        #expect(!result)
    }

    @Test
    func test_showsPaymentStatusScreen_when_payment_is_processing_then_returns_false() {
        let sut = TotalsViewHelper()

        let result = sut.showsPaymentStatusScreen(paymentState: PointOfSalePaymentState(card: .processingPayment, cash: .idle),
                                                  readerConnectionStatus: .connected(Self.reader),
                                                  inlineMessage: .processing(viewModel: PointOfSaleCardPresentPaymentProcessingMessageViewModel()))

        #expect(!result)
    }
}

private extension TotalsViewHelperTests {
    static let reader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 0.5)

    @MainActor
    static var cancelledOnReaderMessage: PointOfSaleCardPresentPaymentMessageType {
        .cancelledOnReader(viewModel: PointOfSaleCardPresentPaymentCancelledOnReaderMessageViewModel(tryPaymentAgainButtonAction: {}))
    }
}
