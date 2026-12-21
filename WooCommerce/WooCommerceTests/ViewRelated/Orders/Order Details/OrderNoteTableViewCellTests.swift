import Testing
import UIKit
@testable import WooCommerce

@MainActor
struct OrderNoteTableViewCellTests {

    @Test func test_statusLabel_when_note_is_private_then_accessibilityLabel_has_no_dash_or_brackets() throws {
        // Given
        let cell = OrderNoteTableViewCell.instantiateFromNib()

        // When
        cell.author = "WooCommerce"
        cell.dateCreated = "18:13"

        // Then
        let statusLabel = try #require(statusLabel(in: cell))
        #expect(statusLabel.text == "18:13 - WooCommerce (Private)")
        #expect(statusLabel.accessibilityLabel == "18:13, WooCommerce, private note")
    }

    @Test func test_statusLabel_when_note_is_for_customer_then_accessibilityLabel_says_note_to_customer() throws {
        // Given
        let cell = OrderNoteTableViewCell.instantiateFromNib()

        // When
        cell.author = "Jane"
        cell.dateCreated = "05:30 PM"
        cell.isCustomerNote = true

        // Then
        let statusLabel = try #require(statusLabel(in: cell))
        #expect(statusLabel.accessibilityLabel == "05:30 PM, Jane, note to customer")
    }

    @Test func test_statusLabel_when_note_is_from_system_then_accessibilityLabel_says_system_note() throws {
        // Given
        let cell = OrderNoteTableViewCell.instantiateFromNib()

        // When
        cell.author = "WooCommerce"
        cell.dateCreated = "05:30 PM"
        cell.isSystemAuthor = true

        // Then
        let statusLabel = try #require(statusLabel(in: cell))
        #expect(statusLabel.accessibilityLabel == "05:30 PM, WooCommerce, system note")
    }
}

private extension OrderNoteTableViewCellTests {
    func statusLabel(in cell: OrderNoteTableViewCell) -> UILabel? {
        cell.contentView.subviews.compactMap { $0 as? UILabel }.first
    }
}
