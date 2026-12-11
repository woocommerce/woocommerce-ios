import UIKit
@testable import WooCommerce

/// Only used from the main actor in tests, which is what makes the unchecked conformance safe.
final class MockProductImageBackgroundRemover: ProductImageBackgroundRemoverProtocol, @unchecked Sendable {
    var result: Result<UIImage, Error> = .failure(ProductImageBackgroundRemoverError.processingFailed)
    private(set) var receivedImages: [UIImage] = []

    func removeBackground(from image: UIImage) async throws -> UIImage {
        receivedImages.append(image)
        return try result.get()
    }
}
