import Testing
import SwiftUI
@testable import PointOfSale

struct POSMetricsTests {
    @Test func test_metrics_when_regular_then_keeps_tablet_values() {
        // Given / When
        let metrics = POSMetrics.metrics(for: .regular)

        // Then
        #expect(metrics.spacing.medium == 16)
        #expect(metrics.padding.xxLarge == 40)
        #expect(metrics.productCardSize == 112)
        #expect(metrics.checkboxSize == 32)
        #expect(metrics.setupIconSize == 112)
        #expect(metrics.pinKeySize == 90)
        #expect(metrics.rowImageSize == 56)
    }

    @Test func test_metrics_when_compact_then_uses_phone_values() {
        // Given / When
        let metrics = POSMetrics.metrics(for: .compact)

        // Then
        #expect(metrics.spacing.medium == 12)
        #expect(metrics.padding.xxLarge == 24)
        #expect(metrics.productCardSize == 96)
        #expect(metrics.checkboxSize == 24)
        #expect(metrics.setupIconSize == 84)
        #expect(metrics.pinKeySize == 72)
        #expect(metrics.rowImageSize == 52)
    }

    @Test func test_statusIllustrationSize_when_regular_then_is_80() {
        // Given / When
        let metrics = POSMetrics.metrics(for: .regular)

        // Then
        #expect(metrics.statusIllustrationSize == 80)
    }

    @Test func test_statusIllustrationSize_when_compact_then_is_60() {
        // Given / When
        let metrics = POSMetrics.metrics(for: .compact)

        // Then
        #expect(metrics.statusIllustrationSize == 60)
    }

    @Test(arguments: [
        (POSMetrics.compact, 500, false, 190),
        (.regular, 500, false, 244),
        (.compact, 150, false, 150),
        (.compact, 10, false, 96),
        (.compact, 10, true, 64)
    ] as [(POSMetrics, CGFloat, Bool, CGFloat)])
    func test_onboardingGuideVideoThumbnailHeight_then_fits_available_height_within_limits(
        metrics: POSMetrics, availableHeight: CGFloat, isVerticallyCompact: Bool, expected: CGFloat
    ) {
        #expect(metrics.onboardingGuideVideoThumbnailHeight(availableHeight: availableHeight,
                                                            isVerticallyCompact: isVerticallyCompact) == expected)
    }

    @Test func test_statusIconSize_when_regular_then_is_160_full_screen_and_80_dialog() {
        // Given / When
        let metrics = POSMetrics.metrics(for: .regular)

        // Then
        #expect(metrics.statusIconSize.fullScreen == 160)
        #expect(metrics.statusIconSize.dialog == 80)
    }

    @Test func test_statusIconSize_when_compact_then_is_120_full_screen_and_60_dialog() {
        // Given / When
        let metrics = POSMetrics.metrics(for: .compact)

        // Then
        #expect(metrics.statusIconSize.fullScreen == 120)
        #expect(metrics.statusIconSize.dialog == 60)
    }

    @Test(arguments: [(false, CGFloat(32)), (true, 16)])
    func test_modalCardPadding_when_regular_metrics_then_is_32_except_in_compact_width(isCompactWidth: Bool, expectedPadding: CGFloat) {
        // Given
        let metrics = POSMetrics.metrics(for: .regular)

        // When
        let padding = metrics.modalCardPadding(isCompactWidth: isCompactWidth)

        // Then
        #expect(padding == expectedPadding)
    }

    @Test func test_modalCardPadding_when_phone_metrics_then_keeps_the_dialog_padding() {
        // Given
        let metrics = POSMetrics.metrics(for: .compact)

        // When
        let padding = metrics.modalCardPadding(isCompactWidth: true)

        // Then
        #expect(padding == 12)
    }

    @Test func test_posMetrics_environment_value_follows_layout_scale() {
        // Given
        var environment = EnvironmentValues()

        // When
        environment.posLayoutScale = .compact

        // Then
        #expect(environment.posMetrics == .compact)
        #expect(environment.posMetrics.statusIconSize == .compact)
    }
}
