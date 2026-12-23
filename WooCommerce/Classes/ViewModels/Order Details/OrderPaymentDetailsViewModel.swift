import Foundation
import Yosemite
import WooFoundation

final class OrderPaymentDetailsViewModel {
    private let order: Order
    private let refund: Refund?
    private let currencyFormatter: CurrencyFormatter

    var subtotal: Decimal {
        return order.subtotal
    }

    var subtotalValue: String {
        return order.subtotalValue(currencyFormatter: currencyFormatter)
    }

    var shouldHideSubtotal: Bool {
        subtotal == 0
    }

    /// Discounts
    /// - returns: 'Discount' label and a list of discount codes, or nil if zero.
    ///
    var discountText: String? {
        return summarizeCoupons(from: couponLines)
    }

    var discountValue: String? {
        guard let discount = currencyFormatter.convertToDecimal(order.discountTotal), discount.isZero() == false else {
            return nil
        }

        guard let formattedDiscount = currencyFormatter.formatAmount(order.discountTotal, with: order.currency, isNegative: true) else {
            return nil
        }

        return formattedDiscount
    }

    var shouldHideDiscount: Bool {
        discountValue == nil
    }

    var shippingValue: String {
        return currencyFormatter.formatAmount(order.shippingTotal, with: order.currency) ?? String()
    }

    var shouldHideShipping: Bool {
        return currencyFormatter.convertToDecimal(order.shippingTotal) == 0
    }

    var taxesValue: String? {
        return currencyFormatter.formatAmount(order.totalTax, with: order.currency)
    }

    var shouldHideTaxes: Bool {
        return currencyFormatter.convertToDecimal(order.totalTax) == 0
    }

    var totalValue: String {
        currencyFormatter.formatAmount(order.total, with: order.currency, annotatingNonDefaultCurrencyCode: true) ?? String()
    }

    var paymentTotal: String {
        order.paymentTotal(currencyFormatter: currencyFormatter)
    }

    private var feesTotal: Decimal {
        let subtotal = order.fees.reduce(Constants.decimalZero) { output, fee in
            let feeSubtotal = Decimal(string: fee.total) ?? Constants.decimalZero
            return output + feeSubtotal
        }

        return subtotal
    }

    var feesValue: String {
        let amount = NSDecimalNumber(decimal: feesTotal).stringValue

        return currencyFormatter.formatAmount(amount, with: order.currency) ?? String()
    }

    var shouldHideFees: Bool {
        feesTotal == Constants.decimalZero
    }

    /// Payment Summary
    /// - returns: A full sentence summary of how much (if any) was paid, when, and using what method.
    ///
    /// It reads: `Awaiting payment via Credit Card (Stripe)`
    /// or: `Payment on Nov 19, 2019 via Credit Card (Stripe)`
    /// or, when paid without a payment method title: `Payment on Nov 19, 2019`
    ///
    var paymentSummary: String? {

        guard let datePaid = order.datePaid else {
            return awaitingPaymentTitle
        }

        let styleDate = datePaid.toStringInSiteTimeZone(dateStyle: .medium, timeStyle: .none)

        if order.paymentMethodTitle.isEmpty {
            // WooCommerce core keeps `date_paid` set even after an order is reverted to an unpaid
            // status (e.g. Pending Payment). Without a payment method title to disambiguate, fall
            // back to the awaiting-payment summary so a reverted order does not keep showing a paid
            // date once it needs payment again.
            guard !order.needsPayment else {
                return awaitingPaymentTitle
            }

            return String.localizedStringWithFormat(Localization.dateOnlyPaymentSummary, styleDate)
        }

        return String.localizedStringWithFormat(Localization.paymentSummaryWithPaymentMethod, styleDate, order.paymentMethodTitle)
    }

    /// Awaiting payment
    ///
    private var awaitingPaymentTitle: String? {
        if order.paymentMethodTitle.isEmpty {
            return String.localizedStringWithFormat(Localization.awaitingPayment)
        }
        return String.localizedStringWithFormat(
            Localization.awaitingPaymentViaPaymentMethod,
            order.paymentMethodTitle)
    }

    /// Refund Summary
    /// - returns: A full sentence summary of the date the refund was created, which payment gateway it was refunded to, and a link to the detailed refund.
    /// Example: Oct 28, 2019 via Credit Card (Stripe)
    ///
    var refundSummary: String? {
        guard let refund else {
            return nil
        }

        // First, localize all the pieces of the sentence.
        let dateCreated = {
            let dateFormatter = DateFormatter.mediumLengthLocalizedDateFormatter
            dateFormatter.timeZone = .siteTimezone
            return dateFormatter.string(from: refund.dateCreated)
        }()

        let refundType = order.refundShowsPaymentMethod(refund) ? order.paymentMethodTitle : Localization.manualRefund

        let refundText = String.localizedStringWithFormat(Localization.refundSummaryWithRefundMethod, dateCreated, refundType)

        return refundText
    }

    /// Format the refund amount with the correct currency
    ///
    var refundAmount: String? {
        guard let fullRefund = refund else {
            return nil
        }

        let refundLookUp = order.refunds.first(where: { $0.refundID == fullRefund.refundID })
        guard let condensedRefund = refundLookUp else {
            return nil
        }

        // We can not assume the total is negative.
        return currencyFormatter.formatAmount(condensedRefund.normalizedTotalAsNegative, with: order.currency)
    }

