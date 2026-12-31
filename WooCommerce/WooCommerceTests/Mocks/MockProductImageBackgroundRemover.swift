import CoreImage
import UIKit
@testable import WooCommerce

@MainActor
final class MockProductImageBackgroundRemover: ProductImageBackgroundRemoverProtocol {
    /// A failure is thrown when the subject is looked for, and a success is what every render returns.
    var result: Result<UIImage, Error> = .failure(ProductImageBackgroundRemoverError.processingFailed)
    /// Called while a render is running, to change things before it returns.
    var onRender: (() -> Void)?
    private(set) var receivedImages: [UIImage] = []
    private(set) var receivedEdits: [ProductImageEdits] = []

    var backgroundPhotoResult: Result<ProductImageBackgroundPhoto, Error> = .failure(ProductImageBackgroundRemoverError.processingFailed)
    private(set) var receivedBackgroundImages: [UIImage] = []
    /// Called while a photo is being prepared, to check things before it returns.
    var onPrepareBackground: (() -> Void)?
    var thumbnailResult: Result<UIImage, Error> = .failure(ProductImageBackgroundRemoverError.processingFailed)

    func prepare(_ image: UIImage) async throws -> ProductImageCutout {
        receivedImages.append(image)
        _ = try result.get()
        return ProductImageCutout(source: .empty(), enhancedSource: .empty(), mask: .empty(), subjectBounds: .zero)
    }

    func render(_ cutout: ProductImageCutout, edits: ProductImageEdits) async throws -> UIImage {
        receivedEdits.append(edits)
        onRender?()
        return try result.get()
    }

    func prepareBackground(_ image: UIImage) async throws -> ProductImageBackgroundPhoto {
        receivedBackgroundImages.append(image)
        onPrepareBackground?()
        return try backgroundPhotoResult.get()
    }

    func thumbnail(of background: ProductImageBackground) async throws -> UIImage {
        try thumbnailResult.get()
    }
}
