import Foundation
import Testing
@testable import PointOfSale

/// These integration tests run the POS cart, order and payment models together. The store and reader are mocks.
/// They exercise selected races, such as a reader replying after the merchant has gone back to the cart.
/// They do not test screens, hardware or a payment gateway, or try every possible event order.
///
/// To cover a bug, add its shortest sequence here. Hold a service reply with CheckoutReply, perform the competing
/// action, then send the reply. Vary the order with test arguments. Check the sale outcome and keep mock events
/// in sync with the service.
@MainActor
struct CheckoutEventOrderTests {
    private enum Failure: Error { case rejected }

    @Test(arguments: [false, true])
    func test_checkOut_when_merchant_returns_to_cart_before_or_after_reply_then_reuses_order(replyFirst: Bool) async throws {
        // Given
        let checkout = CheckoutScenarioTestRunner(connected: false)
        let reply = CheckoutReply()
        defer { reply.send(); checkout.close() }
        checkout.store.onSyncOrderCalled = { await reply.hold() }
        let first = Task { await checkout.model.checkOut() }
        try await waitForCheckout { reply.isPending }

        // When
        if replyFirst {
            reply.send()
            await first.value
        }
        checkout.model.addMoreToCart()
        if !replyFirst {
            reply.send()
            await first.value
        }

        // Then
        #expect(!checkout.model.paymentModel.isActive)
        #expect(checkout.trackedOrders == 1)
        checkout.store.onSyncOrderCalled = nil
        await checkout.model.checkOut()
        #expect(checkout.store.syncOrderCallCount == 1)
        #expect(checkout.model.paymentModel.isActive)
    }

    @Test(arguments: [false, true], [false, true])
    func test_checkOut_when_two_carts_have_pending_orders_then_only_current_order_can_be_paid(oldReplyFirst: Bool, oldFails: Bool) async throws {
        // Given
        let checkout = CheckoutScenarioTestRunner(connected: false)
        let old = CheckoutReply()
        let current = CheckoutReply()
        defer { old.send(); current.send(); checkout.close() }
        let store = checkout.store
        store.onSyncOrderCalled = { await old.hold() }
        let first = Task { await checkout.model.checkOut() }
        try await waitForCheckout { old.isPending }
        checkout.model.addMoreToCart()
        checkout.model.addToCart(checkout.product)
        store.onSyncOrderCalled = { await current.hold() }
        let second = Task { await checkout.model.checkOut() }
        try await waitForCheckout { current.isPending }

        // When
        for isOld in [oldReplyFirst, !oldReplyFirst] {
            store.orderToReturn = isOld ? checkout.order() : checkout.order(id: 2, quantity: 2)
            store.errorToReturn = isOld && oldFails ? Failure.rejected : nil
            if isOld {
                old.send()
                await first.value
            } else {
                current.send()
                await second.value
            }
        }

        // Then
        #expect(checkout.trackedOrders == 2)
        #expect(checkout.orders.orderState.order?.orderID == 2)
        guard case .loaded(let totals) = checkout.model.orderState else {
            Issue.record("Expected totals for the updated cart")
            return
        }
        #expect(totals.discountedCartItemIDs == Set(checkout.model.cart.purchasableItems.map(\.id)))
        checkout.model.connectCardReader()
        try await waitForCheckout { checkout.isCollecting }
        #expect(checkout.reader.spyCollectPaymentOrders.map(\.orderID) == [2])
        try checkout.approveCard()
    }

    @Test
    func test_checkOut_when_store_rejects_order_then_retry_can_complete_a_single_card_payment() async throws {
        // Given
        let checkout = CheckoutScenarioTestRunner()
        defer { checkout.close() }
        checkout.store.errorToReturn = Failure.rejected
        await checkout.model.checkOut()
        guard case .error(_, let retry) = checkout.model.orderState else {
            Issue.record("Expected a retry after the failed request")
            return
        }

        // When
        checkout.store.errorToReturn = nil
        retry()
        try await waitForCheckout { checkout.isCollecting }
        try checkout.approveCard()

        // Then
        #expect(checkout.trackedOrders == 2)
        #expect(checkout.reader.spyCollectPaymentOrders.count == 1)
        checkout.model.startNewCart()
        #expect(checkout.model.cart.isEmpty)
        #expect(!checkout.model.paymentState.isSuccess)
    }

    private enum Method: CaseIterable {
        case cash, scanToPay, markAsPaid

        @MainActor func start(_ model: PointOfSaleAggregateModel) async {
            switch self {
            case .cash: model.startCashPayment()
            case .scanToPay: await model.startScanToPayPayment()
            case .markAsPaid: model.startMarkAsPaidPayment()
            }
        }

        @MainActor func cancel(_ model: PointOfSaleAggregateModel) async {
            switch self {
            case .cash: await model.cancelCashPayment()
            case .scanToPay: await model.cancelScanToPayPayment()
            case .markAsPaid: await model.cancelMarkAsPaidPayment()
            }
        }

