import Observation
import UIKit
import Yosemite
import protocol WooFoundation.Analytics

enum ProductImageEditorTool: CaseIterable {
    case background
    case enhance
    case exposure
    case contrast
    case saturation
    case shadow

    /// The amount the tool's slider sets. A tool without one has its own controls.
    var adjustment: ProductImageEditorAdjustment? {
        switch self {
        case .background:
            nil
        case .enhance:
            ProductImageEditorAdjustment(amount: \.enhanceAmount, range: 0...2, defaultAmount: 1)
        case .exposure:
            ProductImageEditorAdjustment(amount: \.exposure, range: -1...1, defaultAmount: 0)
        case .contrast:
            ProductImageEditorAdjustment(amount: \.contrast, range: -1...1, defaultAmount: 0)
        case .saturation:
            ProductImageEditorAdjustment(amount: \.saturation, range: -1...1, defaultAmount: 0)
        case .shadow:
            ProductImageEditorAdjustment(amount: \.shadowOpacity, range: 0...0.8, defaultAmount: 0.35)
        }
    }
}

struct ProductImageEditorAdjustment {
    let amount: WritableKeyPath<ProductImageEdits, Double>
    /// The tool is off at 0. A range that starts below it is for a tool that goes both ways.
    let range: ClosedRange<Double>
    /// The amount the tool is turned on at when it is tapped. A tool that goes both ways stays off, as neither way is the expected one.
    let defaultAmount: Double

