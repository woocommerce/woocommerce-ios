import Testing
@testable import PointOfSale

struct POSErrorAndAlertIconSizeTests {
    @Test(arguments: [POSMetrics.regular, .compact])
    func test_dimension_when_fullScreen_then_uses_full_screen_status_icon_token(metrics: POSMetrics) {
        // When
        let dimension = POSErrorAndAlertIconSize.fullScreen.dimension(in: metrics)

        // Then
        #expect(dimension == metrics.statusIconSize.fullScreen)
    }

    @Test(arguments: [POSMetrics.regular, .compact])
    func test_dimension_when_dialog_then_uses_dialog_status_icon_token(metrics: POSMetrics) {
        // When
        let dimension = POSErrorAndAlertIconSize.dialog.dimension(in: metrics)

        // Then
        #expect(dimension == metrics.statusIconSize.dialog)
    }

    @Test(arguments: [POSMetrics.regular, .compact])
    func test_dimension_when_list_then_matches_empty_state_illustrations(metrics: POSMetrics) {
        // When
        let dimension = POSErrorAndAlertIconSize.list.dimension(in: metrics)

        // Then
        #expect(dimension == metrics.statusIllustrationSize)
    }

    @Test(arguments: [POSMetrics.regular, .compact])
    func test_dimension_when_inline_then_ignores_metrics(metrics: POSMetrics) {
        // Then
        #expect(POSErrorAndAlertIconSize.inline(.small).dimension(in: metrics) == 40)
        #expect(POSErrorAndAlertIconSize.inline(.medium).dimension(in: metrics) == 56)
    }
}
