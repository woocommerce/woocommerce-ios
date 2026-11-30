import Testing
import UIKit
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.serialized)
struct ProductLoaderViewControllerTests {
    @Test(arguments: [NSError(domain: "load failed", code: 500), ProductLoadError.notFound] as [Error])
    func test_loading_product_when_it_fails_or_was_deleted_then_title_is_cleared(error: Error) {
        // Given
        let originalStores = ServiceLocator.stores
        defer { ServiceLocator.setStores(originalStores) }
        let loader = makeLoader(failingWith: error)

        // When
        loader.loadViewIfNeeded()

        // Then
        #expect(loader.title == nil)
    }

    @Test
    func test_retry_when_previous_load_failed_then_title_shows_loading_again() throws {
        // Given
        let originalStores = ServiceLocator.stores
        defer { ServiceLocator.setStores(originalStores) }
        let loader = makeLoader(failingWith: NSError(domain: "load failed", code: 500))
        loader.loadViewIfNeeded()
        let overlay = try #require(loader.children.first { $0 is EmptyStateViewController })
        let retryButton = try #require(overlay.view.firstSubview(ofType: UIButton.self))

        // When
        retryButton.sendActions(for: .touchUpInside)

        // Then
        #expect(loader.title == "Loading Product")
    }

    /// Only the first load fails; later loads never complete, so the loader stays loading.
    private func makeLoader(failingWith error: Error) -> ProductLoaderViewController {
        let stores = MockStoresManager(sessionManager: .testingInstance)
        ServiceLocator.setStores(stores)
        var pendingError: Error? = error
        stores.whenReceivingAction(ofType: ProductAction.self) { action in
            guard case let .retrieveProduct(_, _, onCompletion) = action, let error = pendingError else {
                return
            }
            pendingError = nil
            onCompletion(.failure(error))
        }
        return ProductLoaderViewController(model: .product(productID: 1), siteID: 123, forceReadOnly: false)
    }
}
