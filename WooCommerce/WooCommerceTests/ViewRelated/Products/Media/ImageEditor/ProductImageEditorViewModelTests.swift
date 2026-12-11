import Testing
import UIKit
import Yosemite
@testable import WooCommerce

@MainActor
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
        #expect(sut.image === processedImage)
        #expect(sut.isSaveEnabled)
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
