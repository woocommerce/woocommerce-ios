import CoreGraphics
import Foundation

/// Models the content of the receipt.
///
public struct ReceiptContent: Codable {
    public let lineItems: [ReceiptLineItem]
    public let parameters: CardPresentReceiptParameters
    public let cartTotals: [ReceiptTotalLine]
    public let orderNote: String?
    public let paymentMethodTitle: String?

    public init(parameters: CardPresentReceiptParameters,
                lineItems: [ReceiptLineItem],
                cartTotals: [ReceiptTotalLine],
                orderNote: String?,
                paymentMethodTitle: String? = nil) {
        self.lineItems = lineItems
        self.parameters = parameters
        self.cartTotals = cartTotals
        self.orderNote = orderNote
        self.paymentMethodTitle = paymentMethodTitle
    }
}

extension ReceiptContent {
    enum CodingKeys: String, CodingKey {
        case lineItems = "line_items"
        case parameters = "parameters"
        case cartTotals = "cart_totals"
        case orderNote = "order_note"
        case paymentMethodTitle = "payment_method_title"
    }
}

public extension ReceiptContent {
    enum Localization {
        public static let productTotalLineDescription = NSLocalizedString(
            "Subtotal",
            comment: "Line description for 'Subtotal' cart total on the receipt. The subtotal of the products purchased before discounts.")

        public static let discountLineDescription = NSLocalizedString(
            "Discount %1$@",
            comment: "Line description for 'Discount' cart total on the receipt. Only shown when non-zero. %1$@ is the coupon code(s)")

        public static let defaultFeeLineDescription = NSLocalizedString(
            "receipt.defaultFeeLineDescription",
            value: "Custom amount",
            comment: "Line description on the receipt for a fee or custom amount whose name is missing or blank. Only shown when non-zero."
        )

        public static let shippingLineDescription = NSLocalizedString(
            "Shipping",
            comment: "Line description for 'Shipping' cart total on the receipt. Only shown when non-zero"
        )

        public static let totalTaxLineDescription = NSLocalizedString(
            "Taxes",
            comment: "Line description for tax charged on the whole cart. Only shown when non-zero"
        )

        public static let amountPaidLineDescription = NSLocalizedString(
            "Amount Paid",
            comment: "Line description for 'Amount Paid' cart total on the receipt"
        )

        public static let cashReceivedLineDescription = NSLocalizedString(
            "receipt.cashReceivedLineDescription",
            value: "Cash received",
            comment: "Line description on the printed receipt of a cash sale, next to the amount of cash the customer gave."
        )

        public static let changeDueLineDescription = NSLocalizedString(
            "receipt.changeDueLineDescription",
            value: "Change due",
            comment: "Line description on the printed receipt of a cash sale, next to the amount given back to the customer. " +
            "'Due' means owed, not a deadline and not an expiry date."
        )
    }
}

public extension ReceiptContent {
    static let pointsPerInch: Int = 72

    /// Returns the preferred page size for a receipt in points. There are 72 points per inch.
    /// In the future, we could calculate this based on the receipt content. For now, let's
    /// just return a size that should accomodate the vast majority of receipts.
    ///
    var preferredPageSizeForPrinting: CGSize {
        return CGSize(width: 4 * ReceiptContent.pointsPerInch, height: 6 * ReceiptContent.pointsPerInch)
    }
}
