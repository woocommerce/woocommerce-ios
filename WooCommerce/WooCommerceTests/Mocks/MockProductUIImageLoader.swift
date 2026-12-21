import Combine
import Photos
import UIKit
import Yosemite
@testable import WooCommerce

final class MockProductUIImageLoader: ProductUIImageLoader {
    var imageRequestedForProductImage: Yosemite.ProductImage?
    var requestImageStubbedResponse: UIImage?

    @MainActor
    func requestImage(productImage: ProductImage) async throws -> UIImage {
        imageRequestedForProductImage = productImage
        if let requestImageStubbedResponse {
            return requestImageStubbedResponse
        } else {
            throw MockError.anyError
        }
    }

    func requestImage(
        productImage: Yosemite.ProductImage,
        targetSize: CGSize?,
        completion: @escaping (UIImage?) -> Void
    ) throws -> (any Cancellable)? {
        // no-op
        return nil
    }

    func requestImage(asset: PHAsset, targetSize: CGSize, completion: @escaping (UIImage) -> Void) {
        // no-op
    }

    func requestImage(asset: PHAsset, targetSize: CGSize, skipsDegradedImage: Bool, completion: @escaping (UIImage) -> Void) {
        // no-op
    }
}
