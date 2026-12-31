import Testing
import Foundation
import Combine
import enum Yosemite.CardReaderDisplayMessage
import struct Yosemite.CardReaderInput
import struct Yosemite.Order
import struct Yosemite.Address
import struct Yosemite.ReceiptStoreInformation
import struct Yosemite.CardPresentTransactionDetails
import struct Yosemite.ReceiptCashDetails
import protocol Yosemite.ReceiptPrinterServiceProtocol
import protocol Yosemite.PaymentCaptureCelebrationProtocol
import enum WooFoundationCore.WooAnalyticsStat
@testable import PointOfSale

@Suite(.timeLimit(.minutes(5)))
struct POSPaymentModelTests {

    @Test(arguments: [
        (CardReaderDisplayMessage.RetryPrompt.anotherCard, "Retry with another card", "Retry with another card"),
        (.anotherReadMethod, "Retry tapping, inserting or swiping your card", "Retry inserting your card")
    ])
    @MainActor
    func test_payment_when_reader_requests_input_again_then_keeps_retry_guidance_until_card_inserted(
        prompt: CardReaderDisplayMessage.RetryPrompt,
        expectedMessage: String,
        insertOnlyMessage: String
    ) async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)
        await sut.startPayment()
        service.paymentEvent = .show(eventDetails: .displayReaderMessage(message: .retryPrompt(prompt, "Reader text")))
        let initialMessage = sut.cardPresentPaymentInlineMessage
        #expect(sut.paymentState.card == .acceptingCard)
        #expect(sut.paymentState.allowsCashPayment)

        // When
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: [.tap, .insert, .swipe], cancelPayment: {}))
        let firstInputMessage = sut.cardPresentPaymentInlineMessage
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: .insert, cancelPayment: {}))

        // Then
        guard case .tapSwipeOrInsertCard(let firstInput) = firstInputMessage else {
            Issue.record("Expected a card input prompt")
            return
        }
        guard case .tapSwipeOrInsertCard(let initial) = initialMessage else {
            Issue.record("Expected an immediate retry instruction")
            return
        }
        #expect(initial.title == "Ready for payment")
        #expect(initial.message == expectedMessage)
        #expect(firstInput.title == "Ready for payment")
        #expect(firstInput.message == expectedMessage)
        #expect(sut.paymentState.card == .acceptingCard)
        #expect(sut.paymentState.allowsCashPayment)
        guard case .tapSwipeOrInsertCard(let viewModel) = sut.cardPresentPaymentInlineMessage else {
            Issue.record("Expected a card input prompt")
            return
        }
        #expect(viewModel.title == "Ready for payment")
        #expect(viewModel.message == insertOnlyMessage)

        service.paymentEvent = .show(eventDetails: .cardInserted(cancelPayment: {}))
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: .tap, cancelPayment: {}))
        #expect(sut.cardPresentPaymentInlineMessage == .tapSwipeOrInsertCard(viewModel: .init(inputMethods: .tap)))
    }

    @Test(arguments: [
        (CardReaderInput.tap, "Retry tapping your card"),
        (CardReaderInput.swipe, "Retry swiping your card"),
        (CardReaderInput([.tap, .insert]), "Retry tapping or inserting your card"),
        (CardReaderInput([.tap, .swipe]), "Retry tapping or swiping your card"),
        (CardReaderInput([.insert, .swipe]), "Retry inserting or swiping your card")
    ])
    @MainActor
    func test_retryMessage_when_reader_limits_input_then_only_lists_available_methods(methods: CardReaderInput, expected: String) async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)
        await sut.startPayment()
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: methods, cancelPayment: {}))

        // When
        service.paymentEvent = .show(eventDetails: .displayReaderMessage(message: .retryPrompt(.anotherReadMethod, "Reader text")))

        // Then
        guard case .tapSwipeOrInsertCard(let viewModel) = sut.cardPresentPaymentInlineMessage else {
            Issue.record("Expected a card input prompt")
            return
        }
        #expect(viewModel.message == expected)
    }

    @Test @MainActor
    func test_payment_when_reader_replaces_retry_guidance_with_a_transient_message_then_restores_normal_input_prompt() async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)
        await sut.startPayment()
        service.paymentEvent = .show(eventDetails: .displayReaderMessage(message: .retryPrompt(.anotherCard, "Try Another Card")))

        // When
        service.paymentEvent = .show(eventDetails: .displayReaderMessage(message: .generic("Remove Card")))
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: .tap, cancelPayment: {}))

        // Then
        #expect(sut.cardPresentPaymentInlineMessage == .tapSwipeOrInsertCard(viewModel: .init(inputMethods: .tap)))
    }

    @Test(arguments: [PointOfSaleCardPaymentState.preparingReader, .acceptingCard, .cardInserted]) @MainActor
    func test_restartCardPaymentAfterUnlock_when_lock_cancelled_card_payment_then_restarts_on_checkout(card: PointOfSaleCardPaymentState) async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        var returnedToCart = false
        var isLocked = true
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: provider,
                                        configuration: .cart(onNewOrder: {}, onEditOrder: { returnedToCart = true }),
                                        paymentState: PointOfSalePaymentState(card: card, cash: .idle),
                                        isPOSLocked: { isLocked })

        // When
        sut.cancelCardPaymentForLock()
        isLocked = false
        await sut.restartCardPaymentAfterUnlock()

        // Then
        #expect(service.cancelPaymentCalled)
        #expect(service.spyCollectPaymentOrders.count == 1)
        #expect(!returnedToCart)
    }

    @Test(arguments: [PointOfSalePaymentState.idle,
                      PointOfSalePaymentState(card: .validatingOrder, cash: .idle),
                      PointOfSalePaymentState(card: .processingPayment, cash: .idle),
                      PointOfSalePaymentState(card: .paymentError, cash: .idle),
                      PointOfSalePaymentState(card: .acceptingCard, cash: .collectingCash),
                      PointOfSalePaymentState(card: .cardPaymentSuccessful, cash: .idle)]) @MainActor
    func test_cancelCardPaymentForLock_when_card_payment_cannot_be_cancelled_then_keeps_payment_after_unlock(state: PointOfSalePaymentState) async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        var isLocked = true
        let sut = makePaymentController(cardPresentPaymentService: service, paymentState: state, isPOSLocked: { isLocked })

        // When
        sut.cancelCardPaymentForLock()
        isLocked = false
        await sut.restartCardPaymentAfterUnlock()

        // Then
        #expect(!service.cancelPaymentCalled)
        #expect(!service.collectPaymentWasCalled)
        #expect(sut.paymentState == state)
    }

    @Test @MainActor
    func test_restartCardPaymentAfterUnlock_when_lock_cancellation_fails_then_does_not_restart() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        let state = PointOfSalePaymentState(card: .acceptingCard, cash: .idle)
        var isLocked = true
        let sut = makePaymentController(cardPresentPaymentService: service, paymentState: state, isPOSLocked: { isLocked })
        service.onCancelPaymentCalled = { throw CancellationError() }

        // When
        sut.cancelCardPaymentForLock()
        isLocked = false
        await sut.restartCardPaymentAfterUnlock()

        // Then
        #expect(!service.collectPaymentWasCalled)
        #expect(sut.paymentState == state)
    }

    @Test @MainActor
    func test_restartCardPaymentAfterUnlock_when_card_is_read_before_cancellation_then_keeps_processing() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        var isLocked = true
        let sut = makePaymentController(cardPresentPaymentService: service, orderProvider: provider, isPOSLocked: { isLocked })
        await sut.startPayment()
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: [.tap, .swipe, .insert], cancelPayment: {}))
        service.onCancelPaymentCalled = {
            service.paymentEvent = .show(eventDetails: .processing)
        }

        // When
        sut.cancelCardPaymentForLock()
        isLocked = false
        await sut.restartCardPaymentAfterUnlock()

        // Then
        #expect(sut.paymentState.card == .processingPayment)
        #expect(service.spyCollectPaymentOrders.count == 1)
    }

    @Test @MainActor
    func test_cancelCardPaymentForLock_when_order_validation_reaches_reader_while_locked_then_cancels_and_restarts_after_unlock() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        var isLocked = true
        let sut = makePaymentController(cardPresentPaymentService: service, orderProvider: provider, isPOSLocked: { isLocked })
        await sut.startPayment()
        service.paymentEvent = .show(eventDetails: .validatingOrder(cancelPayment: {}))
        var lockCancellationCount = 0
        service.onCancelPaymentCalled = { lockCancellationCount += 1 }

        // When
        sut.cancelCardPaymentForLock()
        let cancellationCountDuringValidation = lockCancellationCount
        service.paymentEvent = .show(eventDetails: .preparingForPayment(cancelPayment: {}))
        while lockCancellationCount == 0 {
            await Task.yield()
        }
        let cancellationCountAfterReachingReader = lockCancellationCount
        isLocked = false
        await sut.restartCardPaymentAfterUnlock()

        // Then
        #expect(cancellationCountDuringValidation == 0)
        #expect(cancellationCountAfterReachingReader == 1)
        #expect(service.spyCollectPaymentOrders.count == 2)
    }

    @Test @MainActor
    func test_restartCardPaymentAfterUnlock_when_POS_locks_again_before_cancellation_completes_then_restarts_only_after_next_unlock() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        var isLocked = true
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: provider,
                                        paymentState: PointOfSalePaymentState(card: .acceptingCard, cash: .idle),
                                        isPOSLocked: { isLocked })
        var pendingCancellation: CheckedContinuation<Void, Never>?
        service.onCancelPaymentCalled = { await withCheckedContinuation { pendingCancellation = $0 } }
        sut.cancelCardPaymentForLock()
        isLocked = false
        let firstUnlock = Task { await sut.restartCardPaymentAfterUnlock() }
        while pendingCancellation == nil {
            await Task.yield()
        }

        // When
        var cancellationCountDuringSecondLock = 0
        service.onCancelPaymentCalled = {
            cancellationCountDuringSecondLock += 1
            throw CancellationError()
        }
        isLocked = true
        sut.cancelCardPaymentForLock()
        pendingCancellation?.resume()
        await firstUnlock.value
        let collectCountWhileLocked = service.spyCollectPaymentOrders.count
        service.onCancelPaymentCalled = nil
        isLocked = false
        await sut.restartCardPaymentAfterUnlock()

        // Then
        #expect(cancellationCountDuringSecondLock == 0)
        #expect(collectCountWhileLocked == 0)
        #expect(service.spyCollectPaymentOrders.count == 1)
    }

    @Test @MainActor
    func test_restartCardPaymentAfterUnlock_when_cash_starts_before_cancellation_completes_then_does_not_restart_card_payment() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        var isLocked = true
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        paymentState: PointOfSalePaymentState(card: .acceptingCard, cash: .idle),
                                        isPOSLocked: { isLocked })
        var pendingCancellation: CheckedContinuation<Void, Never>?
        service.onCancelPaymentCalled = { await withCheckedContinuation { pendingCancellation = $0 } }
        sut.cancelCardPaymentForLock()
        isLocked = false
        let unlock = Task { await sut.restartCardPaymentAfterUnlock() }
        while pendingCancellation == nil {
            await Task.yield()
        }

        // When
        sut.startCashPayment()
        pendingCancellation?.resume()
        await unlock.value

        // Then
        #expect(!service.collectPaymentWasCalled)
        #expect(sut.paymentState.cash == .collectingCash)
    }

    // MARK: - Payment starts that end without a payment

    @Test @MainActor
    func test_start_card_payment_when_tap_to_pay_order_total_is_zero_then_session_ends_and_card_reader_can_start() async {
        // Given
        let service = MockCardPresentPaymentService()
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "0.00")
        provider.totalDecimalToReturn = 0
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: provider,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .compact)

        // When
        await sut.startCardPayment(with: .tapToPay)
        await waitUntil(false) { sut.isCardPaymentStartPending }

        // Then
        #expect(!sut.isPaymentSessionActive)
        #expect(!service.collectPaymentWasCalled)
        #expect(sut.paymentState.card == .idle)

        // When
        await sut.startCardPayment(with: .bluetoothReader)
        await waitUntil(false) { sut.isCardPaymentStartPending }

        // Then
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
        #expect(service.connectReaderCallCount == 2)
    }

    @Test @MainActor
    func test_start_card_payment_when_tap_to_pay_connect_fails_then_session_ends_and_next_tap_connects_again() async {
        // Given
        let service = MockCardPresentPaymentService()
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        service.connectReaderOverride = { throw NSError(domain: "test", code: 1) }
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: provider,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .compact)

        // When
        await sut.startCardPayment(with: .tapToPay)
        #expect(sut.isCardPaymentStartPending)
        await waitUntil(false) { sut.isCardPaymentStartPending }

        // Then
        #expect(!sut.isPaymentSessionActive)

        // When
        service.connectReaderOverride = nil
        await fireOnce { fire in
            service.onCollectPaymentCalled = { fire() }
            Task { await sut.startCardPayment(with: .tapToPay) }
        }

        // Then
        #expect(service.connectReaderCallCount == 2)
        #expect(service.spyCollectPaymentMethods == [.tapToPay])
    }

    @Test @MainActor
    func test_start_card_payment_when_tap_to_pay_connect_is_canceled_then_session_ends() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectReaderResult = .canceled
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .compact)

        // When
        await sut.startCardPayment(with: .tapToPay)
        await waitUntil(false) { sut.isCardPaymentStartPending }

        // Then
        #expect(!sut.isPaymentSessionActive)
        #expect(sut.lastConnectedMethod == nil)
    }

    @Test(arguments: [false, true]) @MainActor
    func test_start_card_payment_waits_for_status_after_successful_connect(preconnect: Bool) async {
        // Given
        let service = MockCardPresentPaymentService()
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        let reader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        service.connectReaderOverride = { .connected(reader) }
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: provider,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .compact)
        if preconnect {
            sut.connectTapToPayReader()
        }

        // When the connect returns before the status publisher delivers its update
        await sut.startCardPayment(with: .tapToPay)
        await sut.paymentStartConnectTask?.value

        // Then
        #expect(sut.isCardPaymentStartPending)
        #expect(!service.collectPaymentWasCalled)
        await fireOnce { fire in
            service.onCollectPaymentCalled = { fire() }
            service.connectedReader = reader
        }
        #expect(service.connectReaderCallCount == 1)
        #expect(service.spyCollectPaymentMethods == [.tapToPay])
    }

    // MARK: - Order fetch before Tap to Pay

    @MainActor
    private final class FetchRecorder {
        var canSkipFetch: [Bool] = []
    }

    @MainActor
    private func makeTapToPayController(service: MockCardPresentPaymentService,
                                        recorder: FetchRecorder,
                                        selectionMode: POSCardPaymentSelectionMode = .large) -> POSPaymentModel {
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(orderID: 456, status: .autoDraft, total: "10.00")
        provider.totalDecimalToReturn = 10
        service.collectPaymentOverride = { [weak service] in
            recorder.canSkipFetch.append(service?.spyCardPaymentOrders.last?.canSkipFetch() == true)
            return .cancellation
        }
        return makePaymentController(cardPresentPaymentService: service,
                                     orderProvider: provider,
                                     preferredConnectionMethod: .tapToPay,
                                     cardPaymentSelectionMode: selectionMode)
    }

    @MainActor
    private func connectTapToPay(_ sut: POSPaymentModel, service: MockCardPresentPaymentService) async {
        let reader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        service.connectReaderOverride = { [weak service] in
            service?.connectedReader = reader
            return .connected(reader)
        }
        sut.connectTapToPayReader()
        await waitUntil(.tapToPay) { sut.lastConnectedMethod }
    }

    @Test(arguments: [POSCardPaymentSelectionMode.compact, .large]) @MainActor
    func test_start_card_payment_when_tap_to_pay_is_connected_for_new_order_then_only_first_attempt_can_skip_fetch(
        selectionMode: POSCardPaymentSelectionMode) async {
        // Given
        let service = MockCardPresentPaymentService()
        let recorder = FetchRecorder()
        let sut = makeTapToPayController(service: service, recorder: recorder, selectionMode: selectionMode)
        await connectTapToPay(sut, service: service)
        await sut.startPayment(orderCreatedAt: .now)

        // When
        await sut.startCardPayment(with: .tapToPay)
        await sut.cancelThenCollectPayment()

        // Then
        #expect(recorder.canSkipFetch == [true, false])
    }

    @Test @MainActor
    func test_start_card_payment_when_tap_to_pay_connects_after_tap_then_requires_fetch() async {
        // Given
        let service = MockCardPresentPaymentService()
        let recorder = FetchRecorder()
        let reader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        service.connectReaderOverride = { .connected(reader) }
        let sut = makeTapToPayController(service: service, recorder: recorder)
        await sut.startPayment(orderCreatedAt: .now)

        // When
        await sut.startCardPayment(with: .tapToPay)
        await sut.paymentStartConnectTask?.value
        await fireOnce { fire in
            service.onCollectPaymentCalled = { fire() }
            service.connectedReader = reader
        }

        // Then
        #expect(recorder.canSkipFetch == [false])
    }

    @Test @MainActor
    func test_start_card_payment_when_returning_from_cash_to_tap_to_pay_then_requires_fetch() async {
        // Given
        let service = MockCardPresentPaymentService()
        let recorder = FetchRecorder()
        let sut = makeTapToPayController(service: service, recorder: recorder)
        await connectTapToPay(sut, service: service)
        await sut.startPayment(orderCreatedAt: .now)
        sut.startCashPayment()
        await sut.cancelCashPayment()

        // When
        await sut.startCardPayment(with: .tapToPay)

        // Then
        #expect(recorder.canSkipFetch == [false])
    }

    @Test @MainActor
    func test_reset_records_a_successful_connection_that_finishes_after_checkout_leaves() async {
        // Given
        let service = MockCardPresentPaymentService()
        let reader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .compact)
        var finishConnect: CheckedContinuation<Void, Never>?
        await fireOnce { fire in
            service.connectReaderOverride = {
                await withCheckedContinuation { continuation in
                    finishConnect = continuation
                    fire()
                }
                service.connectedReader = reader
                return .connected(reader)
            }
            Task { await sut.startCardPayment(with: .tapToPay) }
        }
        let connection = sut.paymentStartConnectTask

        // When
        sut.reset()
        finishConnect?.resume()
        await connection?.value

        // Then
        #expect(sut.lastConnectedMethod == .tapToPay)
        #expect(!sut.isPaymentSessionActive)
        #expect(!service.collectPaymentWasCalled)
    }

    @Test @MainActor
    func test_suppressed_tap_to_pay_discovery_failure_ends_the_pending_start() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectReaderOverride = {
            await withCheckedContinuation { continuation in
                service.paymentEvent = .show(eventDetails: .scanningFailed(error: NSError(domain: "test", code: 1),
                                                                         endSearch: { continuation.resume(returning: .canceled) }))
            }
        }
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .compact)

        // When
        await sut.startCardPayment(with: .tapToPay)
        await sut.paymentStartConnectTask?.value

        // Then
        #expect(!sut.isPaymentSessionActive)
        #expect(!sut.isCardPaymentStartPending)
        #expect(sut.cardPresentPaymentAlertViewModel == nil)
    }

    @Test(arguments: [POSCardPaymentSelectionMode.compact, .large]) @MainActor
    func test_start_card_payment_when_tap_to_pay_reader_is_disconnecting_then_tap_ends_and_next_tap_starts(
        mode: POSCardPaymentSelectionMode) async {
        // Given
        let service = MockCardPresentPaymentService()
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        service.connectionStatus = .disconnecting
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: provider,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: mode)

        // When
        await sut.startCardPayment(with: .tapToPay)

        // Then
        #expect(!sut.isPaymentSessionActive)
        #expect(!sut.isCardPaymentStartPending)

        // When
        service.connectionStatus = .disconnected
        await fireOnce { fire in
            service.onCollectPaymentCalled = { fire() }
            Task { await sut.startCardPayment(with: .tapToPay) }
        }

        // Then
        #expect(service.spyCollectPaymentMethods == [.tapToPay])
    }

    @Test @MainActor
    func test_start_card_payment_when_large_layout_tap_to_pay_reader_drops_during_cancel_then_session_ends() async {
        // Given
        let service = MockCardPresentPaymentService()
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        service.connectedReader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: provider,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .large)
        service.onCancelPaymentCalled = {
            service.connectedReader = nil
        }

        // When
        await sut.startCardPayment(with: .tapToPay)
        await waitUntil(false) { sut.isCardPaymentStartPending }

        // Then
        #expect(!sut.isPaymentSessionActive)
        #expect(!service.collectPaymentWasCalled)
    }

    @Test @MainActor
    func test_isCardPaymentStartPending_when_card_reader_connect_is_running_then_true_until_it_ends() async {
        // Given
        let service = MockCardPresentPaymentService()
        var finishConnect: CheckedContinuation<Void, Never>?
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .compact)
        await fireOnce { fire in
            service.connectReaderOverride = {
                await withCheckedContinuation { continuation in
                    finishConnect = continuation
                    fire()
                }
                return .canceled
            }
            Task { await sut.startCardPayment(with: .bluetoothReader) }
        }

        // Then
        #expect(sut.isCardPaymentStartPending)

        // When
        finishConnect?.resume()
        await waitUntil(false) { sut.isCardPaymentStartPending }

        // Then
        #expect(!sut.isPaymentSessionActive)
    }

    @Test @MainActor
    func test_isCardPaymentStartPending_when_bluetooth_reader_is_awaited_on_checkout_entry_then_false() async {
        // Given
        let sut = makePaymentController(preferredConnectionMethod: .bluetooth, cardPaymentSelectionMode: .large)

        // When
        await sut.startPayment()

        // Then
        #expect(sut.isPaymentSessionActive)
        #expect(!sut.isCardPaymentStartPending)
    }

    @Test @MainActor
    func test_deactivate_when_tap_to_pay_start_is_waiting_for_reader_then_session_ends() async {
        // Given
        let service = MockCardPresentPaymentService()
        var finishConnect: CheckedContinuation<Void, Never>?
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .compact)
        await fireOnce { fire in
            service.connectReaderOverride = {
                await withCheckedContinuation { continuation in
                    finishConnect = continuation
                    fire()
                }
                return .connected(CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1))
            }
            Task { await sut.startCardPayment(with: .tapToPay) }
        }
        #expect(sut.isCardPaymentStartPending)
        let deactivatedConnectTask = sut.paymentStartConnectTask

        // When
        sut.deactivate()

        // Then
        #expect(!sut.isPaymentSessionActive)
        #expect(!sut.isCardPaymentStartPending)

        // When a Bluetooth reader connects, and only then the connect of the deactivated start finishes
        service.connectReaderOverride = nil
        await sut.startCardPayment(with: .bluetoothReader)
        await waitUntil(false) { sut.isCardPaymentStartPending }
        finishConnect?.resume()
        await deactivatedConnectTask?.value

        // Then
        #expect(sut.lastConnectedMethod == .bluetooth)
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
    }

    @Test @MainActor
    func test_cancelCardPaymentsOnboarding_when_tap_to_pay_start_shows_onboarding_then_session_ends() async {
        // Given
        let service = MockCardPresentPaymentService()
        var finishConnect: CheckedContinuation<Void, Never>?
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .compact)
        await fireOnce { fire in
            service.connectReaderOverride = {
                service.paymentEvent = .showOnboarding(
                    factory: CardPresentPaymentOnboardingViewContainer(configuration: MockOnboardingViewContainerConfiguration()),
                    onCancel: {})
                await withCheckedContinuation { continuation in
                    finishConnect = continuation
                    fire()
                }
                return .canceled
            }
            Task { await sut.startCardPayment(with: .tapToPay) }
        }
        #expect(sut.cardPresentPaymentOnboardingViewContainer != nil)
        #expect(sut.isCardPaymentStartPending)

        // When
        sut.cancelCardPaymentsOnboarding()

        // Then
        #expect(!sut.isCardPaymentStartPending)
        #expect(!sut.isPaymentSessionActive)

        finishConnect?.resume()
    }

    @Test @MainActor
    func test_payment_state_changes_when_success_is_reset_in_one_turn_then_locks_before_returning() {
        // Given
        let sut = makePaymentController()
        let session = MockPOSAccessSession(currentStaff: POSLocalRole.admin.staff)
        let autoLock = POSAutoLockActivityController(session: session, paymentStateProvider: { sut.paymentState }, timeout: nil)
        var transitions: [PointOfSalePaymentState] = []
        let subscription = sut.paymentStateChanges.sink { change in
            transitions.append(change.newState)
            autoLock.handlePaymentStateChange(from: change.oldState, to: change.newState, locksAfterSale: true)
        }
        defer {
            subscription.cancel()
            autoLock.stop()
        }
        let success = PointOfSalePaymentState(card: .idle, cash: .paymentSuccess)

        // When
        sut.setPreviewState(paymentState: success, inlineMessage: nil)
        sut.reset()

        // Then
        #expect(transitions == [success, .idle])
        #expect(session.lockCallCount == 1)
    }

    @Test @MainActor
    func test_payment_state_changes_when_state_is_unchanged_then_does_not_publish_activity() {
        // Given
        let sut = makePaymentController()
        var transitions: [PointOfSalePaymentState] = []
        let subscription = sut.paymentStateChanges.sink { transitions.append($0.newState) }
        defer { subscription.cancel() }

        // When
        sut.setPreviewState(paymentState: .idle, inlineMessage: nil)
        sut.reset()

        // Then
        #expect(transitions.isEmpty)
    }

    @Test @MainActor
    func test_start_card_payment_when_large_layout_reader_reconnects_during_cancel_then_preserves_bluetooth() async throws {
        // Given
        let service = MockCardPresentPaymentService()
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: provider,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .large)
        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            sut.connectCardReader()
        }
        let reader = try #require(service.connectedReader)
        sut.observeReaderReconnection()
        service.onCancelPaymentCalled = {
            service.connectionStatus = .reconnecting(reader)
        }

        // When
        await sut.startCardPayment(with: .bluetoothReader)
        try #require(sut.currentPaymentMethod == .bluetooth)
        service.onCancelPaymentCalled = nil
        await fireOnce { fire in
            service.onCollectPaymentCalled = { fire() }
            service.connectedReader = reader
        }

        // Then
        #expect(service.disconnectReaderCallCount == 0)
        #expect(service.spyCollectPaymentMethods == [.bluetooth])
    }

    @Test @MainActor
    func test_start_payment_when_reader_disconnects_during_cancellation_then_does_not_collect() async {
        // Given
        let service = MockCardPresentPaymentService()
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        service.connectedReader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: provider,
                                        preferredConnectionMethod: .bluetooth,
                                        cardPaymentSelectionMode: .compact)
        service.onCancelPaymentCalled = {
            service.connectedReader = nil
        }

        // When
        await sut.startPayment()

        // Then
        #expect(sut.cardReaderConnectionStatus == .disconnected)
        #expect(service.collectPaymentWasCalled == false)
        #expect(sut.isPaymentSessionActive == false)
    }

    @Test @MainActor
    func test_start_card_payment_when_compact_tap_to_pay_reader_disconnects_during_cancel_then_waits_for_tap() async throws {
        // Given
        let service = MockCardPresentPaymentService()
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: provider,
                                        preferredConnectionMethod: .tapToPay,
                                        cardPaymentSelectionMode: .compact)
        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            sut.connectTapToPayReader()
        }
        let reader = try #require(service.connectedReader)
        sut.observeReaderReconnection()
        service.onCancelPaymentCalled = {
            service.connectedReader = nil
        }
        await sut.startCardPayment(with: .tapToPay)
        service.onCancelPaymentCalled = nil

        // When
        await updateReaderConnectionStatus(observedBy: sut) {
            service.connectedReader = reader
        }
        for _ in 0..<10 {
            await Task.yield()
        }

        // Then
        #expect(service.collectPaymentWasCalled == false)
        #expect(sut.currentPaymentMethod == nil)
    }

    @Test @MainActor
    func test_start_payment_when_reader_reconnects_after_cancellation_then_resumes_collection() async {
        // Given
        let service = MockCardPresentPaymentService()
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        let reader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        service.connectedReader = reader
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: provider,
                                        preferredConnectionMethod: .bluetooth,
                                        cardPaymentSelectionMode: .compact)
        service.onCancelPaymentCalled = {
            service.connectedReader = nil
        }
        await sut.startPayment()
        service.onCancelPaymentCalled = nil

        // When
        await withCheckedContinuation { continuation in
            service.onCollectPaymentCalled = { continuation.resume() }
            service.connectedReader = reader
        }

        // Then
        #expect(service.spyCollectPaymentOrders.count == 1)
        #expect(service.connectReaderCallCount == 0)
    }

    @Test @MainActor
    func test_start_payment_when_reader_connected_then_prepares_analytics_with_checkout_order() async {
        // Given
        let tracker = MockPOSCollectOrderPaymentAnalyticsTracker()
        let service = MockCardPresentPaymentService()
        let provider = MockPOSPaymentOrderProvider()
        let order = Order.fake().copy(orderID: 42, currency: "JPY", total: "1000")
        provider.orderToReturn = order
        provider.totalDecimalToReturn = 1000
        service.connectedReader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
        service.onCollectPaymentCalled = { #expect(tracker.cardPaymentOrder == POSPaymentAnalyticsOrder(order: order)) }
        let sut = makePaymentController(cardPresentPaymentService: service, orderProvider: provider,
                                        collectOrderPaymentAnalyticsTracker: tracker)

        // When
        await sut.startPayment()

        // Then
        #expect(service.collectPaymentWasCalled)
        #expect(tracker.cardPaymentOrder == POSPaymentAnalyticsOrder(order: order))
    }

    @Test @MainActor
    func test_cash_success_when_change_is_due_then_tracks_order_total() async throws {
        // Given
        let tracker = MockPOSCollectOrderPaymentAnalyticsTracker()
        let provider = MockPOSPaymentOrderProvider()
        let order = Order.fake().copy(orderID: 42, currency: "USD", total: "15.00")
        provider.orderToReturn = order
        let sut = makePaymentController(orderProvider: provider, collectOrderPaymentAnalyticsTracker: tracker)

        // When
        try await sut.collectCashPayment(changeDueAmount: "$5.00")

        // Then
        #expect(tracker.cashPaymentOrder == POSPaymentAnalyticsOrder(order: order))
        #expect(tracker.cashPaymentOrder?.total == "15.00")
    }

    @Test @MainActor
    func test_cash_failure_then_does_not_track_payment_success() async {
        // Given
        let tracker = MockPOSCollectOrderPaymentAnalyticsTracker()
        let handler = MockPOSCashPaymentHandler()
        handler.errorToThrow = NSError(domain: "test", code: 1)
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = .fake()
        let sut = makePaymentController(orderProvider: provider, cashPaymentHandler: handler, collectOrderPaymentAnalyticsTracker: tracker)

        // When
        try? await sut.collectCashPayment(changeDueAmount: nil)

        // Then
        #expect(!tracker.didCallTrackSuccessfulCashPayment)
    }

    @Test @MainActor
    func test_scan_success_when_polled_then_tracks_refreshed_order_once() async throws {
        // Given
        let tracker = MockPOSCollectOrderPaymentAnalyticsTracker()
        let provider = MockPOSPaymentOrderProvider()
        let order = Order.fake().copy(orderID: 42, currency: "USD", total: "15.00", paymentMethodID: "")
        provider.orderToReturn = order
        let paidOrder = order.copy(currency: "EUR", total: "16.00", paymentMethodID: "stripe")
        let verifier = MockPOSScanToPayVerifier()
        verifier.resultQueue = [.success(.paid(paidOrder))]
        let handler = MockPOSScanToPayHandler()
        let sut = makePaymentController(orderProvider: provider, scanToPayHandler: handler, scanToPayVerifier: verifier,
                                        collectOrderPaymentAnalyticsTracker: tracker, scanToPayPollInterval: 0)

        // When
        await fireOnce { fire in
            handler.onRecordScanToPayPaymentMethodCalled = { fire() }
            Task { @MainActor in await sut.startScanToPayPayment() }
        }
        try await sut.completeScanToPayPayment()

        // Then
        #expect(tracker.scanToPayOrders == [POSPaymentAnalyticsOrder(order: paidOrder)])
    }

    // MARK: - Init

    @Test("init sets payment state to idle by default")
    @MainActor
    func init_sets_paymentState_to_idle() {
        let sut = makePaymentController()
        #expect(sut.paymentState == .idle)
    }

    // MARK: - Start Payment

    @Test("startPayment collects card payment when reader is connected")
    @MainActor
    func startPayment_whenReaderConnected_collectsCardPayment() async {
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        #expect(service.collectPaymentWasCalled == true)
    }

    @Test("startPayment collects on reader connect when reader is disconnected")
    @MainActor
    func startPayment_whenReaderDisconnected_collectsOnConnect() async {
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        // Not called yet since reader is disconnected
        #expect(service.collectPaymentWasCalled == false)

        // Connect the reader and wait for the Combine chain to trigger collectPayment
        await fireOnce { fire in
            service.onCollectPaymentCalled = { fire() }
            service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        }

        #expect(service.collectPaymentWasCalled == true)
    }

    @Test("reset cancels pending card collection while waiting for reader connection")
    @MainActor
    func reset_whenWaitingForReaderConnection_cancelsPendingCardCollection() async {
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()
        #expect(service.collectPaymentWasCalled == false)
        #expect(sut.isPaymentSessionActive == true)

        sut.reset()
        #expect(sut.isPaymentSessionActive == false)
        #expect(sut.paymentState == .idle)

        await fireOnce { fire in
            withObservationTracking {
                _ = sut.cardReaderConnectionStatus
            } onChange: {
                Task { @MainActor in fire() }
            }
            service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        }

        #expect(service.collectPaymentWasCalled == false)
    }

    @Test("reset invalidates a reader-connected callback already cancelling stale payment")
    @MainActor
    func reset_whenReaderConnectedCallbackIsCancelling_stopsCardCollection() async {
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        var releaseCancelPayment: (() -> Void)?

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        await fireOnce { fire in
            service.onCancelPaymentCalled = {
                await withCheckedContinuation { continuation in
                    releaseCancelPayment = {
                        continuation.resume()
                    }
                    fire()
                }
            }
            service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        }

        sut.reset()
        releaseCancelPayment?()
        await Task.yield()
        await Task.yield()

        #expect(service.collectPaymentWasCalled == false)
        #expect(sut.paymentState == .idle)
    }

    // MARK: - Cash Payment

    @Test("startCashPayment transitions to cash immediately and cancels card payment in background")
    @MainActor
    func startCashPayment_cancelsCardAndTransitionsToCash() async {
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)

        await fireOnce { fire in
            service.onCancelPaymentCalled = {
                fire()
            }
            sut.startCashPayment()

            #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .collectingCash))
        }
        #expect(service.cancelPaymentCalled == true)
    }

    @Test("card payment attempt start is tracked when validating the order and preparing the reader")
    @MainActor
    func cardPaymentAttempt_whenValidatingOrderAndPreparingReader_tracksAttemptStarted() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        let tracker = MockPOSCollectOrderPaymentAnalyticsTracker()
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        orderProvider: orderProvider,
                                        collectOrderPaymentAnalyticsTracker: tracker)
        await sut.startPayment()
        let attemptsBefore = tracker.cardPaymentAttemptStartedCount

        // When
        service.paymentEvent = .show(eventDetails: .validatingOrder(cancelPayment: {}))
        service.paymentEvent = .show(eventDetails: .preparingForPayment(cancelPayment: {}))

        // Then
        #expect(tracker.cardPaymentAttemptStartedCount == attemptsBefore + 2)
    }

    @Test("reader connection changes reach the payment analytics tracker")
    @MainActor
    func readerConnectionStatus_whenReaderConnectsAndDisconnects_reportsEachChange() {
        // Given
        let service = MockCardPresentPaymentService()
        let tracker = MockPOSCollectOrderPaymentAnalyticsTracker()
        let sut = makePaymentController(cardPresentPaymentService: service, collectOrderPaymentAnalyticsTracker: tracker)

        // When
        withExtendedLifetime(sut) {
            service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
            service.connectedReader = nil
        }

        // Then
        #expect(Array(tracker.cardReaderConnectionChanges.suffix(2)) == [true, false])
    }

    @Test("idle card event is dropped during cash flow")
    @MainActor
    func cardIdleEvent_during_cashFlow_isDropped() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))
        #expect(sut.paymentState.card == .acceptingCard)

        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // When
        service.paymentEvent = .idle

        // Then
        #expect(sut.paymentState.cash == .collectingCash)
        #expect(sut.paymentState.card == .acceptingCard)
    }

    @Test("active card event during cash flow transitions back to card view")
    @MainActor
    func activeCardEvent_during_cashFlow_transitionsBackToCard() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // When
        service.paymentEvent = .show(eventDetails: .processing)

        // Then
        #expect(sut.paymentState.cash == .idle)
        #expect(sut.paymentState.card == .processingPayment)
    }

    @Test("card payment success during cash flow transitions to card success")
    @MainActor
    func cardPaymentSuccess_during_cashFlow_transitionsToCardSuccess() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // When
        service.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))

        // Then
        #expect(sut.paymentState.cash == .idle)
        #expect(sut.paymentState.card == .cardPaymentSuccessful)
    }

    @Test("startCashPayment is blocked during ineligible card states")
    @MainActor
    func startCashPayment_when_processingPayment_then_blocked() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            paymentState: PointOfSalePaymentState(card: .processingPayment, cash: .idle))

        // When
        sut.startCashPayment()

        // Then
        #expect(sut.paymentState.cash == .idle)
    }

    @Test("cancelCashPayment resets to idle")
    @MainActor
    func cancelCashPayment_resetsToIdle() async {
        // Given
        let sut = makePaymentController()

        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // When
        await sut.cancelCashPayment()

        // Then
        #expect(sut.paymentState.cash == .idle)
    }

    @Test("cancelCashPayment with connected reader calls startPayment")
    @MainActor
    func cancelCashPayment_when_readerConnected_then_callsStartPayment() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)
        service.cancelPaymentCalled = false
        service.collectPaymentWasCalled = false

        // When
        await sut.cancelCashPayment()

        // Then
        #expect(sut.paymentState.cash == .idle)
        #expect(service.cancelPaymentCalled == true)
        #expect(service.collectPaymentWasCalled == true)
        #expect(sut.isActive == true)
    }

    @Test("collectCashPayment calls handler and transitions to success")
    @MainActor
    func collectCashPayment_callsHandlerAndTransitionsToSuccess() async throws {
        let cashHandler = MockPOSCashPaymentHandler()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake()
        let celebration = MockPaymentCaptureCelebration()

        let sut = makePaymentController(
            orderProvider: orderProvider,
            cashPaymentHandler: cashHandler,
            celebration: celebration)

        try await sut.collectCashPayment(changeDueAmount: "$5.00")

        #expect(cashHandler.completeCashPaymentCalled == true)
        #expect(cashHandler.completeCashPaymentReceivedChangeDue == "$5.00")
        #expect(sut.paymentState.cash == .paymentSuccess)
        #expect(celebration.celebrationWasCalled == true)
    }

    @Test("collectCashPayment celebrates without sound when the payment success sound is off")
    @MainActor
    func collectCashPayment_when_payment_success_sound_is_off_then_celebrates_without_sound() async throws {
        // Given
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake()
        let paymentSettings = MockPOSPaymentSettingsService()
        paymentSettings.isPaymentSuccessSoundEnabled = false
        let celebration = MockPaymentCaptureCelebration()
        let sut = makePaymentController(
            orderProvider: orderProvider,
            celebration: POSPaymentSuccessCelebration(paymentSettings: paymentSettings, celebration: celebration))

        // When
        try await sut.collectCashPayment(changeDueAmount: nil)

        // Then
        #expect(sut.paymentState.cash == .paymentSuccess)
        #expect(celebration.celebrationWasCalled == true)
        #expect(celebration.playedSound == false)
    }

    @Test("collectCashPayment runs post-payment step")
    @MainActor
    func collectCashPayment_runsPostPaymentStep() async throws {
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake()
        var postPaymentStepCalled = false

        let sut = makePaymentController(
            orderProvider: orderProvider,
            postPaymentStep: { postPaymentStepCalled = true })

        try await sut.collectCashPayment(changeDueAmount: nil)

        #expect(postPaymentStepCalled == true)
    }

    // MARK: - Mark as Paid

    @Test("startMarkAsPaidPayment transitions to confirming immediately and cancels card payment in background")
    @MainActor
    func startMarkAsPaidPayment_cancelsCardAndTransitionsToConfirming() async {
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)

        await fireOnce { fire in
            service.onCancelPaymentCalled = {
                fire()
            }
            sut.startMarkAsPaidPayment()

            // Synchronous transition before the cancel completes — same shape as cash.
            #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .idle, markAsPaid: .confirming))
        }
        #expect(service.cancelPaymentCalled == true)
    }

    @Test("startMarkAsPaidPayment is blocked during ineligible card states")
    @MainActor
    func startMarkAsPaidPayment_when_processingPayment_then_blocked() async {
        // Given
        let sut = makePaymentController(
            paymentState: PointOfSalePaymentState(card: .processingPayment, cash: .idle))

        // When
        sut.startMarkAsPaidPayment()

        // Then
        #expect(sut.paymentState.markAsPaid == .idle)
    }

    @Test("startMarkAsPaidPayment is a no-op when already confirming")
    @MainActor
    func startMarkAsPaidPayment_when_alreadyConfirming_then_noOp() async {
        // Given
        let analytics = MockPOSAnalytics()
        let sut = makePaymentController(
            analytics: analytics,
            paymentState: PointOfSalePaymentState(card: .idle, cash: .idle, markAsPaid: .confirming))

        // When
        sut.startMarkAsPaidPayment()

        // Then: no extra "tapped" analytics fired and no state churn.
        #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleCheckoutMarkAsPaidTapped.rawValue } == false)
        #expect(sut.paymentState.markAsPaid == .confirming)
    }

    @Test("cancelMarkAsPaidPayment resets to idle")
    @MainActor
    func cancelMarkAsPaidPayment_resetsToIdle() async {
        // Given
        let sut = makePaymentController()

        sut.startMarkAsPaidPayment()
        #expect(sut.paymentState.markAsPaid == .confirming)

        // When
        await sut.cancelMarkAsPaidPayment()

        // Then
        #expect(sut.paymentState.markAsPaid == .idle)
    }

    @Test("cancelMarkAsPaidPayment with connected reader re-arms the card flow")
    @MainActor
    func cancelMarkAsPaidPayment_when_readerConnected_then_callsStartPayment() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startMarkAsPaidPayment()
        #expect(sut.paymentState.markAsPaid == .confirming)
        service.cancelPaymentCalled = false
        service.collectPaymentWasCalled = false

        // When
        await sut.cancelMarkAsPaidPayment()

        // Then
        #expect(sut.paymentState.markAsPaid == .idle)
        #expect(service.cancelPaymentCalled == true)
        #expect(service.collectPaymentWasCalled == true)
    }

    @Test("confirmMarkAsPaidPayment calls handler and transitions to success")
    @MainActor
    func confirmMarkAsPaidPayment_callsHandlerAndTransitionsToSuccess() async throws {
        let handler = MockPOSMarkAsPaidHandler()
        let order = Order.fake().copy(orderID: 123, total: "10.00")
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = order
        let celebration = MockPaymentCaptureCelebration()
        let analytics = MockPOSAnalytics()
        let tracker = MockPOSCollectOrderPaymentAnalyticsTracker()

        let sut = makePaymentController(
            orderProvider: orderProvider,
            markAsPaidHandler: handler,
            analytics: analytics,
            collectOrderPaymentAnalyticsTracker: tracker,
            celebration: celebration)

        try await sut.confirmMarkAsPaidPayment()

        #expect(handler.markOrderAsPaidCalled == true)
        #expect(handler.markOrderAsPaidReceivedOrder?.orderID == order.orderID)
        #expect(sut.paymentState.markAsPaid == .paymentSuccess)
        #expect(celebration.celebrationWasCalled == true)
        #expect(tracker.markAsPaidPaymentOrder == POSPaymentAnalyticsOrder(order: order))
        #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleMarkAsPaidConfirmed.rawValue })
    }

    @Test("confirmMarkAsPaidPayment runs post-payment step on success")
    @MainActor
    func confirmMarkAsPaidPayment_runsPostPaymentStep() async throws {
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake()
        var postPaymentStepCalled = false

        let sut = makePaymentController(
            orderProvider: orderProvider,
            postPaymentStep: { postPaymentStepCalled = true })

        try await sut.confirmMarkAsPaidPayment()

        #expect(postPaymentStepCalled == true)
    }

    @Test("confirmMarkAsPaidPayment rolls back to confirming and tracks failure when handler throws")
    @MainActor
    func confirmMarkAsPaidPayment_when_handlerThrows_then_rollsBackAndTracksFailure() async {
        struct HandlerError: Error {}
        let handler = MockPOSMarkAsPaidHandler()
        handler.errorToThrow = HandlerError()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake()
        let analytics = MockPOSAnalytics()

        let sut = makePaymentController(
            orderProvider: orderProvider,
            markAsPaidHandler: handler,
            analytics: analytics)

        await #expect(throws: HandlerError.self) {
            try await sut.confirmMarkAsPaidPayment()
        }

        #expect(sut.paymentState.markAsPaid == .confirming)
        #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleMarkAsPaidFailed.rawValue })
    }

    @Test("confirmMarkAsPaidPayment tracks failure when provideOrder throws (currentOrder == nil)")
    @MainActor
    func confirmMarkAsPaidPayment_when_provideOrderThrows_then_tracksFailure() async {
        struct ProvideOrderError: Error {}
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.errorToThrow = ProvideOrderError()
        let handler = MockPOSMarkAsPaidHandler()
        let analytics = MockPOSAnalytics()

        let sut = makePaymentController(
            orderProvider: orderProvider,
            markAsPaidHandler: handler,
            analytics: analytics)

        await #expect(throws: ProvideOrderError.self) {
            try await sut.confirmMarkAsPaidPayment()
        }

        // Failure analytics fires from the model's catch even though we never reached the handler.
        #expect(handler.markOrderAsPaidCalled == false)
        #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleMarkAsPaidFailed.rawValue })
        #expect(sut.paymentState.markAsPaid == .confirming)
    }

    @Test("confirmMarkAsPaidPayment reuses currentOrder when one is already cached")
    @MainActor
    func confirmMarkAsPaidPayment_when_currentOrderCached_then_doesNotCallProvideOrder() async throws {
        // Given a SUT that has already taken a payment path which cached `currentOrder`
        // (we simulate this by collecting cash first — both flows share the same cache).
        let cachedOrder = Order.fake().copy(orderID: 999, total: "10.00")
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = cachedOrder
        orderProvider.totalDecimalToReturn = 10

        let handler = MockPOSMarkAsPaidHandler()
        let sut = makePaymentController(
            orderProvider: orderProvider,
            markAsPaidHandler: handler)

        // Prime the cache via cash: collectCashPayment populates `currentOrder`.
        try await sut.collectCashPayment(changeDueAmount: nil)
        #expect(orderProvider.provideOrderCallCount == 1)

        // When
        try await sut.confirmMarkAsPaidPayment()

        // Then: provideOrder was NOT called again — the cached order was reused.
        #expect(orderProvider.provideOrderCallCount == 1)
        #expect(handler.markOrderAsPaidReceivedOrder?.orderID == cachedOrder.orderID)
    }

    // MARK: - Card Events During Mark as Paid

    @Test("idle card event is dropped during mark-as-paid flow")
    @MainActor
    func cardIdleEvent_during_markAsPaidFlow_isDropped() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))
        #expect(sut.paymentState.card == .acceptingCard)

        sut.startMarkAsPaidPayment()
        #expect(sut.paymentState.markAsPaid == .confirming)

        // When
        service.paymentEvent = .idle

        // Then: a non-committed `.idle` card event must not exit mark-as-paid.
        #expect(sut.paymentState.markAsPaid == .confirming)
        #expect(sut.paymentState.card == .acceptingCard)
    }

    @Test("acceptingCard event during mark-as-paid does not exit the flow")
    @MainActor
    func acceptingCardEvent_during_markAsPaidFlow_doesNotExitFlow() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()
        // Land in `.acceptingCard` first so the `allowsMarkAsPaidPayment` guard is open
        // when the merchant taps Mark as paid.
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startMarkAsPaidPayment()
        #expect(sut.paymentState.markAsPaid == .confirming)

        // When
        service.paymentEvent = .show(eventDetails: .displayReaderMessage(message: .retryPrompt(.anotherCard, "Try Another Card")))
        #expect(sut.paymentState.markAsPaid == .confirming)
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        // Then: the merchant stays on the confirmation flow.
        #expect(sut.paymentState.markAsPaid == .confirming)
    }

    @Test("cardInserted event during mark-as-paid exits the flow - card physically committed")
    @MainActor
    func cardInsertedEvent_during_markAsPaidFlow_exitsFlow() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startMarkAsPaidPayment()
        #expect(sut.paymentState.markAsPaid == .confirming)

        // When: card is physically inserted - irreversible commit, the merchant has chosen card.
        service.paymentEvent = .show(eventDetails: .cardInserted(cancelPayment: {}))

        // Then: mark-as-paid exits and card takes over.
        #expect(sut.paymentState.markAsPaid == .idle)
        #expect(sut.paymentState.card == .cardInserted)
    }

    @Test("processingPayment event during mark-as-paid exits the flow")
    @MainActor
    func processingPaymentEvent_during_markAsPaidFlow_exitsFlow() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startMarkAsPaidPayment()

        // When
        service.paymentEvent = .show(eventDetails: .processing)

        // Then
        #expect(sut.paymentState.markAsPaid == .idle)
        #expect(sut.paymentState.card == .processingPayment)
    }

    // MARK: - Receipt

    @Test("sendReceipt sends to receipt sender with current order")
    @MainActor
    func sendReceipt_sendsToReceiptSender() async throws {
        let receiptSender = MockPOSReceiptSender()
        let orderProvider = MockPOSPaymentOrderProvider()
        let order = Order.fake().copy(orderID: 123, total: "10.00")
        orderProvider.orderToReturn = order

        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            receiptSender: receiptSender)

        // Collect a payment to set the currentOrder
        await sut.startPayment()

        try await sut.sendReceipt(to: "test@example.com")

        #expect(receiptSender.sendReceiptWasCalled == true)
        #expect(receiptSender.sendReceiptCalledWithOrderID == 123)
        #expect(receiptSender.sendReceiptCalledWithEmail == "test@example.com")
    }

    @Test("sendReceipt updates customerBillingEmail to sent email")
    @MainActor
    func sendReceipt_when_successful_then_updates_customerBillingEmail() async throws {
        // Given
        let receiptSender = MockPOSReceiptSender()
        let orderProvider = MockPOSPaymentOrderProvider()
        let initialAddress = Address(firstName: "", lastName: "", company: nil, address1: "",
                                     address2: nil, city: "", state: "", postcode: "",
                                     country: "", phone: nil, email: "old@example.com")
        let order = Order.fake().copy(orderID: 123, total: "10.00", billingAddress: initialAddress)
        orderProvider.orderToReturn = order
        orderProvider.totalDecimalToReturn = 10

        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            receiptSender: receiptSender)

        await sut.startPayment()
        #expect(sut.customerBillingEmail == "old@example.com")

        // When
        try await sut.sendReceipt(to: "new@example.com")

        // Then
        #expect(sut.customerBillingEmail == "new@example.com")
    }

    @Test("sendReceipt throws when no current order")
    @MainActor
    func sendReceipt_throwsWhenNoCurrentOrder() async {
        let sut = makePaymentController()

        await #expect(throws: POSPaymentError.self) {
            try await sut.sendReceipt(to: "test@example.com")
        }
    }

    @Test("printReceipt prints the current order on the connected printer")
    @MainActor
    func test_printReceipt_when_order_present_then_prints_current_order() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        let order = Order.fake().copy(orderID: 123, total: "10.00")
        orderProvider.orderToReturn = order
        orderProvider.totalDecimalToReturn = 10

        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            receiptPrinter: printer)

        // Collect a payment to set the currentOrder
        await sut.startPayment()

        // When
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedOrder?.orderID == 123)
    }

    @Test("printableReceipt is nil when no current order")
    @MainActor
    func test_printableReceipt_when_no_order_then_is_nil() {
        // Given
        let sut = makePaymentController(receiptPrinter: MockReceiptPrinterService())

        // Then
        #expect(sut.printableReceipt == nil)
    }

    @Test("printReceipt is a no-op when no printer is configured")
    @MainActor
    func test_printReceipt_when_printer_nil_then_does_not_throw() async throws {
        // Given
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 123, total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            receiptPrinter: nil)

        await sut.startPayment()

        // When / Then — printing without a configured printer silently no-ops.
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)
    }

    @Test("printReceipt includes the card details of a card payment")
    @MainActor
    func test_printReceipt_when_card_payment_succeeded_then_prints_card_details() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 123, total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let cardDetails = makeCardDetails()
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        service.collectPaymentOverride = { .success(CardPresentPaymentTransaction(cardDetails: cardDetails)) }

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            receiptPrinter: printer)
        await sut.startPayment()

        // When
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedCardDetails == cardDetails)
    }

    @Test("printReceipt has no card details for a cash payment")
    @MainActor
    func test_printReceipt_when_cash_payment_succeeded_then_prints_without_card_details() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 123, total: "10.00")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            receiptPrinter: printer)
        try await sut.collectCashPayment(changeDueAmount: nil)

        // When
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedOrder?.orderID == 123)
        #expect(printer.printedCardDetails == nil)
    }

    @Test("printReceipt includes the cash details of a cash payment")
    @MainActor
    func test_printReceipt_when_cash_payment_succeeded_then_prints_cash_details() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 123, total: "10.00")
        let cashDetails = ReceiptCashDetails(received: 20, changeDue: 10)
        let sut = makePaymentController(orderProvider: orderProvider, receiptPrinter: printer)
        try await sut.collectCashPayment(changeDueAmount: "10.00", cashDetails: cashDetails)

        // When
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedCashDetails == cashDetails)
    }

    @Test("printReceipt has no cash details when the order is marked as paid after a failed cash payment")
    @MainActor
    func test_printReceipt_when_marked_as_paid_after_failed_cash_payment_then_prints_without_cash_details() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 123, total: "10.00")
        let cashPaymentHandler = MockPOSCashPaymentHandler()
        cashPaymentHandler.errorToThrow = POSPaymentError.noOrder
        let sut = makePaymentController(orderProvider: orderProvider, cashPaymentHandler: cashPaymentHandler, receiptPrinter: printer)
        await #expect(throws: POSPaymentError.self) {
            try await sut.collectCashPayment(changeDueAmount: "10.00", cashDetails: ReceiptCashDetails(received: 20, changeDue: 10))
        }

        // When
        try await sut.confirmMarkAsPaidPayment()
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedOrder?.orderID == 123)
        #expect(printer.printedCashDetails == nil)
    }

    @Test("printReceipt does not reuse cash details from a previous payment")
    @MainActor
    func test_printReceipt_when_card_payment_follows_cash_payment_then_prints_without_cash_details() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 123, total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let cardDetails = makeCardDetails()
        service.collectPaymentOverride = { .success(CardPresentPaymentTransaction(cardDetails: cardDetails)) }
        let sut = makePaymentController(cardPresentPaymentService: service, orderProvider: orderProvider, receiptPrinter: printer)
        try await sut.collectCashPayment(changeDueAmount: "10.00", cashDetails: ReceiptCashDetails(received: 20, changeDue: 10))

        // When
        sut.reset()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 456, total: "5.00")
        await sut.startPayment()
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedOrder?.orderID == 456)
        #expect(printer.printedCardDetails == cardDetails)
        #expect(printer.printedCashDetails == nil)
    }

    @Test("printReceipt prints the paid order returned by the cash payment")
    @MainActor
    func test_printReceipt_when_cash_payment_succeeded_then_prints_paid_order_with_payment_method_title() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        let order = Order.fake().copy(orderID: 123, total: "10.00", paymentMethodTitle: "")
        orderProvider.orderToReturn = order
        let cashPaymentHandler = MockPOSCashPaymentHandler()
        cashPaymentHandler.paidOrderToReturn = order.copy(paymentMethodTitle: "Pay in Person")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            cashPaymentHandler: cashPaymentHandler,
            receiptPrinter: printer)
        try await sut.collectCashPayment(changeDueAmount: nil)

        // When
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedOrder?.orderID == 123)
        #expect(printer.printedOrder?.paymentMethodTitle == "Pay in Person")
    }

    @Test("printReceipt prints the paid order returned by mark as paid")
    @MainActor
    func test_printReceipt_when_order_marked_as_paid_then_prints_paid_order_with_payment_method_title() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        let order = Order.fake().copy(orderID: 123, total: "10.00", paymentMethodTitle: "")
        orderProvider.orderToReturn = order
        let markAsPaidHandler = MockPOSMarkAsPaidHandler()
        markAsPaidHandler.paidOrderToReturn = order.copy(paymentMethodTitle: "Other")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            markAsPaidHandler: markAsPaidHandler,
            receiptPrinter: printer)
        try await sut.confirmMarkAsPaidPayment()

        // When
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedOrder?.paymentMethodTitle == "Other")
    }

    @Test("printReceipt prints the order with the recorded Scan to Pay title")
    @MainActor
    func test_printReceipt_when_scan_to_pay_confirmed_then_prints_order_with_recorded_payment_method_title() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        let order = Order.fake().copy(orderID: 123, total: "10.00", paymentMethodTitle: "")
        orderProvider.orderToReturn = order
        let scanToPayHandler = MockPOSScanToPayHandler()
        scanToPayHandler.recordedOrderToReturn = order.copy(paymentMethodTitle: "Scan to Pay")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayHandler: scanToPayHandler,
            receiptPrinter: printer)
        try await sut.completeScanToPayPayment()

        // When
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedOrder?.paymentMethodTitle == "Scan to Pay")
    }

    @Test("printReceipt keeps the current order when the Scan to Pay title is not recorded")
    @MainActor
    func test_printReceipt_when_scan_to_pay_title_not_recorded_then_prints_current_order() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 123, total: "10.00", paymentMethodTitle: "WooPayments")
        let scanToPayHandler = MockPOSScanToPayHandler()

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayHandler: scanToPayHandler,
            receiptPrinter: printer)
        try await sut.completeScanToPayPayment()

        // When
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedOrder?.orderID == 123)
        #expect(printer.printedOrder?.paymentMethodTitle == "WooPayments")
    }

    @Test("printReceipt waits for the Scan to Pay title after a polled payment")
    @MainActor
    func test_printReceipt_when_tapped_while_scan_to_pay_title_is_recorded_then_prints_recorded_title() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let order = Order.fake().copy(orderID: 123, total: "10.00", paymentMethodTitle: "")
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = order
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")
        let verifier = MockPOSScanToPayVerifier()
        verifier.resultQueue = [.success(.paid(order))]
        let scanToPayHandler = MockPOSScanToPayHandler()
        scanToPayHandler.recordedOrderToReturn = order.copy(paymentMethodTitle: "Scan to Pay")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayHandler: scanToPayHandler,
            scanToPayVerifier: verifier,
            receiptPrinter: printer,
            scanToPayPollInterval: 0)

        // When: Print is tapped while the title write is still in flight.
        var printTask: Task<Void, Error>?
        scanToPayHandler.onRecordScanToPayPaymentMethodInFlight = {
            guard let receipt = sut.printableReceipt else { return }
            printTask = Task { @MainActor in try await sut.printReceipt(receipt, storeInformation: .empty) }
            await Task.yield()
        }
        await fireOnce { fire in
            scanToPayHandler.onRecordScanToPayPaymentMethodCalled = { fire() }
            Task { @MainActor in await sut.startScanToPayPayment() }
        }
        try await printTask?.value

        // Then
        #expect(printer.printedOrder?.paymentMethodTitle == "Scan to Pay")
    }

    @Test("printReceipt keeps the tapped order when a new checkout starts during the Scan to Pay title write")
    @MainActor
    func test_printReceipt_when_new_checkout_starts_while_scan_to_pay_title_is_recorded_then_prints_tapped_order() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let order = Order.fake().copy(orderID: 123, total: "10.00", paymentMethodTitle: "")
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = order
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")
        let verifier = MockPOSScanToPayVerifier()
        verifier.resultQueue = [.success(.paid(order))]
        let scanToPayHandler = MockPOSScanToPayHandler()
        scanToPayHandler.recordedOrderToReturn = order.copy(paymentMethodTitle: "Scan to Pay")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayHandler: scanToPayHandler,
            scanToPayVerifier: verifier,
            receiptPrinter: printer,
            scanToPayPollInterval: 0)

        // When: Print is tapped while the title write is in flight, then the merchant starts a new cash checkout.
        var printTask: Task<Void, Error>?
        scanToPayHandler.onRecordScanToPayPaymentMethodInFlight = {
            guard let receipt = sut.printableReceipt else { return }
            printTask = Task { @MainActor in try await sut.printReceipt(receipt, storeInformation: .empty) }
            await Task.yield()
            sut.reset()
            orderProvider.orderToReturn = Order.fake().copy(orderID: 456, total: "20.00", paymentMethodTitle: "")
            try? await sut.collectCashPayment(changeDueAmount: nil)
        }
        await fireOnce { fire in
            scanToPayHandler.onRecordScanToPayPaymentMethodCalled = { fire() }
            Task { @MainActor in await sut.startScanToPayPayment() }
        }
        try await printTask?.value

        // Then
        #expect(printer.printedOrder?.orderID == 123)
        #expect(printer.printedOrder?.paymentMethodTitle == "Scan to Pay")
    }

    @Test("completeScanToPayPayment does not restore the previous order when checkout resets during confirmation")
    @MainActor
    func test_completeScanToPayPayment_when_checkout_resets_during_confirmation_then_does_not_restore_previous_order() async throws {
        // Given
        let order = Order.fake().copy(orderID: 123, total: "10.00", paymentMethodTitle: "", billingAddress: makeAddress(email: "old@example.com"))
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = order
        let scanToPayHandler = MockPOSScanToPayHandler()
        scanToPayHandler.recordedOrderToReturn = order.copy(paymentMethodTitle: "Scan to Pay")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayHandler: scanToPayHandler)
        scanToPayHandler.onCompleteScanToPayPaymentInFlight = {
            sut.reset()
        }

        // When
        try await sut.completeScanToPayPayment()

        // Then
        #expect(sut.customerBillingEmail == nil)
    }

    @Test("sendReceipt during the Scan to Pay title write keeps both the email and the title")
    @MainActor
    func test_sendReceipt_when_sent_while_scan_to_pay_title_is_recorded_then_keeps_email_and_title() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let order = Order.fake().copy(orderID: 123, total: "10.00", paymentMethodTitle: "", billingAddress: makeAddress(email: "old@example.com"))
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = order
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")
        let verifier = MockPOSScanToPayVerifier()
        verifier.resultQueue = [.success(.paid(order))]
        let scanToPayHandler = MockPOSScanToPayHandler()
        scanToPayHandler.recordedOrderToReturn = order.copy(paymentMethodTitle: "Scan to Pay")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayHandler: scanToPayHandler,
            scanToPayVerifier: verifier,
            receiptPrinter: printer,
            scanToPayPollInterval: 0)

        // When: The receipt email finishes while the title write is in flight.
        scanToPayHandler.onRecordScanToPayPaymentMethodInFlight = {
            try? await sut.sendReceipt(to: "new@example.com")
        }
        await fireOnce { fire in
            scanToPayHandler.onRecordScanToPayPaymentMethodCalled = { fire() }
            Task { @MainActor in await sut.startScanToPayPayment() }
        }
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(sut.customerBillingEmail == "new@example.com")
        #expect(printer.printedOrder?.paymentMethodTitle == "Scan to Pay")
    }

    @Test("Scan to Pay title recorded during sendReceipt is kept after the email is sent")
    @MainActor
    func test_sendReceipt_when_scan_to_pay_title_is_recorded_while_sending_then_keeps_title_and_email() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let receiptSender = MockPOSReceiptSender()
        let order = Order.fake().copy(orderID: 123, total: "10.00", paymentMethodTitle: "", billingAddress: makeAddress(email: "old@example.com"))
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = order
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")
        let verifier = MockPOSScanToPayVerifier()
        verifier.resultQueue = [.success(.paid(order))]
        let scanToPayHandler = MockPOSScanToPayHandler()
        scanToPayHandler.recordedOrderToReturn = order.copy(paymentMethodTitle: "Scan to Pay")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayHandler: scanToPayHandler,
            scanToPayVerifier: verifier,
            receiptSender: receiptSender,
            receiptPrinter: printer,
            scanToPayPollInterval: 0)

        var releaseTitleWrite: CheckedContinuation<Void, Never>?
        await fireOnce { fire in
            scanToPayHandler.onRecordScanToPayPaymentMethodInFlight = {
                await withCheckedContinuation { continuation in
                    releaseTitleWrite = continuation
                    fire()
                }
            }
            Task { @MainActor in await sut.startScanToPayPayment() }
        }

        // When: The title write finishes while the receipt email is in flight.
        receiptSender.onSendReceiptInFlight = {
            releaseTitleWrite?.resume()
            _ = await sut.printableReceipt?.scanToPayTitleWrite?.value
        }
        try await sut.sendReceipt(to: "new@example.com")
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(sut.customerBillingEmail == "new@example.com")
        #expect(printer.printedOrder?.paymentMethodTitle == "Scan to Pay")
    }

    @Test("printReceipt does not reuse card details from a previous payment")
    @MainActor
    func test_printReceipt_when_cash_payment_follows_card_payment_then_prints_without_card_details() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 123, total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        service.collectPaymentOverride = { .success(CardPresentPaymentTransaction(cardDetails: makeCardDetails())) }

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            receiptPrinter: printer)
        await sut.startPayment()
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)
        #expect(printer.printedCardDetails != nil)

        // When
        sut.reset()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 456, total: "5.00")
        try await sut.collectCashPayment(changeDueAmount: nil)
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedOrder?.orderID == 456)
        #expect(printer.printedCardDetails == nil)
    }

    @Test("printReceipt keeps the captured order and card details after a new order is paid")
    @MainActor
    func test_printReceipt_when_next_order_is_paid_after_capture_then_prints_captured_order_with_its_card_details() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 123, total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let cardDetails = makeCardDetails()
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        service.collectPaymentOverride = { .success(CardPresentPaymentTransaction(cardDetails: cardDetails)) }

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            receiptPrinter: printer)
        await sut.startPayment()
        let receipt = try #require(sut.printableReceipt)

        // When
        sut.reset()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 456, total: "5.00")
        try await sut.collectCashPayment(changeDueAmount: nil)
        try await sut.printReceipt(receipt, storeInformation: .empty)

        // Then
        #expect(printer.printedOrder?.orderID == 123)
        #expect(printer.printedCardDetails == cardDetails)
        #expect(sut.isCurrentOrder(receipt) == false)
        #expect(sut.printableReceipt?.order.orderID == 456)
        #expect(sut.printableReceipt?.cardDetails == nil)
    }

    @Test("sendReceipt for a captured receipt emails its order after a new order starts")
    @MainActor
    func test_sendReceipt_when_new_order_started_after_capture_then_emails_captured_order() async throws {
        // Given
        let receiptSender = MockPOSReceiptSender()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 123, total: "10.00")
        let sut = makePaymentController(orderProvider: orderProvider, receiptSender: receiptSender)
        try await sut.collectCashPayment(changeDueAmount: nil)
        let receipt = try #require(sut.printableReceipt)

        // When
        sut.reset()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 456, total: "5.00")
        try await sut.collectCashPayment(changeDueAmount: nil)
        try await sut.sendReceipt(for: receipt, to: "customer@example.com")

        // Then
        #expect(receiptSender.sendReceiptCalledWithOrderID == 123)
        #expect(receiptSender.sendReceiptCalledWithEmail == "customer@example.com")
    }

    @Test("printReceipt ignores card details from a payment that completes after reset")
    @MainActor
    func test_printReceipt_when_card_payment_completes_after_reset_then_next_order_prints_without_card_details() async throws {
        // Given
        let printer = MockReceiptPrinterService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 123, total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            receiptPrinter: printer)
        service.collectPaymentOverride = {
            sut.reset()
            return .success(CardPresentPaymentTransaction(cardDetails: makeCardDetails()))
        }

        // When
        await sut.startPayment()
        orderProvider.orderToReturn = Order.fake().copy(orderID: 456, total: "5.00")
        try await sut.collectCashPayment(changeDueAmount: nil)
        try await sut.printReceipt(#require(sut.printableReceipt), storeInformation: .empty)

        // Then
        #expect(printer.printedOrder?.orderID == 456)
        #expect(printer.printedCardDetails == nil)
    }

    // MARK: - Reset

    @Test("reset clears all state")
    @MainActor
    func reset_clearsAllState() async {
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10.00

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            paymentState: PointOfSalePaymentState(card: .cardPaymentSuccessful, cash: .idle))

        // Start a payment session to activate inline message subscriptions
        await sut.startPayment()

        // Set up some inline message
        service.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))

        sut.reset()

        #expect(sut.paymentState == .idle)
        #expect(sut.cardPresentPaymentInlineMessage == nil)
    }

    // MARK: - Combine Chains

    @Test("payment event publisher updates card payment state during active session")
    @MainActor
    func paymentEventPublisher_updatesCardPaymentState() async {
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10.00

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        // Start a payment session to activate subscriptions
        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))

        #expect(sut.paymentState.card == .cardPaymentSuccessful)
    }

    @Test("payment event publisher updates inline message during active session")
    @MainActor
    func paymentEventPublisher_updatesInlineMessage() async {
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10.00

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        // Start a payment session to activate subscriptions
        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))

        guard case .paymentSuccess = sut.cardPresentPaymentInlineMessage else {
            Issue.record("Expected paymentSuccess inline message")
            return
        }
    }

    @Test("reader connection publisher updates connection status")
    @MainActor
    func readerConnectionPublisher_updatesConnectionStatus() {
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)

        #expect(sut.cardReaderConnectionStatus == .disconnected)

        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.85)

        #expect(sut.cardReaderConnectionStatus != .disconnected)
    }

    // MARK: - Configuration Actions

    @Test("capture error exit action uses configuration")
    @MainActor
    func captureErrorExitAction_usesConfiguration() async {
        var exitActionCalled = false
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10.00

        let config = POSPaymentFlowConfiguration.cart(
            onNewOrder: { exitActionCalled = true },
            onEditOrder: {})

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            configuration: config)

        // Start a payment session to activate inline message subscriptions
        await sut.startPayment()

        // Trigger a capture error event
        service.paymentEvent = .show(eventDetails: .paymentCaptureError(cancelPayment: {}))

        // Find the capture error message and trigger the exit action
        guard case .paymentCaptureError(let viewModel) = sut.cardPresentPaymentInlineMessage else {
            Issue.record("Expected paymentCaptureError inline message")
            return
        }
        viewModel.newOrderButtonViewModel.actionHandler()
        #expect(exitActionCalled == true)
    }

    @Test("payment events do not update card state before startPayment is called")
    @MainActor
    func paymentEvents_doNotUpdateCardState_beforeStartPayment() {
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)

        service.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))

        #expect(sut.paymentState.card == .idle)
    }

    @Test("payment events do not update inline message before startPayment is called")
    @MainActor
    func paymentEvents_doNotUpdateInlineMessage_beforeStartPayment() {
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)

        service.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))

        #expect(sut.cardPresentPaymentInlineMessage == nil)
    }

    @Test("payment events do not update card state after reset")
    @MainActor
    func paymentEvents_doNotUpdateCardState_afterReset() async {
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10.00

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()
        sut.reset()

        // Events after reset should not update card state
        service.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))

        #expect(sut.paymentState.card == .idle)
    }

    @Test("deactivate clears subscriptions without resetting state")
    @MainActor
    func deactivate_clearsSubscriptionsPreservesState() async {
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10.00

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()
        #expect(sut.isActive == true)
        // Mock's collectPayment emits paymentSuccess, so state is already updated
        #expect(sut.paymentState.card == .cardPaymentSuccessful)

        sut.deactivate()
        #expect(sut.isActive == false)

        // New events after suspend should not change the state
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))
        // State should still reflect the pre-suspend value, not the new event
        #expect(sut.paymentState.card == .cardPaymentSuccessful)
    }

    @Test("activate reactivates session after deactivate")
    @MainActor
    func activate_reactivatesSessionAfterDeactivate() async {
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10.00

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()
        sut.deactivate()
        #expect(sut.isActive == false)

        // Reactivate the session
        await sut.activate()
        #expect(sut.isActive == true)

        // Events should now be processed again
        service.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))
        #expect(sut.paymentState.card == .cardPaymentSuccessful)
    }

    @Test("alerts are delivered without an active payment session")
    @MainActor
    func alerts_deliveredWithoutActiveSession() {
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)

        // Emit a connection success event without calling startPayment
        service.paymentEvent = .show(eventDetails: .connectionSuccess(done: {}))

        // Alerts are always-on, so this should still be delivered
        #expect(sut.cardPresentPaymentAlertViewModel != nil)
    }

    @Test("subsequent card events are processed after transitioning back from cash flow")
    @MainActor
    func subsequentCardEvents_processed_afterCashFlowTransition() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))
        #expect(sut.paymentState.card == .acceptingCard)

        // Enter cash flow
        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // When: non-idle card event transitions back to card view
        service.paymentEvent = .show(eventDetails: .processing)
        #expect(sut.paymentState.cash == .idle)
        #expect(sut.paymentState.card == .processingPayment)

        // Then: subsequent card events continue to update card state naturally
        service.paymentEvent = .idle
        #expect(sut.paymentState.card == .idle)
        #expect(sut.isActive == true)
    }

    @Test("connection success alert is filtered when waiting to start payment on connect")
    @MainActor
    func connectionSuccessAlert_isFiltered_whenWaitingToStartPayment() async {
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake()

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        // Start payment while disconnected — sets up the subscription
        await sut.startPayment()

        // Emit a connection success event
        service.paymentEvent = .show(eventDetails: .connectionSuccess(done: {}))

        // Alert should be filtered
        #expect(sut.cardPresentPaymentAlertViewModel == nil)
    }

    // MARK: - Cash Payment and Reader Connection

    @Test("startCashPayment while disconnected prevents card collection on reconnect")
    @MainActor
    func startCashPayment_whenDisconnected_preventsCardCollectionOnReconnect() async {
        // Given
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        // Start payment while disconnected - installs startPaymentOnCardReaderConnection
        await sut.startPayment()
        #expect(service.collectPaymentWasCalled == false)

        // When: enter cash payment while still disconnected
        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // Then: reconnecting the reader should NOT trigger card collection
        service.collectPaymentWasCalled = false

        // Wait for cardReaderConnectionStatus to update, proving the Combine
        // chain fully processed the connection event.
        await fireOnce { fire in
            withObservationTracking {
                _ = sut.cardReaderConnectionStatus
            } onChange: {
                Task { @MainActor in fire() }
            }
            service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        }

        #expect(service.collectPaymentWasCalled == false)
        #expect(sut.paymentState.cash == .collectingCash)
    }

    @Test(arguments: [false, true]) @MainActor
    func test_connectCardReader_when_reconnecting_during_checkout_then_collects_again(connectedBeforeCheckout: Bool) async throws {
        // Given
        let service = MockCardPresentPaymentService()
        let provider = MockPOSPaymentOrderProvider()
        provider.orderToReturn = Order.fake().copy(total: "10.00")
        provider.totalDecimalToReturn = 10
        let sut = makePaymentController(cardPresentPaymentService: service, orderProvider: provider)
        service.collectPaymentOverride = { .cancellation }
        if connectedBeforeCheckout {
            sut.connectCardReader()
            await waitUntil(false) { sut.isCardPaymentStartPending }
        }
        await sut.startPayment()
        sut.observeReaderReconnection()
        if !connectedBeforeCheckout {
            await fireOnce { fire in
                service.onCollectPaymentCalled = { fire() }
                sut.connectCardReader()
            }
        }
        try #require(service.spyCollectPaymentMethods == [.bluetooth])
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: [.tap, .insert], cancelPayment: {}))

        // When
        await updateReaderConnectionStatus(observedBy: sut) {
            sut.disconnectCardReader()
        }
        service.collectPaymentOverride = nil
        await fireOnce { fire in
            service.onCollectPaymentCalled = { fire() }
            sut.connectCardReader()
        }

        // Then
        try #require(sut.paymentState.card == .cardPaymentSuccessful)
        await disconnectAndReconnectReader(service: service, observedBy: sut)
        #expect(service.spyCollectPaymentMethods == [.bluetooth, .bluetooth])
    }

    @Test("reader disconnection observer does not restart card payment during cash flow")
    @MainActor
    func test_observeReaderReconnection_when_cash_payment_active_then_does_not_start_card_payment_on_reconnect() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)
        sut.observeReaderReconnection()
        sut.startCashPayment()

        // When
        await disconnectAndReconnectReader(service: service, observedBy: sut)

        // Then
        #expect(sut.currentPaymentMethod == nil)
        #expect(service.collectPaymentWasCalled == false)
        #expect(sut.paymentState.cash == .collectingCash)
    }

    @Test("reader disconnection observer does not restart card payment during scan-to-pay flow")
    @MainActor
    func test_observeReaderReconnection_when_scan_to_pay_active_then_does_not_start_card_payment_on_reconnect() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)
        sut.observeReaderReconnection()
        await sut.startScanToPayPayment()
        service.collectPaymentWasCalled = false

        // When
        await disconnectAndReconnectReader(service: service, observedBy: sut)

        // Then
        #expect(sut.currentPaymentMethod == nil)
        #expect(service.collectPaymentWasCalled == false)
        #expect(sut.paymentState.scanToPay.isShowingQRCode == true)
    }

    @Test("reader disconnection observer does not restart card payment during mark-as-paid flow")
    @MainActor
    func test_observeReaderReconnection_when_mark_as_paid_active_then_does_not_start_card_payment_on_reconnect() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)
        sut.observeReaderReconnection()
        sut.startMarkAsPaidPayment()
        service.collectPaymentWasCalled = false

        // When
        await disconnectAndReconnectReader(service: service, observedBy: sut)

        // Then
        #expect(sut.currentPaymentMethod == nil)
        #expect(service.collectPaymentWasCalled == false)
        #expect(sut.paymentState.markAsPaid == .confirming)
    }

    // MARK: - Card Events During Cash Flow

    @Test("preparingReader card event during cash flow does not exit cash")
    @MainActor
    func preparingReaderEvent_during_cashFlow_doesNotExitCash() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // When: a stale preparingReader event arrives
        service.paymentEvent = .show(eventDetails: .preparingForPayment(cancelPayment: {}))

        // Then: cash should NOT be exited
        #expect(sut.paymentState.cash == .collectingCash)
    }

    @Test("validatingOrder card event during cash flow does not exit cash")
    @MainActor
    func validatingOrderEvent_during_cashFlow_doesNotExitCash() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // When: a stale validatingOrder event arrives
        service.paymentEvent = .show(eventDetails: .validatingOrder(cancelPayment: {}))

        // Then: cash should NOT be exited
        #expect(sut.paymentState.cash == .collectingCash)
    }

    @Test("acceptingCard event during cash flow does not exit cash")
    @MainActor
    func acceptingCardEvent_during_cashFlow_doesNotExitCash() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // When
        service.paymentEvent = .show(eventDetails: .displayReaderMessage(message: .retryPrompt(.anotherCard, "Try Another Card")))
        #expect(sut.paymentState.cash == .collectingCash)
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        // Then: cash should NOT be exited
        #expect(sut.paymentState.cash == .collectingCash)
    }

    @Test("cardInserted event during cash flow exits cash - card physically committed")
    @MainActor
    func cardInsertedEvent_during_cashFlow_exitsCash() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // When: card is physically inserted - this is an irreversible user action
        service.paymentEvent = .show(eventDetails: .cardInserted(cancelPayment: {}))

        // Then: cash SHOULD be exited to handle the card payment
        #expect(sut.paymentState.cash == .idle)
        #expect(sut.paymentState.card == .cardInserted)
    }

    @Test("processingPayment event during cash flow exits cash")
    @MainActor
    func processingPaymentEvent_during_cashFlow_exitsCash() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        sut.startCashPayment()

        // When
        service.paymentEvent = .show(eventDetails: .processing)

        // Then
        #expect(sut.paymentState.cash == .idle)
        #expect(sut.paymentState.card == .processingPayment)
    }

    // MARK: - Reader Disconnect

    @Test("reader disconnect during preparingReader resets card state to idle")
    @MainActor
    func readerDisconnect_during_preparingReader_resetsCardStateToIdle() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        // Move to preparingReader state
        service.paymentEvent = .show(eventDetails: .preparingForPayment(cancelPayment: {}))
        #expect(sut.paymentState.card == .preparingReader)

        // When: reader disconnects
        service.connectedReader = nil

        // Then: card state should reset to idle so cash button becomes available
        #expect(sut.paymentState.card == .idle)
        #expect(sut.paymentState.allowsCashPayment == true)
    }

    @Test("reader disconnect during acceptingCard resets card state to idle")
    @MainActor
    func readerDisconnect_during_acceptingCard_resetsCardStateToIdle() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))
        #expect(sut.paymentState.card == .acceptingCard)

        // When: reader disconnects
        service.connectedReader = nil

        // Then: card state should reset to idle
        #expect(sut.paymentState.card == .idle)
        #expect(sut.paymentState.allowsCashPayment == true)
    }

    @Test("reader disconnect during processingPayment does NOT reset card state")
    @MainActor
    func readerDisconnect_during_processingPayment_doesNotResetCardState() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .processing)
        #expect(sut.paymentState.card == .processingPayment)

        // When: reader disconnects
        service.connectedReader = nil

        // Then: card state should NOT be reset - payment may still complete
        #expect(sut.paymentState.card == .processingPayment)
    }

    // MARK: - Cash Cancel and Card Restart

    @Test("cancelCashPayment awaits background cancel before restarting card flow")
    @MainActor
    func cancelCashPayment_awaitsBackgroundCancel_beforeRestartingCardFlow() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        await sut.startPayment()

        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        // Record cancel calls order
        var cancelCallOrder: [String] = []
        service.onCancelPaymentCalled = {
            cancelCallOrder.append("cancel")
        }

        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // When: cancel cash payment and restart card flow
        service.collectPaymentWasCalled = false
        await sut.cancelCashPayment()

        #expect(service.collectPaymentWasCalled == true)
    }

    @Test("cancelCashPayment with disconnected reader sets up subscription to collect on connect")
    @MainActor
    func cancelCashPayment_when_readerDisconnected_then_collectsOnConnect() async {
        // Given
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        // Start payment with no reader - sets up connection subscription
        await sut.startPayment()
        #expect(service.collectPaymentWasCalled == false)

        // Enter cash flow - cancels the connection subscription
        sut.startCashPayment()
        #expect(sut.paymentState.cash == .collectingCash)

        // When: cancel cash payment while reader is still disconnected
        await sut.cancelCashPayment()

        // Then: subscription should be restored - connecting a reader triggers payment
        #expect(service.collectPaymentWasCalled == false)

        await fireOnce { fire in
            service.onCollectPaymentCalled = { fire() }
            service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        }

        #expect(service.collectPaymentWasCalled == true)
    }

    @Test("connection success alert is shown when not waiting to start payment")
    @MainActor
    func connectionSuccessAlert_isShown_whenNotWaitingToStartPayment() async {
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)

        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider)

        // Start and complete a payment — clears the subscription
        await sut.startPayment()

        // Emit a connection success event
        service.paymentEvent = .show(eventDetails: .connectionSuccess(done: {}))

        // Alert should be shown
        #expect(sut.cardPresentPaymentAlertViewModel != nil)
    }
    // MARK: - Connect Card Reader Concurrency

    @Test("connectCardReader called twice while the first is in progress only tracks discovery once")
    @MainActor
    func test_connectCardReader_when_called_twice_while_first_is_in_progress_then_tracks_discovery_once() async {
        // Given
        let service = MockCardPresentPaymentService()
        let analytics = MockPOSAnalytics()
        let sut = makePaymentController(cardPresentPaymentService: service, analytics: analytics)

        // When
        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            sut.connectCardReader()
            sut.connectCardReader()
        }

        // Then
        let discoveryEvents = analytics.events.filter { $0.eventName == "card_reader_discovery_tapped" }
        #expect(discoveryEvents.count == 1)
    }

    @Test("connectCardReader called twice only triggers one connectReader call on the service")
    @MainActor
    func test_connectCardReader_when_called_twice_while_first_is_in_progress_then_only_one_connectReader_call() async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)

        // When
        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            sut.connectCardReader()
            sut.connectCardReader()
        }

        // Then - only one call made; guard rejected the second
        #expect(service.connectReaderCallCount == 1)
    }

    @Test("connectCardReader can be called again after first connection completes")
    @MainActor
    func test_connectCardReader_when_called_after_first_completes_then_second_call_succeeds() async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)

        // When - first connect call completes
        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            sut.connectCardReader()
        }
        #expect(service.connectReaderCallCount == 1)

        // When - second connect call after first completed
        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            sut.connectCardReader()
        }

        // Then - service should have been called twice (once per completed cycle)
        #expect(service.connectReaderCallCount == 2)
    }

    // MARK: - TTP Explicit Payment Start Gate

    @Test("TTP: events before startPaymentWithMethod are suppressed by the gate")
    @MainActor
    func startPaymentWithMethod_TTP_when_event_arrives_before_explicit_start_then_card_state_stays_idle() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .tapToPay)

        // When: startPayment pre-connects but does NOT open the gate
        await sut.startPayment()

        // Then: a payment event arriving before the merchant taps a method is suppressed
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        #expect(sut.paymentState.card == .idle)
        #expect(sut.cardPresentPaymentInlineMessage == nil)
    }

    @Test("TTP: events after startPaymentWithMethod(.tapToPay) are propagated")
    @MainActor
    func startPaymentWithMethod_TTP_when_event_arrives_after_explicit_start_then_card_state_updates() async {
        // Given
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .tapToPay)

        await sut.startPayment()

        // Confirm gate is closed: event before explicit start is suppressed
        service.paymentEvent = .show(eventDetails: .preparingForPayment(cancelPayment: {}))
        #expect(sut.paymentState.card == .idle)

        // When: merchant explicitly taps "Tap to Pay" — opens the gate.
        // (Don't await — `startPaymentWithMethod` blocks on the reader connection
        // status publisher and the mock's `connectReader` doesn't drive it.
        // The gate side-effects we want — `currentPaymentMethod` set,
        // `isAwaitingExplicitPaymentStart` cleared — happen synchronously
        // before the first `await` inside the function, so a single
        // `Task.yield()` is enough to let the spawned Task run that prefix.
        // If `startPaymentWithMethod` ever grows an `await` before the
        // `currentPaymentMethod = method` assignment, this assertion would
        // start asserting the pre-change value and pass incorrectly — replace
        // the yield with a `withObservationTracking` wait at that point.
        Task { @MainActor in await sut.startPaymentWithMethod(.tapToPay) }
        await Task.yield()

        // Then: gate is open — `currentPaymentMethod` reflects the explicit pick.
        #expect(sut.currentPaymentMethod == .tapToPay)

        // And the active "present card" state now propagates through the open
        // gate so POS can replace the checkout hero with payment instructions.
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))
        #expect(sut.paymentState.card == .acceptingCard)
        guard case .tapSwipeOrInsertCard = sut.cardPresentPaymentInlineMessage else {
            Issue.record("Expected Tap to Pay present-card instructions to be shown.")
            return
        }
    }

    @Test("TTP: cancelledOnReader resets card state to idle and re-arms the gate")
    @MainActor
    func cancelledOnReader_TTP_when_event_arrives_then_card_state_resets_and_gate_re_arms() async {
        // Given
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .tapToPay)

        await sut.startPayment()

        // Open the gate: merchant taps Tap to Pay. (Don't await — see the
        // sibling test above for why.) Drive state to a terminal value by
        // sending a `paymentSuccess` directly through the now-open gate.
        Task { @MainActor in await sut.startPaymentWithMethod(.tapToPay) }
        await Task.yield()
        service.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))
        #expect(sut.paymentState.card == .cardPaymentSuccessful)

        // When: merchant cancels on reader
        service.paymentEvent = .show(eventDetails: .cancelledOnReader)

        // Then: card state resets to idle AND inline message is cleared.
        // The cancelledOnReader sink runs unconditionally on the TTP path
        // (no gate check), so cancellation resets even a terminal state.
        #expect(sut.paymentState.card == .idle)
        #expect(sut.cardPresentPaymentInlineMessage == nil)

        // And the gate is re-armed: events are suppressed again until next explicit tap
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))
        #expect(sut.paymentState.card == .idle)
    }

    @Test("BT: events are always propagated without waiting for startPaymentWithMethod")
    @MainActor
    func startPayment_BT_when_event_arrives_then_card_state_updates_without_explicit_start() async {
        // Given: Bluetooth path — gate is never applied
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .bluetooth)

        // When: start payment (BT path opens gate immediately)
        await sut.startPayment()

        // Then: events propagate without needing startPaymentWithMethod
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert],
            cancelPayment: {}))

        #expect(sut.paymentState.card == .acceptingCard)
    }

    // MARK: - Subscriber Ordering Regression

    @Test("TTP: after cancelledOnReader a subsequent startPaymentWithMethod opens the gate cleanly")
    @MainActor
    func cancelledOnReader_TTP_when_subsequent_startPaymentWithMethod_then_gate_is_open_not_stale() async {
        // This test is a regression guard for the subscriber-ordering invariant in
        // subscribeToPaymentSessionEvents: the cancelledOnReader sink MUST close the
        // gate (isAwaitingExplicitPaymentStart = true) before the card-state sink
        // evaluates shouldPropagatePaymentEvent. If the two sinks are ever reordered,
        // the card-state sink would run first and the cancelledOnReader event would
        // advance paymentState.card to a non-idle state before the gate closes,
        // causing the subsequent startPaymentWithMethod to see a stale (open) gate.

        // Given
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10

        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .tapToPay)

        await sut.startPayment()

        // Round 1: open gate, drive to terminal state via a direct paymentSuccess
        // event, then cancel on reader. (Don't await `startPaymentWithMethod` —
        // the BT-as-one-shot architecture's disconnect-then-reconnect path
        // blocks on connection status the mock doesn't drive. Gate side-effects
        // happen before the first await; sending the success event after
        // yielding once proves the gate is open.)
        Task { @MainActor in await sut.startPaymentWithMethod(.tapToPay) }
        await Task.yield()
        service.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))
        #expect(sut.paymentState.card == .cardPaymentSuccessful)

        // When: merchant cancels on reader — gate must close and state must reset
        service.paymentEvent = .show(eventDetails: .cancelledOnReader)

        // Then: state is idle immediately
        #expect(sut.paymentState.card == .idle)

        // Round 2: subsequent startPaymentWithMethod must re-open the gate cleanly.
        // If subscriber ordering were inverted — card-state sink before
        // cancelledOnReader sink — `cancelledOnReader` would have advanced
        // `paymentState.card` past `.idle` before the gate closed, and the
        // `paymentState.card != .idle` guard in `startPaymentWithMethod` would
        // have short-circuited Round 2, leaving `currentPaymentMethod` unset.
        Task { @MainActor in await sut.startPaymentWithMethod(.tapToPay) }
        await Task.yield()
        #expect(sut.currentPaymentMethod == .tapToPay)

        // And a second paymentSuccess event propagates through the re-opened gate.
        service.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))
        #expect(sut.paymentState.card == .cardPaymentSuccessful)
    }

    @Test("connectCardReader skips a second call while the first is in flight")
    @MainActor
    func test_connectCardReader_when_called_again_while_in_flight_then_skips_second() async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service)

        // When/Then: while the first call's mock body is running, a second
        // call hits the SUT's task guard and is skipped.
        await fireOnce { fire in
            service.onConnectReaderCalled = {
                sut.connectCardReader()
                #expect(service.connectReaderCallCount == 1)
                fire()
            }
            sut.connectCardReader()
        }

        // After the first connect propagates to cardReaderConnectionStatus,
        // verify no observer reactions caused a spurious re-call.
        let reader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.85)
        await fireOnce { fire in
            withObservationTracking {
                _ = sut.cardReaderConnectionStatus
            } onChange: {
                Task { @MainActor in
                    if case .connected = sut.cardReaderConnectionStatus {
                        fire()
                    }
                }
            }
            service.connectedReader = reader
        }
        #expect(service.connectReaderCallCount == 1)
    }

    // MARK: - Scan to Pay

    @Test(arguments: [false, true])
    @MainActor
    func test_startScanToPayPayment_when_old_preparation_finishes_then_preserves_new_flow(fails: Bool) async throws {
        // Given
        let provider = MockPOSPaymentOrderProvider()
        let sut = makePaymentController(orderProvider: provider)
        let replacementURL = try #require(URL(string: "https://example.com/pay/2"))
        var callCount = 0
        provider.onProvideScanToPayOrder = {
            callCount += 1
            if callCount == 1 {
                await sut.cancelScanToPayPayment()
                await sut.startScanToPayPayment()
                if fails { throw POSPaymentError.noOrder }
                return POSPaymentOrder(order: Order.fake().copy(orderID: 1),
                                       formattedTotal: "$10.00", totalDecimal: 10,
                                       paymentURL: URL(string: "https://example.com/pay/1"))
            }
            return POSPaymentOrder(order: Order.fake().copy(orderID: 2),
                                   formattedTotal: "$20.00", totalDecimal: 20, paymentURL: replacementURL)
        }

        // When
        await sut.startScanToPayPayment()

        // Then
        #expect(sut.scanToPayURL == replacementURL)
        #expect(sut.isPreparingScanToPay == false)
        #expect(sut.paymentState.scanToPay.isShowingQRCode)
    }

    @Test("startScanToPayPayment transitions scanToPay to showingQRCode")
    @MainActor
    func startScanToPayPayment_when_idle_then_transitions_to_showingQRCode() async {
        // Given
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")

        let sut = makePaymentController(orderProvider: orderProvider)

        // When
        await sut.startScanToPayPayment()

        // Then
        #expect(sut.paymentState.scanToPay.isShowingQRCode == true)
    }

    @Test("startScanToPayPayment populates scanToPayURL after order is provided")
    @MainActor
    func startScanToPayPayment_when_orderProvided_then_scanToPayURL_is_set() async {
        // Given
        let expectedURL = URL(string: "https://example.com/pay/42")!
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.scanToPayPaymentURL = expectedURL

        let sut = makePaymentController(orderProvider: orderProvider)

        // When
        await sut.startScanToPayPayment()

        // Then
        #expect(sut.scanToPayURL == expectedURL)
    }

    @Test("startScanToPayPayment tracks checkout scan-to-pay tapped analytics")
    @MainActor
    func startScanToPayPayment_tracks_analytics() async {
        // Given
        let analytics = MockPOSAnalytics()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")

        let sut = makePaymentController(orderProvider: orderProvider, analytics: analytics)

        // When
        await sut.startScanToPayPayment()

        // Then
        #expect(analytics.events.contains {
            $0.eventName == WooAnalyticsStat.pointOfSaleCheckoutScanToPayPaymentTapped.rawValue
        })
    }

    @Test("startScanToPayPayment is a no-op when already in scan-to-pay flow")
    @MainActor
    func startScanToPayPayment_when_alreadyShowingQRCode_then_noOp() async {
        // Given
        let analytics = MockPOSAnalytics()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            analytics: analytics,
            paymentState: PointOfSalePaymentState(card: .idle, cash: .idle, scanToPay: .showingQRCode(verification: .waiting)))

        // When
        await sut.startScanToPayPayment()

        // Then: no extra analytics fired and state unchanged
        #expect(analytics.events.contains {
            $0.eventName == WooAnalyticsStat.pointOfSaleCheckoutScanToPayPaymentTapped.rawValue
        } == false)
        #expect(sut.paymentState.scanToPay == .showingQRCode(verification: .waiting))
    }

    @Test("cancelScanToPayPayment resets scanToPay state to idle")
    @MainActor
    func cancelScanToPayPayment_when_showingQRCode_then_resets_to_idle() async {
        // Given
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")

        let sut = makePaymentController(orderProvider: orderProvider)

        await sut.startScanToPayPayment()
        #expect(sut.paymentState.scanToPay.isShowingQRCode == true)

        // When
        await sut.cancelScanToPayPayment()

        // Then
        #expect(sut.paymentState.scanToPay == .idle)
    }

    @Test("cancelScanToPayPayment clears scanToPayURL")
    @MainActor
    func cancelScanToPayPayment_clears_scanToPayURL() async {
        // Given
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")

        let sut = makePaymentController(orderProvider: orderProvider)

        await sut.startScanToPayPayment()
        #expect(sut.scanToPayURL != nil)

        // When
        await sut.cancelScanToPayPayment()

        // Then
        #expect(sut.scanToPayURL == nil)
    }

    @Test("cancelScanToPayPayment tracks back-to-checkout analytics")
    @MainActor
    func cancelScanToPayPayment_tracks_analytics() async {
        // Given
        let analytics = MockPOSAnalytics()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")

        let sut = makePaymentController(orderProvider: orderProvider, analytics: analytics)

        await sut.startScanToPayPayment()

        // When
        await sut.cancelScanToPayPayment()

        // Then
        #expect(analytics.events.contains {
            $0.eventName == WooAnalyticsStat.pointOfSaleBackToCheckoutFromScanToPayTapped.rawValue
        })
    }

    @Test("completeScanToPayPayment calls handler and transitions to paymentSuccess")
    @MainActor
    func completeScanToPayPayment_calls_handler_and_transitions_to_success() async throws {
        // Given
        let handler = MockPOSScanToPayHandler()
        let orderProvider = MockPOSPaymentOrderProvider()
        let order = Order.fake().copy(orderID: 55, total: "20.00")
        orderProvider.orderToReturn = order
        let celebration = MockPaymentCaptureCelebration()

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayHandler: handler,
            celebration: celebration)

        // When
        try await sut.completeScanToPayPayment()

        // Then
        #expect(handler.completeScanToPayPaymentCalled == true)
        #expect(sut.paymentState.scanToPay == .paymentSuccess)
        #expect(celebration.celebrationWasCalled == true)
    }

    @Test("completeScanToPayPayment runs post-payment step on success")
    @MainActor
    func completeScanToPayPayment_runs_postPaymentStep() async throws {
        // Given
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake()
        var postPaymentStepCalled = false

        let sut = makePaymentController(
            orderProvider: orderProvider,
            postPaymentStep: { postPaymentStepCalled = true })

        // When
        try await sut.completeScanToPayPayment()

        // Then
        #expect(postPaymentStepCalled == true)
    }

    @Test("completeScanToPayPayment tracks successful scan-to-pay analytics")
    @MainActor
    func completeScanToPayPayment_tracks_successAnalytics() async throws {
        // Given
        let tracker = MockPOSCollectOrderPaymentAnalyticsTracker()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake()

        let sut = makePaymentController(
            orderProvider: orderProvider,
            collectOrderPaymentAnalyticsTracker: tracker)

        // When
        try await sut.completeScanToPayPayment()

        // Then
        #expect(tracker.didCallTrackSuccessfulScanToPayPayment == true)
    }

    @Test("completeScanToPayPayment reuses cached order when available")
    @MainActor
    func completeScanToPayPayment_when_currentOrderCached_then_doesNotCallProvideOrder() async throws {
        // Given: prime the cache via startScanToPayPayment which populates currentOrder.
        let cachedOrder = Order.fake().copy(orderID: 77, total: "15.00")
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = cachedOrder
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")
        let handler = MockPOSScanToPayHandler()

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayHandler: handler)

        // Start scan-to-pay to populate currentOrder from the provider
        await sut.startScanToPayPayment()

        // When
        try await sut.completeScanToPayPayment()

        // Then: provideOrder was NOT called (cached order was reused)
        #expect(orderProvider.provideOrderCallCount == 0)
    }

    // MARK: - Scan to Pay Polling

    @Test("startScanToPayPolling calls verifier at least once after flow begins")
    @MainActor
    func startScanToPayPayment_with_verifier_calls_verifier_at_least_once() async {
        // Given: verifier stays on .pending so the loop runs continuously.
        // poll interval is 0 for fast test execution.
        let verifier = MockPOSScanToPayVerifier()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayVerifier: verifier,
            scanToPayPollInterval: 0)

        // When: kick off the flow and wait for the polling task to deterministically
        // fire `checkPaymentStatus` at least once. The previous `Task.yield()` ×3 form
        // was sensitive to scheduler timing — the polling task's `Task.sleep` + nested
        // `MainActor.run` hops aren't guaranteed to complete inside three yields, which
        // is exactly the case the `onCheckPaymentStatusCalled` mock hook exists for.
        await fireOnce { fire in
            verifier.onCheckPaymentStatusCalled = { fire() }
            Task { @MainActor in await sut.startScanToPayPayment() }
        }

        // Then
        #expect(verifier.checkPaymentStatusCallCount >= 1)
    }

    @Test("startScanToPayPolling transitions to paymentSuccess when verifier returns paid")
    @MainActor
    func startScanToPayPayment_when_verifierReturnsPaid_then_transitions_to_success() async {
        // Given
        let verifier = MockPOSScanToPayVerifier()
        verifier.resultQueue = [.success(.paid(.fake().copy(orderID: 123, currency: "USD", total: "10.00", paymentMethodID: "stripe")))]
        let orderProvider = MockPOSPaymentOrderProvider()
        let order = Order.fake().copy(orderID: 123, total: "10.00")
        orderProvider.orderToReturn = order
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")
        let celebration = MockPaymentCaptureCelebration()
        let scanToPayHandler = MockPOSScanToPayHandler()

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayHandler: scanToPayHandler,
            scanToPayVerifier: verifier,
            celebration: celebration,
            scanToPayPollInterval: 0)

        // When
        // The payment method write runs last, after the success transition, so waiting on it
        // means the state change and the celebration have already happened. The hook is armed
        // before the flow starts so a fast poll can't complete before we're listening.
        await fireOnce { fire in
            scanToPayHandler.onRecordScanToPayPaymentMethodCalled = { fire() }
            Task { @MainActor in await sut.startScanToPayPayment() }
        }

        // Then
        #expect(sut.paymentState.scanToPay == .paymentSuccess)
        #expect(celebration.celebrationWasCalled == true)
        #expect(scanToPayHandler.recordScanToPayPaymentMethodCalled == true)
    }

    @Test("startScanToPayPolling sets verification error state when verifier throws")
    @MainActor
    func startScanToPayPayment_when_verifierThrows_then_verification_state_is_error() async {
        // Given
        struct PollingError: Error {}
        let verifier = MockPOSScanToPayVerifier()
        verifier.resultQueue = [.failure(PollingError())]
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayVerifier: verifier,
            scanToPayPollInterval: 0)

        // When
        await sut.startScanToPayPayment()

        // Wait for the polling task to write .error into the state
        await fireOnce { fire in
            withObservationTracking {
                _ = sut.paymentState.scanToPay
            } onChange: {
                Task { @MainActor in fire() }
            }
        }

        // Then
        #expect(sut.paymentState.scanToPay == .showingQRCode(verification: .error))
    }

    @Test("cancelScanToPayPayment stops polling — verifier no longer called after cancel")
    @MainActor
    func cancelScanToPayPayment_stops_polling() async {
        // Given: verifier is always .pending so polling would continue indefinitely without cancel.
        let verifier = MockPOSScanToPayVerifier()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayVerifier: verifier,
            scanToPayPollInterval: 0)

        await sut.startScanToPayPayment()

        // Let at least one poll fire
        await Task.yield()
        await Task.yield()

        let callCountAtCancel = verifier.checkPaymentStatusCallCount

        // When
        await sut.cancelScanToPayPayment()

        // Give any in-flight task a chance to complete before sampling
        await Task.yield()
        await Task.yield()

        let callCountAfterCancel = verifier.checkPaymentStatusCallCount

        // Then: poll count should not grow meaningfully after cancel (allow at most 1 in-flight call)
        #expect(callCountAfterCancel <= callCountAtCancel + 1)
        #expect(sut.paymentState.scanToPay == .idle)
    }

    @Test("deactivate stops scan-to-pay polling")
    @MainActor
    func deactivate_stops_scanToPay_polling() async {
        // Given
        let verifier = MockPOSScanToPayVerifier()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayVerifier: verifier,
            scanToPayPollInterval: 0)

        await sut.startScanToPayPayment()

        // Let at least one poll fire
        await Task.yield()
        await Task.yield()

        let callCountAtDeactivate = verifier.checkPaymentStatusCallCount

        // When
        sut.deactivate()

        await Task.yield()
        await Task.yield()

        let callCountAfterDeactivate = verifier.checkPaymentStatusCallCount

        // Then: polling stopped — allow at most 1 in-flight call during the cancel window
        #expect(callCountAfterDeactivate <= callCountAtDeactivate + 1)
        // State is preserved (deactivate does NOT reset state)
        #expect(sut.paymentState.scanToPay.isShowingQRCode == true)
    }

    @Test("activate resumes polling when QR code is on screen")
    @MainActor
    func activate_when_scanToPayShowing_resumes_polling() async {
        // Given: start the flow, then immediately deactivate to stop polling.
        let verifier = MockPOSScanToPayVerifier()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")

        let sut = makePaymentController(
            orderProvider: orderProvider,
            scanToPayVerifier: verifier,
            scanToPayPollInterval: 0)

        await sut.startScanToPayPayment()
        sut.deactivate()

        // When: reactivate while QR is still showing, then wait for the poll loop to fire.
        // The verifier exposes `onCheckPaymentStatusCalled` to avoid polling yield-count guessing.
        await fireOnce { fire in
            verifier.onCheckPaymentStatusCalled = { fire() }
            Task { @MainActor in await sut.activate() }
        }

        // Then: verifier was called at least once after activate
        #expect(verifier.checkPaymentStatusCallCount >= 1)
    }

    // MARK: - Phone POS TTP optimizations

    @Test("startPayment on the TTP path does not auto-collect when no BT reader was previously attached")
    @MainActor
    func test_startPayment_when_TTP_preferred_and_no_prior_BT_then_does_not_auto_collect() async {
        // Given — phone POS path (preferred = .tapToPay), no reader attached.
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .tapToPay)

        // When — `startPayment` fires the silent TTP pre-connect inside a Task,
        // so wait for the SDK-level `connectReader` to be called before
        // asserting. Without this the Task hasn't been scheduled yet by the
        // time the test continues.
        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            Task { @MainActor in await sut.startPayment() }
        }

        // Then — silent TTP pre-connect kicked off, no collect started, no
        // active session is set on the model. Collection is gated behind an
        // explicit method tap from the hero / sheet.
        #expect(sut.currentPaymentMethod == nil)
        #expect(service.collectPaymentWasCalled == false)
        #expect(service.connectReaderCallCount == 1)
    }

    @Test("startPayment on the TTP path disconnects a previously-attached BT reader before pre-connecting TTP")
    @MainActor
    func test_startPayment_when_TTP_preferred_and_prior_BT_attached_then_disconnects_before_TTP_preconnect() async {
        // Given — phone POS path (preferred = .tapToPay) with a BT reader
        // attached from a prior session (`lastConnectedMethod == .bluetooth`).
        // We can't poke `lastConnectedMethod` directly (it's `private(set)`),
        // so drive it through the model's own machinery: call
        // `connectCardReader()` which sets `lastConnectedMethod = .bluetooth`
        // after a successful BT connect.
        let service = MockCardPresentPaymentService()
        service.connectedReader = .init(name: "BT Reader", batteryLevel: 0.85)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .tapToPay)

        // Establish `lastConnectedMethod == .bluetooth`. `connectCardReader`
        // spawns its own Task; wait for the SDK-level `connectReader` to
        // be called so the post-connect `lastConnectedMethod` assignment
        // has landed before we proceed.
        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            sut.connectCardReader()
        }
        #expect(sut.lastConnectedMethod == .bluetooth)
        let connectCountAfterBT = service.connectReaderCallCount

        // When — the merchant returns to the TTP hero for a new order.
        // `startPayment` sees the BT cleanup conditions (TTP preferred +
        // `lastConnectedMethod == .bluetooth` + reader still connected) and
        // disconnects before kicking the silent TTP pre-connect.
        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            Task { @MainActor in await sut.startPayment() }
        }

        // Then — the stale BT reader was dropped and the silent TTP
        // pre-connect ran. The disconnect on the BT side is the headline
        // one-shot-Bluetooth cleanup; the second `connectReader` call is
        // `connectTapToPayReader` doing its pre-connect.
        #expect(service.disconnectReaderCallCount >= 1)
        #expect(service.connectReaderCallCount > connectCountAfterBT)
        // No collect on either side — TTP is gated behind an explicit hero
        // tap, BT was just torn down without being re-collected.
        #expect(service.collectPaymentWasCalled == false)
        #expect(sut.currentPaymentMethod == nil)
    }

    @Test @MainActor
    func test_updateCardPaymentSelectionMode_when_layout_changes_then_subsequent_checkout_uses_current_mode() async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service, preferredConnectionMethod: .tapToPay)

        // When
        sut.updateCardPaymentSelectionMode(.compact)
        await sut.startPayment()

        // Then
        #expect(sut.isCompactCardPaymentSelectionEnabled)
        #expect(service.connectReaderCallCount == 0)
        #expect(service.collectPaymentWasCalled == false)

        // When
        sut.updateCardPaymentSelectionMode(.large)
        await sut.startPayment()

        // Then
        #expect(sut.isCompactCardPaymentSelectionEnabled == false)
        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            if service.connectReaderCallCount > 0 { fire() }
        }
        #expect(service.connectReaderCallCount == 1)
        #expect(service.collectPaymentWasCalled == false)
    }

    @Test @MainActor
    func test_updateCardPaymentSelectionMode_when_reader_connected_then_compact_mode_keeps_reader_selected() async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(cardPresentPaymentService: service, preferredConnectionMethod: .tapToPay)
        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            sut.connectCardReader()
        }

        // When
        sut.updateCardPaymentSelectionMode(.compact)

        // Then
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
        #expect(service.connectReaderCallCount == 1)
        #expect(service.disconnectReaderCallCount == 0)
        #expect(service.collectPaymentWasCalled == false)
    }

    @Test @MainActor
    func test_updateCardPaymentSelectionMode_when_payment_active_then_does_not_restart_payment() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = .init(name: "BT Reader", batteryLevel: 0.85)
        let sut = makePaymentController(cardPresentPaymentService: service,
                                        preferredConnectionMethod: .bluetooth,
                                        cardPaymentSelectionMode: .compact)
        await sut.startPayment()
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(
            inputMethods: [.tap, .swipe, .insert], cancelPayment: {}))
        #expect(sut.paymentState.card == .acceptingCard)
        service.cancelPaymentCalled = false
        let paymentState = sut.paymentState

        // When
        sut.updateCardPaymentSelectionMode(.large)
        sut.updateCardPaymentSelectionMode(.compact)

        // Then
        #expect(sut.currentPaymentMethod == .bluetooth)
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
        #expect(sut.paymentState == paymentState)
        #expect(service.connectReaderCallCount == 0)
        #expect(service.disconnectReaderCallCount == 0)
        #expect(service.collectPaymentWasCalled == false)
        #expect(service.cancelPaymentCalled == false)
    }

    @Test("compact mode starts with Tap to Pay selected when Tap to Pay is preferred")
    @MainActor
    func test_init_when_compact_mode_and_TTP_preferred_then_selected_rail_is_TTP() async {
        // Given / When
        let sut = makePaymentController(
            preferredConnectionMethod: .tapToPay,
            cardPaymentSelectionMode: .compact)

        // Then
        #expect(sut.selectedCardPaymentRail == .tapToPay)
        #expect(sut.isCompactCardPaymentSelectionEnabled == true)
    }

    @Test("compact mode keeps connected Bluetooth selected when checkout starts")
    @MainActor
    func test_startPayment_when_compact_mode_and_BT_selected_then_does_not_disconnect_reader_for_TTP() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = .init(name: "BT Reader", batteryLevel: 0.85)
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .tapToPay,
            cardPaymentSelectionMode: .compact)

        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            sut.connectCardReader()
        }
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)

        // When
        await sut.startPayment()

        // Then
        #expect(service.disconnectReaderCallCount == 0)
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
        #expect(sut.currentPaymentMethod == .bluetooth)
    }

    @Test("compact mode disconnecting Bluetooth switches back to Tap to Pay when available")
    @MainActor
    func test_disconnectCardReader_when_compact_mode_and_TTP_available_then_selected_rail_returns_to_TTP() async {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = .init(name: "BT Reader", batteryLevel: 0.85)
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            preferredConnectionMethod: .tapToPay,
            cardPaymentSelectionMode: .compact)

        await fireOnce { fire in
            service.onConnectReaderCalled = { fire() }
            sut.connectCardReader()
        }
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)

        // When
        await fireOnce { fire in
            withObservationTracking {
                _ = sut.selectedCardPaymentRail
            } onChange: {
                Task { @MainActor in fire() }
            }
            sut.disconnectCardReader()
        }

        // Then
        #expect(sut.selectedCardPaymentRail == .tapToPay)
    }

    @Test("compact mode secondary payments preserve selected card rail")
    @MainActor
    func test_startCashPayment_when_compact_mode_and_BT_selected_then_selected_rail_is_preserved() async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            preferredConnectionMethod: .tapToPay,
            cardPaymentSelectionMode: .compact)
        await sut.selectCardPaymentRail(.bluetoothReader)

        // When
        await fireOnce { fire in
            service.onCancelPaymentCalled = {
                fire()
            }
            sut.startCashPayment()
        }

        // Then
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
        #expect(sut.paymentState.cash == .collectingCash)
        #expect(service.cancelPaymentCalled == true)
    }

    @Test("compact mode Scan to Pay preserves Tap to Pay selection after cancellation")
    @MainActor
    func test_startScanToPayPayment_when_compact_mode_and_TTP_selected_then_cancel_preserves_selected_rail() async {
        // Given
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .tapToPay,
            cardPaymentSelectionMode: .compact)

        // When
        await fireOnce { fire in
            service.onCancelPaymentCalled = {
                fire()
            }
            Task { @MainActor in await sut.startScanToPayPayment() }
        }

        // Then
        #expect(sut.selectedCardPaymentRail == .tapToPay)
        #expect(sut.paymentState.scanToPay.isShowingQRCode == true)
        #expect(service.cancelPaymentCalled == true)

        await sut.cancelScanToPayPayment()
        #expect(sut.selectedCardPaymentRail == .tapToPay)
        #expect(sut.paymentState.scanToPay == .idle)
    }

    @Test("compact mode Scan to Pay preserves Bluetooth selection after cancellation")
    @MainActor
    func test_startScanToPayPayment_when_compact_mode_and_BT_selected_then_cancel_preserves_selected_rail() async {
        // Given
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        orderProvider.scanToPayPaymentURL = URL(string: "https://example.com/pay")
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .tapToPay,
            cardPaymentSelectionMode: .compact)
        await sut.selectCardPaymentRail(.bluetoothReader)

        // When
        await fireOnce { fire in
            service.onCancelPaymentCalled = {
                fire()
            }
            Task { @MainActor in await sut.startScanToPayPayment() }
        }

        // Then
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
        #expect(sut.paymentState.scanToPay.isShowingQRCode == true)
        #expect(service.cancelPaymentCalled == true)

        await sut.cancelScanToPayPayment()
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
        #expect(sut.paymentState.scanToPay == .idle)
    }

    @Test("compact mode Mark as Paid preserves Tap to Pay selection after cancellation")
    @MainActor
    func test_startMarkAsPaidPayment_when_compact_mode_and_TTP_selected_then_cancel_preserves_selected_rail() async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            preferredConnectionMethod: .tapToPay,
            cardPaymentSelectionMode: .compact)

        // When
        await fireOnce { fire in
            service.onCancelPaymentCalled = {
                fire()
            }
            sut.startMarkAsPaidPayment()
        }

        // Then
        #expect(sut.selectedCardPaymentRail == .tapToPay)
        #expect(sut.paymentState.markAsPaid == .confirming)
        #expect(service.cancelPaymentCalled == true)

        await sut.cancelMarkAsPaidPayment()
        #expect(sut.selectedCardPaymentRail == .tapToPay)
        #expect(sut.paymentState.markAsPaid == .idle)
    }

    @Test("compact mode Mark as Paid preserves Bluetooth selection after cancellation")
    @MainActor
    func test_startMarkAsPaidPayment_when_compact_mode_and_BT_selected_then_cancel_preserves_selected_rail() async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            preferredConnectionMethod: .tapToPay,
            cardPaymentSelectionMode: .compact)
        await sut.selectCardPaymentRail(.bluetoothReader)

        // When
        await fireOnce { fire in
            service.onCancelPaymentCalled = {
                fire()
            }
            sut.startMarkAsPaidPayment()
        }

        // Then
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
        #expect(sut.paymentState.markAsPaid == .confirming)
        #expect(service.cancelPaymentCalled == true)

        await sut.cancelMarkAsPaidPayment()
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
        #expect(sut.paymentState.markAsPaid == .idle)
    }

    @Test("compact mode with Bluetooth selected waits for a reader without marking Bluetooth active")
    @MainActor
    func test_startPayment_when_compact_mode_and_BT_selected_but_disconnected_then_waits_without_active_method() async {
        // Given
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .tapToPay,
            cardPaymentSelectionMode: .compact)

        await sut.selectCardPaymentRail(.bluetoothReader)

        // When
        await sut.startPayment()

        // Then
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
        #expect(sut.currentPaymentMethod == nil)
        #expect(service.connectReaderCallCount == 0)
        #expect(service.collectPaymentWasCalled == false)
    }

    @Test("compact mode explicit Bluetooth selection connects and collects when disconnected")
    @MainActor
    func test_startCardPayment_when_compact_mode_and_BT_disconnected_then_connects_and_collects() async {
        // Given
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .tapToPay,
            cardPaymentSelectionMode: .compact)

        // When
        await fireOnce { fire in
            service.onCollectPaymentCalled = { fire() }
            Task { @MainActor in await sut.startCardPayment(with: .bluetoothReader) }
        }

        // Then
        #expect(sut.selectedCardPaymentRail == .bluetoothReader)
        #expect(service.connectReaderCallCount == 1)
        #expect(service.collectPaymentWasCalled == true)
        #expect(sut.currentPaymentMethod == .bluetooth)
    }

    @Test("compact mode ignored card start request does not change selected rail")
    @MainActor
    func test_startCardPayment_when_compact_mode_and_card_state_is_non_idle_then_selected_rail_is_preserved() async {
        // Given
        let service = MockCardPresentPaymentService()
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            preferredConnectionMethod: .tapToPay,
            cardPaymentSelectionMode: .compact,
            paymentState: .init(card: .processingPayment, cash: .idle))

        // When
        await sut.startCardPayment(with: .bluetoothReader)

        // Then
        #expect(sut.selectedCardPaymentRail == .tapToPay)
        #expect(sut.currentPaymentMethod == nil)
        #expect(service.connectReaderCallCount == 0)
        #expect(service.collectPaymentWasCalled == false)
    }

    @Test("startPaymentWithMethod ignores re-entry of the same method during an active session")
    @MainActor
    func test_startPaymentWithMethod_when_called_again_with_same_method_then_ignored() async {
        // Given — an active BT session (set up via the iPad-style auto-collect
        // path so the mock doesn't have to simulate the SDK's disconnect /
        // reconnect status propagation that the TTP-preferred path requires).
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        service.connectedReader = .init(name: "BT Reader", batteryLevel: 0.85)
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .bluetooth)
        await fireOnce { fire in
            service.onCollectPaymentCalled = { fire() }
            Task { @MainActor in await sut.startPayment() }
        }
        let connectCountAfterFirst = service.connectReaderCallCount
        service.collectPaymentWasCalled = false
        service.cancelPaymentCalled = false

        // When — re-entering with the same method (e.g. stray closure / SwiftUI
        // re-render after the session is established).
        await sut.startPaymentWithMethod(.bluetooth)

        // Then — second call is a no-op: no new connect, no new collect, no
        // cancel (the early-return path at `POSPaymentModel.startPaymentWithMethod`
        // bails before the method-switch cancel runs), and the active method
        // is unchanged.
        #expect(service.connectReaderCallCount == connectCountAfterFirst)
        #expect(service.collectPaymentWasCalled == false)
        #expect(service.cancelPaymentCalled == false)
        #expect(sut.currentPaymentMethod == .bluetooth)
    }

    @Test("startPaymentWithMethod cancels the current payment when switching to a different method")
    @MainActor
    func test_startPaymentWithMethod_when_switching_methods_then_cancels_current_payment() async {
        // Given — an active BT session.
        let service = MockCardPresentPaymentService()
        let orderProvider = MockPOSPaymentOrderProvider()
        orderProvider.orderToReturn = Order.fake().copy(total: "10.00")
        orderProvider.totalDecimalToReturn = 10
        service.connectedReader = .init(name: "BT Reader", batteryLevel: 0.85)
        let sut = makePaymentController(
            cardPresentPaymentService: service,
            orderProvider: orderProvider,
            preferredConnectionMethod: .bluetooth)
        await fireOnce { fire in
            service.onCollectPaymentCalled = { fire() }
            Task { @MainActor in await sut.startPayment() }
        }
        service.cancelPaymentCalled = false

        // When — merchant picks Tap to Pay from the Other payment methods sheet
        // while BT is mid-collection. `await task.value` is the most robust
        // wait we have here — `startPaymentWithMethod` returns deterministically
        // in the test environment (cancel → disconnect-then-reconnect → kick
        // a fire-and-forget connectReader Task → set up the
        // startPaymentOnCardReaderConnection one-shot subscription → return).
        // Better than `withObservationTracking { _ = sut.currentPaymentMethod }`,
        // which would hang to the test-suite timeout if a future change ever
        // emitted an intermediate `currentPaymentMethod` value before
        // `.tapToPay` and the observation missed the final flip.
        let task = Task { @MainActor in await sut.startPaymentWithMethod(.tapToPay) }
        await task.value

        // Then — the BT collect was cancelled and the active method flipped.
        #expect(service.cancelPaymentCalled == true)
        #expect(sut.currentPaymentMethod == .tapToPay)
    }
}

