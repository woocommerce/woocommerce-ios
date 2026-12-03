import Foundation
import UIKit
import Yosemite

/// Controls navigation for the issue refund feedback flow. Meant to be presented modally.
///
final class IssueRefundCoordinatingController: WooNavigationController {

    /// Order to be refunded.
    ///
    private let order: Order

    /// Previous refunds made to order.
    ///
    private let refunds: [Refund]

    /// Used to display a success notice after the flow has finished.
    ///
    private let systemNoticePresenter: NoticePresenter

    /// Called when the refund flow is dismissed (whether refund was completed or cancelled).
    ///
    var onDismissCallback: (() -> Void)?

    init(order: Order, refunds: [Refund], systemNoticePresenter: NoticePresenter = ServiceLocator.noticePresenter) {
        self.order = order
        self.refunds = refunds
        self.systemNoticePresenter = systemNoticePresenter
        super.init(nibName: nil, bundle: nil)
        startRefundNavigation()

        // Set presentation delegate to define custom behaviour to the user's dismiss action.
        presentationController?.delegate = self
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: Navigation
private extension IssueRefundCoordinatingController {

    /// Starts navigation with `IssueRefundViewController` as the root view controller.
    ///
    func startRefundNavigation() {
        let issueRefundViewController = IssueRefundViewController(order: order, refunds: refunds)

        // Select quantity action
        issueRefundViewController.onSelectQuantityAction = { [weak self, weak issueRefundViewController] command in
            self?.navigateToItemQuantitySelection(using: command) { selectedQuantity in
                issueRefundViewController?.updateRefundQuantity(quantity: selectedQuantity, forItemWithID: command.itemID)
            }
        }

        // Next action
        issueRefundViewController.onNextAction = { [weak self] viewModel in
            self?.navigateToRefundConfirmation(with: viewModel)
        }

        setViewControllers([issueRefundViewController], animated: false)
    }

    /// Navigates to `ListSelectorViewController` with the provided command.
    /// - Parameter onCompletion: Closure to be invoked  with the "selected quantity" value.
    ///
    func navigateToItemQuantitySelection(using command: RefundItemQuantityListSelectorCommand, onCompletion: @escaping (Int) -> Void) {
        let selectorViewController = ListSelectorViewController(command: command, tableViewStyle: .plain) { selectedQuantity in
            guard let selectedQuantity else {
                return
            }
            onCompletion(selectedQuantity)
        }
        show(selectorViewController, sender: nil)
    }

    /// Navigates to `RefundConfirmationViewController` with the provided view model.
    ///
    func navigateToRefundConfirmation(with viewModel: RefundConfirmationViewModel) {
        let refundConfirmationViewController = RefundConfirmationViewController(viewModel: viewModel)

        // Confirmation & submission action
        refundConfirmationViewController.onRefundButtonAction = { [weak self, weak refundConfirmationViewController] in
            self?.presentRefundConfirmationAlert(for: viewModel) { didConfirm in
                if didConfirm {
                    refundConfirmationViewController?.submitRefund()
                }
            }
        }

        // Issuing refund action
        refundConfirmationViewController.onRefundCreationAction = { [weak self] in
            self?.presentProgressViewController(recordsRefundOnly: viewModel.recordsRefundOnly)
        }

        // Issued refund action
        refundConfirmationViewController.onRefundCompletion = { [weak self] error in
            if error == nil {
                let message = viewModel.recordsRefundOnly ? Localization.recordOnlySuccess : Localization.refundSuccess
                self?.dismissIssueRefundFlow(successNoticeTitle: message)
            } else {
                self?.dismissProgressViewController()
            }
        }

        show(refundConfirmationViewController, sender: nil)
    }

    /// Displays a confirmation alert before issuing a refund.
    /// - Parameter onCompletion: Closure to be invoked with the user selection. `True` continue with the refund. `False` don't issue the refund.
    ///
    func presentRefundConfirmationAlert(for viewModel: RefundConfirmationViewModel, onCompletion: @escaping (Bool) -> Void) {
        let recordsRefundOnly = viewModel.recordsRefundOnly
        let title = recordsRefundOnly
            ? Localization.recordOnlyTitle(amount: viewModel.refundAmount)
            : "\(viewModel.refundActionTitle) \(viewModel.refundAmount)"
        let message = recordsRefundOnly ? Localization.recordOnlyConfirmation : Localization.confirmationBody
        let actionSheet = UIAlertController(title: title,
                                            message: message,
                                            preferredStyle: .alert)
        actionSheet.view.tintColor = .text
        actionSheet.addCancelActionWithTitle(Localization.cancel) { _ in
            onCompletion(false)
        }

        actionSheet.addDefaultActionWithTitle(viewModel.refundActionTitle) { _ in
            onCompletion(true)
        }

        present(actionSheet, animated: true)
    }

    /// Displays a confirmation alert before dismissing the flow by a drag gesture.
    ///
    func presentDismissConfirmationAlert() {
        UIAlertController.presentDiscardChangesActionSheet(viewController: self) { [weak self] in
            self?.dismissIssueRefundFlow()
        }
    }

    /// Shows a progress view while the refund is being created.
    ///
    func presentProgressViewController(recordsRefundOnly: Bool) {
        let title = recordsRefundOnly ? Localization.recordingRefund : Localization.issuingRefund
        let viewProperties = InProgressViewProperties(title: title, message: "")
        let inProgressViewController = InProgressViewController(viewProperties: viewProperties)

        present(inProgressViewController, animated: true)
    }

    /// Dismisses the progress view. Assumes it is the latest presented view controller.
    ///
    func dismissProgressViewController() {
        dismiss(animated: true)
    }

    /// Dismisses the whole `IssueRefund` flow and presents a success notice if required.
    ///
    func dismissIssueRefundFlow(successNoticeTitle: String? = nil) {
        presentingViewController?.dismiss(animated: true) { [weak self] in
            if let successNoticeTitle {
                self?.systemNoticePresenter.enqueue(notice: .init(title: successNoticeTitle))
            }
            self?.onDismissCallback?()
        }
    }
}

// MARK: Modal Presentation delegate

/// Conform to this protocol to allow custom behaviour on when to allow an interactive dismiss gesture.
///
protocol IssueRefundInteractiveDismissDelegate: AnyObject {
    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool
}

extension IssueRefundCoordinatingController: UIAdaptivePresentationControllerDelegate {
    /// Asks the top view controller if it can be dismissed by an interactive gesture.
    ///
    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        guard let delegate = topViewController as? IssueRefundInteractiveDismissDelegate else {
            return true
        }
        return delegate.presentationControllerShouldDismiss(presentationController)
    }

    /// Present a dismiss flow confirmation alert when the user tried to dismiss the flow while having un-committed changes.
    ///
    func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        presentDismissConfirmationAlert()
    }
}

