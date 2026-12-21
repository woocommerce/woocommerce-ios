import SwiftUI
import UIKit

/// Shows the keyboard hint above the app's screens, POS included, and only takes touches on the visible button.
///
/// A view in the app's window rather than a window of its own: UIKit asks every visible window about the status bar
/// and allowed orientations, so a second window rotates portrait-only screens and hides the status bar.
final class ExternalKeyboardHintOverlayView: UIView {
    private let model: ExternalKeyboardHintModel
    /// Reported by SwiftUI, because the hosting view, not the button, is what UIKit hit tests.
    private var buttonFrame: CGRect = .zero
    private lazy var hostingController = UIHostingController(rootView: ExternalKeyboardHintView(model: model) { [weak self] frame in
        self?.buttonFrame = frame
    })

    init(model: ExternalKeyboardHintModel) {
        self.model = model
        super.init(frame: .zero)
        backgroundColor = .clear
        hostingController.view.backgroundColor = .clear
        hostingController.view.frame = bounds
        hostingController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(hostingController.view)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard model.isButtonVisible, buttonFrame.contains(convert(point, to: nil)) else {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}
