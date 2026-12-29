import Combine
import Photos
import UIKit
import Yosemite
import protocol Experiments.FeatureFlagService
import protocol WooFoundation.Analytics

/// Displays Product images with edit functionality.
///
final class ProductImagesViewController: UIViewController {
    typealias Completion = (_ images: [ProductImage], _ hasChangedData: Bool) -> Void

    @IBOutlet private weak var addButton: UIButton!
    @IBOutlet private weak var addButtonBottomBorderView: UIView!
    @IBOutlet private weak var imagesContainerView: UIView!
    @IBOutlet private weak var helperContainerView: UIView!
    @IBOutlet private weak var helperLabel: UILabel!

    private let siteID: Int64
    private let productID: Int64
    private let product: ProductFormDataModel

    private let productImageActionHandler: ProductImageActionHandler
    private let productUIImageLoader: ProductUIImageLoader
    private let featureFlagService: FeatureFlagService
    private let analytics: Analytics

    private let originalProductImages: [ProductImage]
    private var productImageStatuses: [ProductImageStatus] = []
    private var productImages: [ProductImage] {
        return productImageStatuses.compactMap { status in
            switch status {
            case .remote(let productImage, _, _):
                return productImage
            default:
                return nil
            }
        }
    }
    private var productImageStatusesObservationToken: AnyCancellable?
    private var initialProductImageStatusesObservationToken: AnyCancellable?
    private var hasCheckedInitialProductImageStatuses: Bool = false

    private var allowsMultipleImages: Bool {
        product.allowsMultipleImages()
    }

    // Child view controller.
    private lazy var imagesViewController: ProductImagesCollectionViewController = {
        let isDeletionEnabled = product.isImageDeletionEnabled()
        let viewController = ProductImagesCollectionViewController(
            imageStatuses: productImageStatuses,
            isDeletionEnabled: isDeletionEnabled,
            productUIImageLoader: productUIImageLoader,
            onFailedUploadSelected: { [weak self] asset, error in
                self?.displayImageUploadErrorAlert(error: error, for: asset)
            },
            onDeletion: { [weak self] productImage in
                self?.onDeletion(productImage: productImage)
            },
            onEditing: imageEditorHandler,
            onReordering: { [weak self] productImageStatuses in
                self?.handleProductImageStatusesReordering(productImageStatuses)
            })
        return viewController
    }()

    private lazy var mediaPickingCoordinator: MediaPickingCoordinator = {
        return MediaPickingCoordinator(siteID: siteID,
                                       imagesOnly: true,
                                       allowsMultipleSelections: allowsMultipleImages,
                                       flow: .productForm,
                                       onCameraCaptureCompletion: { [weak self] asset, error in
                                        self?.onCameraCaptureCompletion(asset: asset, error: error)
            }, onDeviceMediaLibraryPickerCompletion: { [weak self] assets in
                self?.onDeviceMediaLibraryPickerCompletion(assets: assets)
            }, onWPMediaPickerCompletion: { [weak self] mediaItems in
                self?.onWPMediaPickerCompletion(mediaItems: mediaItems)
        })
    }()

    private var hasDeletedAnyImages: Bool = false
    private var hasMovedAnyImages: Bool = false

    private let onCompletion: Completion

    init(product: ProductFormDataModel,
         productImageActionHandler: ProductImageActionHandler,
         productUIImageLoader: ProductUIImageLoader,
         featureFlagService: FeatureFlagService = ServiceLocator.featureFlagService,
         analytics: Analytics = ServiceLocator.analytics,
         completion: @escaping Completion) {
        self.product = product
        self.siteID = product.siteID
        self.productID = product.productID
        self.productImageActionHandler = productImageActionHandler
        self.productUIImageLoader = productUIImageLoader
        self.featureFlagService = featureFlagService
        self.analytics = analytics
        self.originalProductImages = product.images
        self.onCompletion = completion
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        configureMainView()
        configureNavigation()
        configureAddButton()
        configureAddButtonBottomBorderView()
        configureHelperViews()
        configureImagesContainerView()
        configureProductImagesObservation()
        handleSwipeBackGesture()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        if hasCheckedInitialProductImageStatuses == false {
            initialProductImageStatusesObservationToken = productImageActionHandler.addUpdateObserver(self) { [weak self] productImageStatuses in
                guard let self else {
                    return
                }

                if productImageStatuses.isEmpty {
                    self.addTapped()
                }

                self.hasCheckedInitialProductImageStatuses = true
                self.initialProductImageStatusesObservationToken = nil
            }
        }
    }
}