        @MainActor func confirm(_ model: PointOfSaleAggregateModel) async throws {
            switch self {
            case .cash: try await model.collectCashPayment(changeDueAmount: nil)
            case .scanToPay: try await model.completeScanToPayPayment()
            case .markAsPaid: try await model.confirmMarkAsPaidPayment()
            }
        }
    }

    @Test(arguments: Method.allCases, [false, true])
    private func test_payment_when_reader_cancels_before_or_after_confirmation_then_only_selected_method_succeeds(
        method: Method, readerFirst: Bool
    ) async throws {
        // Given
        let checkout = CheckoutScenarioTestRunner()
        let reply = CheckoutReply()
        defer { reply.send(); checkout.close() }
        try await checkout.checkOut()
        checkout.reader.onCancelPaymentCalled = { @MainActor in
            await reply.hold()
            checkout.finishCollection()
        }
        await method.start(checkout.model)
        try await waitForCheckout { reply.isPending }
        if method == .scanToPay {
            try #require(checkout.model.paymentModel.scanToPayURL != nil)
        }

        // When
        if readerFirst {
            reply.send()
            try await waitForCheckout { !checkout.isCollecting }
        }
        try await method.confirm(checkout.model)
        if !readerFirst { reply.send() }
        try await waitForCheckout { !checkout.isCollecting }

        // Then
        #expect(checkout.reader.spyCollectPaymentOrders.count == 1)
        #expect(checkout.model.paymentState.isSuccess)
        #expect(checkout.store.completedPaymentOrderIDs == (method == .scanToPay ? [] : [1]))
        switch method {
        case .cash: #expect(checkout.model.paymentState.cash == .paymentSuccess)
        case .scanToPay:
            #expect(checkout.store.spyRecordScanToPayPaymentMethodOrder?.orderID == 1)
            #expect(checkout.model.paymentState.scanToPay == .paymentSuccess)
        case .markAsPaid: #expect(checkout.model.paymentState.markAsPaid == .paymentSuccess)
        }
    }

    @Test(arguments: [Method.cash, .markAsPaid])
    private func test_payment_when_store_rejects_confirmation_then_retry_completes_the_sale_once(method: Method) async throws {
        // Given
        let checkout = CheckoutScenarioTestRunner()
        defer { checkout.close() }
        try await checkout.checkOut()
        await method.start(checkout.model)
        checkout.store.resultToReturn = .failure(Failure.rejected)

        // When
        await #expect(throws: Failure.self) { try await method.confirm(checkout.model) }
        #expect(!checkout.model.paymentState.isSuccess)
        checkout.store.resultToReturn = .success(())
        try await method.confirm(checkout.model)

        // Then
        #expect(checkout.store.completedPaymentOrderIDs == [1])
        #expect(checkout.model.paymentState.isSuccess)
    }

    @Test(arguments: Method.allCases, [false, true])
    private func test_cancelPayment_when_reader_replies_after_return_to_cart_then_old_checkout_stays_closed(
        method: Method, checkOutAgain: Bool
    ) async throws {
        // Given
        let checkout = CheckoutScenarioTestRunner()
        let reply = CheckoutReply()
        defer { reply.send(); checkout.close() }
        try await checkout.checkOut()
        checkout.reader.onCancelPaymentCalled = { @MainActor in await reply.hold() }
        await method.start(checkout.model)
        try await waitForCheckout { reply.isPending }

        // When
        let back = Task { await method.cancel(checkout.model) }
        try await waitForCheckout { checkout.model.paymentState.activePaymentMethod == .card }
        checkout.model.addMoreToCart()
        checkout.reader.onCancelPaymentCalled = nil
        if checkOutAgain { try await checkout.checkOut() }
        checkout.reader.collectPaymentOverride = {
            Issue.record("A late reader cancellation restarted payment")
            return .cancellation
        }
        reply.send()
        await back.value

        // Then
        #expect(checkout.model.paymentModel.isActive == checkOutAgain)
        #expect(checkout.isCollecting == checkOutAgain)
        #expect(checkout.reader.spyCollectPaymentOrders.count == (checkOutAgain ? 2 : 1))
        #expect(checkout.store.syncOrderCallCount == 1)
    }

