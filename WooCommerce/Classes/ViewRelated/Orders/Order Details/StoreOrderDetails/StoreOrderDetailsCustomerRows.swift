import StoreDesignSystem
import SwiftUI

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
