import Testing
import UIKit
@testable import WooCommerce

@MainActor
struct OrdersSplitViewWrapperControllerTests {
    @Test func presenting_order_loader_reuses_secondary_navigation_controller() throws {
        // Given
        let viewController = OrdersSplitViewWrapperController(siteID: 123)
        viewController.loadViewIfNeeded()
        let splitViewController = try #require(viewController.children.first as? UISplitViewController)
        let initialNavigationController = try #require(
            splitViewController.viewController(for: .secondary) as? UINavigationController
        )

        // When
        viewController.presentDetails(for: 456, siteID: 123)

        // Then
        let updatedNavigationController = try #require(
            splitViewController.viewController(for: .secondary) as? UINavigationController
        )
        #expect(updatedNavigationController === initialNavigationController)
        #expect(updatedNavigationController.topViewController is OrderLoaderViewController)
    }

    @Test func collapsing_orders_with_detail_transfers_its_navigation_item_to_the_primary_bar() throws {
        // Given
        let viewController = OrdersSplitViewWrapperController(siteID: 123)
        viewController.loadViewIfNeeded()
        let splitViewController = try #require(viewController.children.first as? WooSplitViewController)
        let primaryNavigationController = try #require(
            splitViewController.viewController(for: .primary) as? UINavigationController
        )
        let secondaryNavigationController = try #require(
            splitViewController.viewController(for: .secondary) as? UINavigationController
        )
        viewController.presentDetails(for: 456, siteID: 123)
        let detailViewController = try #require(secondaryNavigationController.topViewController)

        // When
        let selectedColumn = splitViewController.splitViewController(
            splitViewController,
            topColumnForCollapsingToProposedTopColumn: .secondary
        )

        #expect(secondaryNavigationController.topViewController === detailViewController)
        #expect(primaryNavigationController.viewControllers.count == 1)
        splitViewController.splitViewControllerDidCollapse(splitViewController)

        // Then
        #expect(selectedColumn == .primary)
        #expect(primaryNavigationController.topViewController === detailViewController)
        #expect(secondaryNavigationController.viewControllers.isEmpty)
        #expect(primaryNavigationController.navigationBar.items?.contains(where: { $0 === detailViewController.navigationItem }) == true)
        #expect(secondaryNavigationController.navigationBar.items?.contains(where: { $0 === detailViewController.navigationItem }) == false)
    }

    @Test func test_showOrderList_when_order_details_are_on_top_in_collapsed_layout_then_pops_to_order_list() throws {
        // Given
        let viewController = OrdersSplitViewWrapperController(siteID: 123)
        viewController.loadViewIfNeeded()
        let splitViewController = try #require(viewController.children.first as? WooSplitViewController)
        let primaryNavigationController = try #require(
            splitViewController.viewController(for: .primary) as? UINavigationController
        )
        viewController.presentDetails(for: 456, siteID: 123)
        _ = splitViewController.splitViewController(splitViewController, topColumnForCollapsingToProposedTopColumn: .secondary)
        splitViewController.splitViewControllerDidCollapse(splitViewController)
        #expect(primaryNavigationController.topViewController is OrderLoaderViewController)

        // When
        viewController.showOrderList()

        // Then
        #expect(primaryNavigationController.viewControllers.count == 1)
        #expect(primaryNavigationController.topViewController is OrdersRootViewController)
    }

    @Test func test_showOrderList_when_a_screen_refuses_to_pop_then_keeps_that_screen_on_top() throws {
        // Given
        let viewController = OrdersSplitViewWrapperController(siteID: 123)
        viewController.loadViewIfNeeded()
        let splitViewController = try #require(viewController.children.first as? WooSplitViewController)
        let primaryNavigationController = try #require(
            splitViewController.viewController(for: .primary) as? UINavigationController
        )
        let screenWithUnsavedChanges = NonPoppableViewController()
        primaryNavigationController.pushViewController(screenWithUnsavedChanges, animated: false)
        primaryNavigationController.pushViewController(UIViewController(), animated: false)

        // When
        viewController.showOrderList()

        // Then
        #expect(primaryNavigationController.topViewController === screenWithUnsavedChanges)
    }

    @Test func collapsing_split_view_moves_content_between_navigation_bars_without_shared_items() {
        // Given
        let splitViewController = UISplitViewController(style: .doubleColumn)
        let rootViewController = UIViewController()
        let detailViewController = UIViewController()
        let primaryNavigationController = UINavigationController(rootViewController: rootViewController)
        let secondaryNavigationController = UINavigationController(rootViewController: detailViewController)
        let sut = SplitViewNavigationStack(splitViewController: splitViewController,
                                           primaryNavigationController: primaryNavigationController,
                                           secondaryNavigationController: secondaryNavigationController)

        // When
        sut.prepareForCollapsing(showsSecondaryContent: true)
        #expect(secondaryNavigationController.viewControllers.isEmpty == false)
        sut.didCollapse()

        // Then
        #expect(primaryNavigationController.viewControllers == [rootViewController, detailViewController])
        #expect(secondaryNavigationController.viewControllers.isEmpty)
        #expect(detailViewController.navigationController === primaryNavigationController)
        #expect(primaryNavigationController.navigationBar.items?.contains(where: { $0 === detailViewController.navigationItem }) == true)
        #expect(secondaryNavigationController.navigationBar.items?.contains(where: { $0 === detailViewController.navigationItem }) == false)
        #expect(sut.navigationItemsHaveSingleOwners())
    }

    @Test func expanding_split_view_removes_content_from_primary_before_restoring_secondary() {
        // Given
        let splitViewController = UISplitViewController(style: .doubleColumn)
        let rootViewController = UIViewController()
        let detailViewController = UIViewController()
        let childViewController = UIViewController()
        let primaryNavigationController = UINavigationController(rootViewController: rootViewController)
        let secondaryNavigationController = UINavigationController()
        secondaryNavigationController.viewControllers = [detailViewController, childViewController]
        let sut = SplitViewNavigationStack(splitViewController: splitViewController,
                                           primaryNavigationController: primaryNavigationController,
                                           secondaryNavigationController: secondaryNavigationController)
        sut.prepareForCollapsing(showsSecondaryContent: true)
        #expect(secondaryNavigationController.viewControllers.isEmpty == false)
        sut.didCollapse()

        // When
        sut.didExpand()

        // Then
        #expect(primaryNavigationController.viewControllers == [rootViewController])
        #expect(secondaryNavigationController.viewControllers == [detailViewController, childViewController])
        #expect(detailViewController.navigationController === secondaryNavigationController)
        #expect(childViewController.navigationController === secondaryNavigationController)
        #expect(primaryNavigationController.navigationBar.items?.contains(where: { $0 === detailViewController.navigationItem }) == false)
        #expect(secondaryNavigationController.navigationBar.items?.contains(where: { $0 === detailViewController.navigationItem }) == true)
        #expect(sut.navigationItemsHaveSingleOwners())
    }

    @Test func replacing_collapsed_content_detaches_previous_controller_before_attaching_replacement() {
        // Given
        let splitViewController = UISplitViewController(style: .doubleColumn)
        let rootViewController = UIViewController()
        let initialDetailViewController = UIViewController()
        let replacementDetailViewController = UIViewController()
        let primaryNavigationController = UINavigationController(rootViewController: rootViewController)
        let secondaryNavigationController = UINavigationController(rootViewController: initialDetailViewController)
        let sut = SplitViewNavigationStack(splitViewController: splitViewController,
                                           primaryNavigationController: primaryNavigationController,
                                           secondaryNavigationController: secondaryNavigationController)
        sut.prepareForCollapsing(showsSecondaryContent: true)
        #expect(secondaryNavigationController.viewControllers.isEmpty == false)
        sut.didCollapse()

        // When
        sut.setContentViewControllers([replacementDetailViewController], showsInCollapsedLayout: true)

        // Then
        #expect(initialDetailViewController.navigationController == nil)
        #expect(replacementDetailViewController.navigationController === primaryNavigationController)
        #expect(primaryNavigationController.viewControllers == [rootViewController, replacementDetailViewController])
        #expect(secondaryNavigationController.viewControllers.isEmpty)
        #expect(sut.navigationItemsHaveSingleOwners())
    }

    @Test func setting_collapsed_content_with_animation_detaches_before_animating_the_primary_stack() {
        // Given
        let splitViewController = CollapsedSplitViewController(style: .doubleColumn)
        let rootViewController = UIViewController()
        let detailViewController = UIViewController()
        let primaryNavigationController = NavigationControllerUpdateSpy(rootViewController: rootViewController)
        let secondaryNavigationController = NavigationControllerUpdateSpy()
        let sut = SplitViewNavigationStack(splitViewController: splitViewController,
                                           primaryNavigationController: primaryNavigationController,
                                           secondaryNavigationController: secondaryNavigationController)

        // When
        sut.setContentViewControllers([detailViewController], showsInCollapsedLayout: true, animated: true)

        // Then
        #expect(secondaryNavigationController.viewControllers.isEmpty)
        #expect(primaryNavigationController.lastPushAnimation == true)
        #expect(primaryNavigationController.viewControllers == [rootViewController, detailViewController])
        #expect(sut.navigationItemsHaveSingleOwners())
    }
}

