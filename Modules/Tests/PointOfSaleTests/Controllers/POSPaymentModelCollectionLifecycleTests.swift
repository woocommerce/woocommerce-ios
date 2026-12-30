import Combine
import Foundation
import Testing
import enum Yosemite.CardReaderServiceError
import enum Yosemite.CollectOrderPaymentUseCaseError
import struct NetworkingCore.Order
import enum WooFoundationCore.WooAnalyticsStat
@testable import PointOfSale

/// Covers the merchant's card switch and payments made through a link after leaving Scan to Pay.
@MainActor
@Suite(.timeLimit(.minutes(5)))
struct POSPaymentModelCollectionLifecycleTests {
    private let service = MockCardPresentPaymentService()
    private let provider = MockPOSPaymentOrderProvider()
    private let verifier = MockPOSScanToPayVerifier()
    private let scanToPayHandler = MockPOSScanToPayHandler()
    private let cashHandler = MockPOSCashPaymentHandler()
    private let markAsPaidHandler = MockPOSMarkAsPaidHandler()
    private let tracker = MockPOSCollectOrderPaymentAnalyticsTracker()
    private let analytics = MockPOSAnalytics()
    private let cardSwitch = CardSwitch()
    private let order = Order.fake().copy(orderID: 42, total: "10.00")

    init() {
        provider.orderToReturn = order
        provider.totalDecimalToReturn = 10
        provider.scanToPayPaymentURL = URL(string: "https://example.com/pay")
    }

    // MARK: - Card switch

    @Test(arguments: [CardReaderConnectionMethod.bluetooth, .tapToPay], [POSCardPaymentSelectionMode.large, .compact])
    func test_startPayment_when_cards_are_off_and_reader_is_connected_then_does_not_use_reader(method: CardReaderConnectionMethod,
                                                                                               mode: POSCardPaymentSelectionMode) async {
        // Given
        cardSwitch.isOn = false
        service.connectedReader = .test
        let sut = makeSUT(method: method, mode: mode)

        // When
        await sut.startPayment()

        // Then
        #expect(!service.collectPaymentWasCalled)
        #expect(service.connectReaderCallCount == 0)
        #expect(!sut.isPaymentSessionActive)
    }

    @Test(arguments: [POSCardPaymentRail.bluetoothReader, .tapToPay])
    func test_startCardPayment_when_cards_are_off_then_does_not_connect_or_collect(rail: POSCardPaymentRail) async {
        // Given
        cardSwitch.isOn = false
        let sut = makeSUT()

        // When
        await sut.startCardPayment(with: rail)

        // Then
        #expect(!service.collectPaymentWasCalled)
        #expect(service.connectReaderCallCount == 0)
        #expect(!sut.isCardPaymentStartPending)
    }

    @Test(arguments: [true, false])
    func test_reader_connection_when_checkout_is_waiting_then_collects_only_with_cards_on(isCardOn: Bool) async {
        // Given
        let sut = makeSUT()
        await sut.startPayment()
        cardSwitch.isOn = isCardOn

        // When
        service.connectedReader = .test
        await settle()

        // Then
        #expect(service.collectPaymentWasCalled == isCardOn)
    }

    @Test
    func test_reader_reconnection_when_cards_are_off_then_does_not_collect() async {
        // Given
        cardSwitch.isOn = false
        service.connectedReader = .test
        let sut = makeSUT()
        await sut.startPayment()
        sut.observeReaderReconnection()

        // When
        service.connectedReader = nil
        await settle()
        service.connectedReader = .test
        await settle()

        // Then
        #expect(!service.collectPaymentWasCalled)
    }

    @Test
    func test_startPayment_when_cards_turn_off_during_cancellation_then_does_not_collect() async {
        // Given
        service.connectedReader = .test
        service.onCancelPaymentCalled = { [cardSwitch] in cardSwitch.isOn = false }
        let sut = makeSUT()

        // When
        await sut.startPayment()

        // Then
        #expect(!service.collectPaymentWasCalled)
        #expect(!sut.isPaymentSessionActive)
    }

    @Test
    func test_retry_when_cards_are_off_then_returns_to_checkout_without_collecting() async {
        // Given
        cardSwitch.isOn = false
        service.connectedReader = .test
        let sut = makeSUT(paymentState: PointOfSalePaymentState(card: .paymentError, cash: .idle))

        // When
        await sut.cancelThenCollectPayment()

        // Then
        #expect(!service.collectPaymentWasCalled)
        #expect(sut.paymentState == .idle)
    }

    @Test
    func test_unlock_when_cards_are_off_then_does_not_collect() async {
        // Given
        var isLocked = true
        service.connectedReader = .test
        let sut = makeSUT(paymentState: PointOfSalePaymentState(card: .acceptingCard, cash: .idle), isPOSLocked: { isLocked })
        sut.cancelCardPaymentForLock()
        cardSwitch.isOn = false
        isLocked = false

        // When
        await sut.restartCardPaymentAfterUnlock()

        // Then
        #expect(!service.collectPaymentWasCalled)
    }

