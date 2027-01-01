import UIKit
import Yosemite

/// ProductFormViewController Helpers
///
extension ProductFormViewController {

    // MARK: - Alert

    /// Product Type Change alert
    ///
    func presentProductTypeChangeAlert(for productType: ProductType, completion: @escaping (Bool) -> ()) {
        let body: String
        switch productType {
        case .variable:
            body = Localization.Alert.productVariableTypeChangeMessage
        default:
            body = Localization.Alert.productTypeChangeMessage
        }

        let alertController = UIAlertController(title: Localization.Alert.productTypeChangeTitle,
                                                message: body,
                                                preferredStyle: .alert)
        let cancel = UIAlertAction(title: Localization.Alert.productTypeChangeCancelButton,
                                   style: .cancel) { _ in
                                       completion(false)
                                   }
        let confirm = UIAlertAction(title: Localization.Alert.productTypeChangeConfirmButton,
                                    style: .default) { _ in
                                        completion(true)
                                    }
        alertController.addAction(cancel)
        alertController.addAction(confirm)
        present(alertController, animated: true)
    }

    enum ProductSavedAlertType {
        case saved
        case draftSaved
        case published
        case copied

        var alertTitle: String {
            switch self {
            case .saved:
                return Localization.Alert.productSavedAlert
            case .draftSaved:
                return Localization.Alert.productDraftSavedAlert
            case .published:
                return Localization.Alert.productPublishedAlert
            case .copied:
                return Localization.Alert.productCopiedAlert
            }
        }
    }

    /// Product Confirmation Save alert
    ///
    func presentProductConfirmationSaveAlert(type: ProductSavedAlertType = .saved) {
        let contextNoticePresenter: NoticePresenter = {
            let noticePresenter = DefaultNoticePresenter()
            noticePresenter.presentingViewController = self
            return noticePresenter
        }()
        contextNoticePresenter.enqueue(notice: .init(title: type.alertTitle))
    }

    /// Product Confirmation Delete alert
    ///
    func presentProductConfirmationDeleteAlert(completion: @escaping (_ isConfirmed: Bool) -> ()) {
        let alertController = UIAlertController(title: Localization.Alert.productDeleteConfirmationTitle,
                                                message: Localization.Alert.productDeleteConfirmationMessage,
                                                preferredStyle: .alert)
        let cancel = UIAlertAction(title: Localization.Alert.productDeleteConfirmationCancelButton,
                                   style: .cancel) { _ in
                                       completion(false)
                                   }
        let confirm = UIAlertAction(title: Localization.Alert.productDeleteConfirmationConfirmButton,
                                    style: .default) { _ in
                                        completion(true)
                                    }
        alertController.addAction(cancel)
        alertController.addAction(confirm)
        present(alertController, animated: true)
    }

    /// Product duplication confirmation alert shown when the form has unsaved changes.
    func presentProductDuplicationConfirmationAlert(completion: @escaping (_ isConfirmed: Bool) -> Void) {
        let alertController = UIAlertController(title: Localization.Alert.productDuplicationConfirmationTitle,
                                                message: Localization.Alert.productDuplicationConfirmationMessage,
                                                preferredStyle: .alert)
        let cancel = UIAlertAction(title: Localization.Alert.productDuplicationConfirmationCancelButton,
                                   style: .cancel) { _ in
            completion(false)
        }
        let confirm = UIAlertAction(title: Localization.Alert.productDuplicationConfirmationConfirmButton,
                                    style: .destructive) { _ in
            completion(true)
        }
        alertController.addAction(cancel)
        alertController.addAction(confirm)
        present(alertController, animated: true)
    }

    /// Variation Deletion Confirmation alert
    ///
    func presentVariationConfirmationDeleteAlert(completion: @escaping (_ isConfirmed: Bool) -> ()) {
        let alertController = UIAlertController(title: Localization.Alert.variationDeleteConfirmationTitle,
                                                message: Localization.Alert.variationDeleteConfirmationMessage,
                                                preferredStyle: .alert)
        let cancel = UIAlertAction(title: Localization.Alert.variationDeleteConfirmationCancelButton,
                                   style: .cancel) { _ in
            completion(false)
        }
        let confirm = UIAlertAction(title: Localization.Alert.variationDeleteConfirmationConfirmButton,
                                    style: .default) { _ in
            completion(true)
        }
        alertController.addAction(cancel)
        alertController.addAction(confirm)
        present(alertController, animated: true)
    }

