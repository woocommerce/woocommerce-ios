import Testing
import Foundation
import Combine
@testable import PointOfSale
import struct Yosemite.POSOrder
import enum NetworkingCore.OrderStatusEnum

@MainActor
final class POSOrderListModelTests {
    private let mockOrdersController = MockPOSOrderListController()
    private let mockRefundController = MockPOSRefundController()
    private let mockReceiptSender = MockPOSReceiptSender()
    private lazy var sut = POSOrderListModel(
        ordersController: mockOrdersController,
        refundController: mockRefundController,
        receiptSender: mockReceiptSender,
        refundSubmissionModel: POSRefundSubmissionModel()
    )

    @Test func sendReceipt_when_successful_then_calls_receipt_controller_and_updates_order() async throws {
        // Given
        let testOrder = makeTestOrder(id: 123, email: "original@example.com")
        let testEmail = "updated@example.com"

        // When
        try await sut.sendReceipt(order: testOrder, email: testEmail)

        // Then
        #expect(mockReceiptSender.sendReceiptWasCalled == true)
        #expect(mockReceiptSender.sendReceiptCalledWithOrderID == 123)
        #expect(mockReceiptSender.sendReceiptCalledWithEmail == testEmail)
        #expect(mockOrdersController.updateOrderCalled == true)
        #expect(mockOrdersController.spyUpdateOrderID == 123)
    }

    @Test func sendReceipt_when_receipt_fails_then_throws_error_and_does_not_update_order() async throws {
        // Given
        let testOrder = makeTestOrder(id: 789, email: "fail@example.com")
        let testEmail = "error@example.com"
        mockReceiptSender.sendReceiptErrorToThrow = MockPOSReceiptSender.TestError.sendReceiptFailed

        // When & Then
        await #expect(throws: MockPOSReceiptSender.TestError.sendReceiptFailed) {
            try await sut.sendReceipt(order: testOrder, email: testEmail)
        }

        // Receipt controller should have been called
        #expect(mockReceiptSender.sendReceiptWasCalled == true)