// MARK: - UI configurations
//
private extension ProductImagesViewController {
    func configureMainView() {
        view.backgroundColor = .basicBackground
    }

    func configureNavigation() {
        title = NSLocalizedString("Photos", comment: "Product images (Product images page title)")

        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(doneButtonTapped))
    }

    func configureAddButton() {
        updateAddButtonTitle(numberOfImages: product.images.count)
        addButton.addTarget(self, action: #selector(addTapped), for: .touchUpInside)
        addButton.applySecondaryButtonStyle()
    }

    func configureAddButtonBottomBorderView() {
        addButtonBottomBorderView.backgroundColor = .systemColor(.separator)
    }

    func configureHelperViews() {
        helperLabel.applySecondaryFootnoteStyle()
        updateHelperViews()
    }

    var shouldShowHelperViews: Bool {
        return getAppropiateHelpText() != nil
    }

    /// Returns the appropiate localizable help text or `nil` when
    /// there is no help text to show.
    ///
    func getAppropiateHelpText() -> String? {
        if productImageStatuses.containsMoreThanOne {
            return Localization.dragAndDropHelperText
        } else if !allowsMultipleImages && product.productType == .variable {
            return Localization.variableProductHelperText
        }

        return nil
    }

    func configureImagesContainerView() {
        imagesContainerView.backgroundColor = .basicBackground

        addChild(imagesViewController)
        imagesContainerView.addSubview(imagesViewController.view)
        imagesViewController.didMove(toParent: self)

        imagesViewController.view.translatesAutoresizingMaskIntoConstraints = false
        imagesContainerView.pinSubviewToSafeArea(imagesViewController.view)
    }

    func configureProductImagesObservation() {
        productImageStatusesObservationToken = productImageActionHandler.addUpdateObserver(self) { [weak self] productImageStatuses in
            guard let self else {
                return
            }

            self.productImageStatuses = productImageStatuses

            self.updateHelperViews()
            self.updateAddButtonTitle(numberOfImages: productImageStatuses.count)

            self.imagesViewController.updateProductImageStatuses(productImageStatuses)
        }
    }
}

// MARK: - Updates
//
private extension ProductImagesViewController {
    func updateAddButtonTitle(numberOfImages: Int) {
        let title: String
        if allowsMultipleImages {
            title = Localization.addPhotos
        } else {
            title = numberOfImages == 0 ? Localization.addPhoto: Localization.replacePhoto
        }
        addButton.setTitle(title, for: .normal)
    }

    /// Shows/Hides the helper container view and update the helper label
    /// with the appropiate localizable text.
    ///
    func updateHelperViews() {
        helperContainerView.isHidden = !shouldShowHelperViews
        helperLabel.text = getAppropiateHelpText()
    }
}

// MARK: - Actions
//
private extension ProductImagesViewController {

    @objc func addTapped() {
        analytics.track(.productImageSettingsAddImagesButtonTapped)
        showOptionsMenu()
    }

    @objc func doneButtonTapped() {
        commitAndDismiss(hasOutstandingChanges())
    }

    func deleteExistingImageIfOnlyOneImageIsAllowed() {
        if allowsMultipleImages == false, let currentImage = product.images.first {
            productImageActionHandler.deleteProductImage(currentImage)
        }
    }

    func commitAndDismiss(_ hasChangedData: Bool) {
        onCompletion(productImages, hasChangedData)
    }

    func showOptionsMenu() {
        let pickingContext = MediaPickingContext(origin: self, view: addButton)
        mediaPickingCoordinator.present(context: pickingContext)
    }

    func onDeletion(productImage: ProductImage) {
        hasDeletedAnyImages = true
        productImageActionHandler.deleteProductImage(productImage)
    }

