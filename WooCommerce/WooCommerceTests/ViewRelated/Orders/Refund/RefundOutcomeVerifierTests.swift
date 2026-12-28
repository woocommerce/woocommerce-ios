import Foundation
import Testing
import Yosemite
import enum NetworkingCore.DotcomError
@testable import WooCommerce

@MainActor
struct RefundOutcomeVerifierTests {
    private let stores = MockStoresManager(sessionManager: .testingInstance)
    private let order = Order.fake().copy(siteID: 1, orderID: 2)
    private let store = StoreSpy()
    private let sut: RefundOutcomeVerifier

    init() {
        sut = RefundOutcomeVerifier(stores: stores)
        stores.whenReceivingAction(ofType: RefundAction.self) { [store] action in
            if case let .fetchRefunds(_, _, onCompletion) = action {
                onCompletion(store.fetchResults.removeFirst())
            }
        }
    }

    @Test func test_submit_when_refunds_cannot_be_loaded_then_does_not_send() async {
        // Given
        store.fetchResults = [.failure(URLError(.notConnectedToInternet))]

        // When/Then
        await #expect(throws: RefundOutcomeError.refundsNotLoaded) { try await submit() }
        #expect(store.sendCount == 0)
    }

    @Test func test_submit_when_store_has_a_refund_the_order_does_not_include_then_never_sends() async {
        // Given
        store.fetchResults = Array(repeating: .success([refund(id: 9), refund(id: 10)]), count: 2)

        // When/Then
        await #expect(throws: RefundOutcomeError.orderOutdated) { try await submit(orderRefundIDs: [9]) }
        await #expect(throws: RefundOutcomeError.orderOutdated) { try await submit(orderRefundIDs: [9]) }
        #expect(store.sendCount == 0)
    }

    @Test func test_submit_when_order_includes_all_refunds_of_the_store_then_sends_once() async throws {
        // Given
        store.fetchResults = [.success([refund(id: 9), refund(id: 10)])]

        // When
        let confirmation = try await submit(orderRefundIDs: [10, 9])

        // Then
        #expect(confirmation == .reply)
        #expect(store.sendCount == 1)
    }

    @Test func test_submit_when_order_was_reloaded_after_a_refund_then_sends_the_next_refund() async throws {
        // Given
        store.fetchResults = [.success([]), .success([refund(id: 10)]), .success([refund(id: 10)])]
        try await submit()
        await #expect(throws: RefundOutcomeError.orderOutdated) { try await submit() }

        // When
        try await submit(orderRefundIDs: [10])

        // Then
        #expect(store.sendCount == 2)
    }

    @Test func test_submit_when_store_replies_then_confirms_without_check() async throws {
        // Given
        store.fetchResults = [.success([])]

        // When
        let confirmation = try await submit()

        // Then
        #expect(confirmation == .reply)
        #expect(store.sendCount == 1)
    }

    @Test func test_submit_when_store_refuses_then_relays_error_and_next_attempt_sends() async throws {
        // Given
        let refusal = DotcomError.unknown(code: "woocommerce_rest_cannot_create_order_refund", message: nil, data: nil)
        store.fetchResults = [.success([]), .success([])]
        store.sendErrors = [refusal]

        // When
        await #expect(throws: refusal) { try await submit() }
        try await submit()

        // Then
        #expect(store.sendCount == 2)
    }

    @Test func test_submit_when_reply_is_lost_and_new_refund_matches_then_confirms() async throws {
        // Given
        store.fetchResults = [.success([]), .success([refund(id: 10)])]
        store.sendErrors = [URLError(.timedOut)]

        // When
        let confirmation = try await submit()

        // Then
        #expect(confirmation == .foundOnStore)
        #expect(store.sendCount == 1)
    }

    @Test func test_submit_when_only_an_older_refund_matches_then_is_not_recorded() async {
        // Given
        store.fetchResults = [.success([refund(id: 9)]), .success([refund(id: 9)])]
        store.sendErrors = [URLError(.timedOut)]

        // When/Then
        await #expect(throws: RefundOutcomeError.notRecorded) { try await submit(orderRefundIDs: [9]) }
    }

    @Test func test_submit_when_not_recorded_then_retry_checks_the_original_refunds_before_sending() async throws {
        // Given
        store.fetchResults = [.success([refund(id: 9)]), .success([refund(id: 9)]), .success([refund(id: 9), refund(id: 10)])]
        store.sendErrors = [URLError(.timedOut)]
        await #expect(throws: RefundOutcomeError.notRecorded) { try await submit(orderRefundIDs: [9]) }

        // When
        let confirmation = try await submit(orderRefundIDs: [9])

        // Then
        #expect(confirmation == .foundOnStore)
        #expect(store.sendCount == 1)
    }

    @Test func test_submit_when_still_not_recorded_then_retry_sends_again() async throws {
        // Given
        store.fetchResults = [.success([]), .success([]), .success([])]
        store.sendErrors = [URLError(.timedOut)]
        await #expect(throws: RefundOutcomeError.notRecorded) { try await submit() }

        // When
        let confirmation = try await submit()

        // Then
        #expect(confirmation == .reply)
        #expect(store.sendCount == 2)
    }

