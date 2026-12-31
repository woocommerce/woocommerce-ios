import SwiftUI
import Testing
@testable import PointOfSale

struct POSAmountTextSelectionTests {
    @Test func validated_when_caret_is_past_the_end_of_reformatted_text_then_moves_caret_to_end() {
        // Given
        let typedText = "0.000"
        let reformattedText = "0.00"
        let caretAfterTyping = TextSelection(insertionPoint: typedText.endIndex)

        // When
        let result = POSAmountTextSelection.validated(caretAfterTyping, for: reformattedText)

        // Then
        #expect(result == TextSelection(insertionPoint: reformattedText.endIndex))
    }

    @Test func validated_when_preset_range_is_longer_than_new_text_then_moves_caret_to_end() {
        // Given
        let preset = "21.00"
        let typedText = "5"
        let presetSelection = TextSelection(range: preset.startIndex..<preset.endIndex)

        // When
        let result = POSAmountTextSelection.validated(presetSelection, for: typedText)

        // Then
        #expect(result == TextSelection(insertionPoint: typedText.endIndex))
    }

    @Test func validated_when_selection_fits_text_then_keeps_selection() {
        // Given
        let text = "21.00"
        let selection = TextSelection(range: text.startIndex..<text.endIndex)

        // When
        let result = POSAmountTextSelection.validated(selection, for: text)

        // Then
        #expect(result == selection)
    }

    @Test func validated_when_caret_is_inside_text_then_keeps_caret() {
        // Given
        let text = "12.34"
        let caret = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: 2))

        // When
        let result = POSAmountTextSelection.validated(caret, for: text)

        // Then
        #expect(result == caret)
    }

    @Test func validated_when_there_is_no_selection_then_returns_nil() {
        // When
        let result = POSAmountTextSelection.validated(nil, for: "0.00")

        // Then
        #expect(result == nil)
    }

    @Test func validated_when_text_is_empty_then_moves_stale_caret_to_start() {
        // Given
        let previousText = "0.05"
        let caret = TextSelection(insertionPoint: previousText.endIndex)

        // When
        let result = POSAmountTextSelection.validated(caret, for: "")

        // Then
        #expect(result == TextSelection(insertionPoint: "".endIndex))
    }
}
