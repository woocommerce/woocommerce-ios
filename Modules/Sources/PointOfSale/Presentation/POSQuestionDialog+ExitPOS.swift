import Foundation

extension POSQuestionDialog {
    static func exitPOS(exit: @escaping () -> Void, cancel: @escaping () -> Void) -> POSQuestionDialog {
        POSQuestionDialog(title: Localization.exitTitle,
                          message: Localization.exitBody,
                          primaryAction: .init(title: Localization.exitButton,
                                               accessibilityIdentifier: "pos-exit-confirm-button",
                                               action: exit),
                          cancelAction: .init(title: Localization.cancelButton,
                                              accessibilityIdentifier: "pos-exit-modal-cancel-button",
                                              action: cancel))
    }
}

private enum Localization {
    static let exitTitle = NSLocalizedString(
        "pos.exitPOSModal.exitTitle",
        value: "Exit Point of Sale mode?",
        comment: "Title of the exit Point of Sale modal alert"
    )
    static let exitBody = NSLocalizedString(
        "pos.exitPOSModal.exitBody",
        value: "Any orders in progress will be lost.",
        comment: "Body text of the exit Point of Sale modal alert"
    )
    static let exitButton = NSLocalizedString(
        "pos.exitPOSModal.exitButtom",
        value: "Exit",
        comment: "Button text of the exit Point of Sale modal alert"
    )
    static let cancelButton = NSLocalizedString(
        "pos.exitPOSModal.cancelButton",
        value: "Cancel",
        comment: "Button that closes the exit Point of Sale modal alert and stays in Point of Sale."
    )
}
