import CoreGraphics
import Testing
@testable import PointOfSale

struct POSNoticeLayoutTests {
    private let iconSize = CGSize(width: 30, height: 30)
    private let dismissSize = CGSize(width: 32, height: 32)

    /// Text 20pt per line, wrapping at 100pt of text per line, like a 300pt title.
    private func textSize(_ width: CGFloat?) -> CGSize {
        guard let width else { return CGSize(width: 300, height: 20) }
        let lines = (300 / max(width, 1)).rounded(.up)
        return CGSize(width: width, height: lines * 20)
    }

    private func frames(width: CGFloat?, dismiss: Bool = true) -> POSNoticeLayout.Frames {
        POSNoticeLayout.frames(width: width,
                               iconSize: iconSize,
                               dismissSize: dismiss ? dismissSize : nil,
                               textSize: textSize,
                               stackedBelowWidth: 328,
                               iconInset: 8,
                               rowSpacing: 16,
                               rowColumnMinimumSpace: 8,
                               stackSpacing: 8)
    }

    @Test func test_frames_when_wider_than_threshold_then_places_icon_text_and_dismiss_in_a_row() {
        // Given
        let width: CGFloat = 568

        // When
        let result = frames(width: width)

        // Then
        #expect(!result.isStacked)
        // Icon column 46, then 16, then text, then 16 and the 32pt dismiss button.
        #expect(result.text == CGRect(x: 62, y: 13, width: 458, height: 20))
        #expect(result.icon == CGRect(x: 8, y: 8, width: 30, height: 30))
        #expect(result.dismiss == CGRect(x: 536, y: 0, width: 32, height: 32))
        #expect(result.size == CGSize(width: 568, height: 46))
    }

    @Test func test_frames_when_narrower_than_threshold_then_text_uses_full_width_below_icon_and_dismiss() {
        // Given
        let width: CGFloat = 248

        // When
        let result = frames(width: width)

        // Then
        #expect(result.isStacked)
        #expect(result.icon == CGRect(x: 0, y: 1, width: 30, height: 30))
        #expect(result.dismiss == CGRect(x: 216, y: 0, width: 32, height: 32))
        #expect(result.text == CGRect(x: 0, y: 40, width: 248, height: 40))
        #expect(result.size == CGSize(width: 248, height: 80))
    }

    @Test func test_frames_when_exactly_at_threshold_then_uses_a_row() {
        // Given
        let width: CGFloat = 328

        // When
        let result = frames(width: width)

        // Then
        #expect(!result.isStacked)
    }

    @Test func test_frames_when_no_width_proposed_then_uses_a_row_at_ideal_width() {
        // Given
        let width: CGFloat? = nil

        // When
        let result = frames(width: width)

        // Then
        #expect(!result.isStacked)
        #expect(result.size == CGSize(width: 46 + 16 + 300 + 16 + 32, height: 46))
    }

    @Test func test_frames_when_no_dismiss_button_then_text_reaches_trailing_edge() {
        // Given
        let hasDismissButton = false

        // When
        let result = frames(width: 568, dismiss: hasDismissButton)

        // Then
        #expect(result.dismiss == nil)
        #expect(result.text.maxX == 568)
    }
}
