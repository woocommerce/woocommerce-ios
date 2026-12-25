import StoreDesignSystem
import SwiftUI
import Yosemite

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
                    .textSelection(.enabled)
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

/// The heading of an order note.
struct OrderNoteHeading {
    enum Kind {
        case customer
        case system
        case privateNote
    }

    let kind: Kind
    let text: String
    let accessibilityLabel: String

    init(isCustomerNote: Bool, isSystemAuthor: Bool, author: String, dateCreated: String) {
        typealias Localization = OrderNoteTableViewCell.Localization
        let template: String
        let accessibilityTemplate: String
        if isCustomerNote {
            kind = .customer
            template = Localization.customerNoteHeading
            accessibilityTemplate = Localization.customerNoteAccessibilityLabel
        } else if isSystemAuthor {
            kind = .system
            template = Localization.systemNoteHeading
            accessibilityTemplate = Localization.systemNoteAccessibilityLabel
        } else {
            kind = .privateNote
            template = Localization.privateNoteHeading
            accessibilityTemplate = Localization.privateNoteAccessibilityLabel
        }
        text = String.localizedStringWithFormat(template, dateCreated, author)
        accessibilityLabel = String.localizedStringWithFormat(accessibilityTemplate, dateCreated, author)
    }
}

extension OrderDetailsDataSource {
    /// A row that adds something to the order.
    struct AddRow {
        let title: String
        let accessibilityLabel: String
        let accessibilityHint: String
        var accessibilityIdentifier: String?
    }

    func addRow(for row: Row) -> AddRow? {
        switch row {
        case .addOrderNote:
            return AddRow(title: Titles.addNoteText,
                          accessibilityLabel: Accessibility.addNoteLabel,
                          accessibilityHint: Accessibility.addNoteHint,
                          accessibilityIdentifier: "order-details-add-note-button")
        case .trackingAdd:
            return AddRow(title: Titles.addTracking,
                          accessibilityLabel: Accessibility.addTrackingLabel,
                          accessibilityHint: Accessibility.addTrackingHint)
        default:
            return nil
        }
    }

    func noteHeaderText(at indexPath: IndexPath) -> String? {
        noteHeader(at: indexPath)?.toStringInSiteTimeZone(dateStyle: .medium, timeStyle: .none)
    }

    func orderNoteContent(at indexPath: IndexPath) -> (note: OrderNote, time: String, contents: String?)? {
        note(at: indexPath).map {
            ($0, $0.dateCreated.toStringInSiteTimeZone(dateStyle: .none, timeStyle: .short), orderNoteAsyncDictionary.value(forKey: $0.noteID))
        }
    }
}
