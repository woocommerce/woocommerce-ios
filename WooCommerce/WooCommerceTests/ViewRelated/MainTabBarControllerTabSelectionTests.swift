import Testing
import TestKit
import UIKit
import Yosemite
@testable import WooCommerce

@MainActor
struct MainTabBarControllerTabSelectionTests {
    @Test func tabBar_didSelect_when_item_is_beyond_the_visible_tabs_then_does_not_crash() throws {
        // Given
        let stores = DefaultStoresManager.testingInstance
        ServiceLocator.setStores(stores)
        ServiceLocator.setFeatureFlagService(MockFeatureFlagService())
        stores.updateDefaultStore(storeID: 134)
        stores.updateDefaultStore(.fake().copy(siteID: 134))
        let tabBarController = try #require(
            UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController
        )
        _ = tabBarController.view
        let visibleTabCount = try #require(tabBarController.viewControllers?.count)
        let extraViewController = UIViewController()
        extraViewController.tabBarItem = UITabBarItem(title: "Extra", image: nil, tag: visibleTabCount)
        tabBarController.viewControllers = (tabBarController.viewControllers ?? []) + [extraViewController]
        let extraItem = try #require(extraViewController.tabBarItem)

        // When
        tabBarController.tabBar(tabBarController.tabBar, didSelect: extraItem)

        // Then
        #expect(tabBarController.selectedIndex < visibleTabCount)
    }
}