    @Test
    func test_collectCashPayment_when_cards_are_off_then_completes_order() async throws {
        // Given
        cardSwitch.isOn = false
        let sut = makeSUT()
        await sut.startPayment()

        // When
        sut.startCashPayment()
        try await sut.collectCashPayment(changeDueAmount: nil)

        // Then
        #expect(cashHandler.completeCashPaymentReceivedOrder == order)
        #expect(sut.paymentState.cash == .paymentSuccess)
        #expect(verifier.checkPaymentStatusCallCount == 0)
    }

    // MARK: - Card switch changes during checkout

    @Test
    func test_cardPaymentAvailabilityChanged_when_cards_turn_off_while_waiting_for_card_then_cancels() async {
        // Given
        let sut = await makeSUTWaitingForCard()
        cardSwitch.isOn = false

        // When
        await sut.cardPaymentAvailabilityChanged()

        // Then
        #expect(sut.paymentState == .idle)
        #expect(sut.cardPresentPaymentInlineMessage == nil)
        #expect(!sut.isPaymentSessionActive)
    }

    @Test
    func test_cardPaymentAvailabilityChanged_when_card_is_read_during_cancel_then_keeps_payment() async {
        // Given
        let sut = await makeSUTWaitingForCard()
        cardSwitch.isOn = false
        service.onCancelPaymentCalled = { [service] in service.paymentEvent = .show(eventDetails: .processing) }

        // When
        await sut.cardPaymentAvailabilityChanged()

        // Then
        #expect(sut.paymentState.card == .processingPayment)
    }

    @Test
    func test_cardPaymentAvailabilityChanged_when_card_is_processing_then_does_not_cancel() async {
        // Given
        let sut = await makeSUTWaitingForCard()
        service.paymentEvent = .show(eventDetails: .processing)
        service.cancelPaymentCalled = false
        cardSwitch.isOn = false

        // When
        await sut.cardPaymentAvailabilityChanged()

        // Then
        #expect(!service.cancelPaymentCalled)
        #expect(sut.paymentState.card == .processingPayment)
    }

    @Test
    func test_cardPaymentAvailabilityChanged_when_cards_turn_on_then_collects_for_same_order() async {
        // Given
        cardSwitch.isOn = false
        service.connectedReader = .test
        let sut = makeSUT()
        await sut.startPayment()
        cardSwitch.isOn = true

        // When
        await sut.cardPaymentAvailabilityChanged()

        // Then
        #expect(service.spyCollectPaymentOrders == [order])
    }

    @Test
    func test_cardPaymentAvailabilityChanged_when_reader_has_no_payment_yet_then_clears_prompt() async {
        // Given
        let sut = await makeSUTWaitingForCard()
        cardSwitch.isOn = false
        service.onCancelPaymentCalled = { throw CardReaderServiceError.paymentCancellation(underlyingError: .noActivePaymentIntent) }

        // When
        await sut.cardPaymentAvailabilityChanged()

        // Then
        #expect(sut.paymentState == .idle)
        #expect(!sut.isPaymentSessionActive)
    }

    @Test
    func test_cardPaymentAvailabilityChanged_when_cards_turn_off_while_order_is_validated_then_ends_payment_task() async {
        // Given
        let sut = await makeSUTValidatingOrder()
        cardSwitch.isOn = false
        service.onCancelPaymentCalled = { throw CardReaderServiceError.paymentCancellation(underlyingError: .noActivePaymentIntent) }

        // When
        await sut.cardPaymentAvailabilityChanged()

        // Then
        #expect(service.cancelPaymentCallCount == 1)
        #expect(sut.paymentState == .idle)
    }

    @Test
    func test_cardPaymentAvailabilityChanged_when_cards_turn_on_again_during_cancel_then_keeps_payment_task() async {
        // Given
        let sut = await makeSUTValidatingOrder()
        cardSwitch.isOn = false
        service.onCancelPaymentCalled = { [cardSwitch] in
            cardSwitch.isOn = true
            throw CardReaderServiceError.paymentCancellation(underlyingError: .noActivePaymentIntent)
        }

        // When
        await sut.cardPaymentAvailabilityChanged()

        // Then
        #expect(service.cancelPaymentCallCount == 0)
        #expect(sut.paymentState.card == .validatingOrder)
    }

    @Test
    func test_cardPaymentAvailabilityChanged_when_cancel_fails_then_keeps_following_card_events() async {
        // Given
        let sut = await makeSUTWaitingForCard()
        cardSwitch.isOn = false
        service.onCancelPaymentCalled = { throw URLError(.timedOut) }

        // When
        await sut.cardPaymentAvailabilityChanged()
        service.paymentEvent = .show(eventDetails: .processing)

        // Then
        #expect(sut.paymentState.card == .processingPayment)
    }

