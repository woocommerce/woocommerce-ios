import struct Yosemite.Order

/// The order a card payment is about to charge.
///
/// Card payments fetch the order before charging it, to avoid charging a paid or changed order.
/// When checkout has just created the order, that fetch returns what the app already has and delays the reader.
/// The first payment attempt can skip it for a short time after creation. Every other attempt fetches,
/// because an earlier attempt may have charged the order even if it appeared to fail.
@MainActor
public struct CardPaymentOrder {
    private static let skipFetchWindow: Duration = .seconds(10)

    public let order: Order
    private let createdAt: ContinuousClock.Instant?
    private let isFirstAttempt: () -> Bool

    init(order: Order, createdAt: ContinuousClock.Instant?, isFirstAttempt: @escaping () -> Bool) {
        self.order = order
        self.createdAt = createdAt
        self.isFirstAttempt = isFirstAttempt
    }

    public func canSkipFetch(at now: ContinuousClock.Instant = .now) -> Bool {
        guard let createdAt, isFirstAttempt() else { return false }
        return (.zero ... Self.skipFetchWindow).contains(createdAt.duration(to: now)) && isUnpaidDraft
    }

    private var isUnpaidDraft: Bool {
        order.status == .autoDraft && order.datePaid == nil && order.chargeID == nil
    }
}
