import Foundation

/// Why a refund can't be reported as done. Unlike `RefundAPIError`, these don't come from a reply of the store.
public enum RefundOutcomeError: Error, Equatable {
    case refundsNotLoaded
    case orderOutdated
    case notRecorded
    case checkFailed
    case notConfirmed
    case cardRefundedOrderNotUpdated
    case cardRefundNotOnOrder

    /// Whether submitting the refund again is safe and needed, because it looks at the store first.
    public var requiresCheck: Bool {
        switch self {
        case .checkFailed, .notConfirmed, .cardRefundedOrderNotUpdated:
            return true
        case .refundsNotLoaded, .orderOutdated, .notRecorded, .cardRefundNotOnOrder:
            return false
        }
    }
}

extension RefundOutcomeError: LocalizedError {
    public var title: String? {
        switch self {
        case .refundsNotLoaded:
            return NSLocalizedString("refundOutcomeError.refundsNotLoaded.title",
                                     value: "Refund not started",
                                     comment: "Title shown when a refund wasn't sent because the order's refunds couldn't be loaded.")
        case .orderOutdated:
            return NSLocalizedString("refundOutcomeError.orderOutdated.title",
                                     value: "Review the order first",
                                     comment: "Title shown when a refund wasn't sent because the store has refunds that the app didn't show.")
        case .notRecorded:
            return NSLocalizedString("refundOutcomeError.notRecorded.title",
                                     value: "The refund didn't go through",
                                     comment: "Title shown when the store has no record of the refund that was sent.")
        case .checkFailed:
            return NSLocalizedString("refundOutcomeError.checkFailed.title",
                                     value: "Couldn't confirm the refund",
                                     comment: "Title shown when the app can't find out whether the store made the refund.")
        case .notConfirmed:
            return NSLocalizedString("refundOutcomeError.notConfirmed.title",
                                     value: "Refund not confirmed yet",
                                     comment: "Title shown when the store has a new refund, but doesn't confirm that it was paid.")
        case .cardRefundedOrderNotUpdated:
            return NSLocalizedString("refundOutcomeError.cardRefundedOrderNotConfirmed.title",
                                     value: "Card refunded, order not confirmed",
                                     comment: "Title shown when the card reader refunded the card, but the app couldn't confirm that the order was updated.")
        case .cardRefundNotOnOrder:
            return NSLocalizedString("refundOutcomeError.cardRefundNotOnOrder.title",
                                     value: "Card already refunded",
                                     comment: "Title shown when a card wasn't refunded because it has a refund that the order doesn't show.")
        }
    }

    public var errorDescription: String? {
        switch self {
        case .refundsNotLoaded:
            return NSLocalizedString("refundOutcomeError.refundsNotLoaded.message",
                                     value: "We couldn't load this order's refunds, so the refund wasn't sent. Please try again.",
                                     comment: "Message shown when a refund wasn't sent because the order's refunds couldn't be loaded.")
        case .orderOutdated:
            return NSLocalizedString("refundOutcomeError.orderOutdated.message",
                                     value: "This order has refunds that the app didn't show, so the new refund wasn't sent. " +
                                     "Review the order before you refund it.",
                                     comment: "Message shown when a refund wasn't sent because the store has refunds that the app didn't show.")
        case .notRecorded:
            return NSLocalizedString("refundOutcomeError.notRecorded.message",
                                     value: "Your store has no new refund for this order. You can try again.",
                                     comment: "Message shown when the store has no record of the refund that was sent.")
        case .checkFailed:
            return NSLocalizedString("refundOutcomeError.checkFailed.message",
                                     value: "The refund may have gone through. Check again before you refund this order.",
                                     comment: "Message shown when the app can't find out whether the store made the refund.")
        case .notConfirmed:
            return NSLocalizedString("refundOutcomeError.notConfirmed.message",
                                     value: "Your store has a new refund for this order, but hasn't confirmed it. Check again in a moment.",
                                     comment: "Message shown when the store has a new refund, but doesn't confirm that it was paid.")
        case .cardRefundedOrderNotUpdated:
            return NSLocalizedString("refundOutcomeError.cardRefundedOrderNotConfirmed.message",
                                     value: "The card was refunded, but we couldn't confirm that the order was updated. " +
                                     "Update the order now. The card won't be refunded again.",
                                     comment: "Message shown when the card reader refunded the card, but the app couldn't confirm that the order was " +
                                     "updated. A button named Update order is shown with it.")
        case .cardRefundNotOnOrder:
            return NSLocalizedString("refundOutcomeError.cardRefundNotOnOrder.message",
                                     value: "This card has a refund that the order doesn't show yet, so the card wasn't refunded again. " +
                                     "Wait a few minutes and open the order again. If the refund is still missing, " +
                                     "check the payment in WooPayments.",
                                     comment: "Message shown when a card wasn't refunded because it has a refund that the order doesn't show. " +
                                     "WooPayments usually adds the missing refund to the order by itself.")
        }
    }
}
