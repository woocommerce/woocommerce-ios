import UIKit


/// UIAlertController Helpers
///
extension UIAlertController {
    typealias OpenSettingsAction = @MainActor @Sendable (@escaping @MainActor @Sendable (Bool) -> Void) -> Void

    /// Discard Changes Action Sheet
    ///
    static func presentDiscardChangesActionSheet(viewController: UIViewController,
                                              onDiscard: (() -> Void)?, onCancel: (() -> Void)? = nil) {
        let actionSheet = UIAlertController(title: nil, message: ActionSheetStrings.message, preferredStyle: .actionSheet)
        actionSheet.view.tintColor = .text

        actionSheet.addDestructiveActionWithTitle(ActionSheetStrings.discard) { _ in
            onDiscard?()
        }

        actionSheet.addCancelActionWithTitle(ActionSheetStrings.cancel) { _ in
            onCancel?()
        }

        actionSheet.centerActionSheet(in: viewController.view)

        viewController.present(actionSheet, animated: true)
    }

    /// Present a discard changes action sheet when the user navigates away from adding a product.
    static func presentDiscardNewProductActionSheet(viewController: UIViewController,
                                                    onSaveDraft: @escaping (() -> Void),
                                                    onDiscard: @escaping (() -> Void),
                                                    onCancel: (() -> Void)? = nil) {
        let actionSheet = UIAlertController(title: nil, message: ActionSheetStrings.message, preferredStyle: .actionSheet)
        actionSheet.view.tintColor = .text

        actionSheet.addDefaultActionWithTitle(ActionSheetStrings.saveAsDraft) { _ in
            onSaveDraft()
        }

        actionSheet.addDestructiveActionWithTitle(ActionSheetStrings.discard) { _ in
            onDiscard()
        }

        actionSheet.addCancelActionWithTitle(ActionSheetStrings.cancel) { _ in
            onCancel?()
        }

        actionSheet.centerActionSheet(in: viewController.view)

        viewController.present(actionSheet, animated: true)
    }

    /// Present an alert when the app does not have permission to use camera for barcode scanner.
    /// The alert has an action that links to device settings and a cancel action.
    static func presentBarcodeScannerNoCameraPermissionAlert(viewController: UIViewController,
                                                             onSettingsTapped: (() -> Void)? = nil,
                                                             onSettingsOpened: (() -> Void)? = nil,
                                                             onCancel: (() -> Void)? = nil,
                                                             openSettings: OpenSettingsAction? = nil) {
        presentAlertWithLinkToOpenSettings(viewController: viewController,
                                           title: BarcodeScannerNoCameraPermissionAlert.Localization.title,
                                           message: BarcodeScannerNoCameraPermissionAlert.Localization.message,
                                           onSettingsTapped: onSettingsTapped,
                                           onSettingsOpened: onSettingsOpened,
                                           onCancel: onCancel,
                                           openSettings: openSettings)
    }

    /// Present an alert with an action that links to device settings and cancel action.
    static func presentAlertWithLinkToOpenSettings(viewController: UIViewController,
                                                   title: String? = nil,
                                                   message: String? = nil,
                                                   onSettingsTapped: (() -> Void)? = nil,
                                                   onSettingsOpened: (() -> Void)? = nil,
                                                   onCancel: (() -> Void)? = nil,
                                                   openSettings: OpenSettingsAction? = nil) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.view.tintColor = .text

        let openSettingsAction = UIAlertAction(title: AlertWithLinkToOpenSettings.Localization.openSettings, style: .default) { _ in
            onSettingsTapped?()
            let openSettings = openSettings ?? AlertWithLinkToOpenSettings.openSettings
            openSettings { didOpenSettings in
                guard didOpenSettings else { return }
                onSettingsOpened?()
            }
        }
        alert.addAction(openSettingsAction)
        alert.preferredAction = openSettingsAction

        alert.addCancelActionWithTitle(AlertWithLinkToOpenSettings.Localization.cancel) { _ in
            onCancel?()
        }