    // MARK: - Progress

    /// Progress view for save action.
    ///
    func showSavingProgress(_ messageType: SaveMessageType) {
        switch messageType {
        case .publish:
            displayInProgressView(title: Localization.ProgressView.productPublishingTitle, message: Localization.ProgressView.productPublishingMessage)
        case .save:
            displayInProgressView(title: Localization.ProgressView.productSavingTitle, message: Localization.ProgressView.productSavingMessage)
        case .saveVariation:
            displayInProgressView(title: Localization.ProgressView.productVariationTitle, message: Localization.ProgressView.productVariationMessage)
        case .duplicate:
            displayInProgressView(title: Localization.ProgressView.productDuplicatingTitle, message: Localization.ProgressView.productDuplicatingMessage)
        }
    }

    /// Progress view for product deletion
    ///
    func showProductDeletionProgress() {
        displayInProgressView(title: Localization.ProgressView.productDeletionTitle, message: Localization.ProgressView.productDeletionMessage)
    }

    /// Progress view for variation deletion
    ///
    func showVariationDeletionProgress() {
        displayInProgressView(title: Localization.ProgressView.variationDeletionTitle, message: Localization.ProgressView.variationDeletionMessage)
    }

    /// Dismisses the in-progress UI only when it is the presented modal, otherwise calls `completion` directly (WOOMOB-3923).
    /// When the dismissal is already in flight, `completion` runs once that dismissal finishes.
    ///
    func dismissInProgressViewIfNeeded(completion: (() -> Void)? = nil) {
        guard let navigationController, let presented = navigationController.presentedViewController as? InProgressViewController else {
            completion?()
            return
        }
        guard !presented.isBeingDismissed else {
            DDLogWarn("⚠️ In-progress view already being dismissed: deferring completion")
            if let coordinator = presented.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in completion?() }
            } else {
                completion?()
            }
            return
        }
        presented.dismiss(animated: true, completion: completion)
    }
}

private extension ProductFormViewController {
    func displayInProgressView(title: String, message: String) {
        let viewProperties = InProgressViewProperties(title: title, message: message)
        let inProgressViewController = InProgressViewController(viewProperties: viewProperties)
        inProgressViewController.modalPresentationStyle = .overFullScreen
        hideStoreAITooltip()

        // Guarded: presenting into another modal transition corrupts sheet state on iOS 26 (WOOMOB-3923).
        navigationController?.presentIfIdle(inProgressViewController)
    }
}

private enum Localization {
    enum Alert {
        // Product saved or updated
        static let productSavedAlert = NSLocalizedString("Product saved",
                                                         comment: "Title of the alert when a user is saving a product")
        static let productDraftSavedAlert = NSLocalizedString("Product draft saved",
                                                              comment: "Title of the alert when a user is saving a product draft")
        static let productPublishedAlert = NSLocalizedString("Product published",
                                                             comment: "Title of the alert when a user is publishing a product")
        static let productCopiedAlert = NSLocalizedString("Product copied", comment: "Title of the alert when a user has copied a product")

        // Product type change
        static let productTypeChangeTitle = NSLocalizedString("Are you sure you want to change the product type?",
                                                              comment: "Title of the alert when a user is changing the product type")
        static let productTypeChangeMessage = NSLocalizedString("Changing the product type will modify some of the product data",
                                                                comment: "Body of the alert when a user is changing the product type")
        static let productVariableTypeChangeMessage =
            NSLocalizedString("Changing the product type will modify some of the product data and delete all your attributes and variations",
                              comment: "Body of the alert when a user is changing the product type")

        static let productTypeChangeCancelButton =
            NSLocalizedString("Cancel", comment: "Cancel button on the alert when the user is cancelling the action on changing product type")
        static let productTypeChangeConfirmButton = NSLocalizedString("Yes, change",
                                                                      comment: "Confirmation button on the alert when the user is changing product type")

