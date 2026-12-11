import Testing
import UIKit
@testable import WooCommerce

@MainActor
struct MainTabBarControllerTabSelectionTests {
    @Test func tabBar_didSelect_when_item_is_beyond_the_visible_tabs_then_does_not_crash() throws {
        // Given
        let tabBarController = try #require(
            UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() as? MainTabBarController
        )
        _ = tabBarController.view
        tabBarController.updateTabViewControllers(isPOSTabVisible: false, isBookingsTabVisible: false)
        let visibleTabCount = try #require(tabBarController.viewControllers?.count)
        let extraViewController = UIViewController()
        extraViewController.tabBarItem = UITabBarItem(title: "Extra", image: nil, tag: visibleTabCount)
        tabBarController.viewControllers = (tabBarController.viewControllers ?? []) + [extraViewController]
        let extraItem = extraViewController.tabBarItem!

        // When
        tabBarController.tabBar(tabBarController.tabBar, didSelect: extraItem)

        // Then
        #expect(tabBarController.selectedIndex < visibleTabCount)
    }
}
