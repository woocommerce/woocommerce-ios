import SwiftUI
import Testing
@testable import PointOfSale

struct POSBottomSheetContentInsetsTests {
    @Test func test_bottomSheetContentInsets_when_sheet_has_no_header_then_uses_wide_insets_that_clear_the_grabber() {
        // Given
        let metrics = POSMetrics.compact

        // When
        let insets = metrics.bottomSheetContentInsets(hasHeader: false)

        // Then
        #expect(insets.leading == metrics.padding.xxLarge)
        #expect(insets.trailing == metrics.padding.xxLarge)
        #expect(insets.top == metrics.padding.xxLarge + metrics.padding.large)
        #expect(insets.bottom == metrics.padding.none)
    }

    @Test func test_bottomSheetContentInsets_when_sheet_has_header_then_top_inset_leaves_the_header_padding_to_clear_the_grabber() {
        // Given
        let metrics = POSMetrics.compact

        // When
        let insets = metrics.bottomSheetContentInsets(hasHeader: true)

        // Then
        #expect(insets.top == metrics.padding.xxLarge)
        #expect(insets.leading == metrics.padding.xxLarge)
        #expect(insets.trailing == metrics.padding.xxLarge)
    }
}
