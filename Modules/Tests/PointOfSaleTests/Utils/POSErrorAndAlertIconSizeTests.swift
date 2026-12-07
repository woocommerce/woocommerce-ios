import Testing
@testable import PointOfSale

struct POSErrorAndAlertIconSizeTests {
    @Test func test_dimension_when_large_on_compact_then_uses_phone_status_icon_size() {
        // When
        let dimension = POSErrorAndAlertIconSize.large.dimension(for: .compact)

        // Then
        #expect(dimension == POSMetrics.compactStatusIconSize)
    }

    @Test func test_dimension_when_large_on_regular_then_is_80() {
        // When
        let dimension = POSErrorAndAlertIconSize.large.dimension(for: .regular)

        // Then
        #expect(dimension == 80)
    }

    @Test func test_dimension_when_extraLarge_on_compact_then_uses_phone_status_icon_size() {
        // When
        let dimension = POSErrorAndAlertIconSize.extraLarge.dimension(for: .compact)

        // Then
        #expect(dimension == POSMetrics.compactStatusIconSize)
    }

    @Test func test_dimension_when_extraLarge_on_regular_then_is_112() {
        // When
        let dimension = POSErrorAndAlertIconSize.extraLarge.dimension(for: .regular)

        // Then
        #expect(dimension == 112)
    }

    @Test(arguments: [POSLayoutScale.regular, .compact])
    func test_dimension_when_small_or_medium_then_ignores_layout_scale(layoutScale: POSLayoutScale) {
        // Then
        #expect(POSErrorAndAlertIconSize.small.dimension(for: layoutScale) == 40)
        #expect(POSErrorAndAlertIconSize.medium.dimension(for: layoutScale) == 56)
    }
}