    // MARK: - Free orders

    @Test
    func test_completeFreeOrder_when_total_is_zero_then_completes_once_without_payment() async throws {
        // Given
        cardSwitch.isOn = false
        provider.totalDecimalToReturn = 0
        var completionCount = 0
        let sut = makeSUT(freeOrderHandler: { [order] in
            completionCount += 1
            return order.copy(status: .completed)
        })

        // When
        try await sut.completeFreeOrder()
        try await sut.completeFreeOrder()

        // Then
        #expect(completionCount == 1)
        #expect(sut.paymentState.freeOrder == .completed)
        #expect(sut.paymentState.isSuccess)
        #expect(sut.paymentState.shownFullScreen)
        let completionEvents = analytics.events.filter { $0.eventName == WooAnalyticsStat.pointOfSaleFreeOrderCompleted.rawValue }
        #expect(completionEvents.count == 1)
        #expect(completionEvents.first?.properties["order_id"] as? Int64 == 42)
        #expect(!service.collectPaymentWasCalled)
        #expect(!cashHandler.completeCashPaymentCalled)
        #expect(!markAsPaidHandler.markOrderAsPaidCalled)
    }

    @Test
    func test_completeFreeOrder_when_total_is_positive_then_does_not_complete() async {
        // Given
        var completionCount = 0
        let sut = makeSUT(freeOrderHandler: { [order] in
            completionCount += 1
            return order
        })

        // When / Then
        await #expect(throws: POSPaymentError.self) { try await sut.completeFreeOrder() }
        #expect(completionCount == 0)
        #expect(sut.paymentState == .idle)
    }

    @Test
    func test_completeFreeOrder_when_request_fails_then_can_retry() async throws {
        // Given
        provider.totalDecimalToReturn = 0
        var shouldFail = true
        let sut = makeSUT(freeOrderHandler: { [order] in
            if shouldFail { throw URLError(.timedOut) }
            return order
        })

        // When
        await #expect(throws: URLError.self) { try await sut.completeFreeOrder() }
        let stateAfterFailure = sut.paymentState
        let tracksFailureAsCompletion = analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleFreeOrderCompleted.rawValue }
        shouldFail = false
        try await sut.completeFreeOrder()

