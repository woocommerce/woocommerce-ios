import StoreDesignSystem
import SwiftUI
import Yosemite

/// An ellipsis button that opens a menu. It is hidden while the menu has no actions.
struct StoreOrderDetailsMenuButton: View {
    let actions: [OrderDetailsDataSource.MenuAction]

    var body: some View {
        if actions.isNotEmpty {
            Menu {
                ForEach(actions) { action in
                    Button(action.title, role: action.isDestructive ? .destructive : nil, action: action.handler)
                }
            } label: {
                StoreIcon.Ellipsis.regular.image(size: .largeIncreased)
                    .foregroundStyle(Color.storePrimary)
                    .frame(minWidth: StoreSize.minimumTapTarget, minHeight: StoreSize.minimumTapTarget)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(OrderDetailsViewController.SharedLocalization.moreMenuAccessibilityLabel)
        }
    }
}

struct StoreOrderDetailsTrackingRow: View {
    let provider: String?
    let number: String
    let shipmentDate: String
    let menuActions: [OrderDetailsDataSource.MenuAction]

    var body: some View {
        HStack(spacing: StoreSpacing.s5) {
            VStack(alignment: .leading, spacing: StoreSpacing.s1) {
                if let provider, provider.isNotEmpty {
                    Text(provider)
                        .storeTextStyle(.bodyMedium)
                }
                Text(number)
                    .storeTextStyle(.bodyLarge.strong)
                Text(shipmentDate)
                    .storeTextStyle(.bodyMedium)
            }
            .foregroundStyle(Color.storeOnSurface)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            StoreOrderDetailsMenuButton(actions: menuActions)
        }
        .padding(.leading, StorePadding.p7)
        .padding(.trailing, StorePadding.p4)
        .padding(.vertical, StorePadding.p5)
    }
}

struct StoreOrderDetailsIconTextRow: View {
    let content: StoreOrderDetailsRowContent.IconText
    let menuActions: [OrderDetailsDataSource.MenuAction]

    var body: some View {
        StoreCell(content.title, description: content.text, leading: StoreIcon.Truck.regular.image(size: .largeIncreased)) {
            StoreOrderDetailsMenuButton(actions: menuActions)
        }
    }
}

/// A small secondary link with an info icon.
struct StoreOrderDetailsFootnoteLinkRow: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: StoreSpacing.s3) {
                StoreIcon.CircleInfo.regular.image(size: .medium)
                    .accessibilityHidden(true)
                Text(title)
                    .storeTextStyle(.bodySmall)
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(Color.storeOnSurfaceVariant)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, StorePadding.p7)
            .padding(.vertical, StorePadding.p4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The Woo Shipping card of one shipment: its items, and its label or the button that creates one.
struct StoreOrderDetailsShipmentRow: View {
    let content: OrderDetailsShipmentContent
    let index: Int
    let onAction: (OrderDetailsDataSource.CellActionType) -> Void

    private typealias Localization = OrderDetailsShipmentContent.Localization

    var body: some View {
        VStack(spacing: StoreSpacing.s0) {
            HStack(spacing: StoreSpacing.s3) {
                Text(content.title)
                    .storeTextStyle(.bodyLarge.strong)
                    .foregroundStyle(Color.storeOnSurface)
                if !content.canCreateLabel {
                    StoreIcon.Check.solid.image(size: .small)
                        .foregroundStyle(Color.storeOnSuccessContainer)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: StoreSpacing.s0)
                if let label = content.activeLabel, label.isRefundable {
                    StoreOrderDetailsMenuButton(actions: [.init(title: Localization.requestRefund) {
                        onAction(.refundShippingLabel(shippingLabel: label))
                    }])
                }
            }
            .frame(minHeight: StoreSize.minimumTapTarget)
            .padding(.leading, StorePadding.p7)
            .padding(.trailing, StorePadding.p4)
            .padding(.vertical, StorePadding.p2)

            if content.shipment.shippingLabel?.refund != nil {
                StoreNoticeBanner(Localization.refundMessage, tone: .info)
                    .padding(.horizontal, StorePadding.p7)
                    .padding(.bottom, StorePadding.p5)
            }

            StoreDivider(variant: .inset)
            StoreCell(content.itemCountTitle, showsDisclosureIndicator: true) {
                onAction(.viewShipmentItems(shipment: content.shipment))
            }

            if content.showsCreateLabelButton {
                StoreDivider(variant: .inset)
                StoreButton(Localization.createShippingLabel, variant: .filled, size: .medium, isFullWidth: true) {
                    onAction(.createShippingLabel(shipmentIndex: index))
                }
                .padding(.horizontal, StorePadding.p7)
                .padding(.vertical, StorePadding.p4)
            } else if let label = content.activeLabel {
                StoreDivider(variant: .inset)
                StoreCell(Localization.trackingNumber,
                          description: label.trackingNumber,
                          leading: StoreIcon.Truck.regular.image(size: .largeIncreased)) {
                    StoreOrderDetailsMenuButton(actions: [.init(title: Localization.copyTrackingNumber) {
                        label.trackingNumber.sendToPasteboard(includeTrailingNewline: false)
                    }])
                }
                StoreDivider(variant: .inset)
                StoreCell(Localization.viewShippingLabel, showsDisclosureIndicator: true) {
                    onAction(.openShippingLabelForm(shippingLabel: label))
                }
            }
        }
    }
}
