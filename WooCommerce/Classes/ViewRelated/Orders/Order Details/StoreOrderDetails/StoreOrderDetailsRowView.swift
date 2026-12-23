import StoreDesignSystem
import SwiftUI

struct StoreOrderDetailsRowView: View {
    let row: StoreOrderDetailsRow
    let store: StoreOrderDetailsRendererStore

    var body: some View {
        switch row.content {
        case .summary(let viewModel):
            StoreOrderDetailsSummaryRow(viewModel: viewModel) {
                store.actions.onCellAction(.summary, nil)
            }
        }
    }
}

// MARK: - Summary

private struct StoreOrderDetailsSummaryRow: View {
    let viewModel: SummaryTableViewCellViewModel
    let onEditStatus: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s3) {
            // The sales channel badge moves under the date when both do not fit on one line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: StoreSpacing.s5) {
                    dateLabel
                        .frame(maxWidth: .infinity, alignment: .leading)
                    salesChannelBadge
                }
                VStack(alignment: .leading, spacing: StoreSpacing.s3) {
                    dateLabel
                    salesChannelBadge
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.trailing, StorePadding.p7)
            Text(viewModel.billedPersonName)
                .storeTextStyle(.bodyLarge.strong)
                .foregroundStyle(Color.storeOnSurface)
                .padding(.trailing, StorePadding.p7)
                .accessibilityIdentifier("summary-table-view-cell-title-label")
            HStack(spacing: StoreSpacing.s5) {
                StoreBadge(viewModel.presentation.title, tone: viewModel.presentation.style.storeBadgeTone)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("summary-table-view-cell-payment-status-label")
                if viewModel.isEditButtonVisible {
                    // The tap target is taller than the badge. An overlay keeps the icon level with the badge
                    // without making the row taller.
                    Color.clear
                        .frame(width: StoreSize.minimumTapTarget, height: StoreSpacing.s0)
                        .overlay {
                            Button(action: onEditStatus) {
                                StoreIcon.Pen.regular.image(size: .largeIncreased)
                                    .foregroundStyle(Color.storePrimary)
                                    .frame(minWidth: StoreSize.minimumTapTarget, minHeight: StoreSize.minimumTapTarget)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(SummaryTableViewCell.Localization.updateStatusLabel)
                            .accessibilityHint(SummaryTableViewCell.Localization.updateStatusHint)
                            .accessibilityIdentifier("order-status-\(viewModel.presentation.style.rawValue)")
                        }
                }
            }
            .padding(.trailing, StorePadding.p4)
        }
        .padding(.leading, StorePadding.p7)
        .padding(.vertical, StorePadding.p5)
        // Without a container element, the row identifier would replace the identifiers of its labels.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("summary-table-view-cell")
    }

    private var dateLabel: some View {
        Text(viewModel.subtitle)
            .storeTextStyle(.bodySmall)
            .foregroundStyle(Color.storeOnSurfaceVariant)
            .accessibilityIdentifier("summary-table-view-cell-created-label")
    }

    @ViewBuilder private var salesChannelBadge: some View {
        if let salesChannel = viewModel.salesChannel {
            StoreBadge(salesChannel, tone: StoreOrderListBadgePalette.pointOfSaleTone)
                .accessibilityIdentifier("summary-table-view-cell-sales-channel-label")
        }
    }
}