        // Then
        #expect(stateAfterFailure == .idle)
        #expect(!tracksFailureAsCompletion)
        #expect(sut.paymentState.freeOrder == .completed)
    }

    @Test
    func test_completeFreeOrder_when_merchant_leaves_during_request_then_ignores_reply() async throws {
        // Given
        provider.totalDecimalToReturn = 0
        var leaveCheckout: (() -> Void)?
        let sut = makeSUT(freeOrderHandler: { [order] in
            leaveCheckout?()
            return order
        })
        leaveCheckout = { sut.reset() }

        // When
        try await sut.completeFreeOrder()

        // Then
        #expect(sut.paymentState == .idle)
    }

    // MARK: - Leaving Scan to Pay

    @Test
    func test_cancelScanToPayPayment_when_order_is_still_being_prepared_then_does_not_show_QR_or_poll() async {
        // Given
        let sut = makeSUT(pollInterval: 0)
        provider.onProvideScanToPayOrder = { [order] in
            await sut.cancelScanToPayPayment()
            return POSPaymentOrder(order: order, formattedTotal: "$10.00", totalDecimal: 10, paymentURL: URL(string: "https://example.com/pay"))
        }

        // When
        await sut.startScanToPayPayment()
        await settle()

        // Then
        #expect(sut.paymentState.scanToPay == .idle)
        #expect(sut.scanToPayURL == nil)
        #expect(verifier.checkPaymentStatusCallCount == 0)
    }

    @Test
    func test_cancelScanToPayPayment_when_paid_result_arrives_later_then_ignores_it() async {
        // Given
        let sut = makeSUT(pollInterval: 0)
        verifier.resultQueue = [.success(.paid(paidOrder))]

        // When
        await fireOnce { fire in
            verifier.onCheckPaymentStatusInFlight = {
                await sut.cancelScanToPayPayment()
                fire()
            }
            Task { await sut.startScanToPayPayment() }
        }
        await settle()

        // Then
        #expect(sut.paymentState.scanToPay == .idle)
        #expect(tracker.scanToPayOrders.isEmpty)
    }

    // MARK: - Order on hold

    @Test
    func test_startScanToPayPayment_when_order_is_on_hold_then_shows_on_hold_until_paid() async {
        // Given
        let sut = makeSUT(pollInterval: 0)
        verifier.resultQueue = [.success(.onHold), .success(.paid(paidOrder))]
        var statusBeforeSecondCheck: PointOfSaleScanToPayState?
        verifier.onCheckPaymentStatusCalled = { [verifier] in
            guard verifier.checkPaymentStatusCallCount == 2 else { return }
            statusBeforeSecondCheck = sut.paymentState.scanToPay
        }

        // When
        await fireOnce { fire in
            scanToPayHandler.onCompleteScanToPayOrderCalled = { fire() }
            Task { await sut.startScanToPayPayment() }
        }

        // Then
        #expect(statusBeforeSecondCheck == .showingQRCode(verification: .onHold))
        #expect(sut.paymentState.scanToPay == .paymentSuccess)
        #expect(tracker.scanToPayOrders.count == 1)
    }

    @Test
    func test_collectCashPayment_when_earlier_QR_order_is_on_hold_then_collects_cash() async throws {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        sut.startCashPayment()
        verifier.resultQueue = [.success(.onHold)]

        // When
        try await sut.collectCashPayment(changeDueAmount: nil)

        // Then
        #expect(cashHandler.completeCashPaymentCalled)
        #expect(sut.paymentState.cash == .paymentSuccess)
    }

    // MARK: - Card payment after the order went on hold

    @Test(arguments: [POSCardPaymentSelectionMode.large, .compact])
    func test_cancelScanToPayPayment_when_order_is_on_hold_then_waits_for_card_choice(mode: POSCardPaymentSelectionMode) async {
        // Given / When
        let sut = await makeSUTWaitingForCardChoice(mode: mode)

        // Then
        #expect(!service.collectPaymentWasCalled)
        #expect(!sut.isPaymentSessionActive)
        #expect(sut.isOrderOnHold)
        #expect(sut.paymentState == .idle)
        #expect(sut.cardPresentPaymentInlineMessage == nil)
    }

    @Test(arguments: [POSCardPaymentSelectionMode.large, .compact])
    func test_startPaymentWithConnectedReader_when_order_is_on_hold_then_collects_without_disconnecting(mode: POSCardPaymentSelectionMode) async {
        // Given a reader that the model did not connect itself
        let sut = await makeSUTWaitingForCardChoice(mode: mode)
        #expect(sut.lastConnectedMethod == nil)
        verifier.resultQueue = [.success(.onHold)]

        // When
        await sut.startPaymentWithConnectedReader()

        // Then
        #expect(service.spyCollectPaymentOrders == [order])
        #expect(service.spyCollectPaymentMethods == [.bluetooth])
        #expect(service.disconnectReaderCallCount == 0)
    }

    @Test
    func test_startPaymentWithConnectedReader_when_cards_are_off_then_does_not_collect() async {
        // Given
        let sut = await makeSUTWaitingForCardChoice()
        cardSwitch.isOn = false

        // When
        await sut.startPaymentWithConnectedReader()

        // Then
        #expect(!service.collectPaymentWasCalled)
        #expect(!sut.isPaymentSessionActive)
    }

    @Test(arguments: [POSCardPaymentSelectionMode.large, .compact])
    func test_connectCardReader_when_order_is_on_hold_then_still_waits_for_card_choice(mode: POSCardPaymentSelectionMode) async {
        // Given
        let sut = await makeSUTAfterCancelledQR(mode: mode)
        sut.observeReaderReconnection()
        await settle()
        verifier.resultQueue = onHoldResults

        // When
        sut.connectCardReader()
        await settle()

        // Then
        #expect(service.connectReaderCallCount == 1)
        #expect(verifier.checkPaymentStatusCallCount > 0)
        #expect(!service.collectPaymentWasCalled)
        #expect(!sut.isPaymentSessionActive)
    }

    @Test(arguments: [POSCardPaymentSelectionMode.large, .compact])
    func test_reader_reconnection_when_waiting_for_card_choice_then_still_waits(mode: POSCardPaymentSelectionMode) async {
        // Given
        let sut = await makeSUTWaitingForCardChoice(mode: mode)
        sut.observeReaderReconnection()
        verifier.resultQueue = onHoldResults

        // When
        service.connectedReader = nil
        await settle()
        service.connectedReader = .test
        await settle()

        // Then
        #expect(!service.collectPaymentWasCalled)
        #expect(!sut.isPaymentSessionActive)
        #expect(sut.isOrderOnHold)
    }

    @Test(arguments: [POSCardPaymentSelectionMode.large, .compact])
    func test_startCardPayment_when_reader_connects_after_card_choice_then_collects_order_on_hold(mode: POSCardPaymentSelectionMode) async {
        // Given
        let sut = await makeSUTAfterCancelledQR(mode: mode)
        sut.observeReaderReconnection()
        await settle()
        verifier.resultQueue = onHoldResults

        // When
        await sut.startCardPayment(with: .bluetoothReader)
        await settle()

        // Then
        #expect(service.connectReaderCallCount == 1)
        #expect(service.spyCollectPaymentOrders == [order])
        #expect(service.disconnectReaderCallCount == 0)
    }

    @Test
    func test_cancelScanToPayPayment_when_check_fails_after_polling_saw_hold_then_waits_for_card_choice() async {
        // Given
        service.connectedReader = .test
        let sut = makeSUT(pollInterval: 0)
        verifier.resultQueue = [.success(.onHold), .success(.pending), .failure(URLError(.notConnectedToInternet))]

        // When the cashier goes back during the second poll
        await fireOnce { fire in
            verifier.onCheckPaymentStatusInFlight = { [verifier] in
                guard verifier.checkPaymentStatusCallCount == 2 else { return }
                await sut.cancelScanToPayPayment()
                fire()
            }
            Task { await sut.startScanToPayPayment() }
        }
        await settle()

        // Then
        #expect(verifier.checkPaymentStatusCallCount == 3)
        #expect(!service.collectPaymentWasCalled)
        #expect(sut.isOrderOnHold)
    }

    @Test
    func test_startPayment_when_order_is_no_longer_on_hold_then_collects() async {
        // Given
        let sut = await makeSUTWaitingForCardChoice()
        verifier.resultQueue = [.success(.pending)]

        // When
        await sut.startPayment()

        // Then
        #expect(service.spyCollectPaymentOrders == [order])
        #expect(!sut.isOrderOnHold)
    }

    @Test
    func test_startPaymentWithConnectedReader_when_customer_paid_while_waiting_then_finishes_as_scan_to_pay() async {
        // Given
        let sut = await makeSUTWaitingForCardChoice()
        verifier.resultQueue = [.success(.paid(paidOrder))]

        // When
        await sut.startPaymentWithConnectedReader()
        await settle()

        // Then
        #expect(!service.collectPaymentWasCalled)
        #expect(sut.paymentState.scanToPay == .paymentSuccess)
        #expect(tracker.scanToPayOrders.count == 1)
    }

    @Test
    func test_startPayment_when_on_hold_check_is_running_then_keeps_showing_order_on_hold() async {
        // Given
        let sut = await makeSUTWaitingForCardChoice()
        verifier.resultQueue = [.success(.onHold)]
        var isOnHoldDuringCheck: Bool?
        verifier.onCheckPaymentStatusInFlight = { isOnHoldDuringCheck = sut.isOrderOnHold }

        // When
        await sut.startPayment()

        // Then
        #expect(isOnHoldDuringCheck == true)
        #expect(sut.isOrderOnHold)
    }

    @Test
    func test_cancelThenCollectPayment_when_cashier_chose_card_then_collects_again_without_new_choice() async {
        // Given
        let sut = await makeSUTWaitingForCardChoice()
        verifier.resultQueue = onHoldResults
        await sut.startPaymentWithConnectedReader()

        // When
        await sut.cancelThenCollectPayment()

        // Then
        #expect(service.spyCollectPaymentOrders == [order, order])
    }

    @Test
    func test_cancelThenCollectPayment_when_order_went_on_hold_after_automatic_start_then_waits_for_card_choice() async {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        service.connectedReader = .test
        verifier.resultQueue = [.success(.pending), .success(.onHold)]
        service.collectPaymentOverride = { [service] in
            service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: [.tap], cancelPayment: {}))
            return .success(CardPresentPaymentTransaction())
        }
        await sut.startPayment()
        #expect(sut.paymentState.card == .acceptingCard)

        // When
        await sut.cancelThenCollectPayment()

        // Then
        #expect(service.spyCollectPaymentOrders == [order])
        #expect(sut.paymentState == .idle)
        #expect(sut.cardPresentPaymentInlineMessage == nil)
        #expect(!sut.isPaymentSessionActive)
    }

    @Test
    func test_cancelCashPayment_when_cashier_chose_card_before_cash_then_waits_for_card_choice_again() async {
        // Given
        let sut = await makeSUTWaitingForCardChoice()
        verifier.resultQueue = onHoldResults
        service.collectPaymentOverride = { .success(CardPresentPaymentTransaction()) }
        await sut.startPaymentWithConnectedReader()
        sut.startCashPayment()

        // When
        await sut.cancelCashPayment()

        // Then
        #expect(service.spyCollectPaymentOrders == [order])
        #expect(!sut.isPaymentSessionActive)
    }

    @Test
    func test_startPayment_when_same_order_is_reopened_then_waits_and_next_order_collects() async {
        // Given
        let sut = await makeSUTWaitingForCardChoice()
        let nextOrder = order.copy(orderID: 43)

        // When
        sut.reset()
        verifier.resultQueue = [.success(.onHold)]
        await sut.startPayment()
        let collectedSameOrder = service.collectPaymentWasCalled
        let sameOrderIsOnHold = sut.isOrderOnHold
        sut.reset()
        provider.orderToReturn = nextOrder
        await sut.startPayment()

        // Then
        #expect(!collectedSameOrder)
        #expect(sameOrderIsOnHold)
        #expect(service.spyCollectPaymentOrders == [nextOrder])
        #expect(!sut.isOrderOnHold)
    }

    // MARK: - Payment through an earlier link

    @Test
    func test_collectCashPayment_when_customer_paid_after_cancelled_QR_then_finishes_as_scan_to_pay() async {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        sut.startCashPayment()
        let paidOrder = self.paidOrder
        verifier.resultQueue = [.success(.paid(paidOrder))]

        // When
        await fireOnce { fire in
            scanToPayHandler.onCompleteScanToPayOrderCalled = { fire() }
            Task { try? await sut.collectCashPayment(changeDueAmount: nil) }
        }

        // Then
        #expect(scanToPayHandler.spyCompleteScanToPayOrder == paidOrder)
        #expect(!cashHandler.completeCashPaymentCalled)
        #expect(sut.paymentState.cash == .idle)
        #expect(sut.paymentState.scanToPay == .paymentSuccess)
        #expect(tracker.scanToPayOrders.count == 1)
    }

    @Test
    func test_confirmMarkAsPaidPayment_when_customer_paid_after_cancelled_QR_then_finishes_as_scan_to_pay() async throws {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        sut.startMarkAsPaidPayment()
        verifier.resultQueue = [.success(.paid(paidOrder))]

        // When
        try await sut.confirmMarkAsPaidPayment(note: "Bank transfer")

        // Then
        #expect(!markAsPaidHandler.markOrderAsPaidCalled)
        #expect(sut.paymentState.markAsPaid == .idle)
        #expect(sut.paymentState.scanToPay == .paymentSuccess)
    }

    @Test
    func test_startPayment_when_customer_paid_after_cancelled_QR_then_does_not_collect_card() async {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        service.connectedReader = .test
        verifier.resultQueue = [.success(.paid(paidOrder))]

        // When
        await sut.startPayment()

        // Then
        #expect(!service.collectPaymentWasCalled)
        #expect(sut.paymentState.scanToPay == .paymentSuccess)
    }

    @Test
    func test_startPayment_when_check_fails_after_cancelled_QR_then_leaves_order_check_to_card_flow() async {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        service.connectedReader = .test
        verifier.resultQueue = [.failure(URLError(.notConnectedToInternet))]

        // When
        await sut.startPayment()

        // Then
        #expect(verifier.checkPaymentStatusCallCount == 1)
        #expect(service.spyCollectPaymentOrders == [order])
        #expect(sut.paymentState.scanToPay == .idle)
    }

    @Test
    func test_collectCashPayment_when_check_fails_after_cancelled_QR_then_blocks_until_check_succeeds() async throws {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        sut.startCashPayment()
        verifier.resultQueue = [.failure(URLError(.notConnectedToInternet)), .success(.pending)]

        // When
        await #expect(throws: URLError.self) {
            try await sut.collectCashPayment(changeDueAmount: nil)
        }
        let completedAfterFailure = cashHandler.completeCashPaymentCalled
        try await sut.collectCashPayment(changeDueAmount: nil)

        // Then
        #expect(!completedAfterFailure)
        #expect(cashHandler.completeCashPaymentCalled)
        #expect(sut.paymentState.cash == .paymentSuccess)
    }

    @Test
    func test_collectCashPayment_when_cart_was_reopened_after_cancelled_QR_then_still_checks_order() async throws {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        sut.reset()
        verifier.resultQueue = [.success(.paid(paidOrder))]

        // When
        try await sut.collectCashPayment(changeDueAmount: nil)

        // Then
        #expect(!cashHandler.completeCashPaymentCalled)
    }

    @Test
    func test_collectCashPayment_when_next_order_had_no_QR_then_does_not_check_order() async throws {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        sut.reset()
        provider.orderToReturn = order.copy(orderID: 43)

        // When
        try await sut.collectCashPayment(changeDueAmount: nil)

        // Then
        #expect(verifier.checkPaymentStatusCallCount == 0)
        #expect(cashHandler.completeCashPaymentCalled)
    }

    // MARK: - Check before the card is charged

    @Test
    func test_startPayment_when_order_had_no_QR_then_card_payment_has_no_check() async {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        sut.reset()
        provider.orderToReturn = order.copy(orderID: 43)
        let cardFlow = simulateCardRead()

        // When
        await sut.startPayment()

        // Then
        #expect(service.spyCardPaymentOrders.count == 1)
        #expect(service.spyCardPaymentOrders.first?.checkBeforeCharge == nil)
        #expect(verifier.checkPaymentStatusCallCount == 0)
        #expect(cardFlow.chargeCount == 1)
    }

    @Test(arguments: [POSScanToPayVerificationResult.pending, .onHold])
    func test_startPayment_when_QR_order_is_unpaid_after_card_read_then_charges_card(result: POSScanToPayVerificationResult) async {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        verifier.resultQueue = [.success(.pending), .success(result)]
        let cardFlow = simulateCardRead()

        // When
        await sut.startPayment()

        // Then
        #expect(verifier.checkPaymentStatusCallCount == 2)
        #expect(cardFlow.chargeCount == 1)
        #expect(sut.paymentState.scanToPay == .idle)
    }

    @Test
    func test_startPayment_when_customer_pays_through_link_during_card_read_then_finishes_as_scan_to_pay_without_charge() async {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        let paidOrder = self.paidOrder
        verifier.resultQueue = [.success(.pending), .success(.paid(paidOrder))]
        let cardFlow = simulateCardRead()

        // When
        await sut.startPayment()
        await settle()

        // Then
        #expect(cardFlow.chargeCount == 0)
        #expect(verifier.checkPaymentStatusCallCount == 2)
        #expect(scanToPayHandler.spyCompleteScanToPayOrder == paidOrder)
        #expect(tracker.scanToPayOrders.count == 1)
        #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .idle, scanToPay: .paymentSuccess))
        #expect(sut.cardPresentPaymentInlineMessage == nil)
    }

    @Test
    func test_startPayment_when_card_flow_finds_paid_order_itself_then_reloads_it_and_finishes_as_scan_to_pay() async {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        let paidOrder = self.paidOrder
        service.connectedReader = .test
        verifier.resultQueue = [.success(.pending), .success(.paid(paidOrder))]
        service.collectPaymentOverride = { [service] in
            service.paymentEvent = .show(eventDetails: .validatingOrder(cancelPayment: {}))
            throw CollectOrderPaymentUseCaseError.orderAlreadyPaid
        }

        // When
        await sut.startPayment()
        await settle()

        // Then
        #expect(scanToPayHandler.spyCompleteScanToPayOrder == paidOrder)
        #expect(tracker.scanToPayOrders.count == 1)
        #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .idle, scanToPay: .paymentSuccess))
    }

    @Test
    func test_startPayment_when_paid_order_cannot_be_reloaded_then_still_finishes_as_scan_to_pay() async {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        service.connectedReader = .test
        verifier.resultQueue = [.success(.pending), .failure(URLError(.notConnectedToInternet))]
        service.collectPaymentOverride = { throw CollectOrderPaymentUseCaseError.orderAlreadyPaid }

        // When
        await sut.startPayment()
        await settle()

        // Then
        #expect(tracker.scanToPayOrders.count == 1)
        #expect(sut.paymentState.scanToPay == .paymentSuccess)
    }

    @Test
    func test_startPayment_when_check_fails_after_card_read_then_does_not_charge() async {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        verifier.resultQueue = [.success(.pending), .failure(URLError(.notConnectedToInternet))]
        let cardFlow = simulateCardRead()

        // When
        await sut.startPayment()

        // Then
        #expect(cardFlow.chargeCount == 0)
        guard case .couldNotCheckOrderBeforeCharge = cardFlow.checkError as? CollectOrderPaymentUseCaseError else {
            Issue.record("Unexpected error: \(String(describing: cardFlow.checkError))")
            return
        }
        #expect(sut.paymentState.scanToPay == .idle)
    }

    @Test
    func test_startPayment_when_check_passes_time_limit_then_does_not_charge_and_ignores_late_answer() async {
        // Given
        let sut = await makeSUTAfterCancelledQR(checkBeforeChargeTimeLimit: .milliseconds(10))
        verifier.resultQueue = [.success(.pending), .success(.paid(paidOrder))]
        let cardFlow = simulateCardRead()
        var answerLate: CheckedContinuation<Void, Never>?
        verifier.onCheckPaymentStatusInFlight = { [verifier] in
            guard verifier.checkPaymentStatusCallCount == 2 else { return }
            await withCheckedContinuation { answerLate = $0 }
        }

        // When
        await sut.startPayment()
        let errorAtTimeLimit = cardFlow.checkError
        answerLate?.resume()
        await settle()

        // Then
        #expect(answerLate != nil)
        guard case .couldNotCheckOrderBeforeCharge(let underlyingError) = errorAtTimeLimit as? CollectOrderPaymentUseCaseError else {
            Issue.record("Unexpected error: \(String(describing: errorAtTimeLimit))")
            return
        }
        #expect((underlyingError as? URLError)?.code == .timedOut)
        #expect(cardFlow.chargeCount == 0)
        #expect(tracker.scanToPayOrders.isEmpty)
        #expect(sut.paymentState.scanToPay == .idle)
    }

    @Test
    func test_startPayment_when_checkout_is_reset_during_check_then_does_not_charge_or_finish_sale() async {
        // Given
        let sut = await makeSUTAfterCancelledQR()
        verifier.resultQueue = [.success(.pending), .success(.paid(paidOrder))]
        let cardFlow = simulateCardRead()
        verifier.onCheckPaymentStatusInFlight = { [verifier] in
            guard verifier.checkPaymentStatusCallCount == 2 else { return }
            sut.reset()
        }

        // When
        await sut.startPayment()
        await settle()

        // Then
        #expect(cardFlow.checkError != nil)
        #expect(cardFlow.chargeCount == 0)
        #expect(tracker.scanToPayOrders.isEmpty)
        #expect(sut.paymentState == .idle)
    }
}