    var couponLines: [OrderCouponLine] {
        return order.coupons
    }

    /// Gift Cards
    /// - returns: 'Gift Cards' label and a list of gift card codes, or nil if there are none.
    ///
    var giftCardsText: String? {
        guard order.appliedGiftCards.isNotEmpty else {
            return nil
        }

        let codes = order.appliedGiftCards.map { $0.code }.joined(separator: ", ")

        return Localization.giftCards + " (" + codes + ")"
    }

    /// Gift cards total
    ///  - returns: Total amount of gift cards applied to the order, expressed in a negative amount.
    ///
    var giftCardsValue: String? {
        let giftCardsTotal = -order.appliedGiftCards.map { $0.amount }.reduce(0, +)

        return currencyFormatter.formatAmount(giftCardsTotal.description, with: order.currency)
    }

    var shouldHideGiftCards: Bool {
        giftCardsText == nil
    }

    init(order: Order, refund: Refund? = nil, currencySettings: CurrencySettings = ServiceLocator.currencySettings) {
        self.order = order
        self.refund = refund
        self.currencyFormatter = CurrencyFormatter(currencySettings: currencySettings)
    }

    private func summarizeCoupons(from lines: [OrderCouponLine]?) -> String? {
        guard let couponLines = lines else {
            return nil
        }

        let output = couponLines.reduce(into: "") { output, line in
            let prefix = output.isEmpty ? "" : ","
            output += prefix + line.code
        }

        guard !output.isEmpty else {
            return nil
        }

        return Localization.discount + " (" + output + ")"
    }
}

extension OrderPaymentDetailsViewModel {
    struct LedgerLine {
        let title: String?
        let amount: String?
        let isHidden: Bool
        var isTotal = false
    }

    /// The payment ledger from top to bottom, ending with the order total.
    /// Hidden lines stay in the list because the table cell matches the lines to its fixed rows by position.
    var ledgerLines: [LedgerLine] {
        typealias Titles = LedgerTableViewCell.Titles
        return [
            LedgerLine(title: Titles.subtotalLabel, amount: subtotalValue, isHidden: shouldHideSubtotal),
            LedgerLine(title: discountText, amount: discountValue, isHidden: shouldHideDiscount),
            LedgerLine(title: Titles.feesLabel, amount: feesValue, isHidden: shouldHideFees),
            LedgerLine(title: Titles.shippingLabel, amount: shippingValue, isHidden: shouldHideShipping),
            LedgerLine(title: Titles.taxesLabel, amount: taxesValue, isHidden: shouldHideTaxes),
            LedgerLine(title: giftCardsText, amount: giftCardsValue, isHidden: shouldHideGiftCards),
            LedgerLine(title: Titles.totalLabel, amount: totalValue, isHidden: false, isTotal: true)
        ]
    }
}

private extension OrderPaymentDetailsViewModel {
    enum Constants {
        static let decimalZero = Decimal(0)
    }

    enum Localization {
        static let dateOnlyPaymentSummary = NSLocalizedString(
            "orderPaymentDetails.paymentSummary.dateOnly",
            value: "Payment on %1$@",
            comment: "Payment summary on the Order Details screen when the order is paid but has " +
            "no payment method title. Reads like: Payment on Nov 19, 2019. %1$@ is the payment date.")

        static let paymentSummaryWithPaymentMethod = NSLocalizedString(
            "orderPaymentDetails.paymentSummary.withPaymentMethod",
            value: "%1$@ via %2$@",
            comment: "Payment on <date> received via (payment method title)")

        static let awaitingPayment = NSLocalizedString(
            "orderPaymentDetails.paymentSummary.awaitingPayment",
            value: "Awaiting payment",
            comment: "The title on the payment row of the Order Details screen when the payment is still pending")

        static let awaitingPaymentViaPaymentMethod = NSLocalizedString(
            "orderPaymentDetails.paymentSummary.awaitingPaymentViaPaymentMethod",
            value: "Awaiting payment via %@",
            comment: "The title on the payment row of the Order Details screen" +
            "when the payment for a specific payment method is still pending." +
            "Reads like: Awaiting payment via Stripe.")

        static let manualRefund = NSLocalizedString(
            "orderPaymentDetails.refundSummary.manualRefund",
            value: "manual refund",
            comment: "A manual refund is one where the store owner has given the purchaser alternative funds" +
                " (cash, check, ACH) instead of using the payment gateway to create a refund " +
                "(credit card or debit card was refunded)"
        )

        static let refundSummaryWithRefundMethod = NSLocalizedString(
            "orderPaymentDetails.refundSummary.withRefundMethod",
            value: "%@ via %@",
            comment: "Label for a refund on an order, which reads \"<date> via <refund method type>\", " +
                "e.g. \"25 Apr 2022 via WooCommerce In-Person Payments\". " +
                "Shown in a cell with a title \"Refunded\" for context")

        static let giftCards = NSLocalizedString(
            "orderPaymentDetails.giftCards.title",
            value: "Gift Cards",
            comment: "Gift Cards label for payment view")

        static let discount = NSLocalizedString(
            "orderPaymentDetails.discount.title",
            value: "Discount",
            comment: "Discount label for payment view")
    }
}


private extension OrderRefundCondensed {
    /// Present the refund total as a negative number,
    /// by prefixing it with a minus symbol.
    var normalizedTotalAsNegative: String {
        guard total.hasPrefix("-") else {
            return "-" + total
        }

        return total
    }
}
