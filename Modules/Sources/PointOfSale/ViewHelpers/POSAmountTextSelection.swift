import SwiftUI

/// The amount text is reformatted after each key press, so a selection recorded for the previous text
/// can point past the end of the new one. SwiftUI traps when it applies such a selection to the field.
enum POSAmountTextSelection {
    static func caretAtEnd(of text: String) -> TextSelection {
        TextSelection(insertionPoint: text.endIndex)
    }

    static func validated(_ selection: TextSelection?, for text: String) -> TextSelection? {
        guard let selection else {
            return nil
        }

        let fitsText: Bool
        switch selection.indices {
        case .selection(let range):
            fitsText = isValid(range.lowerBound, in: text) && isValid(range.upperBound, in: text)
        case .multiSelection(let rangeSet):
            fitsText = rangeSet.ranges.allSatisfy { isValid($0.lowerBound, in: text) && isValid($0.upperBound, in: text) }
        @unknown default:
            fitsText = false
        }
        return fitsText ? selection : caretAtEnd(of: text)
    }
}

private extension POSAmountTextSelection {
    static func isValid(_ index: String.Index, in text: String) -> Bool {
        index <= text.endIndex && index.samePosition(in: text) != nil
    }
}
