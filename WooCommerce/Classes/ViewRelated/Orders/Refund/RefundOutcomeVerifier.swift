import Foundation
import WooFoundation
import Yosemite

/// Sends a refund and, when the store's reply is lost, checks the store's refunds before it can be sent again.
/// Use one instance per refund flow, so that retries compare with the refunds from before the first attempt.
@MainActor
final class RefundOutcomeVerifier {
    enum Confirmation {
        case reply
        case foundOnStore
    }

    private enum State {
        case idle
        case needsCheck(Attempts)
        case retryAllowed(Attempts)
        /// The card reader refunded the card, so only the order still needs the refund.
        case cardRefunded(Attempts)
    }

    fileprivate struct Attempts {
        let knownRefundIDs: Set<Int64>
        var sent: [Refund] = []
    }

    private let stores: StoresManager
    private var state: State = .idle

    nonisolated init(stores: StoresManager) {
        self.stores = stores
    }

    var isCardRefunded: Bool {
        guard case .cardRefunded = state else { return false }
        return true
    }

    /// Throws when the card reader must not refund the card. Returns the IDs of the refunds that the order has now.
    func checkBeforeCardRefund(of order: Order, charge: WCPayCharge) async throws -> Set<Int64> {
        let currentCharge: WCPayCharge
        let refunds: [Refund]
        do {
            // The charge goes first: a refund made between the two requests must not look like a missing one.
            currentCharge = try await fetchCharge(id: charge.id, siteID: order.siteID)
            refunds = try await fetchRefunds(of: order)
        } catch {
            DDLogError("⛔️ Card not refunded, the earlier refunds couldn't be loaded: \(error)")
            throw RefundOutcomeError.refundsNotLoaded
        }
        try validate(order, includes: refunds)
        let smallestUnitMultiplier = CurrencyCode(caseInsensitiveRawValue: currentCharge.currency)?.smallestCurrencyUnitMultiplier ?? 100
        let refundedOnStore = refunds.compactMap(\.decimalAmount).reduce(0, +) * Decimal(smallestUnitMultiplier)
        guard Decimal(currentCharge.amountRefunded) <= refundedOnStore else {
            DDLogError("⛔️ Card not refunded, it has refunds that the store doesn't have")
            throw RefundOutcomeError.cardRefundNotOnOrder
        }
        return Set(refunds.map(\.refundID))
    }

    /// From now on `submit` only records the refund on the order.
    func cardWasRefunded(knownRefundIDs: Set<Int64>) {
        state = .cardRefunded(Attempts(knownRefundIDs: knownRefundIDs))
    }

    /// Never calls `send` while the outcome of an earlier attempt is unknown.
    func submit(_ refund: Refund, for order: Order, send: () async throws -> Void) async throws -> Confirmation {
        var attempts: Attempts
        switch state {
        case .idle:
            let refunds: [Refund]
            do {
                refunds = try await fetchRefunds(of: order)
            } catch {
                DDLogError("⛔️ Refund not sent, the order's refunds couldn't be loaded: \(error)")
                throw RefundOutcomeError.refundsNotLoaded
            }
            try validate(order, includes: refunds)
            attempts = Attempts(knownRefundIDs: Set(refunds.map(\.refundID)))
        case .needsCheck(let unresolved):
            return try await confirmOnStore(refund, for: order, attempts: unresolved)
        case .retryAllowed(let unresolved):
            do {
                return try await confirmOnStore(refund, for: order, attempts: unresolved)
            } catch RefundOutcomeError.notRecorded {
                attempts = unresolved
            }
        case .cardRefunded(let earlier):
            return try await recordCardRefund(refund, for: order, attempts: earlier, send: send)
        }

        let stateBeforeSending = state
        attempts.sent.append(refund)
        state = .needsCheck(attempts)
        do {
            try await send()
        } catch where RefundAPIError.isRefusal(error) {
            state = stateBeforeSending
            throw error
        } catch {
            return try await confirmOnStore(refund, for: order, attempts: attempts)
        }
        state = .idle
        return .reply
    }
}

private extension RefundOutcomeVerifier {
    func validate(_ order: Order, includes refunds: [Refund]) throws {
        guard Set(refunds.map(\.refundID)).isSubset(of: order.refunds.map(\.refundID)) else {
            DDLogError("⛔️ Refund not sent, the store has refunds that the order didn't include")
            throw RefundOutcomeError.orderOutdated
        }
    }

