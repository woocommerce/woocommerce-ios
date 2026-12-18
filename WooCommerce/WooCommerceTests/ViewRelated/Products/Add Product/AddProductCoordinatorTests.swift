import TestKit
import XCTest
import Yosemite

import YosemiteTestHelpers
@testable import WooCommerce
import WordPressUI

@MainActor
final class AddProductCoordinatorTests: XCTestCase {
    private var navigationController: UINavigationController!
    private var storageManager: MockStorageManager!
    private let sampleSiteID: Int64 = 100
    private var analyticsProvider: MockAnalyticsProvider!
    private var analytics: WooAnalytics!

    override func setUp() {
        super.setUp()
        navigationController = UINavigationController()
        storageManager = MockStorageManager()

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        window.rootViewController = navigationController

        analyticsProvider = MockAnalyticsProvider()
        analytics = WooAnalytics(analyticsProvider: analyticsProvider)
    }

    override func tearDown() {
        navigationController = nil
        storageManager = nil

        analytics = nil
        analyticsProvider = nil

        super.tearDown()
    }

    func test_it_presents_bottom_sheet_on_start() {
        // Arrange
        let coordinator = makeAddProductCoordinator()

        // Action
        coordinator.start()
        waitUntil {
            coordinator.navigationController.presentedViewController != nil
        }

        // Assert
        assertThat(coordinator.navigationController.presentedViewController, isAnInstanceOf: BottomSheetViewController.self)
    }

    func test_it_presents_AddProductWithAIActionSheet_on_start_when_eligible_for_ProductCreationAI() {
        // Given
        let coordinator = makeAddProductCoordinator(
            addProductWithAIEligibilityChecker: MockProductCreationAIEligibilityChecker(isEligible: true)
        )

        // When
        coordinator.start()
        waitUntil {
            coordinator.navigationController.presentedViewController != nil
        }

        // Then
        assertThat(coordinator.navigationController.presentedViewController, isAnInstanceOf: AddProductWithAIActionSheetHostingController.self)
    }

    func test_it_presents_other_bottom_sheet_on_start_when_not_eligible_for_ProductCreationAI() {
        // Given
        storageManager.insertSampleProduct(readOnlyProduct: .fake().copy(siteID: sampleSiteID, isSampleItem: false))
        let coordinator = makeAddProductCoordinator(
            addProductWithAIEligibilityChecker: MockProductCreationAIEligibilityChecker(isEligible: false)
        )

        // When
        coordinator.start()
        waitUntil {
            coordinator.navigationController.presentedViewController != nil
        }

        // Then
        assertThat(coordinator.navigationController.presentedViewController, isAnInstanceOf: BottomSheetViewController.self)
    }

    func test_it_presents_product_form_on_start_when_the_source_is_announcement_modal() {
        // Given
        let coordinator = makeAddProductCoordinator(
            source: .productDescriptionAIAnnouncementModal,
            addProductWithAIEligibilityChecker: MockProductCreationAIEligibilityChecker(isEligible: true)
        )

        // When
        coordinator.start()

        // Then
        waitUntil {
            coordinator.navigationController.topViewController is ProductFormViewController<ProductFormViewModel>
        }
    }

    func test_AddProductWithAIActionSheet_when_only_variable_subscription_can_be_created_then_excludes_simple_subscription() throws {
        // Given
        let coordinator = makeAddProductCoordinator(
            addProductWithAIEligibilityChecker: MockProductCreationAIEligibilityChecker(isEligible: true),
            wooSubscriptionProductsEligibilityChecker: MockWooSubscriptionProductsEligibilityChecker(isEligible: true,
                                                                                                     canCreateSimpleSubscription: false,
                                                                                                     canCreateVariableSubscription: true)
        )

        // When
        coordinator.start()
        waitUntil {
            coordinator.navigationController.presentedViewController != nil
        }

        // Then
        let actionSheet = try XCTUnwrap(coordinator.navigationController.presentedViewController as? AddProductWithAIActionSheetHostingController)
        let expectedTypes: [BottomSheetProductType] = [
            .simple(isVirtual: false),
            .simple(isVirtual: true),
            .variable,
            .variableSubscription,
            .grouped,
            .affiliate
        ]
        assertEqual(expectedTypes, actionSheet.rootView.productTypes)
    }

