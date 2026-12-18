import Foundation
import Testing
import Fakes
@testable import Networking
@testable import Yosemite

struct RecentOrderCreationsTests {
    private let order = Order.fake().copy(siteID: 1, orderID: 2, orderKey: "key", status: .pending, currency: "USD",
                                         dateCreated: .distantPast, dateModified: .distantFuture, total: "9.50")
    private let now = ContinuousClock.now
    private let sut = RecentOrderCreations()

    @Test
    func test_createOrder_when_followed_by_update_and_fetch_then_only_create_registers() async throws {
        // Given
        let network = MockNetwork()
        let remote = OrdersRemote(network: network, mutations: sut)
        network.simulateResponse(requestUrlSuffix: "orders", filename: "order-auto-draft-status")
        let created = try await remote.createPOSOrder(siteID: order.siteID, order: order, fields: [.status])
        network.simulateResponse(requestUrlSuffix: "orders/\(created.orderID)", filename: "order-auto-draft-status")

        // When
        let updated = try await remote.updatePOSOrder(siteID: order.siteID, order: created, fields: [.status])

        // Then
        #expect(sut.beginPayment(for: updated) == nil)

        // When
        let fetched = try await remote.loadPOSOrder(siteID: order.siteID, orderID: created.orderID)

        // Then
        #expect(sut.beginPayment(for: fetched) == nil)
    }

    @Test(arguments: [OrdersRemote.OrderCreationSource.storeManagement, .pointOfSale])
    func test_createOrder_when_successful_then_registers_the_returned_order(source: OrdersRemote.OrderCreationSource) async throws {
        // Given
        let network = MockNetwork()
        let remote = OrdersRemote(network: network, mutations: sut)
        network.simulateResponse(requestUrlSuffix: "orders", filename: "order-auto-draft-status")

        // When
        let created: Order = try await withCheckedThrowingContinuation { continuation in
            remote.createOrder(siteID: order.siteID, order: order, giftCard: nil, fields: [.status], source: source) {
                continuation.resume(with: $0)
            }
        }

        // Then
        #expect(sut.beginPayment(for: created) != nil)
    }

    @Test
    func test_createOrder_when_request_fails_then_does_not_register_the_submitted_order() async {
        // Given
        let network = MockNetwork()
        let remote = OrdersRemote(network: network, mutations: sut)
        network.simulateError(requestUrlSuffix: "orders", error: URLError(.timedOut))

        // When
        await #expect(throws: (any Error).self) {
            try await remote.createPOSOrder(siteID: order.siteID, order: order, fields: [.status])
        }

        // Then
        #expect(sut.beginPayment(for: order) == nil)
    }

    @Test(arguments: [-1, 0, 9999, 10000, 10001])
    func test_takeOrder_when_measuring_elapsed_time_then_only_first_attempt_within_ten_seconds_qualifies(milliseconds: Int) {
        // Given
        let time = now.advanced(by: .milliseconds(milliseconds))
        let sut = RecentOrderCreations(now: { time })
        sut.record(order, at: now)
        let attempt = sut.beginPayment(for: order)

        // When
        let result = sut.takeOrder(for: order, attempt: attempt)

        // Then
        #expect(result == ((0...10000).contains(milliseconds) ? order : nil))
        #expect(sut.takeOrder(for: order, attempt: attempt) == nil)
        #expect(sut.beginPayment(for: order) == nil)
    }

    @Test
    func test_beginPayment_when_no_create_or_app_restarted_then_requires_fetch() {
        // Given
        sut.record(order)

        // When
        let restarted = RecentOrderCreations()

        // Then
        #expect(restarted.beginPayment(for: order) == nil)
        #expect(sut.beginPayment(for: order.copy(siteID: 2)) == nil)
        #expect(sut.beginPayment(for: order.copy(orderID: 3)) == nil)
    }

    @Test
    func test_takeOrder_when_order_edited_during_preflight_then_requires_fetch() {
        // Given
        sut.record(order)
        let attempt = sut.beginPayment(for: order)

        // When
        sut.invalidate(siteID: order.siteID, orderID: order.orderID)

        // Then
        #expect(sut.takeOrder(for: order, attempt: attempt) == nil)
    }

    @Test
    func test_takeOrder_when_payment_data_is_missing_or_changed_then_requires_fetch() {
        // Given
        for other in [order.copy(orderKey: ""), order.copy(orderKey: "different"), order.copy(currency: "EUR"),
                      order.copy(total: "7.00"), order.copy(datePaid: Date()), order.copy(status: .completed),
                      order.copy(chargeID: "charge"), order.copy(customerNote: "Updated")] {
            sut.record(order)

            // When
            let attempt = sut.beginPayment(for: other)

            // Then
            #expect(sut.takeOrder(for: other, attempt: attempt) == nil)
            #expect(sut.beginPayment(for: order) == nil)
        }
    }

    @Test
    func test_takeOrder_when_create_response_is_incomplete_or_paid_then_requires_fetch() {
        for created in [order.copy(siteID: 0), order.copy(orderKey: ""), order.copy(currency: ""),
                        order.copy(total: "invalid"), order.copy(total: "9.50USD"), order.copy(total: "9.5.0"),
                        order.copy(datePaid: Date()), order.copy(status: .processing), order.copy(chargeID: "charge")] {
            // Given
            sut.record(created)

            // When
            let attempt = sut.beginPayment(for: created)

            // Then
            #expect(sut.takeOrder(for: created, attempt: attempt) == nil)
        }
    }

    @Test
    func test_beginPayment_when_overlapping_attempts_then_no_stale_claim_and_other_orders_are_independent() {
        // Given
        let other = order.copy(orderID: 3)
        sut.record(order)
        sut.record(other)
        let first = sut.beginPayment(for: order)

        // When
        let second = sut.beginPayment(for: order)

        // Then
        #expect(first != nil)
        #expect(second == nil)
        #expect(sut.takeOrder(for: order, attempt: first) == nil)
        #expect(sut.takeOrder(for: other, attempt: sut.beginPayment(for: other)) == other)
    }
}
