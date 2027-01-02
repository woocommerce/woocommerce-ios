import Foundation
import enum NetworkingCore.DotcomError
import enum NetworkingCore.NetworkError

/// A refund rejection returned by the server-calculated refund endpoints
/// (`POST /wc/v3/orders/{id}/refunds/preview` and `POST /wc/v3/orders/{id}/refunds` with
/// `compute_totals`) as a `woocommerce_rest_`-prefixed error code with a 400/422 status.
///
/// Only codes a cashier can act on are mapped — they occur when the order changed after the
/// screen was loaded (for example another register refunded part of the order). Codes that
/// indicate a client-side programming error (`invalid_line_item`, `invalid_quantity`,
/// `invalid_refund_total`, `missing_quantity_or_refund_total`, `duplicate_line_item`,
/// `line_item_not_found`, `missing_line_items`) are intentionally unmapped so they keep the
/// generic error path.
///
public enum RefundAPIError: Error, Equatable {
    /// `quantity_exceeds_refundable`: the selected quantity exceeds what is still refundable for that line.
    case quantityExceedsRefundable

    /// `line_item_already_refunded`: the line is already fully refunded.
    case lineItemAlreadyRefunded

    /// `order_not_refundable`: the order status does not allow refunds, or nothing refundable remains.
    case orderNotRefundable

    /// `preview_exceeds_max_refundable` / `refund_exceeds_remaining`: the requested total exceeds
    /// the order's remaining refundable amount.
    case refundExceedsRemaining

    /// `refund_total_exceeds_line`: the requested amount exceeds what is left on that line.
    case refundTotalExceedsLine

    /// `invalid_refund_amount`: non-positive or otherwise invalid refund total.
    case invalidRefundAmount

    /// `woocommerce_refund_post_payment_error`: the gateway refunded the customer, then a later step
    /// failed. The store keeps the refund, so submitting the same refund again refunds the customer twice.
    case refundSentOrderUpdateFailed

    /// Maps a refund endpoint failure to a typed rejection, or `nil` when the error does not
    /// carry one of the mapped codes. `rest_no_route` is deliberately not mapped so the
    /// route-availability fallback keeps working unchanged.
    public init?(_ error: Error) {
        guard let code = Self.restErrorCode(from: error), let rejection = Self.rejectionsByCode[code] else {
            return nil
        }
        self = rejection
    }

    /// The REST error code the refund endpoints returned, in either shape they carry it.
    /// Exposed because callers that report the raw code — analytics distinguishing a deterministic
    /// server rejection from a transport failure — must read it from the same place the typed
    /// mapping above does, including codes this enum deliberately leaves unmapped.
    public static func restErrorCode(from error: Error) -> String? {
        switch error {
        case let error as DotcomError:
            guard case let .unknown(code, _, _) = error else {
                return nil
            }
            return code
        case let error as NetworkError:
            return error.errorCode
        default:
            return nil
        }
    }

    /// Whether the store refused the refund. For any other error it may have made the refund.
    public static func isRefusal(_ error: Error) -> Bool {
        // WooCommerce also answers 500 when the payment provider declines the refund.
        if error is RefundAPIError || restErrorCode(from: error)?.hasPrefix("woocommerce_") == true {
            return true
        }
        switch error {
        case let error as NetworkError:
            guard let status = error.responseCode else { return true }
            return isRefusal(status: status)
        case DotcomError.empty, DotcomError.requestFailed:
            return false
        case DotcomError.unknown(_, _, let data):
            return isRefusal(status: data?["status"]?.value as? Int)
        default:
            return error is DotcomError
        }
    }

    private static func isRefusal(status: Int?) -> Bool {
        guard let status, status != 408 else { return false }
        return 400..<500 ~= status
    }