        // But order update should NOT have been called since receipt failed
        #expect(mockOrdersController.updateOrderCalled == false)
    }

    @Test func sendReceipt_when_updateOrder_fails_then_throws_error() async throws {
        // Given
        let testOrder = makeTestOrder(id: 999, email: "update-fail@example.com")
        let testEmail = "success@example.com"
        mockOrdersController.shouldThrowError = true

        // When & Then
        await #expect(throws: MockPOSOrderListController.TestError.updateOrderFailed) {
            try await sut.sendReceipt(order: testOrder, email: testEmail)
        }

        // Receipt should have succeeded before update failed
        #expect(mockReceiptSender.sendReceiptWasCalled == true)
        #expect(mockReceiptSender.sendReceiptCalledWithOrderID == 999)
        #expect(mockReceiptSender.sendReceiptCalledWithEmail == testEmail)
        #expect(mockOrdersController.updateOrderCalled == true)
        #expect(mockOrdersController.spyUpdateOrderID == 999)
    }

    @Test func selectOrder_then_selects_the_order_and_resets_the_refund_flow() async throws {
        // Given
        let testOrder = makeTestOrder(id: 321, email: "customer@example.com")

        // When
        sut.selectOrder(testOrder)

        // Then
        #expect(mockOrdersController.selectedOrder?.id == 321)
        #expect(mockRefundController.resetCalled == true)
    }

    @Test func startRefundFlow_then_starts_it_for_the_selected_order() async throws {
        // Given
        mockOrdersController.selectedOrder = makeTestOrder(id: 555, email: "customer@example.com")

        // When
        let result = await sut.startRefundFlow()

        // Then
        #expect(mockRefundController.startRefundFlowOrderID == 555)
        #expect(result == .hasItemsToRefund)
    }

    @Test func startRefundFlow_when_no_order_is_selected_then_fails_without_starting_it() async throws {
        // When
        let result = await sut.startRefundFlow()

        // Then
        #expect(mockRefundController.startRefundFlowOrderID == nil)
        #expect(result == .failed)
    }

    @Test func preloadRefund_then_preloads_for_the_selected_order() async throws {
        // Given
        mockOrdersController.selectedOrder = makeTestOrder(id: 777, email: "customer@example.com")

        // When
        await sut.preloadRefund()

        // Then
        #expect(mockRefundController.preloadedOrderID == 777)
    }

    @Test func preloadRefund_when_no_order_is_selected_then_does_not_preload() async throws {
        // When
        await sut.preloadRefund()

        // Then
        #expect(mockRefundController.preloadedOrderID == nil)
    }

    @Test func processRefund_when_successful_then_refreshes_the_refunded_order() async throws {
        // Given
        mockOrdersController.selectedOrder = makeTestOrder(id: 456, email: "customer@example.com")
        mockRefundController.stubRefundedOrderID = 456

        // When
        try await sut.processRefund(reason: "Damaged") { true }

        // Then
        #expect(mockRefundController.processRefundCalled == true)
        #expect(mockRefundController.spyProcessRefundReason == "Damaged")
        #expect(mockOrdersController.spyUpdateOrderID == 456)
        #expect(mockOrdersController.loadOrderRefundsCalled == true)
    }

    @Test func processRefund_when_order_refresh_fails_then_still_loads_the_refunds() async throws {
        // Given a successful refund whose post-refund order refresh fails
        mockOrdersController.selectedOrder = makeTestOrder(id: 456, email: "customer@example.com")
        mockRefundController.stubRefundedOrderID = 456
        mockOrdersController.shouldThrowError = true

        // When
        try await sut.processRefund(reason: nil) { true }

        // Then
        #expect(mockOrdersController.updateOrderCalled == true)
        #expect(mockOrdersController.loadOrderRefundsCalled == true)
    }

    @Test func processRefund_when_submission_fails_then_throws_without_refreshing_the_order() async throws {
        // Given
        mockOrdersController.selectedOrder = makeTestOrder(id: 456, email: "customer@example.com")
        mockRefundController.processRefundErrorToThrow = MockPOSRefundController.TestError.processRefundFailed

        // When & Then
        await #expect(throws: MockPOSRefundController.TestError.processRefundFailed) {
            try await sut.processRefund(reason: nil) { true }
        }
        #expect(mockOrdersController.updateOrderCalled == false)
        #expect(mockOrdersController.loadOrderRefundsCalled == false)
    }

    @Test func processRefund_when_card_refund_is_interrupted_then_tracks_activity_until_completion_and_blocks_same_order_on_unknown_result() async {
        // Given
        let order = makeTestOrder(id: 456, email: "customer@example.com")
        mockOrdersController.selectedOrder = order
        mockRefundController.requiresCardPresentRefund = true
        mockRefundController.processRefundErrorToThrow = MockPOSRefundController.TestError.processRefundFailed
        var completions = 0
        let observation = sut.cardPresentRefundCompletions.sink { completions += 1 }
        defer { observation.cancel() }
        mockRefundController.onProcessRefund = {
            #expect(self.sut.isCardPresentRefundInProgress)
            #expect(self.sut.interruptRefundForLock())
            #expect(!self.sut.interruptRefundForLock())
            #expect(completions == 0)
            self.sut.selectOrder(nil)
        }
        defer { mockRefundController.onProcessRefund = nil }

        // When
        await #expect(throws: MockPOSRefundController.TestError.processRefundFailed) {
            try await sut.processRefund(reason: nil) { true }
        }

        // Then
        #expect(!sut.isCardPresentRefundInProgress)
        #expect(completions == 1)
        #expect(mockOrdersController.spyUpdateOrderID == order.id)
        #expect(!sut.canStartRefund(for: order.id))
        #expect(sut.canStartRefund(for: 789))
    }

    @Test func processRefund_when_cash_refund_is_interrupted_then_refreshes_the_selected_order_without_reader_cancellation() async throws {
        // Given
        let order = makeTestOrder(id: 456, email: "customer@example.com")
        mockOrdersController.selectedOrder = order
        mockRefundController.stubRefundedOrderID = order.id
        mockRefundController.onProcessRefund = {
            #expect(!self.sut.isCardPresentRefundInProgress)
            #expect(!self.sut.interruptRefundForLock())
        }
        defer { mockRefundController.onProcessRefund = nil }

        // When
        try await sut.processRefund(reason: nil) { true }

        // Then
        #expect(mockOrdersController.selectedOrder == order)
        #expect(mockOrdersController.spyUpdateOrderID == order.id)
        #expect(sut.canStartRefund(for: order.id))
    }

    @Test func processRefund_when_the_reader_reports_an_error_then_locking_resumes_before_alert_dismissal() async {
        // Given
        let order = makeTestOrder(id: 456, email: "customer@example.com")
        mockOrdersController.selectedOrder = order
        mockRefundController.requiresCardPresentRefund = true
        mockRefundController.processRefundErrorToThrow = MockPOSRefundController.TestError.processRefundFailed
        mockRefundController.onProcessRefund = {
            // When
            self.sut.refundSubmissionModel.state = .cardPresentEvent(.paymentCaptureError(cancelPayment: {}))

            // Then
            #expect(!self.sut.isCardPresentRefundInProgress)
            #expect(self.sut.isAwaitingCardPresentRefundErrorDismissal)
            #expect(!self.sut.canStartRefund(for: order.id))
            #expect(self.sut.interruptRefundForLock())
        }
        defer { mockRefundController.onProcessRefund = nil }
        await #expect(throws: MockPOSRefundController.TestError.processRefundFailed) {
            try await sut.processRefund(reason: nil) { true }
        }
    }

    @Test func processRefund_when_cashier_unlocks_then_rejects_the_previous_operators_approval() async throws {
        // Given
        mockOrdersController.selectedOrder = makeTestOrder(id: 456, email: "customer@example.com")
        let session = MockPOSAccessSession(currentStaff: POSLocalRole.admin.staff, signInResult: .success(POSLocalRole.cashier.staff))
        let approvalScope = session.accessScope
        session.lock()
        try await session.signIn(withPIN: "2222")

        // When
        await #expect(throws: POSRefundSubmissionError.canceledByUser) {
            try await sut.processRefund(reason: nil) { session.isCurrent(approvalScope) }
        }

        // Then
        #expect(!mockRefundController.processRefundCalled)
    }

    @Test func processRefund_when_scope_expires_before_the_lock_callback_then_requires_review() async {
        // Given
        let order = makeTestOrder(id: 456, email: "customer@example.com")
        mockOrdersController.selectedOrder = order
        mockRefundController.requiresCardPresentRefund = true
        mockRefundController.processRefundErrorToThrow = MockPOSRefundController.TestError.processRefundFailed
        var isAccessScopeCurrent = true
        mockRefundController.onProcessRefund = { isAccessScopeCurrent = false }
        defer { mockRefundController.onProcessRefund = nil }

        // When
        await #expect(throws: MockPOSRefundController.TestError.processRefundFailed) {
            try await sut.processRefund(reason: nil, isAccessScopeCurrent: { isAccessScopeCurrent })
        }

        // Then
        #expect(mockOrdersController.spyUpdateOrderID == order.id)
        #expect(!sut.canStartRefund(for: order.id))
    }

    private func makeTestOrder(id: Int64, email: String) -> POSOrder {
        POSOrder(
            id: id,
            number: "\(id)",
            dateCreated: Date(),
            status: .completed,
            formattedTotal: "$10.00",
            formattedSubtotal: "$10.00",
            customerEmail: email,
            paymentMethodID: "woocommerce_payments",
            paymentMethodTitle: "Test Payment",
            lineItems: [],
            refunds: [],
            formattedDiscountTotal: nil,
            formattedTotalTax: "$0.00",
            formattedPaymentTotal: "$10.00",
            formattedNetAmount: nil,
            datePaid: Date()
        )
    }
}
