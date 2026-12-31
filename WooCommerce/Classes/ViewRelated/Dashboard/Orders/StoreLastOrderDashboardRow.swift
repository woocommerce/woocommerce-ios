import StoreDesignSystem
import SwiftUI

struct StoreLastOrderDashboardRow: View {
    let data: LastOrderDashboardRow.RowData
    let tapHandler: () -> Void

    var body: some View {
        Button(action: tapHandler) {
            VStack(spacing: StoreSpacing.s0) {
                ViewThatFits(in: .horizontal) {
                    sideBySideLayout
                    stackedLayout
                }
                .foregroundStyle(.storeOnSurface)
                .padding(StorePadding.p5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)

                StoreDivider(variant: .inset)
            }
        }
        .buttonStyle(.plain)
    }

    private var sideBySideLayout: some View {
        HStack(alignment: .top, spacing: StoreSpacing.s5) {
            // Without this, the HStack splits the width with the flexible trailing column and wraps the order number
            // mid-word, even though `ViewThatFits` picked this layout because both columns fit unwrapped.
            orderDetails
                .fixedSize(horizontal: true, vertical: false)
            statusAndTotal(alignment: .trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var stackedLayout: some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s3) {
            orderDetails
            statusAndTotal(alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var orderDetails: some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s3) {
            numberAndDateRow
            customerName
        }
    }

    private func statusAndTotal(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: StoreSpacing.s3) {
            badgesRow
            total
        }
    }

    private var numberAndDateRow: some View {
        CollapsibleHStack(horizontalAlignment: .leading, spacing: StoreSpacing.s3) {
            Text(data.number)
            Text(data.date)
        }
        .storeTextStyle(.bodyMedium)
    }

    private var customerName: some View {
        Text(data.customerName)
            .storeTextStyle(.titleMedium)
    }

    private var badgesRow: some View {
        CollapsibleHStack(horizontalAlignment: .leading, spacing: StoreSpacing.s3) {
            StoreBadge(data.statusDescription,
                       tone: data.status.storeBadgeTone)
            if let fulfillmentText = data.fulfillmentBadgeText {
                StoreBadge(fulfillmentText,
                           tone: .custom(background: data.fulfillmentBadgeBackgroundColor ?? .clear,
                                         foreground: .storePaletteBlack))
            }
            if let salesChannelText = data.salesChannelText {
                StoreBadge(salesChannelText,
                           tone: .custom(background: .storePrimaryContainer,
                                         foreground: .storeOnPrimaryContainer))
            }
        }
    }

    private var total: some View {
        Text(data.total)
            .storeTextStyle(.titleMedium)
    }
}
