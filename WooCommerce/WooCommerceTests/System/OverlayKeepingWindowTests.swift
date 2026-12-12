import Testing
import UIKit
@testable import WooCommerce

@MainActor
struct OverlayKeepingWindowTests {
    private let window = OverlayKeepingWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    private let overlay = UIView()

    @Test func test_addSubview_when_overlay_is_set_then_keeps_overlay_on_top() {
        // Given
        window.overlayView = overlay

        // When
        window.addSubview(UIView())

        // Then
        #expect(window.subviews.last === overlay)
    }

    @Test func test_overlayView_when_replaced_then_removes_the_previous_overlay() {
        // Given
        window.overlayView = overlay
        let newOverlay = UIView()

        // When
        window.overlayView = newOverlay

        // Then
        #expect(overlay.superview == nil)
        #expect(newOverlay.superview === window)
    }

    @Test func test_overlayView_when_set_then_fills_the_window() {
        // When
        window.overlayView = overlay

        // Then
        #expect(overlay.frame == window.bounds)
    }
}
