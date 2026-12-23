import Foundation
import XCTest
import TestKit
import Yosemite
import ViewControllerPresentationSpy

import YosemiteTestHelpers
@testable import WooCommerce

final class OrderDetailsViewControllerTests: XCTestCase {
    @MainActor
    func test_products_cell_is_not_visible_on_order_with_no_items() throws {
        // Given
        let order = MockOrders().sampleOrder()
        let (_, viewController) = makeViewController(order: order, usesStoreRenderer: false)

        // When
        _ = try XCTUnwrap(viewController.view)
        viewController.viewWillAppear(false)

        // Then
        let mirror = try Self.mirror(of: viewController)
        let tuple = Self.findCell(type: ProductDetailsTableViewCell.self, on: mirror.tableView)

        XCTAssertNil(tuple)
    }

    @MainActor
    func test_store_renderer_when_disabled_then_keeps_the_table() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        let (_, viewController) = makeViewController(order: order, usesStoreRenderer: false)

        // When
        _ = try XCTUnwrap(viewController.view)

        // Then
        XCTAssertNil(viewController.storeRendererStore)
        XCTAssertFalse(try Self.mirror(of: viewController).tableView.isHidden)
    }

    @MainActor
    func test_store_renderer_when_enabled_then_replaces_the_table_with_the_data_source_sections() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        let (viewModel, viewController) = makeViewController(order: order, usesStoreRenderer: true)

        // When
        _ = try XCTUnwrap(viewController.view)
        viewController.viewWillAppear(false)
        viewModel.reloadSections()

        // Then
        let store = try XCTUnwrap(viewController.storeRendererStore)
        XCTAssertTrue(try Self.mirror(of: viewController).tableView.isHidden)
        XCTAssertEqual(store.sections.map(\.id), Array(viewModel.dataSource.sections.indices))
        XCTAssertTrue(viewModel.dataSource.sections.count > 1)
    }

    @MainActor
    func test_store_renderer_when_order_changes_then_shows_the_new_status() throws {
        // Given
        let order = MockOrders().makeOrder(status: .processing)
        let (viewModel, viewController) = makeViewController(order: order, usesStoreRenderer: true)
        _ = try XCTUnwrap(viewController.view)
        viewController.viewWillAppear(false)
        let store = try XCTUnwrap(viewController.storeRendererStore)

        // When
        viewModel.update(order: order.copy(status: .completed))
        viewModel.reloadSections()

        // Then
        guard case .summary(let summaryViewModel) = store.sections.first?.rows.first?.content else {
            return XCTFail("Expected a summary row")
        }
        XCTAssertEqual(summaryViewModel.presentation.style, .completed)
    }

    @MainActor
    func test_store_renderer_when_custom_fields_row_is_selected_then_pushes_custom_fields_list() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        let viewModel = OrderDetailsViewModel(order: order,
                                              stores: OrderDetailStoreManagerFactory.createManager(order: order),
                                              storageManager: MockStorageManager())
        let viewController = OrderDetailsViewController(viewModel: viewModel, usesStoreRenderer: true)
        let navigationController = UINavigationController(rootViewController: viewController)
        _ = try XCTUnwrap(viewController.view)
        viewController.viewWillAppear(false)
        viewModel.reloadSections()
        let store = try XCTUnwrap(viewController.storeRendererStore)
        let customFieldsRow = try XCTUnwrap(store.sections.flatMap(\.rows).first { viewModel.dataSource.rowAtIndexPath($0.indexPath) == .customFields })

        // When
        store.actions.onRowSelected(customFieldsRow.indexPath)

        // Then
        XCTAssertTrue(navigationController.topViewController is CustomFieldsListHostingController)
    }

    @MainActor
    func test_store_renderer_when_billing_row_is_selected_then_pushes_billing_information() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        let (viewModel, viewController) = makeViewController(order: order, usesStoreRenderer: true)
        let navigationController = UINavigationController(rootViewController: viewController)
        _ = try XCTUnwrap(viewController.view)
        viewController.viewWillAppear(false)
        viewModel.reloadSections()
        let store = try XCTUnwrap(viewController.storeRendererStore)
        let sections = viewModel.dataSource.sections
        let sectionIndex = try XCTUnwrap(sections.firstIndex { $0.rows.contains(.billingDetail) })
        let rowIndex = try XCTUnwrap(sections[sectionIndex].rows.firstIndex(of: .billingDetail))

        // When
        store.actions.onRowSelected(IndexPath(row: rowIndex, section: sectionIndex))

        // Then
        XCTAssertTrue(navigationController.topViewController is BillingInformationViewController)
    }

    @MainActor
    func test_store_renderer_when_tracking_menu_is_requested_then_offers_copy_track_and_destructive_delete() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        let (viewModel, viewController) = makeViewController(order: order, usesStoreRenderer: true)
        _ = try XCTUnwrap(viewController.view)
        viewModel.dataSource.orderTracking = [ShipmentTracking(siteID: order.siteID,
                                                               orderID: order.orderID,
                                                               trackingID: "b1",
                                                               trackingNumber: "1Z-TRACK",
                                                               trackingProvider: "UPS",
                                                               trackingURL: "ups.com/track",
                                                               dateShipped: nil)]
        let store = try XCTUnwrap(viewController.storeRendererStore)

        // When
        let actions = store.actions.menuActions(.tracking(IndexPath(row: 0, section: 0)))

        // Then
        XCTAssertEqual(actions.map(\.title), ["Copy Tracking Number", "Track Shipment", "Delete Tracking"])
        XCTAssertEqual(actions.map(\.isDestructive), [false, false, true])
    }

    @MainActor
    func test_store_renderer_when_tracking_is_gone_then_its_menu_has_no_actions() throws {
        // Given
        let (_, viewController) = makeViewController(order: MockOrders().sampleOrderWithItems(), usesStoreRenderer: true)
        _ = try XCTUnwrap(viewController.view)
        let store = try XCTUnwrap(viewController.storeRendererStore)

        // When
        let actions = store.actions.menuActions(.tracking(IndexPath(row: 0, section: 0)))

        // Then
        XCTAssertTrue(actions.isEmpty)
    }

    @MainActor
    func test_store_renderer_when_shipping_label_menus_are_requested_then_offer_the_same_actions_as_the_action_sheets() throws {
        // Given
        let shippingLabel = ShippingLabel.fake().copy(carrierID: "usps",
                                                      dateCreated: Date(),
                                                      trackingNumber: "9400",
                                                      refund: .some(nil),
                                                      commercialInvoiceURL: "https://example.com/invoice.pdf")
        let (_, viewController) = makeViewController(order: MockOrders().sampleOrderWithItems(), usesStoreRenderer: true)
        _ = try XCTUnwrap(viewController.view)
        let store = try XCTUnwrap(viewController.storeRendererStore)

        // When
        let productsActions = store.actions.menuActions(.products)
        let labelActions = store.actions.menuActions(.shippingLabel(shippingLabel))
        let trackingActions = store.actions.menuActions(.shippingLabelTracking(shippingLabel))

        // Then
        XCTAssertEqual(productsActions.map(\.title), ["Create Shipping Label"])
        XCTAssertEqual(labelActions.map(\.title), ["Request a Refund", "Print Customs Form"])
        XCTAssertEqual(trackingActions.map(\.title), ["Copy tracking number", "Track shipment"])
    }

    @MainActor
    func test_shipping_label_more_menu_when_tapped_on_the_table_then_presents_its_actions_in_an_action_sheet() throws {
        // Given
        let presentationVerifier = PresentationVerifier()
        let shippingLabel = ShippingLabel.fake().copy(dateCreated: Date(), refund: .some(nil), commercialInvoiceURL: "https://example.com/invoice.pdf")
        let (viewModel, viewController) = makeViewController(order: MockOrders().sampleOrderWithItems(), usesStoreRenderer: false)
        _ = try XCTUnwrap(viewController.view)

        // When
        viewModel.onShippingLabelMoreMenuTapped?(shippingLabel, UIView())

        // Then
        let alert: UIAlertController? = presentationVerifier.verify(animated: true, presentingViewController: viewController)
        XCTAssertEqual(alert?.preferredStyle, .actionSheet)
        XCTAssertEqual(alert?.actions.map(\.title), ["Cancel", "Request a Refund", "Print Customs Form"])
    }

    @MainActor
    func test_shipping_label_tracking_menu_when_tapped_on_the_table_then_presents_its_actions_in_an_action_sheet() throws {
        // Given
        let presentationVerifier = PresentationVerifier()
        let shippingLabel = ShippingLabel.fake().copy(carrierID: "usps", trackingNumber: "9400")
        let (viewModel, viewController) = makeViewController(order: MockOrders().sampleOrderWithItems(), usesStoreRenderer: false)
        _ = try XCTUnwrap(viewController.view)

        // When
        viewModel.onCellAction?(.shippingLabelTrackingMenu(shippingLabel: shippingLabel, sourceView: UIView()), nil)

        // Then
        let alert: UIAlertController? = presentationVerifier.verify(animated: true, presentingViewController: viewController)
        XCTAssertEqual(alert?.actions.map(\.title), ["Cancel", "Copy tracking number", "Track shipment"])
    }

    @MainActor
    func test_store_renderer_when_refreshed_before_the_first_sync_ends_then_waits_for_it_without_syncing_again() async throws {
        // Given
        final class SyncRecorder {
            var completions: [(Order?, Error?) -> Void] = []
            var isRefreshFinished = false
        }
        let recorder = SyncRecorder()
        let order = Order.fake()
        let storesManager = OrderDetailStoreManagerFactory.createManager(order: order)
        storesManager.whenReceivingAction(ofType: OrderAction.self) { action in
            if case let .retrieveOrder(_, _, onCompletion) = action {
                recorder.completions.append(onCompletion)
            }
        }
        let originalStores = ServiceLocator.stores
        ServiceLocator.setStores(storesManager)
        defer { ServiceLocator.setStores(originalStores) }
        let viewModel = OrderDetailsViewModel(order: order,
                                              stores: storesManager,
                                              storageManager: MockStorageManager(),
                                              receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        let viewController = OrderDetailsViewController(viewModel: viewModel, usesStoreRenderer: true)
        viewController.loadViewIfNeeded()
        viewController.viewWillAppear(false)
        let store = try XCTUnwrap(viewController.storeRendererStore)

        // When
        let refresh = Task { @MainActor in
            await store.actions.onRefresh()
            recorder.isRefreshFinished = true
        }
        try await Task.sleep(nanoseconds: 50_000_000)

        // Then
        XCTAssertEqual(recorder.completions.count, 1)
        XCTAssertFalse(recorder.isRefreshFinished)

        // When
        recorder.completions.forEach { $0(order, nil) }
        await refresh.value

        // Then
        XCTAssertTrue(recorder.isRefreshFinished)
        XCTAssertEqual(recorder.completions.count, 1)
    }

    @MainActor
    func test_products_cell_is_visible_on_order_with_items() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        let (viewModel, viewController) = makeViewController(order: order, usesStoreRenderer: false)

        // When
        _ = try XCTUnwrap(viewController.view)
        viewController.viewWillAppear(false)
        viewModel.reloadSections()

        // Then
        let mirror = try Self.mirror(of: viewController)
        let tuple = Self.findCell(type: ProductDetailsTableViewCell.self, on: mirror.tableView)

        XCTAssertNotNil(tuple?.cell)
    }

    @MainActor
    func test_tapping_products_cell_presents_product_loader() throws {
        // Given
        let presentationVerifier = PresentationVerifier()
        let order = MockOrders().sampleOrderWithItems()
        let (viewModel, viewController) = makeViewController(order: order, usesStoreRenderer: false)

        // When
        _ = try XCTUnwrap(viewController.view)
        viewController.viewWillAppear(false)
        viewModel.reloadSections()

        let mirror = try Self.mirror(of: viewController)
        let (_, indexPath) = try XCTUnwrap(Self.findCell(type: ProductDetailsTableViewCell.self, on: mirror.tableView))
        viewController.tableView(mirror.tableView, didSelectRowAt: indexPath)

        // Then
        let presentedNav: UINavigationController? = presentationVerifier.verify(animated: true, presentingViewController: viewController)
        let presentedVC = try XCTUnwrap(presentedNav?.topViewController)
        XCTAssertTrue(presentedVC is ProductLoaderViewController)
    }

    @MainActor
    func test_edit_order_button_when_order_synced_then_edits_unrounded_order_with_status_on_screen() async throws {
        // Given
        let presentationVerifier = PresentationVerifier()
        let order = MockOrders().sampleOrder().copy(status: .completed)
        let unroundedOrder = order.copy(total: "9.99000000")

        // When
        let window = try tapEditButtonTwice(order: order, editingResult: .success(unroundedOrder.copy(status: .pending)))
        try await assertEventually { presentationVerifier.presentedViewController != nil }

        // Then
        let form = try XCTUnwrap(presentationVerifier.presentedViewController as? OrderFormHostingController)
        guard case let .editing(initialOrder) = form.rootView.viewModel.flow else {
            return XCTFail("Expected the editing flow")
        }
        XCTAssertEqual(initialOrder, unroundedOrder)
        XCTAssertEqual(presentationVerifier.presentedCount, 1)
        window.isHidden = true
    }

    @MainActor
    func test_edit_order_button_when_fetched_order_is_newer_then_edits_it_with_its_own_status() async throws {
        // Given
        let presentationVerifier = PresentationVerifier()
        let order = MockOrders().sampleOrder().copy(status: .pending)
        let paidOrder = order.copy(status: .processing, dateModified: order.dateModified.addingTimeInterval(1))

        // When
        let window = try tapEditButtonTwice(order: order, editingResult: .success(paidOrder))
        try await assertEventually { presentationVerifier.presentedViewController != nil }

        // Then
        let form = try XCTUnwrap(presentationVerifier.presentedViewController as? OrderFormHostingController)
        guard case let .editing(initialOrder) = form.rootView.viewModel.flow else {
            return XCTFail("Expected the editing flow")
        }
        XCTAssertEqual(initialOrder, paidOrder)
        window.isHidden = true
    }

    @MainActor
    func test_edit_order_button_when_loading_fails_then_shows_notice_instead_of_editing_rounded_amounts() async throws {
        // Given
        let noticePresenter = MockNoticePresenter()
        let originalNoticePresenter = ServiceLocator.noticePresenter
        ServiceLocator.setNoticePresenter(noticePresenter)
        let analyticsProvider = MockAnalyticsProvider()
        let originalAnalytics = ServiceLocator.analytics
        ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: analyticsProvider))
        defer {
            ServiceLocator.setNoticePresenter(originalNoticePresenter)
            ServiceLocator.setAnalytics(originalAnalytics)
        }
        let presentationVerifier = PresentationVerifier()

        // When
        let window = try tapEditButtonTwice(order: MockOrders().sampleOrder(), editingResult: .failure(NSError(domain: "test", code: 1)))
        try await assertEventually { noticePresenter.queuedNotices.isNotEmpty }

        // Then
        XCTAssertNil(presentationVerifier.presentedViewController)
        XCTAssertEqual(analyticsProvider.receivedEvents.filter { $0 == WooAnalyticsStat.orderEditButtonTapped.rawValue }.count, 2)
        window.isHidden = true
    }

    @MainActor
    func test_issue_refund_when_order_has_applied_gift_card_then_presents_unsupported_alert() throws {
        // Given
        let presentationVerifier = PresentationVerifier()
        let giftCard = OrderGiftCard(giftCardID: 1, code: "ABCD-1234", amount: 10)
        let order = MockOrders().sampleOrder().copy(appliedGiftCards: [giftCard])
        let (viewModel, viewController) = makeViewController(order: order, usesStoreRenderer: false)
        _ = try XCTUnwrap(viewController.view)
        viewController.viewWillAppear(false)
        viewModel.reloadSections()
        let mirror = try Self.mirror(of: viewController)
        let cell = try XCTUnwrap(Self.findCell(type: IssueRefundTableViewCell.self, on: mirror.tableView)?.cell)

        // When
        cell.issueRefundWasPressed()

        // Then
        let alert: UIAlertController? = presentationVerifier.verify(animated: true, presentingViewController: viewController)
        XCTAssertEqual(alert?.title, "Refund from your store admin")
        XCTAssertEqual(alert?.message,
                       "This order was paid with a gift card. Refunding here won’t restore the gift-card balance. " +
                       "To refund correctly, please process it from your store admin on the web.")
        XCTAssertEqual(alert?.actions.map(\.title), ["OK"])
    }

    @MainActor
    func test_issue_refund_when_order_has_no_applied_gift_cards_then_presents_refund_flow() throws {
        // Given
        let presentationVerifier = PresentationVerifier()
        let order = MockOrders().sampleOrder().copy(appliedGiftCards: [])
        let (viewModel, viewController) = makeViewController(order: order, usesStoreRenderer: false)
        _ = try XCTUnwrap(viewController.view)
        viewController.viewWillAppear(false)
        viewModel.reloadSections()
        let mirror = try Self.mirror(of: viewController)
        let cell = try XCTUnwrap(Self.findCell(type: IssueRefundTableViewCell.self, on: mirror.tableView)?.cell)

        // When
        cell.issueRefundWasPressed()

        // Then
        let refundFlow: IssueRefundCoordinatingController? = presentationVerifier.verify(animated: true, presentingViewController: viewController)
        XCTAssertNotNil(refundFlow)
    }
    @MainActor
    func test_loading_when_order_appears_again_then_syncs_without_showing_banner() async throws {
        // Given
        let order = Order.fake()
        let storesManager = OrderDetailStoreManagerFactory.createManager(order: order)
        let originalStores = ServiceLocator.stores
        ServiceLocator.setStores(storesManager)
        defer { ServiceLocator.setStores(originalStores) }
        let viewModel = OrderDetailsViewModel(order: order,
                                              stores: storesManager,
                                              storageManager: MockStorageManager(),
                                              receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        let viewController = OrderDetailsViewController(viewModel: viewModel, usesStoreRenderer: false)
        viewController.loadViewIfNeeded()
        viewController.viewWillAppear(false)
        await until { try Self.mirror(of: viewController).topLoaderView.isHidden }
        var finishSync: ((Order?, Error?) -> Void)?
        storesManager.whenReceivingAction(ofType: OrderAction.self) { action in
            if case let .retrieveOrder(_, _, onCompletion) = action {
                finishSync = onCompletion
            }
        }

        // When
        viewController.viewWillAppear(false)

        // Then
        XCTAssertNotNil(finishSync)
        XCTAssertTrue(try Self.mirror(of: viewController).topLoaderView.isHidden)
        try XCTUnwrap(finishSync)(order, nil)
    }

    @MainActor
    func test_loading_when_initial_sync_finishes_first_then_keeps_banner_until_payment_refresh_finishes() async throws {
        try await verifyLoadingDuringOverlappingSyncs(paymentFinishesFirst: false)
    }

    @MainActor
    func test_loading_when_payment_refresh_finishes_first_then_keeps_banner_until_initial_sync_finishes() async throws {
        try await verifyLoadingDuringOverlappingSyncs(paymentFinishesFirst: true)
    }
}

