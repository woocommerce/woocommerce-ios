import Fakes
import Foundation
import Testing
import struct NetworkingCore.Order
@testable import PointOfSale

struct NewlyCreatedOrderTests {
    private let order = Order.fake().copy(siteID: 123, orderID: 456, orderKey: "key", status: .autoDraft,
                                          currency: "USD", total: "10.00")

    @Test(arguments: [(-1, false), (0, true), (9_999, true), (10_000, true), (10_001, false)])
    func test_canSkipFetch_when_time_passes_then_allows_only_first_ten_seconds(milliseconds: Int, expected: Bool) {
        // Given
        let sut = NewlyCreatedOrder(order: order, requestedAt: .now)

        // When
        let now = sut.requestedAt.advanced(by: .milliseconds(milliseconds))

        // Then
        #expect(sut.canSkipFetch(whenCharging: order, at: now) == expected)
    }

    @Test func test_canSkipFetch_when_charging_a_different_version_then_requires_fetch() {
        // Given
        let sut = NewlyCreatedOrder(order: order, requestedAt: .now)

        // When
        let changes = [order.copy(siteID: 1), order.copy(orderID: 2), order.copy(orderKey: "different"),
                       order.copy(total: "20"), order.copy(datePaid: Date()), order.copy(status: .pending)]

        // Then
        for changed in changes {
            #expect(!sut.canSkipFetch(whenCharging: changed))
        }
    }

    @Test func test_canSkipFetch_when_order_is_not_an_unpaid_draft_then_requires_fetch() {
        // Given
        let orders = [order.copy(status: .completed), order.copy(status: .pending),
                      order.copy(datePaid: Date()), order.copy(chargeID: "charge")]

        for order in orders {
            // When
            let sut = NewlyCreatedOrder(order: order, requestedAt: .now)

            // Then
            #expect(!sut.canSkipFetch(whenCharging: order))
        }
    }
}
