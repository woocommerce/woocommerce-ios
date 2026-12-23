import StoreDesignSystem
import SwiftUI

/// The payment breakdown ending with the order total. The design system has no ledger component.
struct StoreOrderDetailsLedgerRow: View {
    let lines: [OrderPaymentDetailsViewModel.LedgerLine]

    var body: some View {
        VStack(spacing: StoreSpacing.s3) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: StoreSpacing.s5) {
                    Text(line.title ?? "")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(line.amount ?? "")
                }
                .storeTextStyle(line.isTotal ? .bodyLarge.strong : .bodyLarge)
                .padding(.top, line.isTotal ? StorePadding.p3 : StorePadding.p0)
                .accessibilityElement(children: .combine)
            }
        }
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
            HStack(alignment: .firstTextBaseline, spacing: StoreSpacing.s5) {
                Text(line.title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let amount = line.amount {
                    Text(amount)
                }
            }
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
