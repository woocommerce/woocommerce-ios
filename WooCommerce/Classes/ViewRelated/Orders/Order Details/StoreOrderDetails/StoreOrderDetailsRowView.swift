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
            HStack(spacing: StoreSpacing.s5) {
                Text(viewModel.subtitle)
                    .storeTextStyle(.bodySmall)
                    .foregroundStyle(Color.storeOnSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("summary-table-view-cell-created-label")
                if let salesChannel = viewModel.salesChannel {
                    StoreBadge(salesChannel, tone: StoreOrderListBadgePalette.pointOfSaleTone)
                        .accessibilityIdentifier("summary-table-view-cell-sales-channel-label")
                }
            }
            .padding(.trailing, StorePadding.p7)
            HStack(alignment: .bottom, spacing: StoreSpacing.s5) {
                VStack(alignment: .leading, spacing: StoreSpacing.s3) {
                    Text(viewModel.billedPersonName)
                        .storeTextStyle(.bodyLarge.strong)
                        .foregroundStyle(Color.storeOnSurface)
                        .accessibilityIdentifier("summary-table-view-cell-title-label")
                    StoreBadge(viewModel.presentation.title, tone: viewModel.presentation.style.storeBadgeTone)
                        .accessibilityIdentifier("summary-table-view-cell-payment-status-label")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if viewModel.isEditButtonVisible {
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
            .padding(.trailing, StorePadding.p4)
        }
        .padding(.leading, StorePadding.p7)
        .padding(.vertical, StorePadding.p5)
        .accessibilityIdentifier("summary-table-view-cell")
    }
}
