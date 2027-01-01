import Foundation
import Testing
import enum Yosemite.OrderStatusEnum
import struct Yosemite.Order
@testable import PointOfSale

@MainActor
struct POSCartScanToPayVerifierTests {
    private let orderController = MockPointOfSaleOrderController()

    /// Cash on delivery leaves the order in `processing`.
    @Test(arguments: [OrderStatusEnum.pending, .processing, .completed])
    func test_checkPaymentStatus_when_order_has_no_paid_date_then_returns_pending(status: OrderStatusEnum) async throws {
        // Given
        orderController.reloadCurrentOrderResult = .success(Order.fake().copy(status: status, datePaid: .some(.none)))
        let sut = POSCartScanToPayVerifier(orderController: orderController)

        // When
        let result = try await sut.checkPaymentStatus()

        // Then
        #expect(result == .pending)
    }

    /// Bank transfers, checks, uncaptured authorizations and payments under review leave the order in `on-hold`.
    @Test
    func test_checkPaymentStatus_when_order_is_on_hold_without_paid_date_then_returns_onHold() async throws {
        // Given
        orderController.reloadCurrentOrderResult = .success(Order.fake().copy(status: .onHold, datePaid: .some(.none)))
        let sut = POSCartScanToPayVerifier(orderController: orderController)

        // When
        let result = try await sut.checkPaymentStatus()

        // Then
        #expect(result == .onHold)
    }

    @Test(arguments: [OrderStatusEnum.processing, .onHold, .completed])
    func test_checkPaymentStatus_when_order_has_paid_date_then_returns_paid(status: OrderStatusEnum) async throws {
        // Given
        let order = Order.fake().copy(status: status, datePaid: Date())
        orderController.reloadCurrentOrderResult = .success(order)
        let sut = POSCartScanToPayVerifier(orderController: orderController)

        // When
        let result = try await sut.checkPaymentStatus()

        // Then
        #expect(result == .paid(order))
    }

    @Test
    func test_checkPaymentStatus_when_reload_fails_then_throws() async {
        // Given
        orderController.reloadCurrentOrderResult = .failure(URLError(.notConnectedToInternet))
        let sut = POSCartScanToPayVerifier(orderController: orderController)

        // When/Then
        await #expect(throws: URLError.self) {
            try await sut.checkPaymentStatus()
        }
    }
}
