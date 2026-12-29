import Combine
import SwiftUI
import UIKit

/// Observes the POS window so activity in sheets and shared forms counts too.
struct POSAutoLockWindowAttacher: UIViewRepresentable {
    let controller: POSAutoLockActivityController?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WindowFinderView {
        let view = WindowFinderView()
        view.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        view.onWindowChanged = { [weak coordinator] window in
            coordinator?.sync(window: window)
        }
        return view
    }

    func updateUIView(_ uiView: WindowFinderView, context: Context) {
        context.coordinator.controller = controller
        context.coordinator.sync(window: uiView.window)
    }

    static func dismantleUIView(_ uiView: WindowFinderView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator {
        var controller: POSAutoLockActivityController?
        private let activationState: @MainActor (UIWindow) -> UIScene.ActivationState?
        private weak var attachedWindow: UIWindow?
        private var recognizer: POSActivityGestureRecognizer?
        private var textChanges: AnyCancellable?

        init(activationState: @escaping @MainActor (UIWindow) -> UIScene.ActivationState? = { $0.windowScene?.activationState }) {
            self.activationState = activationState
        }

        func sync(window: UIWindow?) {
            guard let window, controller != nil else {
                detach()
                return
            }
            guard attachedWindow !== window else { return }
            detach()
            let new = POSActivityGestureRecognizer { [weak self] in
                self?.controller?.noteActivityThrottled()
            }
            window.addGestureRecognizer(new)
            attachedWindow = window
            recognizer = new

            // Keyboard touches can occur outside the app window. UIKit reports user edits
            // from either keyboard without counting assignments to the field's text.
            let center = NotificationCenter.default
            textChanges = center.publisher(for: UITextField.textDidChangeNotification)
                .merge(with: center.publisher(for: UITextView.textDidChangeNotification))
                .sink { [weak self] notification in
                    guard let self, let attachedWindow, activationState(attachedWindow) == .foregroundActive,
                          let input = notification.object as? UIView,
                          input.window === attachedWindow, input.isFirstResponder else {
                        return
                    }
                    // Even the last edit in a rapid burst gets the full interval.
                    controller?.noteActivity()
                }
        }

        func detach() {
            textChanges = nil
            if let window = attachedWindow, let recognizer {
                window.removeGestureRecognizer(recognizer)
            }
            attachedWindow = nil
            recognizer = nil
        }
    }
}

/// UIView whose only job is to surface its UIWindow up to SwiftUI via `didMoveToWindow`.
final class WindowFinderView: UIView {
    var onWindowChanged: ((UIWindow?) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChanged?(window)
    }
}

/// UIGestureRecognizer that observes every touch on the window without competing for it.
/// Fires `onActivity` on touchesBegan and immediately fails so other recognizers proceed
/// normally.
final class POSActivityGestureRecognizer: UIGestureRecognizer {
    private let onActivity: () -> Void

    init(onActivity: @escaping () -> Void) {
        self.onActivity = onActivity
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        onActivity()
        state = .failed
    }
}
