import StoreDesignSystem
import SwiftUI

struct StoreLastOrderDashboardRow: View {
    let data: LastOrderDashboardRow.RowData
    let tapHandler: () -> Void

    var body: some View {
        Button(action: tapHandler) {
            VStack(spacing: StoreSpacing.s0) {
                ViewThatFits(in: .horizontal) {
                    sideBySideLayout {
                        HStack(spacing: StoreSpacing.s3) {
                            badges
                        }
                    }

                    sideBySideLayout {
                        VStack(alignment: .trailing, spacing: StoreSpacing.s3) {
                            badges
                        }
                    }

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

    private func sideBySideLayout<Badges: View>(@ViewBuilder badges: () -> Badges) -> some View {
        HStack(alignment: .top, spacing: StoreSpacing.s5) {
            VStack(alignment: .leading, spacing: StoreSpacing.s3) {
                HStack(spacing: StoreSpacing.s3) {
                    numberAndDate
                }
                customerName
            }

            VStack(alignment: .trailing, spacing: StoreSpacing.s3) {
                badges()
                total
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var stackedLayout: some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s3) {
            CollapsibleHStack(horizontalAlignment: .leading, spacing: StoreSpacing.s3) {
                numberAndDate
            }
            customerName
            CollapsibleHStack(horizontalAlignment: .leading, spacing: StoreSpacing.s3) {
                badges
            }
            total
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var numberAndDate: some View {
        Text(data.number)
            .storeTextStyle(.bodyMedium)
        Text(data.date)
            .storeTextStyle(.bodyMedium)
    }

    private var customerName: some View {
        Text(data.customerName)
            .storeTextStyle(.titleMedium)
    }

    @ViewBuilder
    private var badges: some View {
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

    private var total: some View {
        Text(data.total)
            .storeTextStyle(.titleMedium)
    }
}
