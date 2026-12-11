import Observation
import UIKit
import Yosemite
import protocol WooFoundation.Analytics

@MainActor
@Observable
final class ProductImageEditorViewModel {
    enum State {
        case loadingImage
        case removingBackground(original: UIImage)
        case finished(result: UIImage)
    }

    enum Outcome {
        case saved(image: UIImage)
        case discarded
        case failed(message: String)
    }

    private(set) var state: State = .loadingImage
    var isDiscardConfirmationPresented = false

    let saveButtonTitle: String

    var image: UIImage? {
        switch state {
        case .loadingImage:
            nil
        case .removingBackground(let original):
            original
        case .finished(let result):
            result
        }
    }

    var isInProgress: Bool {
        result == nil
    }

    var isSaveEnabled: Bool {
        result != nil
    }

    private let productImage: ProductImage
    private let imageLoader: ProductUIImageLoader
    private let backgroundRemover: ProductImageBackgroundRemoverProtocol
    private let analytics: Analytics
    private let onCompletion: (Outcome) -> Void

    private var hasStarted = false
    private var hasCompleted = false

    /// - Parameter replacesExistingImage: whether saving replaces the product's image instead of adding a copy, as for a variation.
    init(productImage: ProductImage,
         replacesExistingImage: Bool,
         imageLoader: ProductUIImageLoader,
         backgroundRemover: ProductImageBackgroundRemoverProtocol = ProductImageBackgroundRemover(),
         analytics: Analytics = ServiceLocator.analytics,
         onCompletion: @escaping (Outcome) -> Void) {
        self.productImage = productImage
        self.saveButtonTitle = replacesExistingImage ? Localization.replaceImage : Localization.saveCopy
        self.imageLoader = imageLoader
        self.backgroundRemover = backgroundRemover
        self.analytics = analytics
        self.onCompletion = onCompletion
    }

    func removeBackground() async {
        guard hasStarted == false else {
            return
        }
        hasStarted = true

        let original: UIImage
        do {
            original = try await imageLoader.requestImage(productImage: productImage)
        } catch {
            return fail(with: error, message: Localization.imageLoadFailed)
        }
        // The screen can be left while the image loads, and then there is no one to remove the background for.
        guard hasCompleted == false else {
            return
        }
        state = .removingBackground(original: original)

        do {
            let result = try await backgroundRemover.removeBackground(from: original)
            state = .finished(result: result)
        } catch ProductImageBackgroundRemoverError.noSubjectDetected {
            fail(with: ProductImageBackgroundRemoverError.noSubjectDetected, message: Localization.noSubjectDetected)
        } catch {
            fail(with: error, message: Localization.processingFailed)
        }
    }

    func saveTapped() {
        guard let result else {
            return
        }
        analytics.track(.productImageRemoveBackgroundSaveButtonTapped)
        complete(with: .saved(image: result))
    }

    func cancelTapped() {
        if result == nil {
            discard()
        } else {
            isDiscardConfirmationPresented = true
        }
    }

    func discard() {
        analytics.track(.productImageRemoveBackgroundDiscarded)
        complete(with: .discarded)
    }
}

private extension ProductImageEditorViewModel {
    var result: UIImage? {
        guard case .finished(let result) = state else {
            return nil
        }
        return result
    }

    func fail(with error: Error, message: String) {
        // Leaving the screen does not stop the step under way, so a failure after that has nothing left to report to.
        guard hasCompleted == false else {
            return
        }
        DDLogError("⛔️ Product image editing failed: \(error)")
        analytics.track(event: .ProductImageEditor.error(error, context: String(describing: Self.self)))
        complete(with: .failed(message: message))
    }

    func complete(with outcome: Outcome) {
        guard hasCompleted == false else {
            return
        }
        hasCompleted = true
        onCompletion(outcome)
    }

    enum Localization {
        static let saveCopy = NSLocalizedString(
            "productImageEditor.saveCopy",
            value: "Save copy",
            comment: "Button to save a product image with its background removed as a new image on the product."
        )
        static let replaceImage = NSLocalizedString(
            "productImageEditor.replaceImage",
            value: "Replace image",
            comment: "Button to replace the image of a product variation with the version that has its background removed."
        )
        static let imageLoadFailed = NSLocalizedString(
            "productImageEditor.error.imageLoadFailed",
            value: "Failed to load image",
            comment: "Error message when a product image cannot be loaded to remove its background."
        )
        static let noSubjectDetected = NSLocalizedString(
            "productImageEditor.error.noSubjectDetected",
            value: "No clear subject detected. Try with a different image.",
            comment: "Error message when no subject is found in a product image, so its background cannot be removed."
        )
        static let processingFailed = NSLocalizedString(
            "productImageEditor.error.processingFailed",
            value: "Couldn't remove the background. Please try again.",
            comment: "Error message when removing the background of a product image fails."
        )
    }
}
