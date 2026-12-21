import GameController
import UIKit

/// Feeds the keyboard hint model from system notifications, which cover every text field in the app, POS included,
/// without changing any screen.
@MainActor
final class ExternalKeyboardHintEventObserver {
    private let model: ExternalKeyboardHintModel
    private let notificationCenter: NotificationCenter
    private let isExternalKeyboardConnected: () -> Bool
    private let now: () -> TimeInterval
    private let screenBounds: () -> CGRect
    private let bottomObstructionHeight: @MainActor (UIView) -> CGFloat
    // Read from the nonisolated deinit, which runs once nothing else can reach the observer; every other access is main-actor isolated.
    nonisolated(unsafe) private var observations: [NSObjectProtocol] = []

    init(model: ExternalKeyboardHintModel,
         notificationCenter: NotificationCenter = .default,
         isExternalKeyboardConnected: @escaping () -> Bool = { GCKeyboard.coalesced != nil },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         screenBounds: @escaping () -> CGRect,
         bottomObstructionHeight: @escaping @MainActor (UIView) -> CGFloat = ExternalKeyboardHintEventObserver.visibleTabBarHeight(for:)) {
        self.model = model
        self.notificationCenter = notificationCenter
        self.isExternalKeyboardConnected = isExternalKeyboardConnected
        self.now = now
        self.screenBounds = screenBounds
        self.bottomObstructionHeight = bottomObstructionHeight
    }

    func start() {
        guard observations.isEmpty else { return }
        model.externalKeyboardConnectionDidChange(isConnected: isExternalKeyboardConnected())
        observeKeyboardConnection()
        observeTextInputs()
        observeSoftwareKeyboard()
    }

    func stop() {
        observations.forEach { notificationCenter.removeObserver($0) }
        observations = []
    }

    deinit {
        observations.forEach { notificationCenter.removeObserver($0) }
    }

    /// How far the tab bar of the screen holding `view` reaches above the window's bottom safe area,
    /// or zero when that screen has no tab bar on show.
    static func visibleTabBarHeight(for view: UIView) -> CGFloat {
        guard let window = view.window,
              let tabBarController = view.owningViewController?.tabBarController,
              // Anything presented over the tab bar controller covers the tab bar too.
              tabBarController.presentedViewController == nil,
              !tabBarController.isTabBarHidden,
              !tabBarController.tabBar.isHidden,
              tabBarController.tabBar.window === window else {
            return 0
        }
        let tabBarFrame = tabBarController.tabBar.convert(tabBarController.tabBar.bounds, to: window)
        let safeAreaBottom = window.bounds.maxY - window.safeAreaInsets.bottom
        return max(0, safeAreaBottom - tabBarFrame.minY)
    }
}

private extension ExternalKeyboardHintEventObserver {
    func observeKeyboardConnection() {
        observe(.GCKeyboardDidConnect, value: { _ in () }) { observer, _ in
            observer.model.externalKeyboardConnectionDidChange(isConnected: true)
        }
        // iOS coalesces all keyboards into one, so check whether any are still connected.
        observe(.GCKeyboardDidDisconnect, value: { _ in () }) { observer, _ in
            observer.model.externalKeyboardConnectionDidChange(isConnected: observer.isExternalKeyboardConnected())
        }
    }

    func observeTextInputs() {
        for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
            observe(name, value: { notification -> (id: ObjectIdentifier, view: UIView?)? in
                guard let input = notification.object else { return nil }
                return (ObjectIdentifier(input as AnyObject), input as? UIView)
            }) { observer, input in
                guard let input else { return }
                let obstructionHeight = input.view.map(observer.bottomObstructionHeight) ?? 0
                observer.model.textInputDidBeginEditing(input.id, bottomObstructionHeight: obstructionHeight)
            }
        }
        for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
            observe(name, value: { $0.object.map { ObjectIdentifier($0 as AnyObject) } }) { observer, inputID in
                guard let inputID else { return }
                observer.model.textInputDidEndEditing(inputID)
            }
        }
        for name in [UITextField.textDidChangeNotification, UITextView.textDidChangeNotification] {
            observe(name, value: { _ in () }) { observer, _ in
                observer.model.textDidChange(at: observer.now())
            }
        }
    }

    func observeSoftwareKeyboard() {
        observe(UIResponder.keyboardWillChangeFrameNotification, value: { $0.keyboardFrameEnd }) { observer, frame in
            guard let frame else { return }
            observer.model.softwareKeyboardVisibilityDidChange(isVisible: observer.isSoftwareKeyboardVisible(frame: frame))
        }
        observe(UIResponder.keyboardWillHideNotification, value: { $0.keyboardFrameEnd }) { observer, frame in
            let isVisible = frame.map(observer.isSoftwareKeyboardVisible(frame:)) ?? false
            observer.model.softwareKeyboardVisibilityDidChange(isVisible: isVisible)
        }
    }

    /// Only a frame that clearly belongs to a hardware keyboard counts as hidden: full width, and either below the screen
    /// or a short bar on its bottom edge. Any other frame counts as visible, so a keyboard we can't read never gets the button.
    /// That covers a zero-size frame (iPad's floating keyboard), a frame narrower than the screen or away from its bottom
    /// (iPhone Duo's split keyboard, open in landscape), and a frame still in the old orientation's coordinates, which iOS
    /// posts during a rotation. In the last case the button stays away until the next keyboard notification.
    func isSoftwareKeyboardVisible(frame: CGRect) -> Bool {
        let bounds = screenBounds()
        let tolerance = Constants.frameTolerance
        guard abs(frame.width - bounds.width) <= tolerance else {
            return true
        }
        if frame.minY >= bounds.maxY - tolerance {
            return false
        }
        guard abs(frame.maxY - bounds.maxY) <= tolerance else {
            return true
        }
        return frame.intersection(bounds).height >= Constants.minimumSoftwareKeyboardHeight
    }

    func observe<Value: Sendable>(_ name: Notification.Name,
                                  value: @escaping @Sendable (Notification) -> Value,
                                  handler: @escaping @MainActor @Sendable (ExternalKeyboardHintEventObserver, Value) -> Void) {
        // UIKit and GameController post these on the main thread, and the main queue runs the block synchronously there.
        let observation = notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
            let eventValue = value(notification)
            MainActor.assumeIsolated {
                guard let self else { return }
                handler(self, eventValue)
            }
        }
        observations.append(observation)
    }

    enum Constants {
        /// Below the shortest software keyboard, an iPhone landscape keyboard of about 160 pt, and above the bars iOS shows
        /// with a hardware keyboard, such as the iOS 27 form bar. The iPhone Duo outer display's keyboard height isn't known yet.
        static let minimumSoftwareKeyboardHeight: CGFloat = 150
        /// Allows for rounding in reported keyboard frames.
        static let frameTolerance: CGFloat = 1
    }
}

private extension Notification {
    var keyboardFrameEnd: CGRect? {
        (userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
    }
}

private extension UIView {
    var owningViewController: UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let viewController = current as? UIViewController {
                return viewController
            }
            responder = current.next
        }
        return nil
    }
}
