import Testing
import UIKit
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.serialized)
struct OrderLoaderViewControllerTests {
    @Test
    func test_loading_order_when_it_fails_then_title_is_cleared_until_retry() async throws {
        // Given only the first load fails; later loads never complete, so the loader stays loading.
        let originalStores = ServiceLocator.stores
        let stores = MockStoresManager(sessionManager: .testingInstance)
        ServiceLocator.setStores(stores)
        defer { ServiceLocator.setStores(originalStores) }
        var hasFailed = false
        stores.whenReceivingAction(ofType: OrderAction.self) { action in
            guard case let .refreshOrderIfModified(_, _, onCompletion) = action, !hasFailed else {
                return
            }
            hasFailed = true
            onCompletion(nil, NSError(domain: "load failed", code: 500))
        }
        let loader = OrderLoaderViewController(orderID: 987654, siteID: 123)

        // When
        loader.loadViewIfNeeded()
        var overlay: OverlayMessageView?
        for _ in 0..<100 where overlay == nil {
            try await Task.sleep(for: .milliseconds(10))
            overlay = loader.view.firstSubview(ofType: OverlayMessageView.self)
        }

        // Then
        #expect(loader.title == nil)

        // When
        try #require(overlay).buttonWasPressed()

        // Then
        #expect(loader.title == "Loading Order")
    }
}
