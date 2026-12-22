import Foundation
import struct Yosemite.Order

/// An order to charge, and whether its card payment can start without fetching it again.
public struct POSCardPaymentOrder {
    public let order: Order
    public let canSkipOrderFetch: @MainActor () -> Bool
}

/// The order that a checkout created, used to decide if its first card payment can skip the fetch.
@MainActor
struct POSOrderCreation {
    private static let maximumAge: Duration = .seconds(10)

    let order: Order
    let startedAt: ContinuousClock.Instant
    let currentOrder: () -> Order?

    func canSkipFetch(for paymentOrder: Order, at now: ContinuousClock.Instant = .now) -> Bool {
        guard (.zero ... Self.maximumAge).contains(startedAt.duration(to: now)),
              let currentOrder = currentOrder(), matches(currentOrder), matches(paymentOrder) else {
            return false
        }
        return order.status == .autoDraft && order.datePaid == nil && order.chargeID == nil &&
            order.orderID > 0 && !order.orderKey.isEmpty && !order.currency.isEmpty
    }

    private func matches(_ other: Order) -> Bool {
        // Order equality doesn't include currency or charge ID.
        order == other && order.currency == other.currency && order.chargeID == other.chargeID
    }
}