    private static let rejectionsByCode: [String: RefundAPIError] = [
        "woocommerce_rest_quantity_exceeds_refundable": .quantityExceedsRefundable,
        "woocommerce_rest_line_item_already_refunded": .lineItemAlreadyRefunded,
        "woocommerce_rest_order_not_refundable": .orderNotRefundable,
        "woocommerce_rest_preview_exceeds_max_refundable": .refundExceedsRemaining,
        "woocommerce_rest_refund_exceeds_remaining": .refundExceedsRemaining,
        "woocommerce_rest_refund_total_exceeds_remaining": .refundTotalExceedsLine,
        "woocommerce_rest_refund_total_exceeds_line": .refundTotalExceedsLine,
        "woocommerce_rest_invalid_refund_amount": .invalidRefundAmount,
        "woocommerce_refund_post_payment_error": .refundSentOrderUpdateFailed
    ]
}

extension RefundAPIError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .quantityExceedsRefundable:
            return Localization.quantityExceedsRefundable
        case .lineItemAlreadyRefunded:
            return Localization.lineItemAlreadyRefunded
        case .orderNotRefundable:
            return Localization.orderNotRefundable
        case .refundExceedsRemaining:
            return Localization.refundExceedsRemaining
        case .refundTotalExceedsLine:
            return Localization.refundTotalExceedsLine
        case .invalidRefundAmount:
            return Localization.invalidRefundAmount
        case .refundSentOrderUpdateFailed:
            return Localization.refundSentOrderUpdateFailedMessage
        }
    }

    /// A title for errors that need more than a one-line notice.
    public var title: String? {
        switch self {
        case .refundSentOrderUpdateFailed:
            return Localization.refundSentOrderUpdateFailedTitle
        default:
            return nil
        }
    }

    private enum Localization {
        static let quantityExceedsRefundable = NSLocalizedString(
            "refundAPIError.quantityExceedsRefundable",
            value: "The selected quantity is more than what's left to refund.",
            comment: "Error shown when a refund is rejected because the selected quantity exceeds what is still refundable for an item."
        )
        static let lineItemAlreadyRefunded = NSLocalizedString(
            "refundAPIError.selectedItemAlreadyRefunded",
            value: "One of the selected items has already been fully refunded.",
            comment: "Error shown when a refund is rejected because one of the selected items is already fully refunded."
        )
        static let orderNotRefundable = NSLocalizedString(
            "refundAPIError.orderNotRefundable",
            value: "This order can't be refunded.",
            comment: "Error shown when a refund is rejected because the order status does not allow refunds or nothing refundable remains."
        )
        static let refundExceedsRemaining = NSLocalizedString(
            "refundAPIError.refundExceedsRemaining",
            value: "The refund amount is more than what's left to refund on this order.",
            comment: "Error shown when a refund is rejected because the requested total exceeds the order's remaining refundable amount."
        )
        static let refundTotalExceedsLine = NSLocalizedString(
            "refundAPIError.refundTotalExceedsLine",
            value: "The refund amount is more than what's left to refund for this item.",
            comment: "Error shown when a refund is rejected because the requested amount exceeds what is left to refund on an item."
        )
        static let invalidRefundAmount = NSLocalizedString(
            "refundAPIError.invalidRefundAmount",
            value: "The refund amount isn't valid.",
            comment: "Error shown when a refund is rejected because the refund amount is not valid."
        )
        static let refundSentOrderUpdateFailedTitle = NSLocalizedString(
            "refundAPIError.refundSentOrderUpdateFailed.title",
            value: "Refund sent but order update failed",
            comment: "Title shown when the payment provider refunded the customer, " +
            "but the store failed to finish updating the order afterwards."
        )
        static let refundSentOrderUpdateFailedMessage = NSLocalizedString(
            "refundAPIError.refundSentOrderUpdateFailed.message",
            value: "The refund was sent to the customer. Don't refund this order again. " +
            "Check the order details. The customer might not get a refund email.",
            comment: "Message shown when the payment provider refunded the customer, " +
            "but the store failed to finish updating the order afterwards."
        )
    }
}
