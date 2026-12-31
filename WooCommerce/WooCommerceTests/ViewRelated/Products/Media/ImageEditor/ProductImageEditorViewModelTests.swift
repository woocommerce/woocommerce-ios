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
        #expect(properties["error_step"] as? String == "image_load")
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
        #expect(analyticsProvider.receivedProperties.first?["error_step"] as? String == "background_removal")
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
    func toolTapped_when_a_tool_with_a_slider_is_off_then_it_is_selected_and_turned_on_at_its_default_amount(tool: ProductImageEditorTool) throws {
        // Given
        let sut = makeSUT()
        let adjustment = try #require(tool.adjustment)
        #expect(sut.selectedTool == nil)
        #expect(sut.isOn(tool) == false)

        // When
        sut.toolTapped(tool)

        // Then
        #expect(sut.selectedTool == tool)
        #expect(sut.isOn(tool))
        #expect(sut.edits[keyPath: adjustment.amount] == adjustment.defaultAmount)
    }

    @Test func toolTapped_when_the_tool_is_background_then_it_is_selected_and_the_background_stays_white() {
        // Given
        let sut = makeSUT()

        // When
        sut.toolTapped(.background)

        // Then
        #expect(sut.selectedTool == .background)
        #expect(sut.isOn(.background) == false)
        #expect(sut.edits == ProductImageEdits())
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

    @Test(arguments: [ProductImageEditorTool.enhance, .shadow])
    func toolTapped_when_the_tool_was_turned_off_from_its_slider_then_it_stays_off(tool: ProductImageEditorTool) throws {
        // Given
        let sut = makeSUT()
        let adjustment = try #require(tool.adjustment)
        sut.toolTapped(tool)
        sut.setAmount(0, of: tool)
        sut.toolTapped(.background)

        // When
        sut.toolTapped(tool)

        // Then
        #expect(sut.selectedTool == tool)
        #expect(sut.isOn(tool) == false)
        #expect(sut.edits[keyPath: adjustment.amount] == 0)
    }

    @Test func toolTapped_when_the_selected_tool_is_off_and_tapped_again_then_it_stays_off() {
        // Given
        let sut = makeSUT()
        sut.toolTapped(.shadow)
        sut.setAmount(0, of: .shadow)

        // When
        sut.toolTapped(.shadow)

        // Then
        #expect(sut.edits.shadowOpacity == 0)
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

    // MARK: - background

    @Test func backgrounds_when_no_photo_is_picked_then_they_are_the_presets_starting_with_white() {
        // Given
        let sut = makeSUT()

        // Then
        #expect(sut.backgrounds == ProductImageBackground.presets)
        #expect(sut.backgrounds.first == .white)
        #expect(sut.edits.background == .white)
    }

    @Test func isOn_when_the_background_is_not_white_then_the_background_tool_is_on() {
        // Given
        let sut = makeSUT()

        // When
        sut.edits.background = .pattern(.stripes)

        // Then
        #expect(sut.isOn(.background))
    }

    @Test func edits_when_the_background_changes_then_the_image_is_rendered_with_it() async {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        backgroundRemover.result = .success(editedImage)

        // When
        sut.edits.background = .color(.charcoal)
        await waitUntilEditsAreApplied(on: sut)

        // Then
        #expect(backgroundRemover.receivedEdits == [ProductImageEdits(), ProductImageEdits(background: .color(.charcoal))])
        #expect(sut.image === editedImage)
    }

    @Test func loadBackgroundThumbnails_when_rendering_succeeds_then_every_background_has_a_thumbnail() async {
        // Given
        backgroundRemover.thumbnailResult = .success(processedImage)
        let sut = makeSUT()

        // When
        await sut.loadBackgroundThumbnails()

        // Then
        #expect(Set(sut.backgroundThumbnails.keys) == Set(ProductImageBackground.presets))
    }

    @Test func loadBackgroundThumbnails_when_rendering_fails_then_the_backgrounds_have_no_thumbnail() async {
        // Given
        backgroundRemover.thumbnailResult = .failure(MockError.anyError)
        let sut = makeSUT()

        // When
        await sut.loadBackgroundThumbnails()

        // Then
        #expect(sut.backgroundThumbnails.isEmpty)
        #expect(sut.backgrounds == ProductImageBackground.presets)
    }

    @Test func backgroundPhotoPicked_when_the_photo_loads_then_it_becomes_the_background_and_is_listed_first() async throws {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        let photo = ProductImageBackgroundPhoto(image: .empty())
        backgroundRemover.backgroundPhotoResult = .success(photo)
        backgroundRemover.thumbnailResult = .success(editedImage)
        let data = try #require(makeImageData())

        // When
        await sut.backgroundPhotoPicked { data }
        await waitUntilEditsAreApplied(on: sut)

        // Then
        #expect(backgroundRemover.receivedBackgroundImages.count == 1)
        #expect(sut.backgrounds == [.photo(photo)] + ProductImageBackground.presets)
        #expect(sut.edits.background == .photo(photo))
        #expect(sut.isOn(.background))
        #expect(sut.backgroundThumbnails[.photo(photo)] === editedImage)
        #expect(backgroundRemover.receivedEdits.last == ProductImageEdits(background: .photo(photo)))
        #expect(sut.isLoadingBackgroundPhoto == false)
        #expect(sut.isBackgroundPhotoErrorPresented == false)
    }

    @Test func backgroundPhotoPicked_when_two_photos_are_picked_then_the_latest_is_listed_first() async throws {
        // Given
        let sut = makeSUT()
        let first = ProductImageBackgroundPhoto(image: .empty())
        let second = ProductImageBackgroundPhoto(image: .empty())
        let data = try #require(makeImageData())

        // When
        backgroundRemover.backgroundPhotoResult = .success(first)
        await sut.backgroundPhotoPicked { data }
        backgroundRemover.backgroundPhotoResult = .success(second)
        await sut.backgroundPhotoPicked { data }

        // Then
        #expect(sut.backgrounds == [.photo(second), .photo(first)] + ProductImageBackground.presets)
        #expect(sut.edits.background == .photo(second))
    }

    @Test func backgroundPhotoPicked_when_loading_the_photo_throws_then_the_background_is_kept_and_the_error_is_shown_and_tracked() async {
        // Given
        let sut = makeSUT()
        sut.edits.background = .color(.sky)

        // When
        await sut.backgroundPhotoPicked { throw MockError.anyError }

        // Then
        #expect(sut.isBackgroundPhotoErrorPresented)
        #expect(sut.edits.background == .color(.sky))
        #expect(sut.backgrounds == ProductImageBackground.presets)
        #expect(backgroundRemover.receivedBackgroundImages.isEmpty)
        #expect(sut.isLoadingBackgroundPhoto == false)
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_error"])
        #expect(analyticsProvider.receivedProperties.first?["error_step"] as? String == "background_photo")
        #expect(recorder.outcomes.isEmpty)
    }

    @Test func backgroundPhotoPicked_when_the_data_is_not_an_image_then_the_error_is_shown() async {
        // Given
        let sut = makeSUT()

        // When
        await sut.backgroundPhotoPicked { Data([0, 1, 2]) }

        // Then
        #expect(sut.isBackgroundPhotoErrorPresented)
        #expect(sut.edits.background == .white)
        #expect(backgroundRemover.receivedBackgroundImages.isEmpty)
    }

    @Test func backgroundPhotoPicked_when_the_photo_cannot_be_prepared_then_the_error_is_shown() async throws {
        // Given
        let sut = makeSUT()
        backgroundRemover.backgroundPhotoResult = .failure(MockError.anyError)
        let data = try #require(makeImageData())

        // When
        await sut.backgroundPhotoPicked { data }

        // Then
        #expect(sut.isBackgroundPhotoErrorPresented)
        #expect(sut.edits.background == .white)
        #expect(sut.backgrounds == ProductImageBackground.presets)
    }

    @Test func isSaveEnabled_when_a_background_photo_is_loading_then_saving_is_disabled_until_the_photo_is_applied() async throws {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        let photo = ProductImageBackgroundPhoto(image: .empty())
        backgroundRemover.backgroundPhotoResult = .success(photo)
        let data = try #require(makeImageData())
        var wasSaveEnabledWhileLoading: Bool?
        backgroundRemover.onPrepareBackground = {
            wasSaveEnabledWhileLoading = sut.isSaveEnabled
        }
        #expect(sut.isSaveEnabled)

        // When
        await sut.backgroundPhotoPicked { data }
        await waitUntilEditsAreApplied(on: sut)

        // Then
        #expect(wasSaveEnabledWhileLoading == false)
        #expect(sut.isSaveEnabled)
        #expect(backgroundRemover.receivedEdits.last == ProductImageEdits(background: .photo(photo)))
    }

    @Test func isSaveEnabled_when_a_background_photo_fails_to_load_then_saving_is_enabled_again() async throws {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        backgroundRemover.backgroundPhotoResult = .failure(MockError.anyError)
        let data = try #require(makeImageData())

        // When
        await sut.backgroundPhotoPicked { data }

        // Then
        #expect(sut.isSaveEnabled)
        #expect(sut.image === processedImage)
    }

    @Test func saveTapped_when_a_background_photo_is_loading_then_nothing_happens() async throws {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        backgroundRemover.backgroundPhotoResult = .success(ProductImageBackgroundPhoto(image: .empty()))
        let data = try #require(makeImageData())
        backgroundRemover.onPrepareBackground = {
            sut.saveTapped()
        }

        // When
        await sut.backgroundPhotoPicked { data }

        // Then
        #expect(recorder.outcomes.isEmpty)
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_completed"])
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
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_completed",
                                                     "product_image_editor_tool_selected",
                                                     "product_image_remove_background_error"])
        #expect(analyticsProvider.receivedProperties.last?["error_step"] as? String == "edit_render")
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
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_completed",
                                                     "product_image_remove_background_save_button_tapped"])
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
        #expect(analyticsProvider.receivedEvents.contains("product_image_remove_background_save_button_tapped") == false)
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
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_completed"])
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
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_completed",
                                                     "product_image_remove_background_discarded"])
    }

    // MARK: - Analytics

    @Test func removeBackground_when_processing_succeeds_then_it_tracks_completed_with_the_duration() async throws {
        // Given
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .success(processedImage)
        let sut = makeSUT()

        // When
        await sut.removeBackground()

        // Then
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_completed"])
        let duration = try #require(analyticsProvider.receivedProperties.first?["duration"] as? Double)
        #expect(duration >= 0)
    }

    @Test func removeBackground_when_it_succeeds_after_the_screen_is_left_then_completed_is_not_tracked() async {
        // Given
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .success(processedImage)
        let sut = makeSUT()
        sut.cancelTapped()

        // When
        await sut.removeBackground()

        // Then
        #expect(analyticsProvider.receivedEvents == ["product_image_remove_background_discarded"])
    }

    @Test(arguments: [(ProductImageEditorTool.background, "background"),
                      (.enhance, "enhance"),
                      (.exposure, "exposure"),
                      (.contrast, "contrast"),
                      (.saturation, "saturation"),
                      (.shadow, "shadow")])
    func toolTapped_when_a_tool_is_tapped_for_the_first_time_then_it_tracks_the_tool(tool: ProductImageEditorTool, expectedValue: String) {
        // Given
        let sut = makeSUT()

        // When
        sut.toolTapped(tool)

        // Then
        #expect(analyticsProvider.receivedEvents == ["product_image_editor_tool_selected"])
        #expect(analyticsProvider.receivedProperties.first?["tool"] as? String == expectedValue)
    }

    @Test func toolTapped_when_tools_are_tapped_again_then_each_tool_is_tracked_once() {
        // Given
        let sut = makeSUT()

        // When
        sut.toolTapped(.enhance)
        sut.toolTapped(.shadow)
        sut.toolTapped(.enhance)
        sut.toolTapped(.shadow)

        // Then
        #expect(analyticsProvider.receivedEvents == ["product_image_editor_tool_selected", "product_image_editor_tool_selected"])
        #expect(analyticsProvider.receivedProperties.compactMap { $0["tool"] as? String } == ["enhance", "shadow"])
    }

    @Test func saveTapped_when_no_edits_were_made_then_it_tracks_the_tools_as_off() async throws {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()

        // When
        sut.saveTapped()

        // Then
        let properties = try #require(properties(of: "product_image_remove_background_save_button_tapped"))
        #expect(properties["enhance_on"] as? Bool == false)
        #expect(properties["enhance_amount"] as? Double == 0)
        #expect(properties["shadow_on"] as? Bool == false)
        #expect(properties["shadow_amount"] as? Double == 0)
        #expect(properties["exposure"] as? Double == 0)
        #expect(properties["contrast"] as? Double == 0)
        #expect(properties["saturation"] as? Double == 0)
        #expect(properties["background"] as? String == "white")
        #expect(properties["save_mode"] as? String == "copy")
    }

    @Test func saveTapped_when_edits_were_made_then_it_tracks_the_edits_that_are_saved() async throws {
        // Given
        let sut = await makeSUTWithBackgroundRemoved(replacesExistingImage: true)
        sut.toolTapped(.enhance)
        sut.toolTapped(.shadow)
        sut.setAmount(0.126, of: .shadow)
        sut.setAmount(-0.5, of: .exposure)
        sut.setAmount(0.25, of: .contrast)
        sut.setAmount(1, of: .saturation)
        sut.edits.background = .color(.lightGray)
        await waitUntilEditsAreApplied(on: sut)

        // When
        sut.saveTapped()

        // Then
        let properties = try #require(properties(of: "product_image_remove_background_save_button_tapped"))
        #expect(properties["enhance_on"] as? Bool == true)
        #expect(properties["enhance_amount"] as? Double == 1)
        #expect(properties["shadow_on"] as? Bool == true)
        #expect(properties["shadow_amount"] as? Double == 0.13)
        #expect(properties["exposure"] as? Double == -0.5)
        #expect(properties["contrast"] as? Double == 0.25)
        #expect(properties["saturation"] as? Double == 1)
        #expect(properties["background"] as? String == "light_gray")
        #expect(properties["save_mode"] as? String == "replace")
    }

    @Test func saveTapped_when_a_tool_was_turned_off_again_then_it_tracks_the_tool_as_off() async throws {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        sut.toolTapped(.enhance)
        sut.setAmount(0, of: .enhance)
        await waitUntilEditsAreApplied(on: sut)

        // When
        sut.saveTapped()

        // Then
        let properties = try #require(properties(of: "product_image_remove_background_save_button_tapped"))
        #expect(properties["enhance_on"] as? Bool == false)
        #expect(properties["enhance_amount"] as? Double == 0)
    }

    @Test(arguments: [(ProductImageBackground.color(.charcoal), "charcoal"),
                      (.pattern(.spotlight), "spotlight"),
                      (.pattern(.checkerboard), "checkerboard"),
                      (.photo(ProductImageBackgroundPhoto(image: .empty())), "photo")])
    func saveTapped_when_a_background_is_chosen_then_it_tracks_the_background(background: ProductImageBackground, expectedValue: String) async throws {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        sut.edits.background = background
        await waitUntilEditsAreApplied(on: sut)

        // When
        sut.saveTapped()

        // Then
        let properties = try #require(properties(of: "product_image_remove_background_save_button_tapped"))
        #expect(properties["background"] as? String == expectedValue)
    }

    @Test func discard_when_result_is_available_then_it_tracks_the_edits_and_that_the_result_was_shown() async throws {
        // Given
        let sut = await makeSUTWithBackgroundRemoved()
        sut.toolTapped(.shadow)
        await waitUntilEditsAreApplied(on: sut)

        // When
        sut.discard()

        // Then
        let properties = try #require(properties(of: "product_image_remove_background_discarded"))
        #expect(properties["result_shown"] as? Bool == true)
        #expect(properties["shadow_on"] as? Bool == true)
        #expect(properties["shadow_amount"] as? Double == 0.35)
        #expect(properties["enhance_on"] as? Bool == false)
        #expect(properties["background"] as? String == "white")
    }

    @Test func cancelTapped_when_result_is_not_available_then_it_tracks_that_the_result_was_not_shown() throws {
        // Given
        let sut = makeSUT()

        // When
        sut.cancelTapped()

        // Then
        let properties = try #require(properties(of: "product_image_remove_background_discarded"))
        #expect(properties["result_shown"] as? Bool == false)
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

    func makeSUTWithBackgroundRemoved(replacesExistingImage: Bool = false) async -> ProductImageEditorViewModel {
        imageLoader.requestImageStubbedResponse = originalImage
        backgroundRemover.result = .success(processedImage)
        let sut = makeSUT(replacesExistingImage: replacesExistingImage)
        await sut.removeBackground()
        return sut
    }

    func makeImageData() -> Data? {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { context in
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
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

    func properties(of event: String) -> [AnyHashable: Any]? {
        guard let index = analyticsProvider.receivedEvents.firstIndex(of: event) else {
            return nil
        }
        return analyticsProvider.receivedProperties[index]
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
