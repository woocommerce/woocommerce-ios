import Foundation
import Testing
@testable import PointOfSale

struct POSLockScreenLayoutTests {
    @Test func test_layout_when_recovery_footer_added_to_limited_height_then_reserves_footer_and_spacing() {
        // Given
        let viewport = CGSize(width: 900, height: 669)
        let metrics = POSMetrics.regular
        let footerHeight: CGFloat = 44

        // When
        let layout = POSLockScreenLayout(viewportSize: viewport, preferredKeySize: 90, titleHeight: 36,
                                         illustrationHeight: 88, statusHeight: 48, footerHeight: footerHeight,
                                         isCompactHeight: false, metrics: metrics)
        let headerHeight: CGFloat = layout.showsIllustration ? 36 + 88 + metrics.spacing.xLarge : 36
        let keypad = POSPINEntryViewHelper.lockScreenKeypadSize(keySize: layout.keySize, metrics: metrics)
        let totalHeight = headerHeight + layout.sectionSpacing * 2 + 48 + metrics.spacing.xLarge
            + keypad.height + footerHeight + layout.verticalPadding * 2

        // Then
        #expect(totalHeight <= viewport.height)
        #expect(layout.keySize >= 72)
    }

    @Test func test_layout_when_landscape_phone_has_footer_then_reduces_spacing_before_touch_targets() {
        // Given
        let metrics = POSMetrics.compact

        // When
        let layout = POSLockScreenLayout(viewportSize: CGSize(width: 874, height: 402), preferredKeySize: 72,
                                         titleHeight: 26, illustrationHeight: 88, statusHeight: 24, footerHeight: 44,
                                         isCompactHeight: true, metrics: metrics)
        let keypad = POSPINEntryViewHelper.lockScreenKeypadSize(keySize: layout.keySize, metrics: metrics)
        let height = 26 + layout.sectionSpacing * 2 + 24 + metrics.spacing.xLarge + keypad.height + 44 + layout.verticalPadding * 2

        // Then
        #expect(!layout.showsIllustration)
        #expect(layout.keySize >= 60)
        #expect(height <= 402)
    }

    @Test func test_layout_when_viewport_is_spacious_then_keeps_preferred_keys_and_padding() {
        // Given
        let viewport = CGSize(width: 834, height: 1190)

        // When
        let layout = makeLayout(viewport)

        // Then
        #expect(layout.keySize == 90)
        #expect(layout.verticalPadding == POSMetrics.regular.padding.xxLarge)
        #expect(layout.showsIllustration)
    }

    @Test func test_layout_when_reduced_padding_is_sufficient_then_keeps_preferred_keys() {
        // Given
        let viewport = CGSize(width: 900, height: 780)

        // When
        let layout = makeLayout(viewport)

        // Then
        #expect(layout.keySize == 90)
        #expect(layout.verticalPadding == POSMetrics.regular.padding.medium)
        #expect(layout.showsIllustration)
    }

    @Test func test_layout_when_height_is_limited_then_reduces_keys_and_keeps_illustration() {
        // Given
        let viewport = CGSize(width: 900, height: 744)

        // When
        let layout = makeLayout(viewport)

        // Then
        #expect(layout.keySize == 86)
        #expect(layout.verticalPadding == POSMetrics.regular.padding.medium)
        #expect(layout.showsIllustration)
    }

    @Test func test_layout_when_illustration_cannot_fit_then_hides_it_before_reducing_keys_further() {
        // Given
        let viewport = CGSize(width: 900, height: 669)

        // When
        let layout = makeLayout(viewport)

        // Then
        #expect(!layout.showsIllustration)
        #expect(layout.keySize == 90)
    }

    @Test func test_layout_when_phone_is_compact_then_keeps_its_preferred_size() {
        // Given
        let viewport = CGSize(width: 375, height: 734)

        // When
        let layout = makeLayout(viewport, preferredKeySize: 72, titleHeight: 26, metrics: .compact)

        // Then
        #expect(layout.keySize == 72)
        #expect(layout.showsIllustration)
    }

    @Test func test_layout_when_phone_has_compact_height_then_stacks_title_above_keys_without_illustration() {
        // Given
        let viewport = CGSize(width: 874, height: 381)

        // When
        let layout = makeLayout(viewport, preferredKeySize: 72, titleHeight: 26, isCompactHeight: true, metrics: .compact)

        // Then
        #expect(!layout.showsIllustration)
        #expect(layout.keySize == 60)
        #expect(layout.verticalPadding == POSMetrics.compact.padding.xSmall)
        #expect(layout.sectionSpacing == POSMetrics.compact.spacing.small)
    }

    @Test func test_layout_when_height_is_regular_then_keeps_regular_section_spacing() {
        // Given
        let viewport = CGSize(width: 834, height: 1190)

        // When
        let layout = makeLayout(viewport)

        // Then
        #expect(layout.sectionSpacing == POSMetrics.regular.spacing.xLarge)
    }

    @Test(arguments: [CGFloat(72), 90])
    func test_key_size_when_space_is_insufficient_then_preserves_bounded_touch_targets(preferred: CGFloat) {
        // Given
        let availableSize = CGSize(width: 100, height: 100)

        // When
        let size = POSPINEntryViewHelper.lockScreenKeySize(fitting: availableSize, preferred: preferred, metrics: .regular)

        // Then
        #expect(size >= 60)
        #expect(size >= preferred * 0.8)
    }

    @Test func test_key_size_when_width_is_limiting_then_uses_one_uniform_size_that_fits() {
        // Given
        let availableSize = CGSize(width: 265, height: 1000)

        // When
        let size = POSPINEntryViewHelper.lockScreenKeySize(fitting: availableSize, preferred: 90, metrics: .regular)
        let keypadSize = POSPINEntryViewHelper.lockScreenKeypadSize(keySize: size, metrics: .regular)

        // Then
        #expect(size == 83)
        #expect(keypadSize.width <= availableSize.width)
    }
}

private extension POSLockScreenLayoutTests {
    func makeLayout(_ viewport: CGSize, preferredKeySize: CGFloat = 90, titleHeight: CGFloat = 36,
                    isCompactHeight: Bool = false, metrics: POSMetrics = .regular) -> POSLockScreenLayout {
        POSLockScreenLayout(viewportSize: viewport, preferredKeySize: preferredKeySize, titleHeight: titleHeight,
                            illustrationHeight: 88, statusHeight: 48, footerHeight: 44, isCompactHeight: isCompactHeight, metrics: metrics)
    }
}