    func handleProductImageStatusesReordering(_ reorderedProductImageStatuses: [ProductImageStatus]) {
        hasMovedAnyImages = true
        productImageActionHandler.updateProductImageStatusesAfterReordering(reorderedProductImageStatuses)
    }

    func displayImageUploadErrorAlert(error: Error, for asset: ProductImageAssetType) {
        let alert = UIAlertController(title: Localization.ImageUploadError.title,
                                      message: error.localizedDescription,
                                      preferredStyle: .alert)
        let discard = UIAlertAction(title: Localization.ImageUploadError.discard, style: .destructive, handler: { [weak self] _ in
            self?.productImageActionHandler.discardUpload(asset: asset)
        })
        alert.addAction(discard)

        let retry = UIAlertAction(title: Localization.ImageUploadError.retry, style: .default, handler: { [weak self] _ in
            self?.analytics.track(.productImageUploadRetryButtonTapped)
            self?.productImageActionHandler.retryUpload(asset: asset)
        })
        alert.addAction(retry)

        present(alert, animated: true, completion: nil)
    }
}

// MARK: - Navigation actions handling
//
extension ProductImagesViewController {
    override func shouldPopOnBackButton() -> Bool {
        guard hasOutstandingChanges() == false else {
            presentDiscardChangesActionSheet()
            return false
        }
        return true
    }

    override func shouldPopOnSwipeBack() -> Bool {
        return shouldPopOnBackButton()
    }

    private func presentDiscardChangesActionSheet() {
        UIAlertController.presentDiscardChangesActionSheet(viewController: self, onDiscard: { [weak self] in
            self?.resetProductImages()
            self?.navigationController?.popViewController(animated: true)
        })
    }

    private func resetProductImages() {
        productImageActionHandler.resetProductImages(to: product)
    }

    private func hasOutstandingChanges() -> Bool {
        return hasDeletedAnyImages || hasMovedAnyImages
    }
}

// MARK: - Image upload to WP Media Library and Product
//
private extension ProductImagesViewController {
    func uploadMediaAssetToSiteMediaLibrary(asset: PHAsset) {
        productImageActionHandler.uploadMediaAssetToSiteMediaLibrary(asset: .phAsset(asset: asset))
    }
}

// MARK: - Action handling for camera capture
//
private extension ProductImagesViewController {
    func onCameraCaptureCompletion(asset: PHAsset?, error: Error?) {
        guard let asset else {
            displayErrorAlert(error: error)
            return
        }
        deleteExistingImageIfOnlyOneImageIsAllowed()
        uploadMediaAssetToSiteMediaLibrary(asset: asset)
        commitAndDismiss(true)
    }
}

// MARK: Action handling for device media library picker
//
private extension ProductImagesViewController {
    func onDeviceMediaLibraryPickerCompletion(assets: [PHAsset]) {
        guard assets.isNotEmpty else {
            return
        }

        deleteExistingImageIfOnlyOneImageIsAllowed()
        assets.forEach { asset in
            uploadMediaAssetToSiteMediaLibrary(asset: asset)
        }
        commitAndDismiss(true)
    }
}

// MARK: - Action handling for WordPress Media Library
//
private extension ProductImagesViewController {
    func onWPMediaPickerCompletion(mediaItems: [Media]) {
        guard mediaItems.isNotEmpty else {
            return
        }

        deleteExistingImageIfOnlyOneImageIsAllowed()
        productImageActionHandler.addSiteMediaLibraryImagesToProduct(mediaItems: mediaItems)
        commitAndDismiss(true)
    }
}

// MARK: - Image editor
//
private extension ProductImagesViewController {
    var imageEditorHandler: ProductImagesGalleryViewController.Editing? {
        guard featureFlagService.isFeatureFlagEnabled(.productImageEditor) else {
            return nil
        }
        return { [weak self] productImage in
            self?.showImageEditor(for: productImage)
        }
    }