// MARK: - Mirroring

private extension OrderDetailsViewControllerTests {
    struct OrderDetailsViewControllerMirror {
        let tableView: UITableView
        let topLoaderView: TopLoaderView
        let activeTopLoaderRequests: Int
    }

    static func mirror(of viewController: OrderDetailsViewController) throws -> OrderDetailsViewControllerMirror {
        let mirror = Mirror(reflecting: viewController)
        return OrderDetailsViewControllerMirror(
            tableView: try XCTUnwrap(mirror.descendant("tableView") as? UITableView),
            topLoaderView: try XCTUnwrap(mirror.descendant("topLoaderView") as? TopLoaderView),
            activeTopLoaderRequests: try XCTUnwrap(mirror.descendant("activeTopLoaderRequests") as? Int)
        )
    }
}


// MARK: - Helpers

private extension OrderDetailsViewControllerTests {
    @MainActor
    func makeViewController(order: Order,
                            usesStoreRenderer: Bool) -> (viewModel: OrderDetailsViewModel, viewController: OrderDetailsViewController) {
        let viewModel = OrderDetailsViewModel(order: order,
                                              stores: OrderDetailStoreManagerFactory.createManager(order: order),
                                              storageManager: MockStorageManager())
        return (viewModel, OrderDetailsViewController(viewModel: viewModel, usesStoreRenderer: usesStoreRenderer))
    }