// MARK: Constants
private extension IssueRefundCoordinatingController {
    enum Localization {
        static let cancel = NSLocalizedString("Cancel", comment: "The title of the button to cancel issuing a refund.")
        static let issuingRefund = NSLocalizedString("Issuing Refund...", comment: "Text of the screen that is displayed while the refund is being created.")
        static let refundSuccess = NSLocalizedString("🎉 Products successfully refunded",
                                                     comment: "Text of the notice that is displayed after the refund is created.")
        static let confirmationBody = NSLocalizedString("Are you sure you want to issue a refund? This can't be undone.",
                                                        comment: "The text on the confirmation alert before issuing a refund.")
        static let recordingRefund = NSLocalizedString(
            "orderDetails.refundConfirmation.recordingRefund",
            value: "Recording refund…",
            comment: "Progress title while the app records a refund without returning money."
        )
        static let recordOnlyConfirmation = NSLocalizedString(
            "orderDetails.refundConfirmation.recordOnlyAlert",
            value: "No money will be sent. A full refund can change the order status. This can't be undone.",
            comment: "Confirmation alert for a refund that the app will record without returning money."
        )
        static let recordOnlySuccess = NSLocalizedString("orderDetails.refundConfirmation.recordOnlySuccess",
                                                         value: "Refund recorded",
                                                         comment: "Success notice after the app records a refund without returning money.")

        static func recordOnlyTitle(amount: String) -> String {
            let format = NSLocalizedString("orderDetails.refundConfirmation.recordOnlyTitle",
                                           value: "Record refund of %1$@",
                                           comment: "Record-only refund alert title. The placeholder is the formatted total.")
            return String(format: format, amount)
        }
    }
}
