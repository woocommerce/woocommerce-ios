import Testing
import UIKit
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.serialized)
struct ProductLoaderViewControllerTests {
    @Test
    func test_loading_product_when_retrieval_fails_then_title_is_cleared() {
        // Given
        let originalStores = ServiceLocator.stores
        let stores = MockStoresManager(sessionManager: .testingInstance)
        ServiceLocator.setStores(stores)
        defer { ServiceLocator.setStores(originalStores) }
        stubRetrieveProduct(in: stores, results: [.failure(NSError(domain: "test", code: 500))])
        let loader = ProductLoaderViewController(model: .product(productID: 12), siteID: 123, forceReadOnly: false)

        // When
        loader.loadViewIfNeeded()

        // Then
        #expect(loader.title == nil)
    }

    @Test
    func test_loading_product_when_product_is_not_found_then_title_is_cleared() {
        // Given
        let originalStores = ServiceLocator.stores
        let stores = MockStoresManager(sessionManager: .testingInstance)
        ServiceLocator.setStores(stores)
        defer { ServiceLocator.setStores(originalStores) }
        stubRetrieveProduct(in: stores, results: [.failure(ProductLoadError.notFound)])
        let loader = ProductLoaderViewController(model: .product(productID: 11), siteID: 123, forceReadOnly: false)

        // When
        loader.loadViewIfNeeded()

        // Then
        #expect(loader.title == nil)
    }

    @Test
    func test_retry_when_previous_load_failed_then_title_shows_loading_again() throws {
        // Given
        let originalStores = ServiceLocator.stores
        let stores = MockStoresManager(sessionManager: .testingInstance)
        ServiceLocator.setStores(stores)
        defer { ServiceLocator.setStores(originalStores) }
        stubRetrieveProduct(in: stores, results: [.failure(NSError(domain: "test", code: 500))])
        let loader = ProductLoaderViewController(model: .product(productID: 12), siteID: 123, forceReadOnly: false)
        loader.loadViewIfNeeded()
        let overlay = try #require(loader.children.first { $0 is EmptyStateViewController })
        let retryButton = try #require(overlay.view.firstSubview(ofType: UIButton.self))

        // When
        retryButton.sendActions(for: .touchUpInside)

        // Then
        #expect(loader.title == "Loading Product")
    }
}

@MainActor
private extension ProductLoaderViewControllerTests {
    /// Completes each `retrieveProduct` with the next result; later calls never complete and stay loading.
    func stubRetrieveProduct(in stores: MockStoresManager, results: [Result<Product, Error>]) {
        var pendingResults = results
        stores.whenReceivingAction(ofType: ProductAction.self) { action in
            guard case let .retrieveProduct(_, _, onCompletion) = action, pendingResults.isEmpty == false else {
                return
            }
            onCompletion(pendingResults.removeFirst())
        }
    }
}
