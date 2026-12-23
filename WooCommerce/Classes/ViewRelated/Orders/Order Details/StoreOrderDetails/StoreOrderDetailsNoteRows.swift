import StoreDesignSystem
import SwiftUI

/// A plus icon and a title in the primary colour.
struct StoreOrderDetailsAddButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: StoreSpacing.s5) {
                StoreIcon.Plus.regular.image(size: .largeIncreased)
                    .accessibilityHidden(true)
                Text(title)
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

/// The date above the order notes of one day.
struct StoreOrderDetailsNoteHeaderRow: View {
    let date: String

    var body: some View {
        Text(date)
            .storeTextStyle(.bodyLarge.strong)
            .foregroundStyle(Color.storeOnSurface)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, StorePadding.p7)
            .padding(.vertical, StorePadding.p5)
            .accessibilityAddTraits(.isHeader)
    }
}

struct StoreOrderDetailsNoteRow: View {
    let heading: OrderNoteHeading
    let contents: String?

    var body: some View {
        HStack(alignment: .top, spacing: StoreSpacing.s5) {
            StoreIconContainer(StoreIcon.MessageLines.solid, tone: heading.kind == .customer ? .purple : .sandstone)
            VStack(alignment: .leading, spacing: StoreSpacing.s2) {
                Text(heading.text)
                    .foregroundStyle(Color.storeOnSurfaceVariant)
                Text(contents ?? "")
                    .foregroundStyle(Color.storeOnSurface)
            }
            .storeTextStyle(.bodyLarge)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, StorePadding.p7)
        .padding(.vertical, StorePadding.p5)
        // VoiceOver reads the visible heading with its dash and brackets as broken fragments,
        // so the row is one element with a comma-separated heading, like the table cell.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(heading.accessibilityLabel)
        .accessibilityValue(contents ?? "")
    }
}