    func test_AddProductWithAIActionSheet_when_subscription_creation_is_disabled_in_stored_settings_then_excludes_subscription_types() throws {
        // Given
        insertActiveWooSubscriptionsPluginWithCreationDisabled()
        let coordinator = makeAddProductCoordinator(
            addProductWithAIEligibilityChecker: MockProductCreationAIEligibilityChecker(isEligible: true)
        )

        // When
        coordinator.start()
        waitUntil {
            coordinator.navigationController.presentedViewController != nil
        }

        // Then
        let actionSheet = try XCTUnwrap(coordinator.navigationController.presentedViewController as? AddProductWithAIActionSheetHostingController)
        let expectedTypes: [BottomSheetProductType] = [
            .simple(isVirtual: false),
            .simple(isVirtual: true),
            .variable,
            .grouped,
            .affiliate
        ]
        assertEqual(expectedTypes, actionSheet.rootView.productTypes)
    }

    // MARK: Analytics

    func test_it_tracks_ai_entry_point_displayed_event_when_presenting_AddProductWithAIActionSheet() throws {
        // Given
        let coordinator = makeAddProductCoordinator(
            addProductWithAIEligibilityChecker: MockProductCreationAIEligibilityChecker(isEligible: true)
        )

        assertEmpty(analyticsProvider.receivedEvents)

        // When
        coordinator.start()
        waitUntil {
            coordinator.navigationController.presentedViewController != nil
        }

        // Then
        XCTAssertTrue(analyticsProvider.receivedEvents.contains("product_creation_ai_entry_point_displayed"))
    }
}

private extension AddProductCoordinatorTests {
    func insertActiveWooSubscriptionsPluginWithCreationDisabled() {
        let siteID = sampleSiteID
        let plugin = SystemPlugin.fake().copy(siteID: siteID, plugin: "woocommerce-subscriptions/woocommerce-subscriptions.php", active: true)
        let settings = ["woocommerce_subscriptions_enable_simple_subscription", "woocommerce_subscriptions_enable_variable_subscription"].map {
            SiteSetting.fake().copy(siteID: siteID, settingID: $0, value: "no", settingGroupKey: SiteSettingGroup.subscriptions.rawValue)
        }
        let saved = expectation(description: "Save Woo Subscriptions plugin and settings")
        storageManager.performAndSave({ storage in
            storage.insertNewObject(ofType: StorageSystemPlugin.self).update(with: plugin)
            settings.forEach { storage.insertNewObject(ofType: StorageSiteSetting.self).update(with: $0) }
        }, completion: { saved.fulfill() }, on: .main)
        wait(for: [saved], timeout: Constants.expectationTimeout)
    }

    func makeAddProductCoordinator(
        source: AddProductCoordinator.Source = .productsTab,
        addProductWithAIEligibilityChecker: ProductCreationAIEligibilityCheckerProtocol = MockProductCreationAIEligibilityChecker(),
        wooSubscriptionProductsEligibilityChecker: WooSubscriptionProductsEligibilityCheckerProtocol? = nil
    ) -> AddProductCoordinator {
        let view = UIView()
        return AddProductCoordinator(siteID: sampleSiteID,
                                     source: source,
                                     sourceView: .view(view),
                                     sourceNavigationController: navigationController,
                                     storage: storageManager,
                                     addProductWithAIEligibilityChecker: addProductWithAIEligibilityChecker,
                                     wooSubscriptionProductsEligibilityChecker: wooSubscriptionProductsEligibilityChecker,
                                     analytics: analytics,
                                     isFirstProduct: false)
    }
}
