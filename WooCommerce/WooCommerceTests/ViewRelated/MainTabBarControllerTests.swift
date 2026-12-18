import Combine
import Photos
@testable import PointOfSale
import StoreDesignSystem
import SwiftUI
import TestKit
import XCTest
@testable import WooCommerce
import Yosemite

final class MainTabBarControllerTests: XCTestCase {
    private var stores: StoresManager!
    // For test cases that assert on a view controller's navigation behavior, a retained window is required
    // with its `rootViewController` set to the view controller.
    private let window = UIWindow(frame: UIScreen.main.bounds)

    private var analyticsProvider: MockAnalyticsProvider!
    private var analytics: WooAnalytics!

    override func setUp() {
        super.setUp()
        let mockAuthenticationManager = MockAuthenticationManager()
        ServiceLocator.setAuthenticationManager(mockAuthenticationManager)
        stores = DefaultStoresManager.testingInstance
        ServiceLocator.setStores(stores)

        analyticsProvider = MockAnalyticsProvider()
        analytics = WooAnalytics(analyticsProvider: analyticsProvider)

        window.makeKeyAndVisible()
    }

    override func tearDown() {
        // XCTest runs `tearDown` on the main thread.
        MainActor.assumeIsolated {
            TestingAppDelegate.mockTabBarController = nil
        }
        window.resignKey()
        window.rootViewController = nil

        analytics = nil
        analyticsProvider = nil

        SessionManager.testingInstance.reset()
        stores = nil
        super.tearDown()
    }

    func test_bookings_store_design_system_icons_use_regular_and_solid_calendar_variants() throws {
        // Given
        let tab = WooTab.bookings

        // When
        let icons = try XCTUnwrap(tab.storeDesignSystemIcons)

        // Then
        XCTAssertEqual(icons.normal.name, StoreIcon.Calendar.regular.name)
        XCTAssertEqual(icons.normal.style, StoreIcon.Calendar.regular.style)
        XCTAssertEqual(icons.selected.name, StoreIcon.Calendar.solid.name)
        XCTAssertEqual(icons.selected.style, StoreIcon.Calendar.solid.style)
    }

    func test_selected_tab_is_dashboard_after_navigating_to_products_tab_then_updating_to_a_different_site() throws {
        // Arrange
        ServiceLocator.setFeatureFlagService(MockFeatureFlagService())
        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController else {
            return
        }

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)

        // Action
        let siteIDBefore: Int64 = 134
        stores.updateDefaultStore(storeID: siteIDBefore)
        stores.updateDefaultStore(.fake().copy(siteID: siteIDBefore))
        waitFor { promise in
            tabBarController.navigateTo(.products) {
                promise(())
            }
        }
        let selectedTabIndexBeforeSiteChange = tabBarController.selectedIndex
        let siteIDAfter: Int64 = 630
        stores.updateDefaultStore(storeID: siteIDAfter)
        stores.updateDefaultStore(.fake().copy(siteID: siteIDAfter))
        let selectedTabIndexAfterSiteChange = tabBarController.selectedIndex

