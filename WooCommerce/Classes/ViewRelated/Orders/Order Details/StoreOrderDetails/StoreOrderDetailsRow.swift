import Foundation
import Yosemite

/// View-agnostic content of one Order Details row for the Store Design System screen.
enum StoreOrderDetailsRowContent {
    case summary(SummaryTableViewCellViewModel)
}

struct StoreOrderDetailsRow: Identifiable {
    /// The data source position, which the shared routing still keys on.
    let indexPath: IndexPath
    let content: StoreOrderDetailsRowContent

    var id: IndexPath { indexPath }
}

struct StoreOrderDetailsSection: Identifiable {
    enum Header: Equatable {
        /// Uppercase caption on the screen background.
        case caption(String)
        /// Title on the section surface.
        case title(String)
    }

    /// The data source section index.
    let id: Int
    let header: Header?
    let rows: [StoreOrderDetailsRow]
}

extension OrderDetailsDataSource {
    /// Maps the table sections to content for the Store Design System screen.
    /// Rows that the screen does not render yet are left out, and the rest keep their table index paths.
    func storeSections() -> [StoreOrderDetailsSection] {
        sections.enumerated().map { sectionIndex, section in
            let rows: [StoreOrderDetailsRow] = section.rows.enumerated().compactMap { rowIndex, row in
                guard let content = storeRowContent(for: row) else {
                    return nil
                }
                return StoreOrderDetailsRow(indexPath: IndexPath(row: rowIndex, section: sectionIndex), content: content)
            }
            return StoreOrderDetailsSection(id: sectionIndex,
                                            header: storeHeader(for: section, isFirst: sectionIndex == 0),
                                            rows: rows)
        }
    }
}

private extension OrderDetailsDataSource {
    func storeHeader(for section: Section, isFirst: Bool) -> StoreOrderDetailsSection.Header? {
        // The legacy table removes the first header.
        guard !isFirst, let title = section.title, title.isNotEmpty else {
            return nil
        }
        switch section.headerStyle {
        case .twoColumn:
            return .caption(title)
        case .primary, .actionablePrimary:
            return .title(title)
        }
    }

    func storeRowContent(for row: Row) -> StoreOrderDetailsRowContent? {
        switch row {
        case .summary:
            return .summary(SummaryTableViewCellViewModel(order: order,
                                                          status: lookUpOrderStatus(for: order),
                                                          isEditButtonVisible: true))
        default:
            return nil
        }
    }
}
