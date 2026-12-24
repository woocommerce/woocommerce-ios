import StoreDesignSystem
import SwiftUI
import Yosemite

/// The payment breakdown ending with the order total. The design system has no ledger component.
struct StoreOrderDetailsLedgerRow: View {
    let lines: [OrderPaymentDetailsViewModel.LedgerLine]

    var body: some View {
        VStack(spacing: StoreSpacing.s3) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                StoreOrderDetailsAmountLine(title: line.title ?? "", amount: line.amount)
                    .storeTextStyle(line.isTotal ? .bodyLarge.strong : .bodyLarge)
                    .padding(.top, line.isTotal ? StorePadding.p3 : StorePadding.p0)
                    .accessibilityElement(children: .combine)
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(Color.storeOnSurface)
        .padding(.horizontal, StorePadding.p7)
        .padding(.vertical, StorePadding.p5)
    }
}

/// A title and an amount over an optional footnote, for the paid, refund, net payment and receipt rows.
struct StoreOrderDetailsPaymentLineRow: View {
    let line: OrderDetailsDataSource.PaymentLine
    var isLoading = false

    var body: some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s1) {
            StoreOrderDetailsAmountLine(title: line.title, amount: line.amount)
                .storeTextStyle(.bodyLarge.strong)
                .foregroundStyle(line.isLink ? Color.storePrimary : Color.storeOnSurface)
            if let footnote = line.footnote, footnote.isNotEmpty {
                Text(footnote)
                    .storeTextStyle(.bodySmall)
                    .foregroundStyle(Color.storeOnSurfaceVariant)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, StorePadding.p7)
        .padding(.vertical, StorePadding.p5)
        .overlay(alignment: .trailing) {
            if isLoading {
                ProgressView()
                    .padding(.trailing, StorePadding.p7)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A title with its amount on the trailing edge. The amount moves under the title when both do not fit on one line.
private struct StoreOrderDetailsAmountLine: View {
    let title: String
    let amount: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: StoreSpacing.s5) {
                titleLabel
                amountLabel
            }
            VStack(alignment: .leading, spacing: StoreSpacing.s1) {
                titleLabel
                amountLabel
            }
        }
    }

    private var titleLabel: some View {
        Text(title)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var amountLabel: some View {
        if let amount, amount.isNotEmpty {
            Text(amount)
        }
    }
}

extension OrderPaymentDetailsViewModel {
    struct LedgerLine {
        let title: String?
        let amount: String?
        var isTotal = false
    }

    /// The lines the order has, from top to bottom, ending with the order total.
    var ledgerLines: [LedgerLine] {
        typealias Titles = LedgerTableViewCell.Titles
        let lines: [(title: String?, amount: String?, isHidden: Bool)] = [
            (Titles.subtotalLabel, subtotalValue, shouldHideSubtotal),
            (discountText, discountValue, shouldHideDiscount),
            (Titles.feesLabel, feesValue, shouldHideFees),
            (Titles.shippingLabel, shippingValue, shouldHideShipping),
            (Titles.taxesLabel, taxesValue, shouldHideTaxes),
            (giftCardsText, giftCardsValue, shouldHideGiftCards)
        ]
        return lines.filter { !$0.isHidden }.map { LedgerLine(title: $0.title, amount: $0.amount) }
            + [LedgerLine(title: Titles.totalLabel, amount: totalValue, isTotal: true)]
    }
}

extension OrderDetailsDataSource {
    /// A payment row under the ledger.
    struct PaymentLine {
        let title: String
        var amount: String?
        var footnote: String?
        /// A link opens another screen when selected.
        var isLink = false
    }

    func paymentLine(for row: Row, at indexPath: IndexPath) -> PaymentLine? {
        switch row {
        case .customerPaid:
            return PaymentLine(title: Titles.paidByCustomer,
                               amount: order.paymentTotal(currencyFormatter: currencyFormatter),
                               footnote: OrderPaymentDetailsViewModel(order: order).paymentSummary)
        case .refund:
            let paymentViewModel = OrderPaymentDetailsViewModel(order: order, refund: refund(at: indexPath))
            return PaymentLine(title: Titles.refunded,
                               amount: paymentViewModel.refundAmount,
                               footnote: paymentViewModel.refundSummary,
                               isLink: true)
        case .netAmount:
            return PaymentLine(title: Titles.netAmount, amount: order.netAmount(currencyFormatter: currencyFormatter))
        case .seeReceipt:
            return PaymentLine(title: Titles.seeReceipt, isLink: true)
        default:
            return nil
        }
    }
}