        // Assert
        XCTAssertEqual(selectedTabIndexBeforeSiteChange, WooTab.products.visibleIndex(isPOSTabVisible: false))
        XCTAssertEqual(selectedTabIndexAfterSiteChange, WooTab.myStore.visibleIndex(isPOSTabVisible: false))
    }

    @MainActor
    func test_willEnterForeground_when_orders_tab_is_selected_then_resets_storeOrder_badge() throws {
        // Given
        let pushNotesManager = MockPushNotificationsManager()
        let tabBarController = try makeTabBarControllerWithHiddenPOSTab(pushNotesManager: pushNotesManager, siteID: 134)
        tabBarController.selectedIndex = WooTab.orders.visibleIndex(isPOSTabVisible: false)

        // When
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)

        // Then
        XCTAssertEqual(pushNotesManager.resetBadgeCountKinds, [.storeOrder])
    }

    @MainActor
    func test_willEnterForeground_when_products_tab_is_selected_then_resets_storeStock_badge() throws {
        // Given
        let pushNotesManager = MockPushNotificationsManager()
        let tabBarController = try makeTabBarControllerWithHiddenPOSTab(pushNotesManager: pushNotesManager, siteID: 134)
        tabBarController.selectedIndex = WooTab.products.visibleIndex(isPOSTabVisible: false)

        // When
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)

        // Then
        XCTAssertEqual(pushNotesManager.resetBadgeCountKinds, [.storeStock])
    }

    @MainActor
    func test_willEnterForeground_when_no_site_is_selected_then_does_not_reset_any_badge() throws {
        // Given no site, so the tab bar has no tabs and no selected view controller
        let pushNotesManager = MockPushNotificationsManager()
        _ = try makeTabBarControllerWithHiddenPOSTab(pushNotesManager: pushNotesManager, siteID: nil)

        // When
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)

        // Then
        XCTAssertEqual(pushNotesManager.resetBadgeCountKinds, [])
    }

    @MainActor
    func test_when_receiving_a_review_notification_from_a_different_site_navigates_to_hubMenu_tab() throws {
        // Arrange
        let pushNotificationsManager = MockPushNotificationsManager()
        ServiceLocator.setPushNotesManager(pushNotificationsManager)

        // Hides POS tab.
        let mockPOSEligibilityChecker = MockPOSTabVisibilityChecker()
        mockPOSEligibilityChecker.visibility = false

        let storesManager = MockStoresManager(sessionManager: .testingInstance)
        // Reset `receivedActions`
        storesManager.reset()
        ServiceLocator.setStores(storesManager)

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        stores: storesManager,
                                        posTabVisibilityCheckerFactory: { _ in mockPOSEligibilityChecker })
        }) else {
            return
        }

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)
        let siteID: Int64 = 782
        storesManager.updateDefaultStore(storeID: siteID)
        storesManager.updateDefaultStore(.fake().copy(siteID: siteID))

        // Simulate successful state resetting after logging out from push notification store switching
        storesManager.whenReceivingAction(ofType: StatsActionV4.self) { action in
            if case let .resetStoredStats(completion) = action {
                completion()
            }
        }
        storesManager.whenReceivingAction(ofType: OrderAction.self) { action in
            if case let .resetStoredOrders(completion) = action {
                completion()
            }
        }
        storesManager.whenReceivingAction(ofType: ProductReviewAction.self) { action in
            if case let .resetStoredProductReviews(completion) = action {
                completion()
            }
        }
        storesManager.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            if case let .reset(completion) = action {
                completion()
            }
        }

        let hubMenuNavigationController = try XCTUnwrap(tabBarController.tabRootViewController(tab: .hubMenu, isPOSTabVisible: false) as? UINavigationController)
        assertThat(hubMenuNavigationController.topViewController, isAnInstanceOf: HubMenuViewController.self)

        // Action
        // Send push notification in inactive state
        let pushNotification = WooCommerce.PushNotification(noteID: 1_234, siteID: 1, kind: .comment, title: "", subtitle: "", message: "", note: nil, meta: nil)
        pushNotificationsManager.sendInactiveNotification(pushNotification)

        // Simulate that the network call returns a parcel
        let receivedAction = try XCTUnwrap(storesManager.receivedActions.first(where: { $0 is ProductReviewAction }) as? ProductReviewAction)
        guard case .retrieveProductReviewFromNote(_, let completion) = receivedAction else {
            return XCTFail("Expected retrieveProductReviewFromNote action.")
        }
        completion(.success(ProductReviewFromNoteParcelFactory().parcel(metaSiteID: 606)))

        // HubMenuViewController should be pushed, and be the MainTabBarController visible index
        waitUntil {
            hubMenuNavigationController.topViewController is HubMenuViewController
        }

        waitUntil {
            tabBarController.selectedIndex == WooTab.hubMenu.visibleIndex(isPOSTabVisible: false)
        }
    }

    func test_when_receiving_product_image_upload_error_a_notice_is_enqueued() throws {
        // Given)
        let noticePresenter = MockNoticePresenter()
        let statusUpdates = PassthroughSubject<ProductImageUploadErrorInfo, Never>()
        let productImageUploader = MockProductImageUploader(errors: statusUpdates.eraseToAnyPublisher())

        let siteID: Int64 = 134
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        noticePresenter: noticePresenter,
                                        productImageUploader: productImageUploader)
        }) else {
            return
        }

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)
        XCTAssertEqual(noticePresenter.queuedNotices.count, 0)

        // When
        statusUpdates.send(.init(siteID: 134,
                                 productOrVariationID: .product(id: 606),
                                 error: .failedUploadingImage(error: NSError(domain: "", code: 8)),
                                 asset: .phAsset(asset: PHAsset())))

        // Given
        XCTAssertEqual(noticePresenter.queuedNotices.count, 1)
        let notice = try XCTUnwrap(noticePresenter.queuedNotices.first)
        XCTAssertEqual(notice.title, MainTabBarController.Localization.imageUploadFailureNoticeTitle)
    }

    func test_when_receiving_product_images_saving_error_a_notice_is_enqueued() throws {
        // Given
        let noticePresenter = MockNoticePresenter()
        let statusUpdates = PassthroughSubject<ProductImageUploadErrorInfo, Never>()
        let productImageUploader = MockProductImageUploader(errors: statusUpdates.eraseToAnyPublisher())

        let siteID: Int64 = 134
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        noticePresenter: noticePresenter,
                                        productImageUploader: productImageUploader)
        }) else {
            return
        }

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)
        XCTAssertEqual(noticePresenter.queuedNotices.count, 0)

        // When
        statusUpdates.send(.init(siteID: 134,
                                 productOrVariationID: .product(id: 606),
                                 error: .failedSavingProductAfterImageUpload(error: NSError(domain: "", code: 18))))

        // Given
        XCTAssertEqual(noticePresenter.queuedNotices.count, 1)
        let notice = try XCTUnwrap(noticePresenter.queuedNotices.first)
        XCTAssertEqual(notice.title, MainTabBarController.Localization.productImagesSavingFailureNoticeTitle)
    }

    func test_when_receiving_variation_image_saving_error_a_notice_is_enqueued() throws {
        // Given
        let noticePresenter = MockNoticePresenter()
        let statusUpdates = PassthroughSubject<ProductImageUploadErrorInfo, Never>()
        let productImageUploader = MockProductImageUploader(errors: statusUpdates.eraseToAnyPublisher())

        let siteID: Int64 = 134
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        noticePresenter: noticePresenter,
                                        productImageUploader: productImageUploader)
        }) else {
            return
        }

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)
        XCTAssertEqual(noticePresenter.queuedNotices.count, 0)

        // When
        statusUpdates.send(.init(siteID: 134,
                                 productOrVariationID: .variation(productID: 0, variationID: 608),
                                 error: .failedSavingProductAfterImageUpload(error: NSError(domain: "", code: 18))))

        // Given
        XCTAssertEqual(noticePresenter.queuedNotices.count, 1)
        let notice = try XCTUnwrap(noticePresenter.queuedNotices.first)
        XCTAssertEqual(notice.title, MainTabBarController.Localization.variationImageSavingFailureNoticeTitle)
    }

    func test_when_tapping_product_image_upload_error_notice_product_details_is_pushed_to_products_tab() throws {
        // Given
        let noticePresenter = MockNoticePresenter()
        let statusUpdates = PassthroughSubject<ProductImageUploadErrorInfo, Never>()
        let productImageUploader = MockProductImageUploader(errors: statusUpdates.eraseToAnyPublisher())

        let siteID: Int64 = 134
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        noticePresenter: noticePresenter,
                                        productImageUploader: productImageUploader)
        }) else {
            return
        }
        window.rootViewController = tabBarController

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)

        // When
        let error = NSError(domain: "", code: 8)
        statusUpdates.send(.init(siteID: 134,
                                 productOrVariationID: .product(id: 606),
                                 error: .failedUploadingImage(error: error),
                                 asset: .phAsset(asset: PHAsset())))
        let notice = try XCTUnwrap(noticePresenter.queuedNotices.first)
        notice.actionHandler?()

        let productsNavigationController = try XCTUnwrap(tabBarController.tabContainerController(tab: .products, isPOSTabVisible: false))
        waitUntil {
            productsNavigationController.presentedViewController != nil
        }

        // Then
        waitUntil {
            let productNavigationController = productsNavigationController.presentedViewController as? UINavigationController
            return productNavigationController?.topViewController is ProductLoaderViewController
        }
    }

    // MARK: - Analytics

    func test_failureUploadingImageNotice_events_are_tracked_when_showing_and_tapping_product_image_upload_error_notice() throws {
        // Given
        let noticePresenter = MockNoticePresenter()
        let statusUpdates = PassthroughSubject<ProductImageUploadErrorInfo, Never>()
        let productImageUploader = MockProductImageUploader(errors: statusUpdates.eraseToAnyPublisher())

        let siteID: Int64 = 134
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        noticePresenter: noticePresenter,
                                        productImageUploader: productImageUploader,
                                        analytics: self.analytics)
        }) else {
            return
        }
        window.rootViewController = tabBarController

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)

        // When
        let error = NSError(domain: "", code: 8)
        statusUpdates.send(.init(siteID: 134,
                                 productOrVariationID: .product(id: 606),
                                 error: .failedUploadingImage(error: error),
                                 asset: .phAsset(asset: PHAsset())))
        let notice = try XCTUnwrap(noticePresenter.queuedNotices.first)
        notice.actionHandler?()

        let productsNavigationController = try XCTUnwrap(tabBarController.tabContainerController(tab: .products, isPOSTabVisible: false))
        waitUntil {
            productsNavigationController.presentedViewController != nil
        }

        // Then
        assertEqual([
            WooAnalyticsStat.failureUploadingImageNoticeShown.rawValue,
            WooAnalyticsStat.failureUploadingImageNoticeTapped.rawValue,
        ], analyticsProvider.receivedEvents)
        assertEqual("product", analyticsProvider.receivedProperties[safe: 0]?["type"] as? String)
        assertEqual("product", analyticsProvider.receivedProperties[safe: 1]?["type"] as? String)
    }

    func test_failureSavingProductAfterImageUploadNotice_events_are_tracked_when_showing_and_tapping_product_saving_error_notice() throws {
        // Given
        let noticePresenter = MockNoticePresenter()
        let statusUpdates = PassthroughSubject<ProductImageUploadErrorInfo, Never>()
        let productImageUploader = MockProductImageUploader(errors: statusUpdates.eraseToAnyPublisher())

        let siteID: Int64 = 134
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        noticePresenter: noticePresenter,
                                        productImageUploader: productImageUploader,
                                        analytics: self.analytics)
        }) else {
            return
        }
        window.rootViewController = tabBarController

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)

        // When
        let error = NSError(domain: "", code: 8)
        statusUpdates.send(.init(siteID: 134,
                                 productOrVariationID: .product(id: 606),
                                 error: .failedSavingProductAfterImageUpload(error: error)))
        let notice = try XCTUnwrap(noticePresenter.queuedNotices.first)
        notice.actionHandler?()

        let productsNavigationController = try XCTUnwrap(tabBarController
            .tabContainerController(tab: .products, isPOSTabVisible: false))
        waitUntil {
            productsNavigationController.presentedViewController != nil
        }

        // Then
        assertEqual([
            WooAnalyticsStat.failureSavingProductAfterImageUploadNoticeShown.rawValue,
            WooAnalyticsStat.failureSavingProductAfterImageUploadNoticeTapped.rawValue,
        ], analyticsProvider.receivedEvents)
        assertEqual("product", analyticsProvider.receivedProperties[safe: 0]?["type"] as? String)
        assertEqual("product", analyticsProvider.receivedProperties[safe: 1]?["type"] as? String)
    }

    @MainActor
    func test_navigateTo_when_pos_has_persisted_lock_at_launch_then_drops_route_before_pos_opens() throws {
        // Given
        let siteID: Int64 = 134
        let defaultsName = "POSNavigation.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        defaults.set(true, forKey: POSLockStateKey.key(for: siteID))
        stores.updateDefaultStore(storeID: siteID)
        let featureFlags = MockFeatureFlagService()
        featureFlags.isFeatureFlagEnabledReturnValue[.pointOfSaleRoles] = true
        let tabBar = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController { coder in
            MainTabBarController(coder: coder, featureFlagService: featureFlags, stores: self.stores, userDefaults: defaults)
        })
        XCTAssertNil(tabBar.presentedViewController)

        // When
        tabBar.navigateTo(.orders) {
            XCTFail("The blocked request must not complete")
        }

        // Then
        XCTAssertTrue(tabBar.posContainment.blocksExit)
        XCTAssertNil(tabBar.presentedViewController)
    }

    @MainActor
    func test_afterLaunchReopen_when_reopen_is_saved_then_waits_for_the_reopen() throws {
        // Given
        let siteID: Int64 = 134
        let defaultsName = "POSStartupOrder.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        stores.updateDefaultStore(storeID: siteID)
        let featureFlags = MockFeatureFlagService()
        featureFlags.isFeatureFlagEnabledReturnValue[.pointOfSaleRoles] = true
        let tabBar = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController { coder in
            MainTabBarController(coder: coder, featureFlagService: featureFlags, stores: self.stores, userDefaults: defaults)
        })
        var actions: [String] = []

        // When
        let waitsWithoutLock = tabBar.posContainment.afterLaunchReopen { actions.append("regular") }
        defaults.set(true, forKey: POSLockStateKey.key(for: siteID))
        let waitsWithLock = tabBar.posContainment.afterLaunchReopen { actions.append("locked") }

        // Then
        XCTAssertFalse(waitsWithoutLock)
        XCTAssertTrue(waitsWithLock)
        XCTAssertEqual(actions, ["regular"])
    }

    @MainActor
    func test_navigateTo_when_admin_is_waiting_for_pos_to_load_then_keeps_pos_open() async throws {
        // Given
        let tabBar = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)
        window.rootViewController = tabBar
        let pos = POSHostingController(rootView: AnyView(PointOfSaleLoadingEntryPointView()))
        pos.modalPresentationStyle = .fullScreen
        pos.accessContext = POSExternalViewContext(session: MockPOSAccessSession(currentStaff: POSLocalRole.admin.staff))
        tabBar.present(pos, animated: false)
        let dismissed = expectation(description: "POS dismissed without confirmation")
        dismissed.isInverted = true
        pos.onDismiss = { dismissed.fulfill() }
        XCTAssertFalse(tabBar.posContainment.blocksExit)

        // When
        tabBar.navigateTo(.orders) {
            XCTFail("Navigation must wait for an explicit exit")
        }

        // Then
        await fulfillment(of: [dismissed], timeout: 0.5)
        XCTAssertTrue(tabBar.presentedViewController === pos)
        XCTAssertFalse(pos.isBeingDismissed)
    }

    @MainActor
    func test_leavePOS_when_confirmed_then_runs_only_the_confirmed_route_after_dismissal() async throws {
        // Given
        let tabBar = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)
        window.rootViewController = tabBar
        let pos = POSHostingController(rootView: AnyView(PointOfSaleLoadingEntryPointView()))
        pos.modalPresentationStyle = .fullScreen
        let session = UnrestrictedPOSAccessSession()
        let context = POSExternalViewContext(session: session)
        let flow = POSExitFlow()
        context.requestExit = { flow.request(session: session, onExit: $0) }
        pos.accessContext = context
        tabBar.present(pos, animated: false)
        let routed = expectation(description: "Route after dismissal")
        var actions: [String] = []
        pos.onDismiss = { actions.append("dismissed") }

        // When
        tabBar.posContainment.leavePOS { actions.append("cancelled") }
        XCTAssertNotNil(flow.confirmation)
        flow.cancelConfirmation()
        tabBar.posContainment.leavePOS {
            actions.append("confirmed")
            routed.fulfill()
        }
        XCTAssertTrue(actions.isEmpty)
        let request = try XCTUnwrap(flow.confirmation)
        flow.confirm(request)
        flow.confirmationDismissed(request, session: session, reason: "Exit") { XCTFail("Unexpected manual exit") }

        // Then
        await fulfillment(of: [routed], timeout: 2)
        XCTAssertEqual(actions, ["dismissed", "confirmed"])
        XCTAssertNil(tabBar.presentedViewController)
    }

    @MainActor
    func test_navigateTo_when_cashier_then_only_the_approved_route_runs_after_dismissal() async throws {
        // Given
        let siteID: Int64 = 134
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))
        let tabBar = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)
        TestingAppDelegate.mockTabBarController = tabBar
        defer { TestingAppDelegate.mockTabBarController = nil }
        window.rootViewController = tabBar
        let pos = POSHostingController(rootView: AnyView(PointOfSaleLoadingEntryPointView()))
        pos.modalPresentationStyle = .fullScreen
        let session = MockPOSAccessSession(currentStaff: POSLocalRole.cashier.staff)
        let context = POSExternalViewContext(session: session)
        let flow = POSExitFlow()
        context.requestExit = { flow.request(session: session, onExit: $0) }
        pos.accessContext = context
        tabBar.present(pos, animated: false)
        let notification = try XCTUnwrap(WooCommerce.PushNotification.from(userInfo: [
            "blog": siteID, "type": "store_order", "aps": ["alert": "New order"]
        ]))
        let initialTab = tabBar.selectedIndex

        func confirmExit() throws {
            let request = try XCTUnwrap(flow.confirmation)
            flow.confirm(request)
            flow.confirmationDismissed(request, session: session, reason: "Exit") { XCTFail("Unexpected manual exit") }
            XCTAssertEqual(flow.approvalHandler.request?.capability, .exitPOS)
        }

        // When
        XCTAssertFalse(POSContainment.blocksExternalRoutes)
        XCTAssertTrue(POSContainment.blocksUnconfirmedRoutes)
        MainTabBarController.switchStoreIfNeededAndPresentNotificationDetails(notification: notification)
        try confirmExit()
        flow.approvalHandler.cancel()
        let routed = expectation(description: "Approved route")
        tabBar.navigateTo(.products) {
            XCTAssertNil(tabBar.presentedViewController)
            routed.fulfill()
        }
        try confirmExit()
        tabBar.navigateTo(.orders) { XCTFail("Second route during approval") }
        XCTAssertTrue(tabBar.presentedViewController === pos)
        XCTAssertEqual(tabBar.selectedIndex, initialTab)
        await flow.approvalHandler.submit(pin: "1234")

        // Then
        await fulfillment(of: [routed], timeout: 2)
        XCTAssertEqual(tabBar.selectedIndex, WooTab.products.visibleIndex(isPOSTabVisible: false))
        XCTAssertEqual(session.managerApprovalCapabilities, [.exitPOS])
        XCTAssertEqual(session.currentStaff, POSLocalRole.cashier.staff)
    }

    @MainActor
    func test_navigateTo_when_pos_locked_then_keeps_pos_and_discards_the_request() throws {
        // Given
        let tabBar = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)
        window.rootViewController = tabBar
        let pos = POSHostingController(rootView: AnyView(PointOfSaleLoadingEntryPointView()))
        pos.modalPresentationStyle = .fullScreen
        let session = MockPOSAccessSession(isLocked: true)
        pos.accessContext = POSExternalViewContext(session: session)
        pos.accessContext?.requestExit = { _ in XCTFail("Locked POS must not ask for approval") }
        defer { pos.accessContext = nil }
        tabBar.present(pos, animated: false)
        XCTAssertTrue(tabBar.presentedViewController === pos)

        // When
        tabBar.navigateTo(.products) {
            XCTFail("The blocked request must not complete")
        }
        tabBar.navigate(to: OrdersDestination.orderList)
        XCTAssertTrue(tabBar.posContainment.blocksExit)
        session.currentStaff = POSLocalRole.admin.staff
        session.isLocked = false

        // Then
        XCTAssertTrue(tabBar.presentedViewController === pos)
        XCTAssertFalse(tabBar.posContainment.blocksExit)
    }

    func test_navigateToTabWithNavigationController_returns_UIViewController_of_the_newly_selected_tab() throws {
        // Given
        let siteID: Int64 = 134
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))

        let tabBarController = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)

        // When
        let navigationController = waitFor { promise in
            tabBarController.navigateToTabWithViewController(.products, animated: false) { navigationController in
                promise(navigationController)
            }
        }

        // Then
        XCTAssertEqual(tabBarController.selectedIndex, WooTab.products.visibleIndex(isPOSTabVisible: false))
        XCTAssertEqual(tabBarController.selectedViewController, navigationController)
    }

    func test_navigateToOrderDetails_for_the_same_store_switches_to_orders_tab_and_opens_order() throws {
        // Given
        let siteID: Int64 = 256
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))

        let mockFeatureFlagService = MockFeatureFlagService()
        ServiceLocator.setFeatureFlagService(mockFeatureFlagService)

        let tabBarController = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)
        TestingAppDelegate.mockTabBarController = tabBarController

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)

        // When
        MainTabBarController.navigateToOrderDetails(with: 155, siteID: siteID)
        waitUntil {
            tabBarController.selectedViewController is TabContainerController
        }

        // Then
        XCTAssertEqual(tabBarController.selectedIndex, WooTab.orders.visibleIndex(isPOSTabVisible: false))
        let tabContainerController = try XCTUnwrap(tabBarController.selectedViewController as? TabContainerController)
        let ordersSplitViewWrapper = try XCTUnwrap(tabContainerController.wrappedController as? OrdersSplitViewWrapperController)
        let splitViewController = try XCTUnwrap(ordersSplitViewWrapper.children.first as? UISplitViewController)

        waitUntil {
            // On a phone the tab switch collapses the split view, which shows the details in the primary column.
            [UISplitViewController.Column.primary, .secondary].contains { column in
                (splitViewController.viewController(for: column) as? UINavigationController)?.topViewController is OrderLoaderViewController
            }
        }

        // Resets the tab bar controller mock at the end of the test.
        TestingAppDelegate.mockTabBarController = nil
    }

    @MainActor
    func test_navigateToOrderList_when_orders_tab_has_a_pushed_screen_then_switches_to_orders_tab_and_pops_to_order_list() throws {
        // Given
        let (tabBarController, ordersNavigationController) = try makeTabBarControllerWithScreenPushedOnOrdersTab()

        // When
        MainTabBarController.navigateToOrderList()

        // Then
        assertOrdersTabShowsOrderList(tabBarController: tabBarController, ordersNavigationController: ordersNavigationController)
    }

    @MainActor
    func test_navigate_when_destination_is_orderList_then_switches_to_orders_tab_and_pops_to_order_list() throws {
        // Given
        let (tabBarController, ordersNavigationController) = try makeTabBarControllerWithScreenPushedOnOrdersTab()

        // When
        tabBarController.navigate(to: OrdersDestination.orderList)

        // Then
        assertOrdersTabShowsOrderList(tabBarController: tabBarController, ordersNavigationController: ordersNavigationController)
    }

    @MainActor
    func test_SpotlightManager_handleUserActivity_when_activity_is_orders_then_switches_to_orders_tab_and_pops_to_order_list() throws {
        // Given
        let (tabBarController, ordersNavigationController) = try makeTabBarControllerWithScreenPushedOnOrdersTab()

        // When
        SpotlightManager.handleUserActivity(NSUserActivity(activityType: WooActivityType.orders.rawValue))

        // Then
        assertOrdersTabShowsOrderList(tabBarController: tabBarController, ordersNavigationController: ordersNavigationController)
    }

    @MainActor
    func test_navigating_to_order_creation_presents_order_form_on_first_visit_to_orders_tab() throws {
        // Given
        let siteID: Int64 = 256
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))
        ServiceLocator.setFeatureFlagService(MockFeatureFlagService())

        let tabBarController = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)
        TestingAppDelegate.mockTabBarController = tabBarController
        window.rootViewController = tabBarController

        // When
        tabBarController.navigate(to: OrdersDestination.createOrder)

        // Then
        waitUntil {
            tabBarController.presentedViewController is OrderFormHostingController
        }

        // Resets the tab bar controller mock at the end of the test.
        TestingAppDelegate.mockTabBarController = nil
    }

    @MainActor
    func test_pos_exit_when_opened_from_the_tab_then_does_not_run_the_locked_launch_reopen() throws {
        // Given
        let mockPOSEligibilityChecker = MockAsyncPOSEligibilityChecker()
        mockPOSEligibilityChecker.initialVisibility = true
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            if case let .publishCardReaderConnections(completion) = action {
                completion(Just<[CardReader]>([]).eraseToAnyPublisher())
            }
            if case let .observeCardReaderUpdateState(completion) = action {
                completion(Just(.none).eraseToAnyPublisher())
            }
            if case let .observeCardReaderReconnectionState(completion) = action {
                completion(Just(.idle).eraseToAnyPublisher())
            }
        }
        let siteID: Int64 = 1126
        let defaultsName = "POSRegularExit.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let featureFlags = MockFeatureFlagService()
        featureFlags.isFeatureFlagEnabledReturnValue[.pointOfSaleRoles] = true
        let tabBar = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController { coder in
            MainTabBarController(coder: coder, featureFlagService: featureFlags, stores: stores,
                                 posTabVisibilityCheckerFactory: { _ in mockPOSEligibilityChecker }, userDefaults: defaults)
        })
        window.rootViewController = tabBar
        XCTAssertNotNil(tabBar.view)
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))
        waitUntil { tabBar.tabRootViewControllers.count == 5 }
        let posTab = try XCTUnwrap(tabBar.viewControllers?[WooTab.pointOfSale.visibleIndex(isPOSTabVisible: true)] as? TabContainerController)

        // When
        XCTAssertFalse(tabBar.tabBarController(tabBar, shouldSelect: posTab))
        waitUntil { tabBar.presentedViewController is POSHostingController }
        defaults.set(true, forKey: POSLockStateKey.key(for: siteID))
        tabBar.dismiss(animated: false)
        waitUntil { tabBar.presentedViewController == nil }

        // Then
        XCTAssertFalse(tabBar.posContainment.blocksExit)
    }

    @MainActor
    func test_launch_reopen_when_pos_reopens_then_keeps_the_launch_cover_until_pos_closes() throws {
        // Given
        let mockPOSEligibilityChecker = MockAsyncPOSEligibilityChecker()
        mockPOSEligibilityChecker.initialVisibility = true
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            if case let .publishCardReaderConnections(completion) = action {
                completion(Just<[CardReader]>([]).eraseToAnyPublisher())
            }
            if case let .observeCardReaderUpdateState(completion) = action {
                completion(Just(.none).eraseToAnyPublisher())
            }
            if case let .observeCardReaderReconnectionState(completion) = action {
                completion(Just(.idle).eraseToAnyPublisher())
            }
        }
        let siteID: Int64 = 1126
        let defaultsName = "POSLaunchCover.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        defaults.set(true, forKey: POSLockStateKey.key(for: siteID))
        let featureFlags = MockFeatureFlagService()
        featureFlags.isFeatureFlagEnabledReturnValue[.pointOfSaleRoles] = true
        stores.updateDefaultStore(storeID: siteID)
        let tabBar = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController { coder in
            MainTabBarController(coder: coder, featureFlagService: featureFlags, stores: stores,
                                 posTabVisibilityCheckerFactory: { _ in mockPOSEligibilityChecker }, userDefaults: defaults)
        })
        window.rootViewController = tabBar
        window.makeKeyAndVisible()
        let hasLaunchCover = { tabBar.view.subviews.contains { $0.accessibilityViewIsModal } }

        // When
        tabBar.posContainment.updateLaunchCover()
        stores.updateDefaultStore(.fake().copy(siteID: siteID))
        waitUntil { tabBar.presentedViewController is POSHostingController }

        // Then
        XCTAssertTrue(hasLaunchCover())

        // When
        tabBar.dismiss(animated: false)
        waitUntil { tabBar.presentedViewController == nil }
        tabBar.posContainment.updateLaunchCover()

        // Then
        XCTAssertFalse(hasLaunchCover())
    }

    @MainActor
    func test_pos_tab_becomes_invisible_after_being_selected_when_initially_visible_then_eligibility_changes() throws {
        // Given
        let mockPOSEligibilityChecker = MockAsyncPOSEligibilityChecker()
        mockPOSEligibilityChecker.initialVisibility = true

        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        // For initializing `CardPresentPaymentService` async in `POSTabCoordinator.presentPOSView`.
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            if case let .publishCardReaderConnections(completion) = action {
                completion(Just<[CardReader]>([]).eraseToAnyPublisher())
            }
            if case let .observeCardReaderUpdateState(completion) = action {
                completion(Just(.none).eraseToAnyPublisher())
            }
            if case let .observeCardReaderReconnectionState(completion) = action {
                completion(Just(.idle).eraseToAnyPublisher())
            }
        }

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        stores: stores,
                                        posTabVisibilityCheckerFactory: { _ in mockPOSEligibilityChecker })
        }) else {
            return
        }

        window.rootViewController = tabBarController

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)

        // When POS tab initial visibility is set to true
        let siteID: Int64 = 1126
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))

        // Then POS tab is visible before eligibility check is returned
        waitUntil {
            tabBarController.tabRootViewControllers.count == 5
        }
        assertThat(tabBarController.tabRootViewController(tab: .pointOfSale, isPOSTabVisible: true),
                   isAnInstanceOf: POSTabViewController.self)
        let posTabContainerController = try XCTUnwrap(
            tabBarController.viewControllers?[WooTab.pointOfSale.visibleIndex(isPOSTabVisible: true)] as? TabContainerController
        )

        // When selecting POS tab
        XCTAssertFalse(tabBarController.tabBarController(tabBarController, shouldSelect: posTabContainerController))

        waitUntil {
            posTabContainerController.presentedViewController is POSHostingController
        }

        // When POS tab becomes invisible
        mockPOSEligibilityChecker.setVisibilityResult(false)

        // Then POS tab is hidden
        waitUntil {
            tabBarController.tabRootViewControllers.count == 4
        }

        assertThat(tabBarController.tabRootViewController(tab: .myStore, isPOSTabVisible: false),
                   isAnInstanceOf: DashboardViewHostingController.self)
        assertThat(tabBarController.tabRootViewController(tab: .orders, isPOSTabVisible: false),
                   isAnInstanceOf: OrdersSplitViewWrapperController.self)
        assertThat(tabBarController.tabRootViewController(tab: .products, isPOSTabVisible: false),
                   isAnInstanceOf: ProductsSplitViewWrapperController.self)

        let hubMenuNavigationController = try XCTUnwrap(tabBarController.tabRootViewController(tab: .hubMenu, isPOSTabVisible: false) as? UINavigationController)
        assertThat(hubMenuNavigationController.topViewController,
                   isAnInstanceOf: HubMenuViewController.self)
    }

    @MainActor
    func test_pos_tab_visibility_is_cached_after_eligibility_check() throws {
        // Given
        let mockPOSEligibilityChecker = MockAsyncPOSEligibilityChecker()
        mockPOSEligibilityChecker.initialVisibility = false

        let mockPOSEligibilityService = MockPOSEligibilityService()

        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        stores: stores,
                                        posTabVisibilityCheckerFactory: { _ in mockPOSEligibilityChecker },
                                        posEligibilityService: mockPOSEligibilityService)
        }) else {
            return
        }

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)

        // When POS tab initial visibility is set to true
        let siteID: Int64 = 1216
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))
        mockPOSEligibilityChecker.setVisibilityResult(true)

        waitUntil {
            tabBarController.tabRootViewControllers.count == 5
        }

        // Then
        XCTAssertEqual(mockPOSEligibilityService.loadCachedPOSTabVisibility(siteID: siteID), true)
    }

    @MainActor
    func test_event_is_tracked_after_eligibility_check() throws {
        // Given
        let mockPOSEligibilityChecker = MockPOSTabVisibilityChecker()
        mockPOSEligibilityChecker.visibility = true

        let storesManager = MockStoresManager(sessionManager: .makeForTesting())

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        analytics: self.analytics,
                                        stores: storesManager,
                                        posTabVisibilityCheckerFactory: { _ in mockPOSEligibilityChecker })
        }) else {
            return
        }

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)

        // When
        let siteID: Int64 = 322
        storesManager.updateDefaultStore(storeID: siteID)
        storesManager.updateDefaultStore(.fake().copy(siteID: siteID))

        // Then
        waitUntil {
            tabBarController.tabRootViewControllers.count == 5
        }

        let indexOfEvent = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: WooAnalyticsStat.pointOfSaleTabVisibilityChecked.rawValue))
        assertEqual(true, analyticsProvider.receivedProperties[safe: indexOfEvent]?["is_visible"] as? Bool)
    }

    func test_initial_tabs_visibility_on_phone_uses_cached_pos_visibility() throws {
        // Given
        let siteID: Int64 = 1126
        let mockPOSEligibilityService = MockPOSEligibilityService()
        mockPOSEligibilityService.cachedTabVisibility[siteID] = true

        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        stores: stores,
                                        posEligibilityService: mockPOSEligibilityService,
                                        isPad: false)
        }) else {
            XCTFail("Failed to instantiate MainTabBarController")
            return
        }

        // When
        stores.updateDefaultStore(storeID: siteID)
        XCTAssertNotNil(tabBarController.view) // This triggers viewDidLoad

        // Then
        let expectedTabs: [WooTab] = [.myStore, .orders, .products, .pointOfSale, .hubMenu]
        let visibleTabs = WooTab.visibleTabs(isPOSTabVisible: true, isBookingsTabVisible: false)
        XCTAssertEqual(tabBarController.viewControllers?.count, expectedTabs.count)
        XCTAssertEqual(visibleTabs, expectedTabs)
    }

    @MainActor
    func test_switching_sites_applies_cached_pos_tab_visibility() throws {
        // Arrange
        let siteA_ID: Int64 = 101
        let siteB_ID: Int64 = 202

        let mockPOSEligibilityService = MockPOSEligibilityService()
        mockPOSEligibilityService.cachedTabVisibility[siteA_ID] = true
        mockPOSEligibilityService.cachedTabVisibility[siteB_ID] = false

        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let mockBookingsEligibilityChecker = MockAsyncBookingsEligibilityChecker()

        let tabBarController = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            MainTabBarController(coder: coder,
                                 stores: stores,
                                 posTabVisibilityCheckerFactory: { site in
                                     POSTabVisibilityChecker(site: site,
                                                             eligibilityService: mockPOSEligibilityService)
                                 },
                                 posEligibilityService: mockPOSEligibilityService,
                                 bookingsEligibilityCheckerFactory: { _ in mockBookingsEligibilityChecker })
        }))

        // Trigger viewDidLoad
        XCTAssertNotNil(tabBarController.view)

        // Action 1: Switch to Site A
        stores.updateDefaultStore(storeID: siteA_ID)
        stores.updateDefaultStore(.fake().copy(siteID: siteA_ID))

        // Assert 1: Site A should have POS, but not Bookings.
        XCTAssertEqual(tabBarController.viewControllers?.count, 5, "There should be 5 tabs for Site A")
        XCTAssertFalse(tabBarController.tabRootViewControllers.contains(where: { $0 is BookingsTabViewHostingController }),
                       "Bookings tab should not be visible for Site A")
        XCTAssertTrue(tabBarController.tabRootViewControllers.contains(where: { $0 is POSTabViewController }),
                       "POS tab should be visible for Site A")


        // Action 2: Switch to Site B
        stores.updateDefaultStore(storeID: siteB_ID)
        stores.updateDefaultStore(.fake().copy(siteID: siteB_ID))

        // Assert 2: Site B should not have cached POS or Bookings visibility.
        XCTAssertEqual(tabBarController.viewControllers?.count, 4, "There should be 4 tabs for Site B")
        XCTAssertFalse(tabBarController.tabRootViewControllers.contains(where: { $0 is BookingsTabViewHostingController }),
                       "Bookings tab should not be visible for Site B before eligibility check completes")
        XCTAssertFalse(tabBarController.tabRootViewControllers.contains(where: { $0 is POSTabViewController }),
                       "POS tab should not be visible for Site B")
    }

    @MainActor
    func test_bookings_tab_becomes_visible_after_eligibility_check_succeeds() throws {
        // Given
        let mockBookingsEligibilityChecker = MockAsyncBookingsEligibilityChecker()

        let mockFeatureFlagService = MockFeatureFlagService()
        ServiceLocator.setFeatureFlagService(mockFeatureFlagService)

        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        guard let tabBarController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            return MainTabBarController(coder: coder,
                                        stores: stores,
                                        bookingsEligibilityCheckerFactory: { _ in mockBookingsEligibilityChecker })
        }) else {
            return
        }

        window.rootViewController = tabBarController

        // Trigger `viewDidLoad`
        XCTAssertNotNil(tabBarController.view)

        // When bookings tab initial visibility is set to true
        let siteID: Int64 = 1126
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))

        // Then bookings tab is hidden before eligibility check is returned
        XCTAssertEqual(tabBarController.tabRootViewControllers.count, 4)

        // When bookings tab becomes visible
        mockBookingsEligibilityChecker.setVisibilityResult(true)

        // Then bookings tab is visible
        waitUntil {
            tabBarController.tabRootViewControllers.count == 5
        }
        assertThat(tabBarController.tabRootViewController(
            tab: .bookings,
            isPOSTabVisible: false,
            isBookingsTabVisible: true
        ), isAnInstanceOf: BookingsTabViewHostingController.self)
    }

    // MARK: - Tab re-selection

    func test_handleTabReselection_when_tab_is_container_wrapped_reselection_handler_then_forwards_to_handler() throws {
        // Given
        let tabBarController = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)
        let reselectionHandler = SpyReselectionController()
        let containerController = TabContainerController()
        containerController.wrappedController = reselectionHandler
        tabBarController.viewControllers = [containerController]
        tabBarController.selectedViewController = containerController

        // When
        tabBarController.handleTabReselection()

        // Then
        // The dispatch must unwrap the container and forward to its wrapped `TabReselectionHandling` content.
        XCTAssertEqual(reselectionHandler.handledCount, 1)
    }

    func test_handleTabReselection_when_tab_is_navigation_controller_then_pops_to_root() throws {
        // Given
        let tabBarController = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)
        let navigationController = UINavigationController(rootViewController: UIViewController())
        navigationController.pushViewController(UIViewController(), animated: false)
        tabBarController.viewControllers = [navigationController]
        tabBarController.selectedViewController = navigationController
        window.rootViewController = tabBarController
        XCTAssertEqual(navigationController.viewControllers.count, 2)

        // When
        tabBarController.handleTabReselection()

        // Then
        // The dispatch must pop the selected tab's navigation stack back to its root.
        waitUntil {
            navigationController.viewControllers.count == 1
        }
    }

    func test_handleTabReselection_when_navigation_root_is_reselection_handler_then_pops_and_forwards() throws {
        // Given
        let tabBarController = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)
        let reselectionHandler = SpyReselectionController()
        let navigationController = UINavigationController(rootViewController: reselectionHandler)
        navigationController.pushViewController(UIViewController(), animated: false)
        tabBarController.viewControllers = [navigationController]
        tabBarController.selectedViewController = navigationController
        window.rootViewController = tabBarController

        // When
        tabBarController.handleTabReselection()

        // Then
        // The dispatch must pop the stack to its root and forward to the root's handler.
        waitUntil {
            navigationController.viewControllers.count == 1 && reselectionHandler.handledCount == 1
        }
    }

    func test_handleTabReselection_when_a_screen_refuses_to_pop_then_root_handler_is_not_notified() throws {
        // Given
        let tabBarController = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)
        let reselectionHandler = SpyReselectionController()
        let navigationController = UINavigationController(rootViewController: reselectionHandler)
        navigationController.pushViewController(NonPoppableViewController(), animated: false)
        tabBarController.viewControllers = [navigationController]
        tabBarController.selectedViewController = navigationController
        window.rootViewController = tabBarController

        // When
        tabBarController.handleTabReselection()

        // Then
        // A refused pop must leave the stack alone and skip the root's own reset.
        XCTAssertEqual(navigationController.viewControllers.count, 2)
        XCTAssertEqual(reselectionHandler.handledCount, 0)
    }
}