    @Test func test_submit_when_check_fails_then_retries_only_the_check() async throws {
        // Given
        let failure = Result<[Refund], Error>.failure(URLError(.timedOut))
        store.fetchResults = [.success([]), failure, failure, .success([refund(id: 10)])]
        store.sendErrors = [URLError(.timedOut)]

        // When
        await #expect(throws: RefundOutcomeError.checkFailed) { try await submit() }
        await #expect(throws: RefundOutcomeError.checkFailed) { try await submit() }
        let confirmation = try await submit()

        // Then
        #expect(confirmation == .foundOnStore)
        #expect(store.sendCount == 1)
    }

    @Test func test_submit_when_payment_is_unconfirmed_then_retries_only_the_check() async throws {
        // Given
        store.fetchResults = [.success([]), .success([refund(id: 10, isPaid: false)]), .success([refund(id: 10)])]
        store.sendErrors = [URLError(.timedOut)]

        // When
        await #expect(throws: RefundOutcomeError.notConfirmed) { try await submit() }
        let confirmation = try await submit()

        // Then
        #expect(confirmation == .foundOnStore)
        #expect(store.sendCount == 1)
    }

    @Test func test_submit_when_refund_is_manual_then_confirms_without_payment() async throws {
        // Given
        store.fetchResults = [.success([]), .success([refund(id: 10, isPaid: false)])]
        store.sendErrors = [URLError(.timedOut)]

        // When
        let confirmation = try await submit(isAutomatic: false)

        // Then
        #expect(confirmation == .foundOnStore)
    }

    @Test(arguments: [("20.00", "5", -1), ("10.00", "6", -1), ("10.00", "5", -2)] as [(String, String, Decimal)])
    func test_submit_when_new_refund_is_a_different_one_then_is_not_confirmed(amount: String, itemID: String, quantity: Decimal) async {
        // Given
        store.fetchResults = [.success([]), .success([refund(id: 10, amount: amount, itemID: itemID, quantity: quantity)])]
        store.sendErrors = [URLError(.timedOut)]

        // When/Then
        await #expect(throws: RefundOutcomeError.notConfirmed) { try await submit() }
        #expect(store.sendCount == 1)
    }

    @Test func test_submit_when_a_fee_was_sent_but_the_new_refund_has_a_product_then_is_not_confirmed() async {
        // Given
        store.fetchResults = [.success([]), .success([refund(id: 10)])]
        store.sendErrors = [URLError(.timedOut)]

        // When/Then
        await #expect(throws: RefundOutcomeError.notConfirmed) { try await submit(quantity: 0) }
    }

    @Test(arguments: [Decimal(1), 0])
    func test_submit_when_the_late_refund_may_be_from_an_earlier_selection_then_is_not_confirmed(quantity: Decimal) async {
        // Given
        let late = Refund.fake().copy(refundID: 10, amount: "10.00", isAutomated: true,
                                      items: quantity == 0 ? [] : [OrderItemRefund.fake().copy(refundedItemID: nil, quantity: -quantity)])
        store.fetchResults = [.success([]), .success([]), .success([late])]
        store.sendErrors = [URLError(.timedOut)]
        await #expect(throws: RefundOutcomeError.notRecorded) { try await submit(quantity: quantity, itemID: 5) }

        // When/Then
        await #expect(throws: RefundOutcomeError.notConfirmed) { try await submit(quantity: quantity, itemID: 6) }
        #expect(store.sendCount == 1)
    }

    @Test func test_submit_when_the_new_refund_is_for_another_fee_then_is_not_confirmed() async {
        // Given
        let otherFee = Refund.fake().copy(refundID: 10, amount: "10.00", isAutomated: true, items: [], feeLines: [.fake().copy(refundedItemID: 6)])
        store.fetchResults = [.success([]), .success([otherFee])]
        store.sendErrors = [URLError(.timedOut)]

        // When/Then
        await #expect(throws: RefundOutcomeError.notConfirmed) { try await submit(quantity: 0, itemID: 5) }
    }

    @Test func test_submit_when_amount_has_more_decimals_than_the_store_then_confirms() async throws {
        // Given
        store.fetchResults = [.success([]), .success([refund(id: 10, amount: "10.13")])]
        store.sendErrors = [URLError(.timedOut)]

        // When
        let confirmation = try await submit(amount: "10.125")

        // Then
        #expect(confirmation == .foundOnStore)
    }
}

private extension RefundOutcomeVerifierTests {
    final class StoreSpy {
        var fetchResults: [Result<[Refund], Error>] = []
        var sendErrors: [Error] = []
        var sendCount = 0
    }

    @discardableResult
    func submit(amount: String = "10",
                isAutomatic: Bool = true,
                quantity: Decimal = 1,
                itemID: Int64 = 5,
                orderRefundIDs: [Int64] = []) async throws -> RefundOutcomeVerifier.Confirmation {
        let order = order.copy(refunds: orderRefundIDs.map { OrderRefundCondensed(refundID: $0, reason: nil, total: "-10.00") })
        let refund = Refund.fake().copy(amount: amount, createAutomated: isAutomatic, items: [OrderItemRefund.fake().copy(itemID: itemID, quantity: quantity)])
        return try await sut.submit(refund, for: order) {
            store.sendCount += 1
            if !store.sendErrors.isEmpty {
                throw store.sendErrors.removeFirst()
            }
        }
    }

    func refund(id: Int64, amount: String = "10.00", isPaid: Bool = true, itemID: String = "5", quantity: Decimal = -1) -> Refund {
        Refund.fake().copy(refundID: id, amount: amount, isAutomated: isPaid, items: [OrderItemRefund.fake().copy(refundedItemID: itemID, quantity: quantity)])
    }
}