        // Product deletion
        static let productDeleteConfirmationTitle = NSLocalizedString("Remove product",
                                                                      comment: "Title of the alert when a user is moving a product to the trash")
        static let productDeleteConfirmationMessage = NSLocalizedString("Do you want to move this product to the Trash?",
                                                                        comment: "Body of the alert when a user is moving a product to the trash")
        static let productDeleteConfirmationCancelButton =
            NSLocalizedString("Cancel", comment: "Cancel button on the alert when the user is cancelling the action on moving a product to the trash")
        static let productDeleteConfirmationConfirmButton =
            NSLocalizedString("Move to Trash", comment: "Confirmation button on the alert when the user is moving a product to the trash")

        // Product duplication
        static let productDuplicationConfirmationTitle = NSLocalizedString(
            "productFormViewController.productDuplicationConfirmation.title",
            value: "Discard changes and duplicate?",
            comment: "Title of the confirmation alert shown before duplicating a product with unsaved changes."
        )
        static let productDuplicationConfirmationMessage = NSLocalizedString(
            "productFormViewController.productDuplicationConfirmation.message",
            value: "Your unsaved changes will be lost. The duplicate will use the last saved version.",
            comment: "Message explaining that product duplication uses the last saved version instead of unsaved changes."
        )
        static let productDuplicationConfirmationCancelButton = NSLocalizedString(
            "productFormViewController.productDuplicationConfirmation.cancel",
            value: "Cancel",
            comment: "Button that cancels product duplication and keeps unsaved changes."
        )
        static let productDuplicationConfirmationConfirmButton = NSLocalizedString(
            "productFormViewController.productDuplicationConfirmation.confirm",
            value: "Discard & duplicate",
            comment: "Destructive button that confirms duplication using the last saved product version."
        )

        // Variation deletion
        static let variationDeleteConfirmationTitle = NSLocalizedString("Remove variation",
                                                                        comment: "Title of the alert when a user is deleting a variation")
        static let variationDeleteConfirmationMessage = NSLocalizedString("Are you sure you want to remove this variation?",
                                                                          comment: "Body of the alert when a user is deleting a variation")
        static let variationDeleteConfirmationCancelButton =
            NSLocalizedString("Cancel", comment: "Cancel button on the alert when the user is cancelling the action on deleting a variation")
        static let variationDeleteConfirmationConfirmButton =
            NSLocalizedString("Remove", comment: "Confirmation button on the alert when the user is deleting a variation")
    }

    enum ProgressView {
        static let productPublishingTitle = NSLocalizedString("Publishing your product...",
                                                              comment: "Title of the in-progress UI while updating the Product remotely")
        static let productPublishingMessage = NSLocalizedString("Please wait while we publish this product to your store",
                                                                comment: "Message of the in-progress UI while updating the Product remotely")

        static let productSavingTitle = NSLocalizedString("Saving your product...",
                                                          comment: "Title of the in-progress UI while saving a Product as draft remotely")
        static let productSavingMessage = NSLocalizedString("Please wait while we save this product to your store",
                                                            comment: "Message of the in-progress UI while saving a Product as draft remotely")

        static let productDuplicatingTitle = NSLocalizedString("Duplicating your product...",
                                                               comment: "Title of the in-progress UI while duplicating a Product remotely")
        static let productDuplicatingMessage = NSLocalizedString("Please wait while we save a copy of this product to your store",
                                                                 comment: "Message of the in-progress UI while duplicating a Product as draft remotely")

        static let productDeletionTitle = NSLocalizedString("Placing your product in the trash...",
                                                            comment: "Title of the in-progress UI while deleting the Product remotely")
        static let productDeletionMessage = NSLocalizedString("Please wait while we update your store details",
                                                              comment: "Message of the in-progress UI while deleting the Product remotely")

        static let variationDeletionTitle = NSLocalizedString("Removing your variation...",
                                                              comment: "Title of the in-progress UI while deleting the Variation remotely")
        static let variationDeletionMessage = NSLocalizedString("Please wait while we update your store details",
                                                                comment: "Message of the in-progress UI while deleting the Variation remotely")
        static let productVariationTitle = NSLocalizedString("Saving your variation...",
                                                          comment: "Title of the in-progress UI while saving a Variation remotely")
        static let productVariationMessage = NSLocalizedString("Please wait while we save your latest changes",
                                                            comment: "Message of the in-progress UI while saving a Variation remotely")
    }
}