    // TestKit's `until` leaves the main actor, which strict concurrency flags; this wait stays on it.
    @MainActor
    func assertEventually(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(2)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    /// The returned window must be kept: the edit form is only presented while the screen is in a window.
    @MainActor
    func tapEditButtonTwice(order: Order, editingResult: Result<Order, Error>) throws -> UIWindow {
        let storesManager = OrderDetailStoreManagerFactory.createManager(order: order)
        storesManager.whenReceivingAction(ofType: OrderAction.self) { action in
            switch action {
            case let .retrieveOrder(_, _, onCompletion):
                onCompletion(nil, nil)
            case let .retrieveOrderForEditing(_, _, onCompletion):
                onCompletion(editingResult)
            default:
                break
            }
        }
        let viewModel = OrderDetailsViewModel(order: order,
                                              stores: storesManager,
                                              storageManager: MockStorageManager(),
                                              syncStateController: OrderDetailsSyncStateController(syncState: .synced),
                                              receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        let viewController = OrderDetailsViewController(viewModel: viewModel, usesStoreRenderer: false)
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = viewController
        window.isHidden = false
        let editItem = try XCTUnwrap(viewController.navigationItem.rightBarButtonItem)
        Self.performActionOf(item: editItem)
        Self.performActionOf(item: editItem)
        return window
    }

    @MainActor
    func verifyLoadingDuringOverlappingSyncs(paymentFinishesFirst: Bool) async throws {
        // Given
        let unpaidOrder = Order.fake().copy(status: .pending, datePaid: .some(nil))
        let paidOrder = unpaidOrder.copy(status: .completed, datePaid: .some(Date()))
        let storesManager = OrderDetailStoreManagerFactory.createManager(order: unpaidOrder)
        let originalStores = ServiceLocator.stores
        ServiceLocator.setStores(storesManager)
        defer { ServiceLocator.setStores(originalStores) }
        var finishInitialSync: ((Order?, Error?) -> Void)?
        storesManager.whenReceivingAction(ofType: OrderAction.self) { action in
            if case let .retrieveOrder(_, _, onCompletion) = action {
                finishInitialSync = onCompletion
            }
        }
        let viewModel = OrderDetailsViewModel(order: unpaidOrder,
                                              stores: storesManager,
                                              storageManager: MockStorageManager(),
                                              receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        let viewController = OrderDetailsViewController(viewModel: viewModel, usesStoreRenderer: false)
        viewController.loadViewIfNeeded()
        viewController.viewWillAppear(false)
        let payments = viewModel.paymentMethodsViewModel
        let paymentMethods = viewController.makePaymentMethodsController(for: payments)
        let (orders, continuation) = AsyncStream<Order>.makeStream()
        let paymentRefresh = Task<Order?, Never> {
            for await order in orders { return order }
            return nil
        }
        payments.onPaymentOrderRefreshStarted?(paymentRefresh)
        paymentMethods.rootView.dismiss()

        // When
        if paymentFinishesFirst {
            continuation.yield(paidOrder)
            continuation.finish()
        } else {
            try XCTUnwrap(finishInitialSync)(unpaidOrder, nil)
        }
        await until { try Self.mirror(of: viewController).activeTopLoaderRequests == 1 }

        // Then
        XCTAssertFalse(try Self.mirror(of: viewController).topLoaderView.isHidden)

        // When
        if paymentFinishesFirst {
            try XCTUnwrap(finishInitialSync)(paidOrder, nil)
        } else {
            continuation.yield(paidOrder)
            continuation.finish()
        }
        await until { try Self.mirror(of: viewController).topLoaderView.isHidden }

        // Then
        XCTAssertEqual(viewModel.order, paidOrder)
        XCTAssertFalse(viewModel.dataSource.canCollectPayment)
    }

    static func findCell<T>(type: T.Type, on tableView: UITableView) -> (cell: T, indexPath: IndexPath)? {
        for section in (0..<tableView.numberOfSections) {
            for row in (0..<tableView.numberOfRows(inSection: section)) {

                let ip = IndexPath(row: row, section: section)
                if let cell = tableView.cellForRow(at: ip) as? T {
                    return (cell, ip)
                }
            }
        }
        return nil
    }

    static func performActionOf(item: UIBarButtonItem) {
        guard let target = item.target, let action = item.action else {
            return
        }
        target.performSelector(onMainThread: action, with: nil, waitUntilDone: true)
    }
}

/// Helper that properly provide stubs needed for  `OrderDetailsViewModel`
///
private struct OrderDetailStoreManagerFactory {

    @MainActor
    static func createManager(order: Order) -> MockStoresManager {
        let storesManager = MockStoresManager(sessionManager: SessionManager.makeForTesting())

        storesManager.whenReceivingAction(ofType: OrderAction.self) { action in
            switch action {
            case let .retrieveOrder(_, _, onCompletion):
                onCompletion(order, nil)
            default:
                break
            }
        }

        storesManager.whenReceivingAction(ofType: ProductAction.self) { action in
            switch action {
            case let .requestMissingProducts(_, onCompletion):
                onCompletion(nil)
            default:
                break
            }
        }

        storesManager.whenReceivingAction(ofType: ProductVariationAction.self) { action in
            switch action {
            case let .requestMissingVariations(_, onCompletion):
                onCompletion(nil)
            default:
                break
            }
        }

        storesManager.whenReceivingAction(ofType: RefundAction.self) { action in
            switch action {
            case let .retrieveRefunds(_, _, _, _, onCompletion):
                onCompletion(nil)
            default:
                break
            }
        }

        storesManager.whenReceivingAction(ofType: SubscriptionAction.self) { action in
            switch action {
            case let .loadSubscriptions(_, onCompletion):
                onCompletion(.success([]))
            }
        }

        storesManager.whenReceivingAction(ofType: ShippingLabelAction.self) { action in
            switch action {
            case let .synchronizeShippingLabels(_, _, onCompletion):
                onCompletion(.success([]))
            default:
                break
            }
        }

        storesManager.whenReceivingAction(ofType: OrderNoteAction.self) { action in
            switch action {
            case let .retrieveOrderNotes(_, _, onCompletion):
                onCompletion([], nil)
            default:
                break
            }
        }

        storesManager.whenReceivingAction(ofType: ShipmentAction.self) { action in
            switch action {
            case let .synchronizeShipmentTrackingData(_, _, onCompletion):
                onCompletion(nil)
            default:
                break
            }
        }

        storesManager.whenReceivingAction(ofType: SystemStatusAction.self) { action in
            if case let .fetchSystemPluginWithPath(_, _, onCompletion) = action {
                onCompletion(nil)
            }
        }

        storesManager.whenReceivingAction(ofType: FeatureFlagAction.self) { action in
            if case let .isRemoteFeatureFlagEnabled(_, defaultValue, _, onCompletion) = action {
                onCompletion(defaultValue)
            }
        }

        storesManager.whenReceivingAction(ofType: AppSettingsAction.self) { action in
            switch action {
            case let .loadOrderAddOnsSwitchState(onCompletion):
                onCompletion(.success(false))
            default:
                break
            }
        }

        storesManager.whenReceivingAction(ofType: ShippingMethodAction.self) { action in
            switch action {
            case let .synchronizeShippingMethods(_, onCompletion):
                onCompletion(.success(()))
            }
        }

        return storesManager
    }
}
