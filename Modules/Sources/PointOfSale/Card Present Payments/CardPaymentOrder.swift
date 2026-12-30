import struct Yosemite.Order

/// The order a card payment is about to charge.
///
/// Card payments fetch the order before charging it, to avoid charging a paid or changed order.
/// When the app has just created or updated the order, that fetch returns what the app already has and delays the reader.
/// The first payment attempt can skip it for a short time after that response. Every other attempt fetches,
/// because an earlier attempt may have charged the order even if it appeared to fail.
@MainActor
public struct CardPaymentOrder {
    private static let skipFetchWindow: Duration = .seconds(10)

    public let order: Order
    public let checkBeforeCharge: (@MainActor () async throws -> Void)?
    private let receivedAt: ContinuousClock.Instant?
    private let isFirstAttempt: () -> Bool

    public init(order: Order,
                receivedAt: ContinuousClock.Instant?,
                isFirstAttempt: @escaping () -> Bool,
                checkBeforeCharge: (@MainActor () async throws -> Void)? = nil) {
        self.order = order
        self.checkBeforeCharge = checkBeforeCharge
        self.receivedAt = receivedAt
        self.isFirstAttempt = isFirstAttempt
    }

    public func canSkipFetch(at now: ContinuousClock.Instant = .now) -> Bool {
        guard let receivedAt, isFirstAttempt() else { return false }
        return (.zero ... Self.skipFetchWindow).contains(receivedAt.duration(to: now)) && isUnpaid
    }

    private var isUnpaid: Bool {
        [.autoDraft, .pending].contains(order.status) && order.datePaid == nil && order.chargeID == nil
    }
}
