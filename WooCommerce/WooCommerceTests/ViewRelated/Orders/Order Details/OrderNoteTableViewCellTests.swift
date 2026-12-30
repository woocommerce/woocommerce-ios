import Testing
import UIKit
@testable import WooCommerce

@MainActor
struct OrderNoteTableViewCellTests {

    @Test func test_cell_when_note_is_private_then_it_is_one_accessibility_element_with_heading_and_contents() throws {
        // Given
        let cell = OrderNoteTableViewCell.instantiateFromNib()

        // When
        cell.author = "WooCommerce"
        cell.dateCreated = "18:13"
        cell.contents = "Order status changed from Pending payment to Completed."

        // Then
        let statusLabel = try #require(cell.contentView.subviews.compactMap { $0 as? UILabel }.first)
        #expect(statusLabel.text == "18:13 - WooCommerce (Private)")
        #expect(cell.isAccessibilityElement)
        #expect(cell.accessibilityLabel == "18:13, WooCommerce, private note")
        #expect(cell.accessibilityValue == "Order status changed from Pending payment to Completed.")
    }

    @Test func test_cell_when_note_is_for_customer_then_accessibilityLabel_says_note_to_customer() {
        // Given
        let cell = OrderNoteTableViewCell.instantiateFromNib()

        // When
        cell.author = "Jane"
        cell.dateCreated = "05:30 PM"
        cell.isCustomerNote = true

        // Then
        #expect(cell.accessibilityLabel == "05:30 PM, Jane, note to customer")
    }

    @Test func test_cell_when_note_is_from_system_then_accessibilityLabel_says_system_note() {
        // Given
        let cell = OrderNoteTableViewCell.instantiateFromNib()

        // When
        cell.author = "WooCommerce"
        cell.dateCreated = "05:30 PM"
        cell.isSystemAuthor = true

        // Then
        #expect(cell.accessibilityLabel == "05:30 PM, WooCommerce, system note")
    }
}