    func recordCardRefund(_ refund: Refund, for order: Order, attempts: Attempts, send: () async throws -> Void) async throws -> Confirmation {
        if attempts.sent.isNotEmpty, try await isCardRefundOnStore(refund, for: order, attempts: attempts) {
            state = .idle
            return .foundOnStore
        }
        var attempts = attempts
        attempts.sent.append(refund)
        state = .cardRefunded(attempts)
        do {
            try await send()
        } catch {
            guard try await isCardRefundOnStore(refund, for: order, attempts: attempts) else {
                throw RefundOutcomeError.cardRefundedOrderNotUpdated
            }
            state = .idle
            return .foundOnStore
        }
        state = .idle
        return .reply
    }

    /// Compares only the amount, because WooPayments may record the card refund itself, without items.
    func isCardRefundOnStore(_ refund: Refund, for order: Order, attempts: Attempts) async throws -> Bool {
        do {
            return try await fetchRefunds(of: order).contains {
                !attempts.knownRefundIDs.contains($0.refundID) && $0.hasSameAmount(as: refund)
            }
        } catch {
            DDLogError("⛔️ Couldn't check if the store has the card refund: \(error)")
            throw RefundOutcomeError.cardRefundedOrderNotUpdated
        }
    }

    func confirmOnStore(_ refund: Refund, for order: Order, attempts: Attempts) async throws -> Confirmation {
        state = .needsCheck(attempts)
        let newRefunds: [Refund]
        do {
            newRefunds = try await fetchRefunds(of: order).filter { !attempts.knownRefundIDs.contains($0.refundID) }
        } catch {
            DDLogError("⛔️ Couldn't check if the store made the refund: \(error)")
            throw RefundOutcomeError.checkFailed
        }
        guard newRefunds.isNotEmpty else {
            state = .retryAllowed(attempts)
            throw RefundOutcomeError.notRecorded
        }
        // WooCommerce saves an automatic refund before it asks the payment provider, and deletes it if that fails.
        let isConfirmed = newRefunds.contains { $0.matches(refund) && (refund.createAutomated != true || $0.isAutomated == true) }
        // After a changed selection, the new refund may come from an earlier attempt.
        guard isConfirmed, attempts.sent.allSatisfy({ $0.amount == refund.amount && $0.items == refund.items }) else {
            throw RefundOutcomeError.notConfirmed
        }
        state = .idle
        return .foundOnStore
    }

    func fetchCharge(id: String, siteID: Int64) async throws -> WCPayCharge {
        try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(CardPresentPaymentAction.fetchWCPayCharge(siteID: siteID, chargeID: id) { result in
                continuation.resume(with: result)
            })
        }
    }

    func fetchRefunds(of order: Order) async throws -> [Refund] {
        try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(RefundAction.fetchRefunds(siteID: order.siteID, orderID: order.orderID) { result in
                continuation.resume(with: result)
            })
        }
    }
}

private extension Refund {
    func matches(_ submitted: Refund) -> Bool {
        // Fees and shipping are submitted as items without a quantity, but the store returns them in their own lists.
        let submittedProducts = submitted.items.filter { $0.quantity > 0 }
        let refundedFeeAndShippingIDs = feeLines.compactMap(\.refundedItemID) + (shippingLines ?? []).compactMap(\.refundedItemID)
        guard hasSameAmount(as: submitted), items.count == submittedProducts.count,
              Set(submitted.items.map(\.itemID)).isSuperset(of: refundedFeeAndShippingIDs) else {
            return false
        }
        return items.allSatisfy { item in
            submittedProducts.contains {
                let itemID = String($0.itemID)
                return $0.quantity == abs(item.quantity) && itemID == item.refundedItemID ?? itemID
            }
        }
    }

    var decimalAmount: Decimal? {
        Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// The store rounds the amount to its currency decimals, the submitted amount may have more of them.
    func hasSameAmount(as submitted: Refund) -> Bool {
        guard let storeAmount = decimalAmount, var submittedAmount = submitted.decimalAmount else {
            return false
        }
        let fractionDigits = amount.split(separator: ".").dropFirst().first?.count ?? 0
        var roundedAmount = Decimal()
        NSDecimalRound(&roundedAmount, &submittedAmount, fractionDigits, .plain)
        return storeAmount == roundedAmount
    }
}
