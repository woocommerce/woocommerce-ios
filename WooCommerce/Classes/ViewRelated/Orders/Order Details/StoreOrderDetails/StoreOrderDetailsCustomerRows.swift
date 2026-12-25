import StoreDesignSystem
import SwiftUI
import Yosemite

/// The customer note and shipping address rows: text with an edit button, or an add button while there is nothing to edit.
struct StoreOrderDetailsEditableTextRow: View {
    let text: StoreOrderDetailsRowContent.EditableText
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s0) {
            if text.title != nil || text.lines.isNotEmpty {
                HStack(spacing: StoreSpacing.s5) {
                    VStack(alignment: .leading, spacing: StoreSpacing.s2) {
                        if let title = text.title {
                            Text(title)
                                .storeTextStyle(.bodyLarge.strong)
                        }
                        ForEach(Array(text.lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .storeTextStyle(.bodyLarge)
                        }
                    }
                    .foregroundStyle(Color.storeOnSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, StorePadding.p5)
                    .padding(.bottom, text.isEditable ? StorePadding.p5 : StorePadding.p0)
                    if text.isEditable {
                        StoreOrderDetailsEditButton(action: onEdit)
                            .accessibilityLabel(text.editAccessibilityLabel)
                    }
                }
                .padding(.leading, StorePadding.p7)
                .padding(.trailing, text.isEditable ? StorePadding.p4 : StorePadding.p7)
            }
            if !text.isEditable {
                addButton
            }
        }
    }

    private var addButton: some View {
        Button(action: onEdit) {
            HStack(spacing: StoreSpacing.s5) {
                StoreIcon.Plus.regular.image(size: .largeIncreased)
                    .accessibilityHidden(true)
                Text(text.addTitle)
                    .storeTextStyle(.bodyLarge)
            }
            .foregroundStyle(Color.storePrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, StorePadding.p7)
            .padding(.vertical, StorePadding.p5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct StoreOrderDetailsEditButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            StoreIcon.Pen.regular.image(size: .largeIncreased)
                .foregroundStyle(Color.storePrimary)
                .frame(minWidth: StoreSize.minimumTapTarget, minHeight: StoreSize.minimumTapTarget)
                .contentShape(Rectangle())
        }
    }
}

extension OrderDetailsDataSource {
    /// Nil when the order has no customer note.
    var quotedCustomerNote: String? {
        guard let note = order.customerNote, note.isNotEmpty else {
            return nil
        }
        return note.quoted
    }

    /// An order without an address offers adding one instead of editing.
    var shippingAddressContent: (title: String?, name: String?, address: String?, hasAddress: Bool) {
        let shippingAddress = order.shippingAddress
        let shippingFieldLines = AdditionalCheckoutFieldsFormatter.lines(for: order.additionalCheckoutFields(in: [.shipping]))
        guard let formattedPostalAddress = shippingAddress?.formattedPostalAddressWithPhone else {
            // Shipping fields can exist without an address, so they keep the title and the add button.
            return (shippingFieldLines == nil ? nil : Title.shippingAddress, shippingAddress?.fullNameWithCompany, shippingFieldLines, false)
        }
        let address = [formattedPostalAddress, shippingFieldLines].compactMap { $0 }.joined(separator: "\n\n")
        return (Title.shippingAddress, shippingAddress?.fullNameWithCompany, address, true)
    }
}
