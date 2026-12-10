import Testing
import UIKit
@testable import WooCommerce

@MainActor
struct ExternalKeyboardHintOverlayViewTests {
    /// Retained for the whole test so SwiftUI lays out the button and reports its frame.
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    private let model = ExternalKeyboardHintModel(analytics: WooAnalytics(analyticsProvider: MockAnalyticsProvider()))
    private let overlay: ExternalKeyboardHintOverlayView
    /// The centre of the 48 pt button, 16 pt in from the bottom trailing corner of a window with no safe area insets.
    private let buttonCenter = CGPoint(x: 393 - 16 - 24, y: 852 - 16 - 24)

    init() {
        overlay = ExternalKeyboardHintOverlayView(model: model)
        overlay.frame = window.bounds
        window.addSubview(overlay)
        window.isHidden = false
    }

    @Test func test_hitTest_when_button_is_visible_and_touched_then_takes_the_touch() {
        // Given
        showButton()

        // When
        let view = overlay.hitTest(buttonCenter, with: nil)

        // Then
        #expect(view != nil)
    }

    @Test func test_hitTest_when_button_is_visible_and_touch_is_elsewhere_then_passes_it_through() {
        // Given
        showButton()

        // When
        let view = overlay.hitTest(CGPoint(x: 200, y: 400), with: nil)

        // Then
        #expect(view == nil)
    }

    @Test func test_hitTest_when_button_is_hidden_then_passes_touches_through() {
        // Given
        showButton()
        model.textInputDidEndEditing(ObjectIdentifier(self.window))
        layOut()

        // When
        let view = overlay.hitTest(buttonCenter, with: nil)

        // Then
        #expect(view == nil)
    }
}

private extension ExternalKeyboardHintOverlayViewTests {
    func showButton() {
        model.externalKeyboardConnectionDidChange(isConnected: true)
        model.textInputDidBeginEditing(ObjectIdentifier(window))
        layOut()
    }

    func layOut() {
        window.layoutIfNeeded()
        overlay.layoutIfNeeded()
    }
}
