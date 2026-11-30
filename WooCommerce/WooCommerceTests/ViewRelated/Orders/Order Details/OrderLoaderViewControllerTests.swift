import Testing
import UIKit
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.serialized)
struct OrderLoaderViewControllerTests {
    @Test
    func test_loading_order_when_retrieval_fails_then_title_is_cleared() async throws {
        // Given
        let originalStores = ServiceLocator.stores
        let stores = MockStoresManager(sessionManager: .testingInstance)
        ServiceLocator.setStores(stores)
        defer { ServiceLocator.setStores(originalStores) }
        stubRetrieveOrder(in: stores, failures: 1)
        let loader = OrderLoaderViewController(orderID: 4856, siteID: 123)

        // When
        loader.loadViewIfNeeded()
        try await waitUntil { loader.view.firstSubview(ofType: OverlayMessageView.self) != nil }

        // Then
        #expect(loader.title == nil)
    }

    @Test
    func test_retry_when_previous_load_failed_then_title_shows_loading_again() async throws {
        // Given
        let originalStores = ServiceLocator.stores
        let stores = MockStoresManager(sessionManager: .testingInstance)
        ServiceLocator.setStores(stores)
        defer { ServiceLocator.setStores(originalStores) }
        stubRetrieveOrder(in: stores, failures: 1)
        let loader = OrderLoaderViewController(orderID: 4856, siteID: 123)
        loader.loadViewIfNeeded()
        try await waitUntil { loader.view.firstSubview(ofType: OverlayMessageView.self) != nil }
        let overlay = try #require(loader.view.firstSubview(ofType: OverlayMessageView.self))

        // When
        overlay.buttonWasPressed()

        // Then
        #expect(loader.title == "Loading Order")
    }
}

@MainActor
private extension OrderLoaderViewControllerTests {
    /// Fails the first `failures` calls to `retrieveOrder`; later calls never complete and stay loading.
    func stubRetrieveOrder(in stores: MockStoresManager, failures: Int) {
        var remainingFailures = failures
        stores.whenReceivingAction(ofType: OrderAction.self) { action in
            guard case let .retrieveOrder(_, _, onCompletion) = action, remainingFailures > 0 else {
                return
            }
            remainingFailures -= 1
            onCompletion(nil, NSError(domain: "test", code: 500))
        }
    }

    func waitUntil(_ condition: @escaping @MainActor () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() {
                return
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(condition())
    }
}
