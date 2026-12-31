import XCTest
@testable import WooCommerce

@MainActor
final class ExtendedAddProductImageCollectionViewCellTests: XCTestCase {

    private lazy var cell: ExtendedAddProductImageCollectionViewCell? = {
        let nib = Bundle.main.loadNibNamed("ExtendedAddProductImageCollectionViewCell", owner: self, options: nil)
        return nib?.first as? ExtendedAddProductImageCollectionViewCell
    }()

    func testImageViewIsNotEmpty() {
        XCTAssertNotNil(cell?.imageView.image)
    }

    func testImageViewConfiguration() {
        XCTAssertEqual(cell?.imageView.contentMode, .center)
        XCTAssertEqual(cell?.imageView.clipsToBounds, true)
    }

    func testTextLabelStyleIsSetToBody() throws {
        let title = try XCTUnwrap(cell?.title)
        let mockLabel = UILabel()
        mockLabel.applySecondaryBodyStyle()

        XCTAssertEqual(title.font, mockLabel.font)
        XCTAssertEqual(title.textColor, mockLabel.textColor)
        XCTAssertTrue(title.adjustsFontForContentSizeCategory)
    }

    func test_text_label_wraps_over_multiple_lines() throws {
        // Given
        let title = try XCTUnwrap(cell?.title)

        // Then
        XCTAssertEqual(title.numberOfLines, 0)
        XCTAssertEqual(title.lineBreakMode, .byWordWrapping)
    }

    func testVariationAndProductProductImageLabelsDiffer() {
        cell?.configurePlaceholderLabelForProductImages(isVariation: true)
        let variationLabel = cell?.title?.text

        cell?.configurePlaceholderLabelForProductImages(isVariation: false)
        let productLabel = cell?.title?.text

        XCTAssertNotEqual(variationLabel, productLabel)
    }
}