/// Refuses to pop, mimicking a screen with unsaved changes.
private final class NonPoppableViewController: UIViewController {
    override func shouldPopOnBackButton() -> Bool {
        false
    }
}

private final class CollapsedSplitViewController: UISplitViewController {
    override var isCollapsed: Bool { true }
}

private final class NavigationControllerUpdateSpy: UINavigationController {
    private(set) var lastPushAnimation: Bool?

    override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        lastPushAnimation = animated
        super.pushViewController(viewController, animated: animated)
    }
}

@MainActor
struct SplitViewPendingCollapseTests {
    @Test
    func test_set_content_when_collapse_is_pending_then_installs_latest_content() {
        // Given
        let (stack, primary, secondary) = makeStack()
        stack.prepareForCollapsing(showsSecondaryContent: true)
        let replacement = UIViewController()

        // When
        stack.setContentViewControllers([replacement], showsInCollapsedLayout: true)
        #expect(stack.contentViewControllers == [replacement])
        stack.didCollapse()

        // Then
        #expect(primary.topViewController === replacement)
        #expect(secondary.viewControllers.isEmpty)
    }

    @Test
    func test_remove_content_when_collapse_is_pending_then_does_not_restore_removed_content() {
        // Given
        let (stack, primary, secondary) = makeStack()
        stack.prepareForCollapsing(showsSecondaryContent: true)

        // When
        stack.removeAllContent()
        #expect(stack.contentViewControllers.isEmpty)
        stack.didCollapse()

        // Then
        #expect(primary.viewControllers.count == 1)
        #expect(secondary.viewControllers.isEmpty)
        #expect(stack.contentViewControllers.isEmpty)
    }

    @Test
    func test_set_placeholder_when_collapse_is_pending_then_keeps_placeholder_in_secondary() {
        // Given
        let (stack, primary, secondary) = makeStack()
        stack.prepareForCollapsing(showsSecondaryContent: true)
        let placeholder = UIViewController()

        // When
        stack.setContentViewControllers([placeholder], showsInCollapsedLayout: false)
        stack.didCollapse()

        // Then
        #expect(primary.viewControllers.count == 1)
        #expect(secondary.viewControllers == [placeholder])
        #expect(stack.contentViewControllers == [placeholder])
    }

    private func makeStack() -> (SplitViewNavigationStack, UINavigationController, UINavigationController) {
        let split = UISplitViewController(style: .doubleColumn)
        let primary = UINavigationController(rootViewController: UIViewController())
        let secondary = UINavigationController(rootViewController: UIViewController())
        return (SplitViewNavigationStack(splitViewController: split,
                                          primaryNavigationController: primary,
                                          secondaryNavigationController: secondary), primary, secondary)
    }
}
