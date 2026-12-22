import Fakes
import Foundation
import Testing
import struct NetworkingCore.Order
@testable import PointOfSale

@MainActor
struct CardPaymentOrderTests {
    private let order = Order.fake().copy(siteID: 123, orderID: 456, status: .autoDraft, total: "10.00")

    @Test(arguments: [(-1, false), (0, true), (9_999, true), (10_000, true), (10_001, false)])
    func test_canSkipFetch_when_time_passes_then_allows_only_first_ten_seconds(milliseconds: Int, expected: Bool) {
        // Given
        let requestedAt = ContinuousClock.now
        let sut = CardPaymentOrder(order: order, createRequestedAt: requestedAt) { true }

        // When
        let now = requestedAt.advanced(by: .milliseconds(milliseconds))

        // Then
        #expect(sut.canSkipFetch(at: now) == expected)
    }

    @Test func test_canSkipFetch_when_checkout_did_not_create_the_order_then_requires_fetch() {
        // Given
        let sut = CardPaymentOrder(order: order, createRequestedAt: nil) { true }

        // Then
        #expect(!sut.canSkipFetch())
    }

    @Test func test_canSkipFetch_when_another_attempt_starts_then_requires_fetch() {
        // Given
        var isFirstAttempt = true
        let sut = CardPaymentOrder(order: order, createRequestedAt: .now) { isFirstAttempt }
        #expect(sut.canSkipFetch())

        // When
        isFirstAttempt = false

        // Then
        #expect(!sut.canSkipFetch())
    }

    @Test func test_canSkipFetch_when_order_is_not_an_unpaid_draft_then_requires_fetch() {
        // Given
        let orders = [order.copy(status: .completed), order.copy(status: .pending),
                      order.copy(datePaid: Date()), order.copy(chargeID: "charge")]

        for order in orders {
            // When
            let sut = CardPaymentOrder(order: order, createRequestedAt: .now) { true }

            // Then
            #expect(!sut.canSkipFetch())
        }
    }
}
