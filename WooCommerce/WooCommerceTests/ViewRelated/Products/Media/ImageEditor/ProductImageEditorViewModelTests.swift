import Testing
import UIKit
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct ProductImageEditorViewModelTests {
    private final class OutcomeRecorder {
        var outcomes: [ProductImageEditorViewModel.Outcome] = []
    }

    private let imageLoader = MockProductUIImageLoader()
    private let backgroundRemover = MockProductImageBackgroundRemover()
    private let analyticsProvider = MockAnalyticsProvider()
    private let recorder = OutcomeRecorder()
    private let productImage: ProductImage = .fake().copy(imageID: 6)
    private let originalImage = UIImage()
    private let processedImage = UIImage()
    private let editedImage = UIImage()

    // MARK: - removeBackground

    @Test func removeBackground_when_processing_succeeds_then_state_holds_the_result() async {
        // Given
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .success(processedImage)
        let sut = makeSUT()

        // When
        await sut.removeBackground()

        // Then
        #expect(imageLoader.imageRequestedForProductImage == productImage)
        #expect(backgroundRemover.receivedImages.count == 1)
        #expect(backgroundRemover.receivedImages.first === originalImage)
        #expect(backgroundRemover.receivedEdits == [ProductImageEdits()])
        #expect(sut.image === processedImage)
        #expect(sut.isSaveEnabled)
        #expect(sut.areEditsEnabled)
        #expect(sut.isInProgress == false)
        #expect(recorder.outcomes.isEmpty)
    }

    @Test func removeBackground_when_called_twice_then_image_is_processed_once() async {
        // Given
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .success(processedImage)
        let sut = makeSUT()

        // When
        await sut.removeBackground()
        await sut.removeBackground()

        // Then
        #expect(backgroundRemover.receivedImages.count == 1)
    }

    @Test func removeBackground_when_image_loading_fails_then_it_completes_with_failure_and_tracks_error() async throws {
        // Given
        imageLoader.requestImageStubbedResponse = nil
        let sut = makeSUT()

        // When
        await sut.removeBackground()

        // Then
        #expect(failureMessages == ["Failed to load image"])
        #expect(backgroundRemover.receivedImages.isEmpty)
        #expect(sut.isSaveEnabled == false)

        let index = try #require(analyticsProvider.receivedEvents.firstIndex(of: "product_image_remove_background_error"))
        let properties = analyticsProvider.receivedProperties[index]
        #expect(properties["error_context"] as? String == "ProductImageEditorViewModel")
        #expect(properties["error_type"] as? String == "MockError")
        #expect(properties["error_description"] as? String == "anyError")
    }

    @Test func removeBackground_when_no_subject_is_detected_then_it_completes_with_no_subject_message() async {
        // Given
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .failure(ProductImageBackgroundRemoverError.noSubjectDetected)
        let sut = makeSUT()

        // When
        await sut.removeBackground()

        // Then
        #expect(failureMessages == ["No clear subject detected. Try with a different image."])
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_error"])
    }

    @Test func removeBackground_when_processing_fails_then_it_completes_with_generic_message() async {
        // Given
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .failure(MockError.anyError)
        let sut = makeSUT()

        // When
        await sut.removeBackground()

        // Then
        #expect(failureMessages == ["Couldn't remove the background. Please try again."])
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_error"])
    }

    @Test func removeBackground_when_it_fails_after_the_screen_is_left_then_failure_is_not_reported() async {
        // Given
        imageLoader.requestImageStubbedResponse = nil
        let sut = makeSUT()
        sut.cancelTapped()

        // When
        await sut.removeBackground()

        // Then
        #expect(recorder.outcomes.count == 1)
        #expect(failureMessages.isEmpty)
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_discarded"])
    }

    @Test func removeBackground_when_the_screen_is_left_while_the_image_loads_then_background_is_not_removed() async {
        // Given
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .success(processedImage)
        let sut = makeSUT()
        sut.cancelTapped()

        // When
        await sut.removeBackground()

        // Then
        #expect(imageLoader.imageRequestedForProductImage == productImage)
        #expect(backgroundRemover.receivedImages.isEmpty)
        #expect(sut.image == nil)
        #expect(sut.isSaveEnabled == false)
        #expect(isDiscarded)
    }

    // MARK: - toolTapped

    @Test(arguments: [ProductImageEditorTool.enhance, .shadow])
    func toolTapped_when_the_tool_is_off_then_it_is_selected_and_turned_on_at_its_default_amount(tool: ProductImageEditorTool) {
        // Given
        let sut = makeSUT()
        #expect(sut.selectedTool == nil)
        #expect(sut.isOn(tool) == false)

        // When
        sut.toolTapped(tool)

        // Then
        #expect(sut.selectedTool == tool)
        #expect(sut.isOn(tool))
        #expect(sut.edits[keyPath: tool.amount] == tool.defaultAmount)
    }

    @Test(arguments: [ProductImageEditorTool.exposure, .contrast, .saturation])
    func toolTapped_when_the_tool_goes_both_ways_then_it_is_selected_and_stays_off(tool: ProductImageEditorTool) {
        // Given
        let sut = makeSUT()

        // When
        sut.toolTapped(tool)

        // Then
        #expect(sut.selectedTool == tool)
        #expect(sut.isOn(tool) == false)
        #expect(sut.edits == ProductImageEdits())
    }

    @Test func toolTapped_when_the_tool_is_on_then_its_amount_is_kept() {
        // Given
        let sut = makeSUT()
        sut.edits.shadowOpacity = 0.6
        sut.toolTapped(.enhance)

        // When
        sut.toolTapped(.shadow)

        // Then
        #expect(sut.selectedTool == .shadow)
        #expect(sut.edits == ProductImageEdits(enhanceAmount: 1, shadowOpacity: 0.6))
    }

    @Test func isOn_when_the_amount_of_a_tool_is_set_to_zero_then_the_tool_is_off_and_stays_selected() {
        // Given
        let sut = makeSUT()
        sut.toolTapped(.shadow)

        // When
        sut.edits.shadowOpacity = 0

        // Then
        #expect(sut.isOn(.shadow) == false)
        #expect(sut.selectedTool == .shadow)
    }

    @Test func isOn_when_the_amount_of_a_tool_is_below_zero_then_the_tool_is_on() {
        // Given
        let sut = makeSUT()

        // When
        sut.edits.exposure = -0.5

        // Then
        #expect(sut.isOn(.exposure))
    }

    // MARK: - setAmount

    @Test func setAmount_when_a_tool_that_goes_both_ways_is_close_to_zero_then_it_snaps_to_zero() {
        // Given
        let sut = makeSUT()
        sut.edits.contrast = 0.5

        // When
        sut.setAmount(-0.03, of: .contrast)

        // Then
        #expect(sut.edits.contrast == 0)
    }

    @Test func setAmount_when_a_tool_that_goes_both_ways_is_away_from_zero_then_the_amount_is_set() {
        // Given
        let sut = makeSUT()

        // When
        sut.setAmount(-0.3, of: .saturation)

        // Then
        #expect(sut.edits == ProductImageEdits(saturation: -0.3))
    }

    @Test func setAmount_when_a_tool_that_starts_at_zero_is_close_to_zero_then_the_amount_is_set() {
        // Given
        let sut = makeSUT()

        // When
        sut.setAmount(0.03, of: .shadow)

        // Then
        #expect(sut.edits.shadowOpacity == 0.03)
    }

    // MARK: - amountText

    @Test func amountText_when_the_tool_goes_both_ways_then_it_is_a_percentage_with_a_plus_sign_above_zero() {
        // Given
        let sut = makeSUT()
        #expect(sut.amountText(of: .exposure) == "0")

        // When
        sut.edits.exposure = 0.2
        sut.edits.contrast = -0.35

        // Then
        #expect(sut.amountText(of: .exposure) == "+20")
        #expect(sut.amountText(of: .contrast) == NumberFormatter.localizedString(from: -35, number: .decimal))
    }

    @Test(arguments: [ProductImageEditorTool.enhance, .shadow])
    func amountText_when_the_tool_starts_at_zero_then_there_is_none(tool: ProductImageEditorTool) {
        // Given
        let sut = makeSUT()

        // When
        sut.toolTapped(tool)

        // Then
        #expect(sut.amountText(of: tool) == nil)
    }

    // MARK: - edits

    @Test func edits_when_changed_before_the_background_is_removed_then_the_first_render_uses_them() async {
        // Given
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .success(processedImage)
        let sut = makeSUT()
        #expect(sut.areEditsEnabled == false)

        // When
        sut.toolTapped(.shadow)
        await sut.removeBackground()

        // Then
        #expect(backgroundRemover.receivedEdits == [ProductImageEdits(shadowOpacity: 0.35)])
    }

    @Test func edits_when_changed_after_the_background_is_removed_then_the_image_is_rendered_again_without_finding_the_subject_again() async {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        backgroundRemover.result = .success(editedImage)

        // When
        sut.toolTapped(.enhance)

        // Then
        #expect(sut.isSaveEnabled == false)
        await waitUntilEditsAreApplied(on: sut)
        #expect(backgroundRemover.receivedEdits == [ProductImageEdits(), ProductImageEdits(enhanceAmount: 1)])
        #expect(backgroundRemover.receivedImages.count == 1)
        #expect(sut.image === editedImage)
    }

    @Test func edits_when_changed_several_times_before_a_render_starts_then_only_the_latest_are_rendered() async {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()

        // When
        sut.edits.enhanceAmount = 0.5
        sut.edits.enhanceAmount = 1.5
        sut.edits.shadowOpacity = 0.2
        await waitUntilEditsAreApplied(on: sut)

        // Then
        #expect(backgroundRemover.receivedEdits == [ProductImageEdits(), ProductImageEdits(enhanceAmount: 1.5, shadowOpacity: 0.2)])
    }

    @Test func edits_when_changed_while_a_render_is_running_then_the_image_is_rendered_again_with_the_latest() async {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        backgroundRemover.onRender = { [backgroundRemover] in
            backgroundRemover.onRender = nil
            sut.edits.shadowOpacity = 0.5
        }

        // When
        sut.edits.enhanceAmount = 1
        await waitUntilEditsAreApplied(on: sut)

        // Then
        #expect(backgroundRemover.receivedEdits == [ProductImageEdits(),
                                                    ProductImageEdits(enhanceAmount: 1),
                                                    ProductImageEdits(enhanceAmount: 1, shadowOpacity: 0.5)])
    }

    @Test func edits_when_set_to_the_same_value_then_the_image_is_not_rendered_again() async {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()

        // When
        sut.setAmount(0.01, of: .exposure)

        // Then
        #expect(sut.isSaveEnabled)
        #expect(backgroundRemover.receivedEdits == [ProductImageEdits()])
    }

    @Test func edits_when_rendering_them_fails_then_the_last_image_is_kept_and_the_error_is_tracked() async {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        backgroundRemover.result = .failure(MockError.anyError)

        // When
        sut.toolTapped(.shadow)
        await waitUntilEditsAreApplied(on: sut)

        // Then
        #expect(sut.image === processedImage)
        #expect(sut.isSaveEnabled)
        #expect(recorder.outcomes.isEmpty)
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_error"])
    }

    // MARK: - saveTapped

    @Test func saveTapped_when_result_is_available_then_it_completes_with_the_result_and_tracks_event() async {
        // Given
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .success(processedImage)
        let sut = makeSUT()
        await sut.removeBackground()

        // When
        sut.saveTapped()

        // Then
        #expect(recorder.outcomes.count == 1)
        guard case .saved(let image) = recorder.outcomes.first else {
            Issue.record("Unexpected outcome: \(String(describing: recorder.outcomes.first))")
            return
        }
        #expect(image === processedImage)
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_save_button_tapped"])
    }

    @Test func saveTapped_when_edits_were_applied_then_it_completes_with_the_edited_image() async {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        backgroundRemover.result = .success(editedImage)
        sut.toolTapped(.shadow)
        await waitUntilEditsAreApplied(on: sut)

        // When
        sut.saveTapped()

        // Then
        guard case .saved(let image) = recorder.outcomes.first else {
            Issue.record("Unexpected outcome: \(String(describing: recorder.outcomes.first))")
            return
        }
        #expect(image === editedImage)
    }

    @Test func test_saveTapped_when_edits_are_rendering_then_nothing_happens() async {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        backgroundRemover.onRender = { [weak sut] in
            sut?.saveTapped()
        }

        // When
        sut.toolTapped(.enhance)
        await waitUntilEditsAreApplied(on: sut)

        // Then
        #expect(recorder.outcomes.isEmpty)
        #expect(analyticsProvider.receivedEvents.isEmpty)
    }

    @Test func saveTapped_when_result_is_not_available_then_nothing_happens() {
        // Given
        let sut = makeSUT()

        // When
        sut.saveTapped()

        // Then
        #expect(recorder.outcomes.isEmpty)
        #expect(analyticsProvider.receivedEvents.isEmpty)
    }

    // MARK: - cancelTapped and discard

    @Test func cancelTapped_when_result_is_not_available_then_it_completes_with_discarded_and_tracks_event() {
        // Given
        let sut = makeSUT()

        // When
        sut.cancelTapped()

        // Then
        #expect(isDiscarded)
        #expect(sut.isDiscardConfirmationPresented == false)
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_discarded"])
    }

    @Test func cancelTapped_when_result_is_available_then_it_asks_for_confirmation() async {
        // Given
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .success(processedImage)
        let sut = makeSUT()
        await sut.removeBackground()

        // When
        sut.cancelTapped()

        // Then
        #expect(sut.isDiscardConfirmationPresented)
        #expect(recorder.outcomes.isEmpty)
        #expect(analyticsProvider.receivedEvents.isEmpty)
    }

    @Test func discard_when_result_is_available_then_it_completes_with_discarded_and_tracks_event() async {
        // Given
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .success(processedImage)
        let sut = makeSUT()
        await sut.removeBackground()

        // When
        sut.discard()

        // Then
        #expect(isDiscarded)
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_discarded"])
    }

    // MARK: - saveButtonTitle

    @Test func saveButtonTitle_when_saving_adds_a_copy_then_it_is_save_copy() {
        // Given
        let sut = makeSUT(replacesExistingImage: false)

        // Then
        #expect(sut.saveButtonTitle == "Save copy")
    }

    @Test func saveButtonTitle_when_saving_replaces_the_image_then_it_is_replace_image() {
        // Given
        let sut = makeSUT(replacesExistingImage: true)

        // Then
        #expect(sut.saveButtonTitle == "Replace image")
    }
}

