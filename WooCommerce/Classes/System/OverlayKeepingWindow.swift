import UIKit

/// The app's window, which keeps an overlay view above the screens, sheets and alerts UIKit adds to it.
final class OverlayKeepingWindow: UIWindow {
    var overlayView: UIView? {
        didSet {
            oldValue?.removeFromSuperview()
            guard let overlayView else { return }
            overlayView.frame = bounds
            overlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(overlayView)
        }
    }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        // Presenting a screen adds a container view to the window above everything else, the overlay included.
        if let overlayView, subview !== overlayView {
            bringSubviewToFront(overlayView)
        }
    }
}