    func showImageEditor(for productImage: ProductImage) {
        analytics.track(.productImageRemoveBackgroundButtonTapped)

        let viewModel = ProductImageEditorViewModel(productImage: productImage,
                                                    replacesExistingImage: allowsMultipleImages == false,
                                                    imageLoader: productUIImageLoader,
                                                    analytics: analytics) { [weak self] outcome in
            self?.onImageEditorCompletion(outcome, for: productImage)
        }
        let imageEditorViewController = ProductImageEditorHostingController(viewModel: viewModel)
        let navigationController = WooNavigationController(rootViewController: imageEditorViewController)
        // Full screen gives the image the most room, which a sheet on iPad does not. It also cannot be swiped away,
        // so leaving goes through Cancel, which asks for confirmation before a result is discarded.
        navigationController.modalPresentationStyle = .fullScreen
        present(navigationController, animated: true)
    }

    func onImageEditorCompletion(_ outcome: ProductImageEditorViewModel.Outcome, for productImage: ProductImage) {
        switch outcome {
        case .saved(let image):
            // The product form pops a single screen when the images are committed, so the image viewer has to go first.
            navigationController?.popToViewController(self, animated: false)
            dismiss(animated: true) { [weak self] in
                self?.uploadEditedImage(image, from: productImage)
            }
        case .discarded:
            dismiss(animated: true)
        case .failed(let message):
            dismiss(animated: true) {
                ServiceLocator.noticePresenter.enqueue(notice: Notice(title: message, feedbackType: .error))
            }
        }
    }

    func uploadEditedImage(_ image: UIImage, from productImage: ProductImage) {
        deleteExistingImageIfOnlyOneImageIsAllowed()
        // The filename makes each upload a distinct asset, as two results from the same image are otherwise equal.
        let filename = "edited-" + UUID().uuidString.prefix(8).lowercased() + ".jpg"
        let asset = ProductImageAssetType.uiImage(image: image, filename: filename, altText: productImage.alt)
        productImageActionHandler.uploadMediaAssetToSiteMediaLibrary(asset: asset, position: .last)
        commitAndDismiss(true)
    }
}

// MARK: Error handling
//
private extension ProductImagesViewController {
    func displayErrorAlert(error: Error?) {
        let title = NSLocalizedString("Cannot upload image", comment: "Title of the alert when there is an error uploading image(s)")
        let alertController = UIAlertController(title: title,
                                                message: error?.localizedDescription,
                                                preferredStyle: .alert)
        let cancel = UIAlertAction(title: NSLocalizedString("OK",
                                                            comment: "Dismiss button on the alert when there is an error uploading image(s)"),
                                   style: .cancel,
                                   handler: nil)
        alertController.addAction(cancel)
        present(alertController, animated: true)
    }
}

private extension ProductImagesViewController {
    enum Localization {
        static let addPhotos = NSLocalizedString("Add Photos", comment: "Action to add photos on the Product images screen")
        static let addPhoto = NSLocalizedString("Add Photo", comment: "Action to add one photo on the Product images screen")
        static let replacePhoto = NSLocalizedString("Replace Photo", comment: "Action to replace one photo on the Product images screen")
        static let variableProductHelperText = NSLocalizedString("Only one photo can be displayed by variation",
                                                                 comment: "Helper text above photo list in Product images screen")
        static let dragAndDropHelperText = NSLocalizedString(
            "productImagesViewController.dragAndDropHelperText",
            value: "Drag and drop to re-order photos. The first photo will be set as the cover.",
            comment: "Drag and drop helper text above photo list in Product images screen"
        )

        enum ImageUploadError {
            static let title = NSLocalizedString(
                "productImagesViewController.imageUploadError.title",
                value: "Image was not uploaded",
                comment: "Title of the alert when there is an error uploading an image of a product."
            )
            static let discard = NSLocalizedString(
                "productImagesViewController.imageUploadError.discard",
                value: "Discard",
                comment: "Button on the alert when there is an error uploading an image of a product. Tapping the button should discard the upload."
            )
            static let retry = NSLocalizedString(
                "productImagesViewController.imageUploadError.retry",
                value: "Retry",
                comment: "Button on the alert when there is an error uploading an image of a product. Tapping the button should retry the upload."
            )
        }
    }
}