private extension POSPaymentModelCollectionLifecycleTests {
    @MainActor
    final class CardSwitch {
        var isOn = true
    }

    @MainActor
    final class CardFlow {
        var chargeCount = 0
        var checkError: Error?
    }

    /// Connects a reader that reads a card, runs the check for the order and charges the card only if the check passes.
    func simulateCardRead() -> CardFlow {
        let cardFlow = CardFlow()
        service.connectedReader = .test
        service.collectPaymentOverride = { [service] in
            service.paymentEvent = .show(eventDetails: .processing)
            do {
                try await service.spyCardPaymentOrders.last?.checkBeforeCharge?()
            } catch {
                cardFlow.checkError = error
                throw error
            }
            cardFlow.chargeCount += 1
            return .success(CardPresentPaymentTransaction())
        }
        return cardFlow
    }

    var paidOrder: Order {
        order.copy(status: .processing, datePaid: Date(), paymentMethodTitle: "Stripe")
    }

    func makeSUT(method: CardReaderConnectionMethod = .bluetooth,
                 mode: POSCardPaymentSelectionMode = .large,
                 paymentState: PointOfSalePaymentState = .idle,
                 freeOrderHandler: (@MainActor () async throws -> Order)? = nil,
                 pollInterval: TimeInterval = 3,
                 checkBeforeChargeTimeLimit: Duration = .seconds(10),
                 isPOSLocked: @escaping @MainActor () -> Bool = { false }) -> POSPaymentModel {
        POSPaymentModel(cardPresentPaymentService: service,
                        orderProvider: provider,
                        cashPaymentHandler: cashHandler,
                        scanToPayHandler: scanToPayHandler,
                        scanToPayVerifier: verifier,
                        markAsPaidHandler: markAsPaidHandler,
                        freeOrderHandler: freeOrderHandler,
                        receiptSender: MockPOSReceiptSender(),
                        configuration: .cart(onNewOrder: {}, onEditOrder: {}),
                        analytics: analytics,
                        collectOrderPaymentAnalyticsTracker: tracker,
                        celebration: MockPaymentCaptureCelebration(),
                        scanToPayPollInterval: pollInterval,
                        checkBeforeChargeTimeLimit: checkBeforeChargeTimeLimit,
                        preferredConnectionMethod: method,
                        cardPaymentSelectionMode: mode,
                        paymentState: paymentState,
                        isPOSLocked: isPOSLocked,
                        isCardPaymentEnabled: { [cardSwitch] in cardSwitch.isOn })
    }

