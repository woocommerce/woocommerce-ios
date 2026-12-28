import Foundation
import enum Yosemite.RefundAPIError
import enum Yosemite.RefundOutcomeError

/// What the cashier can do about a failed refund.
///
/// The refund endpoints reject with deterministic validation errors, so repeating the same request
/// against the same order data fails identically. `refreshItems` reloads the order and its refunds
/// so the next selection is made against the true remaining quantities, and `dismiss` leaves only
/// the way out of the flow. `retry` is for failures that can pass on a second attempt, a network
/// error for example.
enum POSRefundRecovery: Equatable {
    case retry
    case refreshItems
    case dismiss
    /// Looks for the refund on the store again, without sending it.
    case checkAgain
    /// Adds the refund to the order after the card was refunded, without the card reader.
    case updateOrder
}

protocol POSRefundFailure: LocalizedError {
    var title: String? { get }
    var recovery: POSRefundRecovery { get }
}

extension RefundAPIError: POSRefundFailure {}

extension RefundOutcomeError: POSRefundFailure {
    var recovery: POSRefundRecovery {
        switch self {
        case .refundsNotLoaded, .notRecorded:
            return .retry
        case .orderOutdated:
            return .refreshItems
        case .checkFailed, .notConfirmed:
            return .checkAgain
        case .cardRefundedOrderNotUpdated:
            return .updateOrder
        case .cardRefundNotOnOrder:
            return .dismiss
        }
    }
}

extension RefundAPIError {
    /// None of the mapped rejections are retryable: the store answers an identical request the
    /// same way every time, so the way out is a fresh item list or leaving the flow.
    var recovery: POSRefundRecovery {
        switch self {
        case .quantityExceedsRefundable,
             .lineItemAlreadyRefunded,
             .refundExceedsRemaining,
             .refundTotalExceedsLine:
            return .refreshItems
        case .orderNotRefundable:
            // Nothing on the order can be refunded any more, so there is no selection to recover
            // to. The preview and create paths route this to the terminal screen before the
            // recovery is read.
            return .dismiss
        case .invalidRefundAmount:
            // The amount we sent is malformed rather than too large, which a fresh list won't fix.
            return .dismiss
        case .refundSentOrderUpdateFailed:
            // The customer was already refunded, so any way back into the flow risks a second refund.
            return .dismiss
        }
    }
}
