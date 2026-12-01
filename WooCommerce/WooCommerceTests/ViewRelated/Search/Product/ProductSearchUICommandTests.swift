import SwiftUI
import XCTest

@testable import WooCommerce
import Yosemite
import protocol WooFoundation.Analytics
import protocol Experiments.FeatureFlagService

@MainActor
final class ProductSearchUICommandTests: XCTestCase {
    private let sampleSiteID: Int64 = 134
    private var analyticsProvider: MockAnalyticsProvider!
    private var analytics: WooAnalytics!

    override func setUp() {
        super.setUp()
        analyticsProvider = MockAnalyticsProvider()
        analytics = WooAnalytics(analyticsProvider: analyticsProvider)
    }

    override func tearDown() {
        analytics = nil
        analyticsProvider = nil
        super.tearDown()
    }

    // MARK: - `createHeaderView`

    func test_createHeaderView_returns_a_non_nil_view() {
        // When
        let command = ProductSearchUICommand(siteID: sampleSiteID)

        // Then
        XCTAssertNotNil(command.createHeaderView())
    }

    func test_createHeaderView_when_storeDesignSystem_is_on_and_SKU_is_selected_then_results_reload_with_the_SKU_filter() throws {
        // Given
        let featureFlagService = MockFeatureFlagService()
        featureFlagService.isFeatureFlagEnabledReturnValue[.storeDesignSystem] = true
        let command = ProductSearchUICommand(siteID: sampleSiteID, featureFlagService: featureFlagService)
        var resynchronizeCount = 0
        command.resynchronizeModels = { resynchronizeCount += 1 }
        let headerView = command.createHeaderView()
        let header = try XCTUnwrap(headerView?.next as? UIHostingController<ProductSearchFilterHeader>)

        // When
        header.rootView.onSelect(.sku)

        // Then
        XCTAssertEqual(resynchronizeCount, 1)
        XCTAssertEqual(command.searchResultsPredicate(keyword: "🍁")?.predicateFormat,
                       "SUBQUERY(searchResults, $result, $result.keyword == \"🍁\" AND $result.filterKey == \"sku\").@count > 0")
    }

    func test_createHeaderView_when_storeDesignSystem_is_off_then_keeps_the_system_segmented_control() throws {
        // Given
        let featureFlagService = MockFeatureFlagService()
        featureFlagService.isFeatureFlagEnabledReturnValue[.storeDesignSystem] = false
        let command = ProductSearchUICommand(siteID: sampleSiteID, featureFlagService: featureFlagService)

        // When
        let headerView = try XCTUnwrap(command.createHeaderView())

        // Then
        XCTAssertTrue(headerView.subviews.first is UISegmentedControl)
    }

    // MARK: - `searchResultsPredicate`

    func test_searchResultsPredicate_is_nil_when_keyword_is_empty() {
        // Given
        let command = ProductSearchUICommand(siteID: sampleSiteID)

        // When
        let predicate = command.searchResultsPredicate(keyword: "")

        // Then
        XCTAssertNil(predicate)
    }

    func test_searchResultsPredicate_includes_keyword_and_filter_when_keyword_is_not_empty() {
        // Given
        let command = ProductSearchUICommand(siteID: sampleSiteID)

        // When
        let predicate = command.searchResultsPredicate(keyword: "🍁")

        // Then
        XCTAssertEqual(predicate?.predicateFormat,
                       "SUBQUERY(searchResults, $result, $result.keyword == \"🍁\" AND $result.filterKey == \"all\").@count > 0")
    }

    // MARK: - `synchronizeModels`

    func test_synchronizeModels_does_not_dispatch_search_action_when_the_last_keyword_is_the_same_for_the_first_page() {
        // Given
        let stores = MockStoresManager(sessionManager: .testingInstance)
        let command = ProductSearchUICommand(siteID: sampleSiteID, stores: stores)

        var invocationCount = 0
        stores.whenReceivingAction(ofType: ProductAction.self) { action in
            guard case let .searchProducts(_, _, _, _, _, _, _, _, _, _, onCompletion) = action else {
                return XCTFail("Unexpected action: \(action)")
            }
            invocationCount += 1
            onCompletion(.success(false))
        }

        // When
        // Syncing models for the first time for the first page.
        waitFor { promise in
            command.synchronizeModels(siteID: self.sampleSiteID, keyword: "Melon", pageNumber: 1, pageSize: 10) { _ in
                promise(())
            }
        }
        XCTAssertEqual(invocationCount, 1)

        // Syncing models for the same keyword for the second time for the first page.
        waitFor { promise in
            command.synchronizeModels(siteID: self.sampleSiteID, keyword: "Melon", pageNumber: 1, pageSize: 10) { _ in
                promise(())
            }
        }
        XCTAssertEqual(invocationCount, 1)

        // Syncing models for the same keyword for the third time, but for the second page.
        waitFor { promise in
            command.synchronizeModels(siteID: self.sampleSiteID, keyword: "Melon", pageNumber: 2, pageSize: 10) { _ in
                promise(())
            }
        }
        XCTAssertEqual(invocationCount, 2)
    }

