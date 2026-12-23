import SwiftUI
import Testing
@testable import StoreDesignSystem

@Suite struct StoreCheckboxVariantTests {

    @Test func test_custom_when_colors_are_provided_then_uses_them_for_box_and_mark() {
        // Given
        let accent = Color.storeChartSeries1
        let onColor = Color.storeOnPrimary

        // When
        let sut = StoreCheckboxVariant.custom(accent: accent, onColor: onColor)

        // Then
        #expect(sut.accent == accent)
        #expect(sut.onColor == onColor)
    }
}