private extension ProductImageEditorViewModelTests {
    func makeSUT(replacesExistingImage: Bool = false) -> ProductImageEditorViewModel {
        ProductImageEditorViewModel(productImage: productImage,
                                               replacesExistingImage: replacesExistingImage,
                                               imageLoader: imageLoader,
                                               backgroundRemover: backgroundRemover,
                                               analytics: WooAnalytics(analyticsProvider: analyticsProvider)) { [recorder] outcome in
            recorder.outcomes.append(outcome)
        }
    }

    func makeSUTWithBackgroundRemoved() async -> ProductImageEditorViewModel {
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .success(processedImage)
        let sut = makeSUT()
        await sut.removeBackground()
        return sut
    }

    /// Saving is disabled for as long as edits are being rendered.
    func waitUntilEditsAreApplied(on sut: ProductImageEditorViewModel) async {
        while sut.isSaveEnabled == false {
            await withCheckedContinuation { continuation in
                withObservationTracking {
                    _ = sut.isSaveEnabled
                } onChange: {
                    continuation.resume()
                }
            }
        }
    }

    var failureMessages: [String] {
        recorder.outcomes.compactMap { outcome in
            guard case .failed(let message) = outcome else {
                return nil
            }
            return message
        }
    }

    var isDiscarded: Bool {
        guard recorder.outcomes.count == 1, case .discarded = recorder.outcomes[0] else {
            return false
        }
        return true
    }
}
