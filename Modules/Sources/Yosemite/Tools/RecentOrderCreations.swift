import Foundation
import Networking
import Synchronization

public final class RecentOrderCreations: Sendable {
    public static let shared = RecentOrderCreations()

    private struct Key: Hashable {
        let siteID: Int64
        let orderID: Int64
    }

    private enum Attempt: Equatable {
        case claimed(UUID)
        case preparing(UUID)
    }

    private struct Creation {
        let order: Order
        let receivedAt: ContinuousClock.Instant
        var attempt: Attempt?

        func isRecent(at time: ContinuousClock.Instant) -> Bool {
            (.zero ... .seconds(10)).contains(receivedAt.duration(to: time))
        }
    }

    private let creations = Mutex<[Key: Creation]>([:])

    private let now: @Sendable () -> ContinuousClock.Instant

    init(now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.now = now
    }

    func record(_ order: Order, at time: ContinuousClock.Instant = .now) {
        let key = Key(siteID: order.siteID, orderID: order.orderID)
        creations.withLock { entries in
            let current = now()
            entries = entries.filter { $0.value.isRecent(at: current) }
            entries[key] = Creation(order: order, receivedAt: time)
        }
    }

    public func invalidate(siteID: Int64, orderID: Int64) {
        creations.withLock { $0[Key(siteID: siteID, orderID: orderID)] = nil }
    }

    public func beginPayment(for order: Order) -> UUID? {
        let key = Key(siteID: order.siteID, orderID: order.orderID)
        return creations.withLock { entries in
            guard var creation = entries.removeValue(forKey: key), creation.attempt == nil, creation.isRecent(at: now()) else {
                return nil
            }

            let attempt = UUID()
            creation.attempt = .claimed(attempt)
            entries[key] = creation
            return attempt
        }
    }

    public func takeOrder(for order: Order, attempt: UUID?) -> Order? {
        let key = Key(siteID: order.siteID, orderID: order.orderID)
        return creations.withLock { entries in
            guard var creation = entries.removeValue(forKey: key),
                  let attempt, creation.attempt == .claimed(attempt), creation.isRecent(at: now()) else {
                return nil
            }

            let created = creation.order
            guard created == order, created.orderID > 0,
                  created.siteID > 0 || created.siteID == WooConstants.placeholderSiteID,
                  !created.orderKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  created.total.wholeMatch(of: #/-?[0-9]+(?:\.[0-9]+)?/#) != nil,
                  Decimal(string: created.total, locale: Locale(identifier: "en_US_POSIX")) != nil,
                  !created.currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, created.currency == order.currency,
                  created.status == .autoDraft || created.status == .pending,
                  created.datePaid == nil, created.chargeID == nil, order.chargeID == nil else {
                return nil
            }
            creation.attempt = .preparing(attempt)
            entries[key] = creation
            return created
        }
    }

    public func confirmPayment(for order: Order, attempt: UUID) -> Bool {
        let key = Key(siteID: order.siteID, orderID: order.orderID)
        return creations.withLock { entries in
            guard let creation = entries.removeValue(forKey: key), creation.attempt == .preparing(attempt) else {
                return false
            }
            return creation.isRecent(at: now())
        }
    }
}