// MARK: - Factory

@MainActor
private func makePaymentController(
    cardPresentPaymentService: CardPresentPaymentFacade? = nil,
    orderProvider: POSPaymentOrderProviding? = nil,
    cashPaymentHandler: POSCashPaymentHandling? = nil,
    scanToPayHandler: POSScanToPayHandling? = nil,
    scanToPayVerifier: POSScanToPayVerifying? = nil,
    markAsPaidHandler: POSMarkAsPaidHandling? = nil,
    receiptSender: POSReceiptSending = MockPOSReceiptSender(),
    receiptPrinter: ReceiptPrinterServiceProtocol? = nil,
    postPaymentStep: (() async throws -> Void)? = nil,
    configuration: POSPaymentFlowConfiguration = .cart(onNewOrder: {}, onEditOrder: {}),
    analytics: POSAnalyticsProviding = MockPOSAnalytics(),
    collectOrderPaymentAnalyticsTracker: POSCollectOrderPaymentAnalyticsTracking = MockPOSCollectOrderPaymentAnalyticsTracker(),
    celebration: PaymentCaptureCelebrationProtocol = MockPaymentCaptureCelebration(),
    scanToPayPollInterval: TimeInterval = 3,
    preferredConnectionMethod: CardReaderConnectionMethod = .bluetooth,
    cardPaymentSelectionMode: POSCardPaymentSelectionMode = .large,
    paymentState: PointOfSalePaymentState = .idle,
    isPOSLocked: @escaping @MainActor () -> Bool = { false }
) -> POSPaymentModel {
    let cardPresentPaymentService = cardPresentPaymentService ?? MockCardPresentPaymentService()

    return POSPaymentModel(
        cardPresentPaymentService: cardPresentPaymentService,
        orderProvider: orderProvider ?? MockPOSPaymentOrderProvider(),
        cashPaymentHandler: cashPaymentHandler ?? MockPOSCashPaymentHandler(),
        scanToPayHandler: scanToPayHandler ?? MockPOSScanToPayHandler(),
        scanToPayVerifier: scanToPayVerifier,
        markAsPaidHandler: markAsPaidHandler ?? MockPOSMarkAsPaidHandler(),
        receiptSender: receiptSender,
        receiptPrinter: receiptPrinter,
        postPaymentStep: postPaymentStep,
        configuration: configuration,
        analytics: analytics,
        collectOrderPaymentAnalyticsTracker: collectOrderPaymentAnalyticsTracker,
        celebration: celebration,
        scanToPayPollInterval: scanToPayPollInterval,
        preferredConnectionMethod: preferredConnectionMethod,
        cardPaymentSelectionMode: cardPaymentSelectionMode,
        paymentState: paymentState,
        isPOSLocked: isPOSLocked)
}