        viewController.present(alert, animated: true)
    }

    static func presentExpiredWPComPlanAlert(from viewController: UIViewController,
                                             siteName: String,
                                             siteAddress: String,
                                             onDismiss: (() -> Void)? = nil) {
        let alertController = UIAlertController(title: ExpiredWPComPlanAlert.title,
                                                message: ExpiredWPComPlanAlert.message(siteName: siteName, siteAddress: siteAddress),
                                                preferredStyle: .alert)
        let action = UIAlertAction(title: ExpiredWPComPlanAlert.dismiss, style: .default) { _ in
            onDismiss?()
        }
        alertController.addAction(action)
        viewController.present(alertController, animated: true)
    }

    /// Unfinished App Password alert.
    ///
    static func presentUnfinishedApplicationPasswordAlert(from viewController: UIViewController, onExit: @escaping () -> Void) {
        let alertController = UIAlertController(title: UnfinishedApplicationPasswordAlert.title, message: nil, preferredStyle: .alert)
        let action = UIAlertAction(title: UnfinishedApplicationPasswordAlert.exit, style: .destructive) { _ in
            onExit()
        }
        alertController.addAction(action)
        alertController.addCancelActionWithTitle(ActionSheetStrings.cancel)
        viewController.present(alertController, animated: true)
    }

    /// Centers this action sheet's popover in `view` and keeps it centered across layout changes (e.g. rotation).
    ///
    /// A popover anchors to a fixed `sourceRect` captured at presentation time; when the source view's bounds
    /// change while the sheet is presented, that rect is stale and the sheet drifts off-center. The reposition
    /// delegate re-anchors to the view's current bounds whenever UIKit repositions the popover.
    func centerActionSheet(in view: UIView) {
        guard let popoverController = popoverPresentationController else {
            return
        }
        popoverController.sourceView = view
        popoverController.sourceRect = view.bounds
        popoverController.permittedArrowDirections = []
        popoverController.delegate = CenteredPopoverRepositioner.shared
    }
}

/// Re-centers a centered action sheet popover when UIKit repositions it (e.g. after rotation) by re-anchoring
/// to the source view's current bounds. `UIPopoverPresentationController` holds its delegate weakly, so the
/// delegate must be retained elsewhere; this stateless shared instance lives for the app's lifetime.
private final class CenteredPopoverRepositioner: NSObject, UIPopoverPresentationControllerDelegate {
    static let shared = CenteredPopoverRepositioner()

    func popoverPresentationController(_ popoverPresentationController: UIPopoverPresentationController,
                                       willRepositionPopoverTo rect: UnsafeMutablePointer<CGRect>,
                                       in view: AutoreleasingUnsafeMutablePointer<UIView>) {
        rect.pointee = view.pointee.bounds
    }
}

private enum ActionSheetStrings {
    static let message = NSLocalizedString("Are you sure you want to discard these changes?",
                                           comment: "Message title for Discard Changes Action Sheet")
    static let saveAsDraft = NSLocalizedString("Save as Draft",
                                               comment: "Button title to save a product as draft in Discard Changes Action Sheet")
    static let discard = NSLocalizedString("Discard changes",
                                          comment: "Button title Discard Changes in Discard Changes Action Sheet")
    static let cancel = NSLocalizedString("Cancel",
                                          comment: "Button title Cancel in Discard Changes Action Sheet")
}

private enum AlertWithLinkToOpenSettings {
    enum Localization {
        static let openSettings = NSLocalizedString("Open Settings",
                                                    comment: "Button title to open device settings in an alert")
        static let cancel = NSLocalizedString("Cancel",
                                              comment: "Button title to cancel opening device settings in an alert")
    }

    @MainActor
    static let openSettings: UIAlertController.OpenSettingsAction = { completion in
        guard let targetURL = URL(string: UIApplication.openSettingsURLString) else {
            completion(false)
            return
        }
        UIApplication.shared.open(targetURL, options: [:], completionHandler: completion)
    }
}

private enum BarcodeScannerNoCameraPermissionAlert {
    enum Localization {
        static let title =
        NSLocalizedString("Allow camera access",
                          comment: "Title of alert that links to settings for camera access.")
        static let message =
        NSLocalizedString("Camera access is required for barcode scanning. " +
                          "Please enable camera permissions in your device settings",
                          comment: "Message of alert that links to settings for camera access.")
    }
}

private enum ExpiredWPComPlanAlert {
    static let title = NSLocalizedString("Site plan expired", comment: "Title of the expired WPCom plan alert")
    static let message = NSLocalizedString(
        "We have paused your store. You can purchase another plan by logging in to WordPress.com on your browser.",
        comment: "Message on the expired WPCom plan alert"
    )
    static let messageWithStoreFormat = NSLocalizedString(
        "expiredWPComPlanAlert.messageWithStore",
        value: "We have paused your store %1$@ (%2$@). You can purchase another plan by logging in to WordPress.com on your browser.",
        comment: "Message on the expired WPCom plan alert. %1$@ is the store name. %2$@ is the store address, e.g. example.com."
    )

    static func message(siteName: String, siteAddress: String) -> String {
        guard !siteName.isEmpty, !siteAddress.isEmpty else {
            return message
        }
        return String.localizedStringWithFormat(messageWithStoreFormat, siteName, siteAddress)
    }
    static let dismiss = NSLocalizedString("OK", comment: "Button to dismiss expired WPCom plan alert")
}

private enum UnfinishedApplicationPasswordAlert {
    static let title = NSLocalizedString("It seems that you have not approved the app connection yet. Are you sure you want to exit?",
                                         comment: "Title for the unfinished application password alert")
    static let exit = NSLocalizedString("Exit Anyway", comment: "Button to exit the application password flow.")
}