private extension MainTabBarControllerTests {
    /// Returns a tab bar controller showing My store, with a screen pushed onto the Orders tab's order list.
    @MainActor
    func makeTabBarControllerWithScreenPushedOnOrdersTab() throws -> (MainTabBarController, UINavigationController) {
        let siteID: Int64 = 256
        stores.updateDefaultStore(storeID: siteID)
        stores.updateDefaultStore(.fake().copy(siteID: siteID))
        ServiceLocator.setFeatureFlagService(MockFeatureFlagService())

        let tabBarController = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController)
        TestingAppDelegate.mockTabBarController = tabBarController
        window.rootViewController = tabBarController

        waitFor { promise in
            tabBarController.navigateTo(.orders) {
                promise(())
            }
        }
        let tabContainerController = try XCTUnwrap(tabBarController.selectedViewController as? TabContainerController)
        let ordersSplitViewWrapper = try XCTUnwrap(tabContainerController.wrappedController as? OrdersSplitViewWrapperController)
        let splitViewController = try XCTUnwrap(ordersSplitViewWrapper.children.first as? UISplitViewController)
        let ordersNavigationController = try XCTUnwrap(splitViewController.viewController(for: .primary) as? UINavigationController)
        ordersNavigationController.pushViewController(UIViewController(), animated: false)
        waitFor { promise in
            tabBarController.navigateTo(.myStore) {
                promise(())
            }
        }
        XCTAssertNotEqual(tabBarController.selectedIndex, WooTab.orders.visibleIndex(isPOSTabVisible: false))
        XCTAssertEqual(ordersNavigationController.viewControllers.count, 2)
        return (tabBarController, ordersNavigationController)
    }

    @MainActor
    func assertOrdersTabShowsOrderList(tabBarController: MainTabBarController, ordersNavigationController: UINavigationController) {
        waitUntil {
            tabBarController.selectedIndex == WooTab.orders.visibleIndex(isPOSTabVisible: false)
                && ordersNavigationController.viewControllers.count == 1
        }
        XCTAssertTrue(ordersNavigationController.topViewController is OrdersRootViewController)
    }
}

