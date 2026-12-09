import Observation
import UIKit
import Yosemite
import protocol WooFoundation.Analytics

enum ProductImageEditorTool: CaseIterable {
    case enhance
    case shadow

    var amount: WritableKeyPath<ProductImageEdits, Double> {
        switch self {
        case .enhance:
            \.enhanceAmount
        case .shadow:
            \.shadowOpacity
        }
    }

    /// Starts at 0, where the tool is off.
    var amountRange: ClosedRange<Double> {
        switch self {
        case .enhance:
            0...2
        case .shadow:
            0...0.8
        }
    }

    var defaultAmount: Double {
        switch self {
        case .enhance:
            1
        case .shadow:
            0.35
        }
    }
}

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

    var edits = ProductImageEdits() {
        didSet {
            applyEdits()
        }
    }
    /// The tool whose slider is shown.
    private(set) var selectedTool: ProductImageEditorTool?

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
        result != nil && isApplyingEdits == false
    }

    var areEditsEnabled: Bool {
        cutout != nil
    }

    private let productImage: ProductImage
    private let imageLoader: ProductUIImageLoader
    private let backgroundRemover: ProductImageBackgroundRemoverProtocol
    private let analytics: Analytics
    private let onCompletion: (Outcome) -> Void

    private var hasStarted = false
    private var hasCompleted = false

    private var cutout: ProductImageCutout?
    private var isApplyingEdits = false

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
        state = .removingBackground(original: original)

        do {
            let cutout = try await backgroundRemover.prepare(original)
            let result = try await backgroundRemover.render(cutout, edits: edits)
            self.cutout = cutout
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

    func isOn(_ tool: ProductImageEditorTool) -> Bool {
        edits[keyPath: tool.amount] > 0
    }

    /// Shows the tool's slider. A tool that is off is turned on, so that tapping it has a visible effect.
    func toolTapped(_ tool: ProductImageEditorTool) {
        selectedTool = tool
        if isOn(tool) == false {
            edits[keyPath: tool.amount] = tool.defaultAmount
        }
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

    func applyEdits() {
        // A render that is already running picks up the latest edits when it finishes, so that dragging
        // the slider keeps one render going at a time.
        guard cutout != nil, isApplyingEdits == false else {
            return
        }
        isApplyingEdits = true
        Task { [weak self] in
            await self?.renderUntilUpToDate()
        }
    }

    func renderUntilUpToDate() async {
        defer {
            isApplyingEdits = false
        }
        guard let cutout else {
            return
        }
        var renderedEdits: ProductImageEdits?
        while renderedEdits != edits {
            let edits = edits
            do {
                state = .finished(result: try await backgroundRemover.render(cutout, edits: edits))
            } catch {
                // The last image that rendered stays on screen, so the editor remains usable.
                DDLogError("⛔️ Product image editing failed to apply \(edits): \(error)")
                analytics.track(event: .ProductImageEditor.error(error, context: String(describing: Self.self)))
            }
            renderedEdits = edits
        }
    }

    func fail(with error: Error, message: String) {
        // Leaving the screen does not stop the work, so a failure after that has nothing left to report to.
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
