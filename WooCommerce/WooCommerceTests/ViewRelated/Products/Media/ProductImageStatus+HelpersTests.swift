import Photos
import XCTest

@testable import WooCommerce
@testable import Yosemite

final class ProductImageStatus_HelpersTests: XCTestCase {

    private let siteID: Int64 = 1234
    private let productID = ProductOrVariationID.product(id: 5678)

    // MARK: - `images`

    func testImagesReturnsEmptyIfThereAreNoRemoteImages() {
        let statuses: [ProductImageStatus] = [
            .uploading(asset: .phAsset(asset: PHAsset()), siteID: siteID, productID: productID)
        ]
        XCTAssertEqual(statuses.images, [])
    }

    func testImagesReturnsProductImagesIfThereAreRemoteImages() {
        let productImage = ProductImage(imageID: 17, dateCreated: Date(), dateModified: Date(), src: "", name: nil, alt: nil)

        let statuses: [ProductImageStatus] = [
            .uploading(asset: .phAsset(asset: PHAsset()), siteID: siteID, productID: productID),
            .remote(image: productImage, siteID: siteID, productID: productID)
        ]
        XCTAssertEqual(statuses.images, [productImage])
    }

    // MARK: - `imageIndex`

    func test_imageIndex_when_an_upload_follows_the_remote_images_then_it_is_the_position_of_the_remote_image() {
        // Given
        let firstImage = ProductImage.fake().copy(imageID: 17)
        let secondImage = ProductImage.fake().copy(imageID: 18)
        let statuses: [ProductImageStatus] = [
            .remote(image: firstImage, siteID: siteID, productID: productID),
            .remote(image: secondImage, siteID: siteID, productID: productID),
            .uploading(asset: .phAsset(asset: PHAsset()), siteID: siteID, productID: productID)
        ]

        // Then
        XCTAssertEqual(statuses.imageIndex(ofStatusAt: 0), 0)
        XCTAssertEqual(statuses.imageIndex(ofStatusAt: 1), 1)
    }

    func test_imageIndex_when_uploads_are_before_and_between_the_remote_images_then_only_earlier_remote_images_count() {
        // Given
        let firstImage = ProductImage.fake().copy(imageID: 17)
        let secondImage = ProductImage.fake().copy(imageID: 18)
        let statuses: [ProductImageStatus] = [
            .uploading(asset: .phAsset(asset: PHAsset()), siteID: siteID, productID: productID),
            .remote(image: firstImage, siteID: siteID, productID: productID),
            .uploadFailure(asset: .phAsset(asset: PHAsset()), error: MediaActionError.unknown, siteID: siteID, productID: productID),
            .remote(image: secondImage, siteID: siteID, productID: productID)
        ]

        // Then
        XCTAssertEqual(statuses.imageIndex(ofStatusAt: 1), 0)
        XCTAssertEqual(statuses.imageIndex(ofStatusAt: 3), 1)
    }

    // MARK: - `hasPendingUpload`

    func testHasPendingUploadWithNoImages() {
        let statuses: [ProductImageStatus] = []
        XCTAssertFalse(statuses.hasPendingUpload)
    }

    func testHasPendingUploadWithAllRemoteImages() {
        let productImage = ProductImage(imageID: 17, dateCreated: Date(), dateModified: Date(), src: "", name: nil, alt: nil)

        let statuses: [ProductImageStatus] = [.remote(image: productImage, siteID: siteID, productID: productID),
                                              .remote(image: productImage, siteID: siteID, productID: productID)]
        XCTAssertFalse(statuses.hasPendingUpload)
    }

    func testHasPendingUploadWithBothStatusTypes() {
        let productImage = ProductImage(imageID: 17, dateCreated: Date(), dateModified: Date(), src: "", name: nil, alt: nil)

        let statuses: [ProductImageStatus] = [
            .uploading(asset: .phAsset(asset: PHAsset()), siteID: siteID, productID: productID),
            .remote(image: productImage, siteID: siteID, productID: productID)
        ]
        XCTAssertTrue(statuses.hasPendingUpload)
    }

    // MARK: - `dragItemIdentifier`

    func test_dragItemIdentifier_is_correct_for_remote_image() {
        // Given
        let productImage = ProductImage(imageID: 17, dateCreated: Date(), dateModified: Date(), src: "", name: nil, alt: nil)
        let status = ProductImageStatus.remote(image: productImage, siteID: siteID, productID: productID)
        let expectedIdentifier = "\(17)"

        // When
        let obtainedIdentifier = status.dragItemIdentifier

        // Then
        XCTAssertEqual(obtainedIdentifier, expectedIdentifier)
    }

    func test_dragItemIdentifier_is_correct_for_uploading_asset() {
        // Given
        let asset = PHAsset()
        let status = ProductImageStatus.uploading(asset: .phAsset(asset: asset), siteID: siteID, productID: productID)
        let expectedIdentifier = asset.identifier()

        // When
        let obtainedIdentifier = status.dragItemIdentifier

        // Then
        XCTAssertEqual(obtainedIdentifier, expectedIdentifier)
    }
}