private func makeAddress(email: String) -> Address {
    Address(firstName: "", lastName: "", company: nil, address1: "",
            address2: nil, city: "", state: "", postcode: "",
            country: "", phone: nil, email: email)
}

private func makeCardDetails() -> CardPresentTransactionDetails {
    CardPresentTransactionDetails(last4: "4242",
                                  expMonth: 12,
                                  expYear: 2030,
                                  cardholderName: nil,
                                  brand: .visa,
                                  generatedCard: nil,
                                  receipt: nil,
                                  emvAuthData: nil,
                                  wallet: nil,
                                  network: nil)
}

@MainActor
private func disconnectAndReconnectReader(service: MockCardPresentPaymentService,
                                          observedBy sut: POSPaymentModel) async {
    await updateReaderConnectionStatus(observedBy: sut) {
        service.connectedReader = nil
    }
    await updateReaderConnectionStatus(observedBy: sut) {
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
    }
}

@MainActor
private func updateReaderConnectionStatus(observedBy sut: POSPaymentModel,
                                          _ update: () -> Void) async {
    await fireOnce { fire in
        withObservationTracking {
            _ = sut.cardReaderConnectionStatus
        } onChange: {
            Task { @MainActor in fire() }
        }
        update()
    }

    // `observeReaderReconnection` handles publisher values in a MainActor task.
    // Yield once so that observer can either restart card collection or return.
    await Task.yield()
}

/// Waits until an `@Observable` value read by `value` equals `expected`.
@MainActor
private func waitUntil<Value: Equatable>(_ expected: Value, _ value: @escaping @MainActor () -> Value) async {
    while value() != expected {
        await withCheckedContinuation { continuation in
            withObservationTracking {
                _ = value()
            } onChange: {
                Task { @MainActor in
                    continuation.resume()
                }
            }
        }
    }
}