    var goesBothWays: Bool {
        range.lowerBound < 0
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
    var isBackgroundPhotoErrorPresented = false

    var edits = ProductImageEdits() {
        didSet {
            guard edits != oldValue else {
                return
            }
            applyEdits()
        }
    }
    /// The tool whose controls are shown.
    private(set) var selectedTool: ProductImageEditorTool?

    /// The photos picked on this screen, latest first, then the presets.
    private(set) var backgrounds = ProductImageBackground.presets
    private(set) var backgroundThumbnails: [ProductImageBackground: UIImage] = [:]
    private(set) var isLoadingBackgroundPhoto = false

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

    /// A photo that is still loading is not in the result yet, so saving waits for it like it does for edits being rendered.
    var isSaveEnabled: Bool {
        result != nil && isApplyingEdits == false && isLoadingBackgroundPhoto == false
    }

    var areEditsEnabled: Bool {
        cutout != nil
    }

    private let productImage: ProductImage
    private let replacesExistingImage: Bool
    private let imageLoader: ProductUIImageLoader
    private let backgroundRemover: ProductImageBackgroundRemoverProtocol
    private let analytics: Analytics
    private let onCompletion: (Outcome) -> Void

    private var hasStarted = false
    private var hasCompleted = false

    private var cutout: ProductImageCutout?
    private var isApplyingEdits = false
    private var openedTools: Set<ProductImageEditorTool> = []

    /// - Parameter replacesExistingImage: whether saving replaces the product's image instead of adding a copy, as for a variation.
    init(productImage: ProductImage,
         replacesExistingImage: Bool,
         imageLoader: ProductUIImageLoader,
         backgroundRemover: ProductImageBackgroundRemoverProtocol = ProductImageBackgroundRemover(),
         analytics: Analytics = ServiceLocator.analytics,
         onCompletion: @escaping (Outcome) -> Void) {
        self.productImage = productImage
        self.replacesExistingImage = replacesExistingImage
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
        let startDate = Date()

        let original: UIImage
        do {
            original = try await imageLoader.requestImage(productImage: productImage)
        } catch {
            return fail(with: error, step: .imageLoad, message: Localization.imageLoadFailed)
        }
        // The screen can be left while the image loads, and then there is no one to remove the background for.
        guard hasCompleted == false else {
            return
        }
        state = .removingBackground(original: original)

        do {
            let cutout = try await backgroundRemover.prepare(original)
            let result = try await backgroundRemover.render(cutout, edits: edits)
            self.cutout = cutout
            state = .finished(result: result)
            // A result that arrives after the screen is left is not seen, so it does not count as one.
            if hasCompleted == false {
                analytics.track(event: .ProductImageEditor.completed(duration: Date().timeIntervalSince(startDate)))
            }
        } catch ProductImageBackgroundRemoverError.noSubjectDetected {
            fail(with: ProductImageBackgroundRemoverError.noSubjectDetected, step: .backgroundRemoval, message: Localization.noSubjectDetected)
        } catch {
            fail(with: error, step: .backgroundRemoval, message: Localization.processingFailed)
        }
    }

    func saveTapped() {
        guard isSaveEnabled, let result else {
            return
        }
        analytics.track(event: .ProductImageEditor.saveButtonTapped(edits: edits, replacesExistingImage: replacesExistingImage))
        complete(with: .saved(image: result))
    }

    func isOn(_ tool: ProductImageEditorTool) -> Bool {
        guard let adjustment = tool.adjustment else {
            return edits.background != .white
        }
        return edits[keyPath: adjustment.amount] != 0
    }

    /// Shows the tool's controls. A tool with a slider that is off is turned on when it has an amount to turn on at,
    /// so that tapping it has a visible effect. That happens the first time only: a tool that was turned off
    /// from its slider stays off when coming back to it.
    func toolTapped(_ tool: ProductImageEditorTool) {
        selectedTool = tool
        guard openedTools.insert(tool).inserted else {
            return
        }
        analytics.track(event: .ProductImageEditor.toolSelected(tool))
        if let adjustment = tool.adjustment, isOn(tool) == false, adjustment.defaultAmount != 0 {
            edits[keyPath: adjustment.amount] = adjustment.defaultAmount
        }
    }

    /// Sets the amount of the tool from its slider. A slider that goes both ways is hard to bring back to exactly 0,
    /// where the tool is off, so the amount snaps to it when it is close.
    func setAmount(_ amount: Double, of tool: ProductImageEditorTool) {
        guard let adjustment = tool.adjustment else {
            return
        }
        let snapsToZero = adjustment.goesBothWays && abs(amount) < Constants.snapDistance
        edits[keyPath: adjustment.amount] = snapsToZero ? 0 : amount
    }

    /// The amount of a tool that goes both ways as a signed percentage, such as "+20", which tells where 0 is.
    func amountText(of tool: ProductImageEditorTool) -> String? {
        guard let adjustment = tool.adjustment, adjustment.goesBothWays else {
            return nil
        }
        let percentage = Int((edits[keyPath: adjustment.amount] * 100).rounded())
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        if percentage > 0 {
            formatter.positivePrefix = formatter.plusSign
        }
        return formatter.string(from: NSNumber(value: percentage))
    }

    func loadBackgroundThumbnails() async {
        for background in backgrounds where backgroundThumbnails[background] == nil {
            await loadThumbnail(of: background)
        }
    }

    /// Uses the photo as the background, and keeps it among the backgrounds to choose from.
    /// - Parameter loadData: loads the data of the photo that was picked.
    func backgroundPhotoPicked(loadData: @Sendable () async throws -> Data?) async {
        isLoadingBackgroundPhoto = true
        defer {
            isLoadingBackgroundPhoto = false
        }
        do {
            guard let data = try await loadData(), let image = UIImage(data: data) else {
                throw ProductImageBackgroundRemoverError.processingFailed
            }
            let background = ProductImageBackground.photo(try await backgroundRemover.prepareBackground(image))
            backgrounds.insert(background, at: 0)
            edits.background = background
            await loadThumbnail(of: background)
        } catch {
            DDLogError("⛔️ Product image editing failed to use a photo as the background: \(error)")
            track(error, step: .backgroundPhoto)
            isBackgroundPhotoErrorPresented = true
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
        analytics.track(event: .ProductImageEditor.discarded(edits: edits, resultShown: result != nil))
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

    func loadThumbnail(of background: ProductImageBackground) async {
        do {
            backgroundThumbnails[background] = try await backgroundRemover.thumbnail(of: background)
        } catch {
            // The background can still be chosen from a swatch without its image.
            DDLogError("⛔️ Product image editing failed to render the thumbnail of \(background): \(error)")
        }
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
                track(error, step: .editRender)
            }
            renderedEdits = edits
        }
    }

    func fail(with error: Error, step: WooAnalyticsEvent.ProductImageEditor.ErrorStep, message: String) {
        // Leaving the screen does not stop the step under way, so a failure after that has nothing left to report to.
        guard hasCompleted == false else {
            return
        }
        DDLogError("⛔️ Product image editing failed: \(error)")
        track(error, step: step)
        complete(with: .failed(message: message))
    }

    func track(_ error: Error, step: WooAnalyticsEvent.ProductImageEditor.ErrorStep) {
        analytics.track(event: .ProductImageEditor.error(error, context: String(describing: Self.self), step: step))
    }

    enum Constants {
        /// Out of the 1 that a tool that goes both ways covers on each side.
        static let snapDistance = 0.04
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
