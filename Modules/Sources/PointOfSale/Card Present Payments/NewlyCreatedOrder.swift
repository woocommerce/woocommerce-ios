import struct Yosemite.Order

/// An order that checkout has just created, so the app already holds its latest version.
struct NewlyCreatedOrder {
    private static let freshnessWindow: Duration = .seconds(10)

    let order: Order
    /// When checkout sent the create request, so a slow response doesn't extend the window.
    let requestedAt: ContinuousClock.Instant

    func canSkipFetch(whenCharging orderToCharge: Order, at now: ContinuousClock.Instant = .now) -> Bool {
        isFresh(at: now) && orderToCharge == order && isUnpaidDraft
    }

    private func isFresh(at now: ContinuousClock.Instant) -> Bool {
        (.zero ... Self.freshnessWindow).contains(requestedAt.duration(to: now))
    }

    private var isUnpaidDraft: Bool {
        order.status == .autoDraft && order.datePaid == nil && order.chargeID == nil
    }
}
