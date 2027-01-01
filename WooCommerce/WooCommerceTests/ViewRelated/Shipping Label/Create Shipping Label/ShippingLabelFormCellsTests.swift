import Testing
import UIKit
@testable import WooCommerce

@MainActor
struct ShippingLabelFormCellsTests {

    @Test func test_ShippingLabelFormStepTableViewCell_when_loaded_from_nib_then_it_applies_the_style_from_awakeFromNib() {
        // When
        let cell = ShippingLabelFormStepTableViewCell.instantiateFromNib()

        // Then
        // The nib declares the default selection style, so `.none` shows that the configuration in `awakeFromNib` ran.
        #expect(cell.selectionStyle == .none)
    }

    @Test func test_ShippingLabelSummaryTableViewCell_when_loaded_from_nib_then_it_applies_the_style_from_awakeFromNib() {
        // When
        let cell = ShippingLabelSummaryTableViewCell.instantiateFromNib()

        // Then
        // The nib declares the default selection style, so `.none` shows that the configuration in `awakeFromNib` ran.
        #expect(cell.selectionStyle == .none)
    }
}