    func test_synchronizeModels_does_not_dispatch_search_action_when_keyword_is_empty() {
        // Given
        let stores = MockStoresManager(sessionManager: .testingInstance)
        let command = ProductSearchUICommand(siteID: sampleSiteID)

        var invocationCount = 0
        stores.whenReceivingAction(ofType: ProductAction.self) { action in
            guard case let .searchProducts(_, _, _, _, _, _, _, _, _, _, onCompletion) = action else {
                return XCTFail("Unexpected action: \(action)")
            }
            invocationCount += 1
            onCompletion(.success(false))
        }

        // When
        waitFor { promise in
            command.synchronizeModels(siteID: self.sampleSiteID, keyword: "", pageNumber: 1, pageSize: 10) { _ in
                promise(())
            }
        }

        // Then
        XCTAssertEqual(invocationCount, 0)
    }

    // MARK: - Analytics

    func test_productListSearched_is_tracked_when_synchronizing_models() throws {
        // Given
        let stores = MockStoresManager(sessionManager: .testingInstance)
        let command = ProductSearchUICommand(siteID: sampleSiteID, stores: stores, analytics: analytics)
        stores.whenReceivingAction(ofType: ProductAction.self) { action in
            guard case let .searchProducts(_, _, _, _, _, _, _, _, _, _, onCompletion) = action else {
                return XCTFail("Unexpected action: \(action)")
            }
            onCompletion(.success(false))
        }

        // When
        waitFor { promise in
            command.synchronizeModels(siteID: self.sampleSiteID, keyword: "coffee", pageNumber: 1, pageSize: 10) { _ in
                promise(())
            }
        }

        // Then
        let event = try XCTUnwrap(analyticsProvider.receivedEvents.first)
        XCTAssertEqual(event, "product_list_searched")
        let eventProperties = try XCTUnwrap(analyticsProvider.receivedProperties.first)
        XCTAssertEqual(eventProperties["filter"] as? String, "all")
    }

    // MARK: - Split view support

    func test_hideNavigationBar_when_using_product_search_then_is_false() {
        // Given
        let command = ProductSearchUICommand(siteID: sampleSiteID)

        // Then
        XCTAssertFalse(command.hideNavigationBar)
    }

    func test_didSelectSearchResult_ends_editing_before_invoking_onProductSelection() {
        // Given
        let product = Product.fake()
        let view = EndEditingSpyView()
        let viewController = UIViewController()
        viewController.view = view
        var editingHadEndedWhenProductWasSelected = false
        let command = ProductSearchUICommand(siteID: sampleSiteID,
                                             onProductSelection: { _ in
            editingHadEndedWhenProductWasSelected = view.didEndEditing
        }, onCancel: {})

        // When
        command.didSelectSearchResult(model: product, from: viewController, reloadData: {}, updateActionButton: {})

        // Then
        XCTAssertTrue(editingHadEndedWhenProductWasSelected)
    }

    func test_onProductSelection_is_invoked_when_didSelectSearchResult_is_called() throws {
        // Given
        let product = Product.fake().copy(name: "Product")

        // When
        let selectedProduct = waitFor { promise in
            let command = ProductSearchUICommand(siteID: self.sampleSiteID, onProductSelection: { product in
                promise(product)
            }, onCancel: {})
            command.didSelectSearchResult(model: product, from: .init(), reloadData: {}, updateActionButton: {})
        }

        // Then
        XCTAssertEqual(selectedProduct, product)
    }

    func test_onCancel_is_invoked_when_cancel_is_called() throws {
        waitFor { promise in
            let command = ProductSearchUICommand(siteID: self.sampleSiteID,
                                                 onProductSelection: { _ in },
                                                 onCancel: {
                // Then
                promise(())
            })
            // When
            command.cancel(from: .init())
        }
    }

    func test_shouldDeselectSearchResultOnSelection_is_false() throws {
        // Given
        let command = ProductSearchUICommand(siteID: self.sampleSiteID,
                                             onProductSelection: { _ in },
                                             onCancel: {})

        // Then
        XCTAssertFalse(command.shouldDeselectSearchResultOnSelection())
    }
}

private final class EndEditingSpyView: UIView {
    private(set) var didEndEditing = false

    override func endEditing(_ force: Bool) -> Bool {
        didEndEditing = true
        return super.endEditing(force)
    }
}

private extension ProductSearchUICommand {
    convenience init(siteID: Int64,
                     stores: StoresManager = ServiceLocator.stores,
                     analytics: Analytics = ServiceLocator.analytics,
                     featureFlagService: FeatureFlagService = ServiceLocator.featureFlagService) {
        self.init(siteID: siteID,
                  stores: stores,
                  analytics: analytics,
                  featureFlagService: featureFlagService,
                  onProductSelection: { _ in },
                  onCancel: {})
    }
}
