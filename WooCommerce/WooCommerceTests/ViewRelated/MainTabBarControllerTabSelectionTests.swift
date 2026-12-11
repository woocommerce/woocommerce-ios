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
        let visibleTabCount = try #require(tabBarController.tabBar.items?.count)
        let extraItem = UITabBarItem(title: "Extra", image: nil, tag: visibleTabCount)
        tabBarController.tabBar.items = (tabBarController.tabBar.items ?? []) + [extraItem]

        // When
        tabBarController.tabBar(tabBarController.tabBar, didSelect: extraItem)

        // Then
        #expect(tabBarController.selectedIndex < visibleTabCount)
    }
}
