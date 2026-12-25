import StoreDesignSystem
import SwiftUI
import Yosemite

struct StoreOrderDetailsRowView: View {
    let row: StoreOrderDetailsRow
    let store: StoreOrderDetailsRendererStore

    var body: some View {
        if row.canCopy {
            content.contextMenu {
                Button(OrderDetailsViewController.SharedLocalization.copyAction) {
                    store.actions.onCopy(row.indexPath)
                }
            }
        } else {
            content
        }
    }

    @ViewBuilder private var content: some View {
        switch row.content {
        case .summary(let viewModel):
            StoreOrderDetailsSummaryRow(viewModel: viewModel) {
                store.actions.onCellAction(.summary, nil)
            }
        case .product(let viewModel, let addOns):
            StoreOrderDetailsProductRow(viewModel: viewModel, onSelect: select) {
                store.actions.onCellAction(.viewAddOns(addOns: addOns), nil)
            }
        case .customAmount(let viewModel):
            StoreOrderDetailsCustomAmountRow(viewModel: viewModel)
        case .ledger(let lines):
            StoreOrderDetailsLedgerRow(lines: lines)
        case .paymentLine(let line):
            StoreOrderDetailsPaymentLineRow(line: line)
        case .refund(let line):
            Button(action: select) {
                StoreOrderDetailsPaymentLineRow(line: line)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(OrderDetailsDataSource.Accessibility.refundDetailsLabel)
            .accessibilityHint(OrderDetailsDataSource.Accessibility.refundDetailsHint)
        case .receiptLink(let line):
            Button(action: select) {
                StoreOrderDetailsPaymentLineRow(line: line, isLoading: store.isLoadingReceipt)
            }
            .buttonStyle(.plain)
            .disabled(store.isLoadingReceipt)
            .accessibilityIdentifier("order-details-see-receipt-button")
        case .editableText(let text):
            StoreOrderDetailsEditableTextRow(text: text) {
                store.actions.onCellAction(text.action, row.indexPath)
            }
        case .button(let button):
            StoreButton(button.title,
                        variant: button.style == .primary ? .filled : .outlined,
                        size: .medium,
                        isFullWidth: true) {
                store.actions.onCellAction(button.action, row.indexPath)
            }
            .padding(.horizontal, StorePadding.p7)
            .padding(.vertical, StorePadding.p4)
            .accessibilityIdentifier(button.accessibilityIdentifier ?? "")
        case .navigation(let navigation):
            StoreCell(navigation.title, showsDisclosureIndicator: navigation.showsDisclosureIndicator, action: select)
                .accessibilityLabel(navigation.accessibilityLabel)
                .accessibilityHint(navigation.accessibilityHint)
        case .titleValue(let titleValue):
            StoreCell(titleValue.title, configuration: .init(density: .compact)) {
                Text(titleValue.value)
                    .storeTextStyle(titleValue.isValueStrong ? .bodyLarge.strong : .bodyLarge)
                    .foregroundStyle(titleValue.isValueStrong ? Color.storeOnSurface : Color.storeOnSurfaceVariant)
                    .multilineTextAlignment(.trailing)
            }
            .accessibilityElement(children: .combine)
        case .subscription(let viewModel):
            StoreOrderDetailsSubscriptionRow(viewModel: viewModel)
        case .shippingLine(let viewModel):
            StoreOrderDetailsShippingLineRow(viewModel: viewModel, isFirst: row.indexPath.row == 0)
        case .shipment(let shipment):
            StoreOrderDetailsShipmentRow(content: shipment, index: row.indexPath.row) { action in
                store.actions.onCellAction(action, row.indexPath)
            }
        case .iconText(let iconText):
            StoreOrderDetailsIconTextRow(content: iconText, menuActions: iconText.menu.map(store.actions.menuActions) ?? [])
        case .footnoteLink(let title, let accessibilityHint):
            StoreOrderDetailsFootnoteLinkRow(title: title, action: select)
                .accessibilityHint(accessibilityHint)
        case .tracking(let provider, let number, let shipmentDate):
            StoreOrderDetailsTrackingRow(provider: provider,
                                         number: number,
                                         shipmentDate: shipmentDate,
                                         menuActions: store.actions.menuActions(.tracking(row.indexPath)))
        case .add(let add):
            StoreOrderDetailsAddButton(title: add.title, action: select)
                .accessibilityLabel(add.accessibilityLabel)
                .accessibilityHint(add.accessibilityHint)
                .accessibilityIdentifier(add.accessibilityIdentifier ?? "")
        case .noteHeader(let date):
            StoreOrderDetailsNoteHeaderRow(date: date)
        case .note(let heading, let contents):
            StoreOrderDetailsNoteRow(heading: heading, contents: contents)
        case .trash:
            Button(action: select) {
                Text(OrderDetailsDataSource.Titles.trashOrder)
                    .storeTextStyle(.bodyLarge)
                    .foregroundStyle(Color.storeError)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, StorePadding.p7)
                    .padding(.vertical, StorePadding.p6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(OrderDetailsDataSource.Accessibility.trashOrderLabel)
            .accessibilityHint(OrderDetailsDataSource.Accessibility.trashOrderHint)
            .accessibilityIdentifier("order-details-trash-order-button")
        }
    }

    private func select() {
        store.actions.onRowSelected(row.indexPath)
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
                            StoreOrderDetailsEditButton(action: onEditStatus)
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

// MARK: - Subscriptions

private struct StoreOrderDetailsSubscriptionRow: View {
    let viewModel: OrderSubscriptionTableViewCellViewModel

    var body: some View {
        VStack(spacing: StoreSpacing.s3) {
            HStack(spacing: StoreSpacing.s5) {
                VStack(alignment: .leading, spacing: StoreSpacing.s1) {
                    Text(viewModel.subscriptionDates)
                        .storeTextStyle(.bodySmall)
                        .foregroundStyle(Color.storeOnSurfaceVariant)
                    Text(viewModel.subscriptionTitle)
                        .storeTextStyle(.bodyLarge)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                StoreBadge(viewModel.statusPresentation.title, tone: viewModel.status.storeBadgeTone)
            }
            HStack(alignment: .firstTextBaseline, spacing: StoreSpacing.s5) {
                Text(viewModel.subscriptionInterval)
                    .foregroundStyle(Color.storeOnSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(viewModel.subscriptionPrice)
            }
            .storeTextStyle(.bodyLarge)
        }
        .foregroundStyle(Color.storeOnSurface)
        .padding(.horizontal, StorePadding.p7)
        .padding(.vertical, StorePadding.p5)
        .accessibilityElement(children: .combine)
    }
}

private extension SubscriptionStatus {
    var storeBadgeTone: StoreBadgeTone {
        switch self {
        case .active:
            return .success
        case .onHold:
            return .warning
        case .cancelled, .expired:
            return .error
        case .pending, .pendingCancel, .custom:
            return .neutral
        }
    }
}

// MARK: - Shipping lines

private struct StoreOrderDetailsShippingLineRow: View {
    let viewModel: ShippingLineRowViewModel
    /// The legacy table leaves no gap between shipping lines, only above the first one.
    let isFirst: Bool

    var body: some View {
        HStack(alignment: .top, spacing: StoreSpacing.s5) {
            VStack(alignment: .leading, spacing: StoreSpacing.s1) {
                Text(viewModel.shippingTitle)
                    .storeTextStyle(.bodyLarge)
                if let shippingMethod = viewModel.shippingMethod {
                    Text(shippingMethod)
                        .storeTextStyle(.bodyMedium)
                        .foregroundStyle(Color.storeOnSurfaceVariant)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(viewModel.shippingAmount)
                .storeTextStyle(.bodyLarge)
        }
        .foregroundStyle(Color.storeOnSurface)
        .padding(StorePadding.p5)
        .overlay {
            RoundedRectangle(cornerRadius: StoreRadius.medium)
                .strokeBorder(Color.storeOutlineVariant, lineWidth: StoreStrokeWidth.thin)
        }
        .padding(.horizontal, StorePadding.p7)
        .padding(.top, isFirst ? StorePadding.p5 : StorePadding.p0)
        .padding(.bottom, StorePadding.p5)
        .accessibilityElement(children: .combine)
    }
}