private final class SpyReselectionController: UIViewController, TabReselectionHandling {
    private(set) var handledCount = 0

    func handleTabReselection() {
        handledCount += 1
    }
}

/// Refuses to pop, mimicking a screen with unsaved changes.
private final class NonPoppableViewController: UIViewController {
    override func shouldPopOnBackButton() -> Bool {
        false
    }
}

extension MainTabBarController {
    var tabRootViewControllers: [UIViewController] {
        var rootViewControllers = [UIViewController]()

        guard let viewControllers else {
            return rootViewControllers
        }

        for viewController in viewControllers {
            if let navigationController = viewController as? UINavigationController {
                guard let containedViewController = navigationController.viewControllers.first else {
                    continue
                }
                rootViewControllers.append(containedViewController)
            } else if let containerController = viewController as? TabContainerController {
                guard let containedViewController = containerController.wrappedController else {
                    continue
                }
                rootViewControllers.append(containedViewController)
            }
        }

        return rootViewControllers
    }

    func tabRootViewController(tab: WooTab, isPOSTabVisible: Bool, isBookingsTabVisible: Bool = false) -> UIViewController? {
        // swiftlint:disable:next empty_enum_arguments
        guard let viewController = tabRootViewControllers[safe: tab.visibleIndex(
            isPOSTabVisible: isPOSTabVisible,
            isBookingsTabVisible: isBookingsTabVisible
        )] else {
            XCTFail("Unexpected access to root controller at tab: \(tab)")
            return nil
        }
        return viewController
    }

