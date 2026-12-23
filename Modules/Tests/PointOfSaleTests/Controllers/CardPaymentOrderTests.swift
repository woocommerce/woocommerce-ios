import Fakes
import Foundation
import Testing
import struct NetworkingCore.Order
import enum NetworkingCore.OrderStatusEnum
@testable import PointOfSale

@MainActor
struct CardPaymentOrderTests {
    private let order = Order.fake().copy(siteID: 123, orderID: 456, status: .autoDraft, total: "10.00")

    @Test(arguments: [(-1, false), (0, true), (9_999, true), (10_000, true), (10_001, false)])
    func test_canSkipFetch_when_time_passes_then_allows_only_first_ten_seconds(milliseconds: Int, expected: Bool) {
        // Given
        let receivedAt = ContinuousClock.now
        let sut = CardPaymentOrder(order: order, receivedAt: receivedAt, isFirstAttempt: { true })

        // When
        let now = receivedAt.advanced(by: .milliseconds(milliseconds))

        // Then
        #expect(sut.canSkipFetch(at: now) == expected)
    }

    @Test(arguments: [OrderStatusEnum.autoDraft, .pending])
    func test_canSkipFetch_when_order_is_awaiting_payment_then_allows_skip(status: OrderStatusEnum) {
        // Given
        let sut = CardPaymentOrder(order: order.copy(status: status), receivedAt: .now, isFirstAttempt: { true })

        // Then
        #expect(sut.canSkipFetch())
    }

    @Test func test_canSkipFetch_when_order_was_not_just_saved_then_requires_fetch() {
        // Given
        let sut = CardPaymentOrder(order: order, receivedAt: nil, isFirstAttempt: { true })

        // Then
        #expect(!sut.canSkipFetch())
    }

    @Test func test_canSkipFetch_when_another_attempt_starts_then_requires_fetch() {
        // Given
        var isFirstAttempt = true
        let sut = CardPaymentOrder(order: order, receivedAt: .now, isFirstAttempt: { isFirstAttempt })
        #expect(sut.canSkipFetch())

        // When
        isFirstAttempt = false

        // Then
        #expect(!sut.canSkipFetch())
    }

    @Test func test_canSkipFetch_when_order_is_not_awaiting_payment_then_requires_fetch() {
        // Given
        let orders = [order.copy(status: .completed), order.copy(status: .onHold),
                      order.copy(datePaid: Date()), order.copy(chargeID: "charge")]

        for order in orders {
            // When
            let sut = CardPaymentOrder(order: order, receivedAt: .now, isFirstAttempt: { true })

            // Then
            #expect(!sut.canSkipFetch())
        }
    }
}
