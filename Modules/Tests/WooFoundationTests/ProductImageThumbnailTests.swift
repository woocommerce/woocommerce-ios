import Kingfisher
import SwiftUI
import Testing
@testable import WooFoundation

@MainActor
struct ProductImageThumbnailTests {
    @Test
    func test_imageProcessor_when_downsamplesImageData_then_downsamples_without_decoding_the_full_image() {
        // Given: long product lists opt in to keep peak memory low on a cold scroll
        let thumbnail = makeThumbnail(downsamplesImageData: true)

        // When
        let processor = thumbnail.imageProcessor

        // Then
        #expect(processor is DownsamplingImageProcessor)
    }

    @Test
    func test_imageProcessor_by_default_then_keeps_resizing_for_existing_screens() {
        // Given
        let thumbnail = makeThumbnail(downsamplesImageData: false)

        // When
        let processor = thumbnail.imageProcessor

        // Then: other screens keep the aspect-fill resize they render with today
        #expect(processor is ResizingImageProcessor)
    }
}

private extension ProductImageThumbnailTests {
    func makeThumbnail(downsamplesImageData: Bool) -> ProductImageThumbnail<EmptyView> {
        ProductImageThumbnail(productImageURL: nil,
                              productImageSize: 48,
                              scale: 1,
                              foregroundColor: .primary,
                              downsamplesImageData: downsamplesImageData) {
            EmptyView()
        }
    }
}