    func tabContainerController(tab: WooTab, isPOSTabVisible: Bool, isBookingsTabVisible: Bool = false) -> UIViewController? {
        guard let viewController = viewControllers?[tab.visibleIndex(isPOSTabVisible: isPOSTabVisible, isBookingsTabVisible: isBookingsTabVisible)] else {
            XCTFail("Unexpected access to container controller at tab: \(tab)")
            return nil
        }
        return viewController
    }
}

@MainActor
private final class MockAsyncPOSEligibilityChecker: POSTabVisibilityCheckerProtocol {
    var initialVisibility: Bool = false
    private var visibilityResult: Bool?
    private var visibilityContinuation: CheckedContinuation<Bool, Never>?

    func setVisibilityResult(_ result: Bool) {
        visibilityResult = result
        if let continuation = visibilityContinuation {
            visibilityContinuation = nil
            continuation.resume(returning: result)
        }
    }

    func checkInitialVisibility() -> Bool {
        initialVisibility
    }

    func checkVisibility() async -> Bool {
        if let visibilityResult {
            return visibilityResult
        }
        return await withCheckedContinuation { continuation in
            visibilityContinuation = continuation
        }
    }
}

@MainActor
private final class MockAsyncBookingsEligibilityChecker: @preconcurrency BookingsTabEligibilityCheckerProtocol {
    private var visibilityResult: Bool?
    private var visibilityContinuation: CheckedContinuation<Bool, Never>?

