import Fakes
import Foundation
import Testing
import struct NetworkingCore.Order
@testable import PointOfSale

@MainActor
struct POSOrderCreationTests {
    private let order = Order.fake().copy(siteID: 123, orderID: 456, orderKey: "key", status: .autoDraft,
                                          currency: "USD", total: "10.00")

    @Test(arguments: [-1, 0, 9_999, 10_000, 10_001])
    func test_canSkipFetch_when_reader_is_ready_then_includes_only_first_ten_seconds(milliseconds: Int) {
        // Given
        let creation = POSOrderCreation(order: order, startedAt: .now) { order }

        // When
        let readyAt = creation.startedAt.advanced(by: .milliseconds(milliseconds))

        // Then
        #expect(creation.canSkipFetch(for: order, at: readyAt) == (0...10_000).contains(milliseconds))
    }

    @Test func test_canSkipFetch_when_payment_order_changed_then_requires_fetch() {
        // Given
        let creation = POSOrderCreation(order: order, startedAt: .now) { order }

        // When
        let changes = [order.copy(siteID: 1), order.copy(orderID: 2), order.copy(orderKey: "different"),
                       order.copy(currency: "EUR"), order.copy(total: "20"), order.copy(chargeID: "charge"),
                       order.copy(datePaid: Date()), order.copy(status: .pending)]

        // Then
        for changed in changes {
            #expect(!creation.canSkipFetch(for: changed))
        }
    }

    @Test func test_canSkipFetch_when_creation_is_incomplete_or_already_paid_then_requires_fetch() {
        // Given
        let orders = [order.copy(orderID: 0), order.copy(orderKey: ""), order.copy(currency: ""),
                      order.copy(status: .completed), order.copy(status: .pending),
                      order.copy(datePaid: Date()), order.copy(chargeID: "charge")]

        for order in orders {
            // When
            let creation = POSOrderCreation(order: order, startedAt: .now) { order }

            // Then
            #expect(!creation.canSkipFetch(for: order))
        }
    }
}
