import Foundation
import XCTest
import Yosemite
import YosemiteTestHelpers

@testable import WooCommerce

/// Tests for `PriceInputViewController`.
///
final class PriceInputViewControllerTests: XCTestCase {
    private let sampleSiteID: Int64 = 123
    private var storesManager: MockStoresManager!

    override func setUp() {
        super.setUp()
        storesManager = MockStoresManager(sessionManager: .makeForTesting())
    }

    override func tearDown() {
        storesManager = nil
        super.tearDown()
    }

    @MainActor
    func test_view_controller_displays_notice_on_selected_regular_price_is_less_than_sale_price_validation_error() throws {
        // Given
        let noticePresenter = MockNoticePresenter()
        let sampleProduct1 = Product.fake().copy(productID: 1, dateOnSaleStart: Date(), dateOnSaleEnd: Date(), regularPrice: "100", salePrice: "42")
        let listViewModel = makeListViewModel(selecting: sampleProduct1)

        let viewModel = PriceInputViewModel(productListViewModel: listViewModel)
        let viewController = PriceInputViewController(viewModel: viewModel, noticePresenter: noticePresenter)

        // When
        _ = try XCTUnwrap(viewController.view)
        viewModel.handlePriceChange("24")
        viewModel.applyButtonTapped()

        waitUntil {
            noticePresenter.queuedNotices.count == 1
        }

        // Then
        let notice = try XCTUnwrap(noticePresenter.queuedNotices.first)
        XCTAssertEqual(notice.feedbackType, .error)
    }

    @MainActor
    func test_view_controller_displays_notice_on_no_regular_price_validation_error() throws {
        // Given
        let noticePresenter = MockNoticePresenter()
        let sampleProduct1 = Product.fake().copy(productID: 1, dateOnSaleStart: Date(), dateOnSaleEnd: Date(), regularPrice: "100", salePrice: "42")
        let listViewModel = makeListViewModel(selecting: sampleProduct1)

        let viewModel = PriceInputViewModel(productListViewModel: listViewModel)
        let viewController = PriceInputViewController(viewModel: viewModel, noticePresenter: noticePresenter)

        // When
        _ = try XCTUnwrap(viewController.view)
        viewModel.handlePriceChange("")
        viewModel.applyButtonTapped()

        waitUntil {
            noticePresenter.queuedNotices.count == 1
        }

        // Then
        let notice = try XCTUnwrap(noticePresenter.queuedNotices.first)
        XCTAssertEqual(notice.feedbackType, .error)
    }

    /// Selection is read back from storage, so the product is stored for the sample site.
    @MainActor
    private func makeListViewModel(selecting product: Product) -> ProductListViewModel {
        let storage = MockStorageManager()
        let storedProduct = product.copy(siteID: sampleSiteID)
        storage.performAndSave({ storage in
            storage.insertNewObject(ofType: StorageProduct.self).update(with: storedProduct)
        }, completion: nil, on: .main)
        let listViewModel = ProductListViewModel(siteID: sampleSiteID, stores: storesManager, storageManager: storage)
        listViewModel.selectProduct(product)
        return listViewModel
    }
}