    func setVisibilityResult(_ result: Bool) {
        visibilityResult = result
        if let continuation = visibilityContinuation {
            visibilityContinuation = nil
            continuation.resume(returning: result)
        }
    }

    func checkVisibility() async -> Bool {
        if let visibilityResult {
            return visibilityResult
        }
        return await withCheckedContinuation { continuation in
            visibilityContinuation = continuation
        }
    }
}

private extension MainTabBarControllerTests {
    @MainActor
    func makeTabBarControllerWithHiddenPOSTab(pushNotesManager: PushNotesManager, siteID: Int64?) throws -> MainTabBarController {
        let posTabVisibilityChecker = MockPOSTabVisibilityChecker()
        posTabVisibilityChecker.visibility = false
        let tabBarController = try XCTUnwrap(UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController(creator: { coder in
            MainTabBarController(coder: coder,
                                 stores: self.stores,
                                 pushNotesManager: pushNotesManager,
                                 posTabVisibilityCheckerFactory: { _ in posTabVisibilityChecker })
        }))
        // Triggers `viewDidLoad`, which subscribes to foreground notifications.
        XCTAssertNotNil(tabBarController.view)
        if let siteID {
            stores.updateDefaultStore(storeID: siteID)
            stores.updateDefaultStore(.fake().copy(siteID: siteID))
        }
        return tabBarController
    }
}