    func makeSUTWaitingForCard() async -> POSPaymentModel {
        service.connectedReader = .test
        service.collectPaymentOverride = { [service] in
            service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: [.tap], cancelPayment: {}))
            return .success(CardPresentPaymentTransaction())
        }
        let sut = makeSUT()
        await sut.startPayment()
        #expect(sut.paymentState.card == .acceptingCard)
        return sut
    }

    func makeSUTValidatingOrder() async -> POSPaymentModel {
        service.connectedReader = .test
        service.collectPaymentOverride = { [service] in
            service.paymentEvent = .show(eventDetails: .validatingOrder(cancelPayment: {}))
            return .success(CardPresentPaymentTransaction())
        }
        let sut = makeSUT()
        await sut.startPayment()
        #expect(sut.paymentState.card == .validatingOrder)
        return sut
    }

    var onHoldResults: [Result<POSScanToPayVerificationResult, Error>] {
        Array(repeating: .success(.onHold), count: 10)
    }

    /// The reader stays connected while the cashier leaves the QR code of an order that is on hold.
    func makeSUTWaitingForCardChoice(mode: POSCardPaymentSelectionMode = .large) async -> POSPaymentModel {
        service.connectedReader = .test
        let sut = makeSUT(mode: mode)
        await sut.startScanToPayPayment()
        verifier.resultQueue = [.success(.onHold)]
        await sut.cancelScanToPayPayment()
        return sut
    }

    func makeSUTAfterCancelledQR(mode: POSCardPaymentSelectionMode = .large,
                                 checkBeforeChargeTimeLimit: Duration = .seconds(10)) async -> POSPaymentModel {
        let sut = makeSUT(mode: mode, checkBeforeChargeTimeLimit: checkBeforeChargeTimeLimit)
        await sut.startScanToPayPayment()
        await sut.cancelScanToPayPayment()
        #expect(sut.paymentState == .idle)
        return sut
    }

    /// Lets the main actor tasks that reader status changes start run to completion.
    func settle() async {
        for _ in 0..<20 {
            await Task.yield()
        }
    }
}

private extension CardPresentPaymentCardReader {
    static let test = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
}