    @Test(arguments: [false, true])
    func test_reader_when_customer_cancels_then_cart_is_editable(cardInserted: Bool) async throws {
        // Given
        let checkout = CheckoutScenarioTestRunner()
        defer { checkout.close() }
        try await checkout.checkOut()
        if cardInserted {
            checkout.reader.paymentEvent = .show(eventDetails: .cardInserted(cancelPayment: {}))
        }

        // When
        checkout.reader.paymentEvent = .show(eventDetails: .cancelledOnReader)
        checkout.finishCollection()

        // Then
        #expect(!CartViewHelper().shouldPreventCartEditing(paymentState: checkout.model.paymentState))
        checkout.model.addMoreToCart()
        checkout.model.remove(cartItem: try #require(checkout.model.cart.purchasableItems.first))
        #expect(checkout.model.cart.isEmpty)
    }

    @Test(arguments: [false, true])
    func test_reader_when_connection_drops_during_validation_then_only_one_payment_finishes(switchToCash: Bool) async throws {
        // Given
        let checkout = CheckoutScenarioTestRunner(connected: false)
        defer { checkout.close() }
        await checkout.model.checkOut()
        checkout.model.connectCardReader()
        try await waitForCheckout { checkout.isCollecting }
        checkout.reader.paymentEvent = .show(eventDetails: .validatingOrder(cancelPayment: {}))

        // When
        checkout.reader.connectedReader = nil
        try #require(!checkout.isCollecting)
        if switchToCash {
            checkout.model.startCashPayment()
        }
        checkout.model.connectCardReader()
        try await waitForCheckout { checkout.reader.connectedReader != nil }

        // Then
        if switchToCash {
            try await checkout.model.collectCashPayment(changeDueAmount: nil)
            #expect(checkout.model.paymentState.cash == .paymentSuccess)
            #expect(checkout.reader.spyCollectPaymentOrders.count == 1)
            #expect(!checkout.isCollecting)
        } else {
            try await waitForCheckout { checkout.isCollecting }
            try checkout.approveCard()
            #expect(checkout.reader.spyCollectPaymentOrders.count == 2)
        }
    }

    @Test
    func test_reader_when_search_ends_after_approval_then_payment_stays_successful() async throws {
        // Given
        let checkout = CheckoutScenarioTestRunner()
        defer { checkout.close() }
        try await checkout.checkOut()
        try checkout.approveCard()

        // When
        checkout.reader.connectedReader = nil
        checkout.reader.connectReaderResult = .canceled
        checkout.model.connectCardReader()
        try await waitForCheckout { checkout.reader.connectReaderCallCount == 1 }
        checkout.reader.paymentEvent = .idle

        // Then
        #expect(checkout.model.paymentState.card == .cardPaymentSuccessful)
        checkout.model.leaveCheckout()
        #expect(checkout.model.cart.isEmpty)
    }

    @Test(arguments: [false, true])
    func test_cardPayment_when_retry_checks_an_uncertain_charge_then_cart_stays_locked_until_resolved(lostAnswer: Bool) async throws {
        // Given
        let checkout = CheckoutScenarioTestRunner()
        defer { checkout.close() }
        try await checkout.checkOut()
        let reader = checkout.reader
        reader.paymentEvent = .show(eventDetails: .cardInserted(cancelPayment: {}))
        reader.paymentEvent = .show(eventDetails: .processing)
        if lostAnswer {
            reader.paymentEvent = .show(eventDetails: .paymentCaptureError(cancelPayment: {}))
        } else {
            reader.paymentEvent = .show(eventDetails: .paymentError(error: Failure.rejected, retryApproach: .tryAgain(retryAction: {}), cancelPayment: {}))
        }

        // When
        reader.paymentEvent = .show(eventDetails: .validatingOrder(cancelPayment: {}))
        reader.connectedReader = nil

        // Then
        #expect(CartViewHelper().shouldPreventCartEditing(paymentState: checkout.model.paymentState))
        #expect(!checkout.model.paymentState.allowsCashPayment)
        if lostAnswer {
            reader.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))
            #expect(checkout.model.paymentState.isSuccess)
        } else {
            reader.connectedReader = .init(name: "Reader", batteryLevel: 1)
            reader.paymentEvent = .show(eventDetails: .preparingForPayment(cancelPayment: {}))
            #expect(!checkout.model.paymentState.canStopCardPayment)
            reader.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: [.insert], cancelPayment: {}))
            #expect(checkout.model.paymentState.canStopCardPayment)
        }
    }

    @Test
    func test_lock_when_old_cancellation_finishes_during_next_checkout_then_second_lock_still_cancels_reader() async throws {
        // Given
        let checkout = CheckoutScenarioTestRunner()
        let reply = CheckoutReply()
        defer { reply.send(); checkout.close() }
        try await checkout.checkOut()
        let payment = checkout.model.paymentModel
        checkout.reader.onCancelPaymentCalled = { @MainActor in await reply.hold() }
        checkout.lock.isLocked = true
        payment.cancelCardPaymentForLock()
        try await waitForCheckout { reply.isPending }
        checkout.lock.isLocked = false
        let unlock = Task { await payment.restartCardPaymentAfterUnlock() }

        // When
        checkout.model.addMoreToCart()
        checkout.reader.onCancelPaymentCalled = { @MainActor [weak checkout] in checkout?.finishCollection() }
        try await checkout.checkOut()
        checkout.lock.isLocked = true
        payment.cancelCardPaymentForLock()
        reply.send()
        await unlock.value

        // Then
        try await waitForCheckout { !checkout.isCollecting }
        #expect(checkout.reader.spyCollectPaymentOrders.count == 2)
    }
}
