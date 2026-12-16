import UIKit
import Yosemite

/// Controller to wrap the orders split view
///
@MainActor
final class OrdersSplitViewWrapperController: UIViewController, UsesCompactLayoutInNarrowWindow {
    private let siteID: Int64

    private lazy var ordersSplitViewController = WooSplitViewController(
        columnForCollapsingHandler: { [weak self] splitViewController in
            self?.handleCollapsingSplitView(splitViewController: splitViewController) ?? .primary
        },
        didCollapseHandler: { [weak self] splitViewController in
            self?.handleDidCollapse(splitViewController: splitViewController)
        },
        didExpandHandler: { [weak self] splitViewController in
            self?.handleDidExpand(splitViewController: splitViewController)
        }
    )
    private lazy var ordersViewController = OrdersRootViewController(
        siteID: siteID,
        switchDetailsHandler: { [weak self] viewModels, currentIndex, isSelectedManually, onCompletion in
            guard let self else {
                onCompletion?(false)
                return
            }
            self.handleSwitchingDetails(viewModels: viewModels,
                                        currentIndex: currentIndex,
                                        isSelectedManually: isSelectedManually,
                                        onCompletion: onCompletion)
        }
    )
    private let primaryNavigationController = WooTabNavigationController()
    private let secondaryNavigationController = WooNavigationController()
    private lazy var navigationStack = SplitViewNavigationStack(splitViewController: ordersSplitViewController,
                                                                primaryNavigationController: primaryNavigationController,
                                                                secondaryNavigationController: secondaryNavigationController)

    init(siteID: Int64) {
        self.siteID = siteID
        super.init(nibName: nil, bundle: nil)
        configureSplitView()
        configureTabBarItem()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureChildViewController()
    }

    /// Presents the Details for the Notification with the specified Identifier.
    ///
    func presentDetails(for notification: PushNotification) {
        guard let orderID = notification.meta?.identifier(forKey: .order) else {
            DDLogError("## Notification with [\(String(describing: notification.noteID))] lacks its OrderID!")
            return
        }
        let notificationSiteID = notification.resolvedSiteID()

        // workaround - delay to ensure the transition to the secondary column works after switching stores
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
            presentDetails(for: Int64(orderID), siteID: notificationSiteID, note: notification.note)
        }
    }

    func presentDetails(for orderID: Int64, siteID: Int64, note: Note? = nil) {
        // If the order cannot be selected from the order list like when it hasn't been fetched remotely,
        // `OrderLoaderViewController` is shown instead.
        guard ordersViewController.selectOrderFromListIfPossible(for: orderID) else {
            // In #12071, it seems that some users are seeing the loader pushed twice, which causes a crash.
            // This shouldn't really be possible, but just in case, this check may improve these crashes.
            guard !orderLoaderAlreadyShownInSecondaryView(for: orderID) else {
                return
            }
            // Loading stores the order before this callback, so the order list can select and scroll to it.
            let loaderViewController = OrderLoaderViewController(orderID: orderID, siteID: Int64(siteID), note: note) { [weak self] order in
                self?.ordersViewController.selectShownOrderIfListed(id: order.orderID)
            }
            return showSecondaryView(loaderViewController)
        }
    }

    private func orderLoaderAlreadyShownInSecondaryView(for orderID: Int64) -> Bool {
        guard let loaderController = navigationStack.topContentViewController as? OrderLoaderViewController else {
            return false
        }
        return loaderController.orderID == orderID
    }

    /// Returns the tab to the order list. Like tab re-selection, a screen with unsaved changes
    /// refuses the pop and stays on top. The list keeps its scroll position.
    func showOrderList() {
        guard primaryNavigationController.viewControllers.count > 1 else {
            return
        }
        primaryNavigationController.popToRootOrScrollToTop(animated: false)
    }

    func presentOrderCreationFlow() {
        ordersViewController.presentOrderCreationFlow()
    }

    func presentOrderCreationFlow(for customerID: Int64, billing: Address?, shipping: Address?) {
        ordersViewController.presentOrderCreationFlowWithCustomer(id: customerID, billing: billing, shipping: shipping)
    }
}

private extension OrdersSplitViewWrapperController {
    func showEmptyView() {
        let emptyStateViewController = EmptyStateViewController(style: .basic)
        let config = EmptyStateViewController.Config.simpleImageWithDescription(image: .shoppingBagsImage,
                                                                               details: Localization.emptyOrderDetails)
        emptyStateViewController.configure(config)
        showSecondaryView(emptyStateViewController, showsInCollapsedLayout: false)
    }

    func isShowingEmptyView() -> Bool {
        navigationStack.contentViewControllers.contains(where: { $0 is EmptyStateViewController })
    }

    func showSecondaryView(_ viewController: UIViewController,
                           showsInCollapsedLayout: Bool = true,
                           onCompletion: (() -> Void)? = nil) {
        // added to remove double details presented bug #11752 https://github.com/woocommerce/woocommerce-ios/pull/11753#discussion_r1463020153
        // - white debugging noticed that ordersViewController.navigationController had multiple orders in the view controllers list
        ordersViewController.navigationController?.popToRootViewController(animated: false)

        navigationStack.setContentViewControllers([viewController],
                                                  showsInCollapsedLayout: showsInCollapsedLayout,
                                                  animated: ordersSplitViewController.isCollapsed && showsInCollapsedLayout)
        if !ordersSplitViewController.isCollapsed {
            ordersSplitViewController.show(.secondary)
        }
        completeAfterShowingSecondary(onCompletion)
    }

    func completeAfterShowingSecondary(_ completion: (() -> Void)?) {
        guard let completion else {
            return
        }

        if let transitionCoordinator = ordersSplitViewController.transitionCoordinator,
           transitionCoordinator.animate(alongsideTransition: nil, completion: { _ in
                completion()
           }) {
            return
        }

        DispatchQueue.main.async {
            completion()
        }
    }

    /// This is to update the order detail in split view
    ///
    func handleSwitchingDetails(viewModels: [OrderDetailsViewModel],
                                currentIndex: Int,
                                isSelectedManually: Bool,
                                onCompletion: ((_ hasBeenSelected: Bool) -> Void)? = nil) {
        // If the order details is auto-selected (from `viewDidLayoutSubviews`) and the empty view isn't shown,
        // it does not override the secondary view content.
        guard isSelectedManually || isShowingEmptyView() else {
            onCompletion?(false)
            return
        }

        guard viewModels.isNotEmpty else {
            showEmptyView()
            onCompletion?(false)
            return
        }

        let orderDetailsViewController = OrderDetailsViewController(
            viewModels: viewModels,
            currentIndex: currentIndex,
            switchDetailsHandler: { [weak self] viewModels, currentIndex, isSelectedManually, completion in
                self?.handleSwitchingDetails(viewModels: viewModels,
                                             currentIndex: currentIndex,
                                             isSelectedManually: isSelectedManually,
                                             onCompletion: completion)
            })

        // When navigating between orders using up and down arrows (referred to "quick order navigation" in code), each new Order Details screen
        // shown should replace the topViewController, to avoid having to tap back through several Order Details
        // screens in the navigation stack. The back button should always go to the Order List.
        // The up and down arrows are enabled when there is more than one item in `viewModels`.
        guard
            let viewModel = viewModels[safe: currentIndex],
            let existingOrderDetailsViewController = navigationStack.topContentViewController as? OrderDetailsViewController,
            existingOrderDetailsViewController.isQuickOrderNavigationSupported() == orderDetailsViewController.isQuickOrderNavigationSupported()
        else {
            // When showing an order without quick navigation, it simply sets the order details to the secondary view.
            showSecondaryView(orderDetailsViewController) {
                onCompletion?(true)
            }
            return
        }

        if !existingOrderDetailsViewController.isPresentingViewModelOrder(viewModel) {
            navigationStack.replaceTopContentViewController(with: orderDetailsViewController, showsInCollapsedLayout: true)
            ordersViewController.onOrderSelected(id: viewModel.order.orderID)
        }

        if !ordersSplitViewController.isCollapsed {
            ordersSplitViewController.show(.secondary)
        }
        completeAfterShowingSecondary {
            onCompletion?(true)
        }
    }
}

private extension OrdersSplitViewWrapperController {
    func configureSplitView() {
        primaryNavigationController.viewControllers = [ordersViewController]
        ordersSplitViewController.setViewController(primaryNavigationController, for: .primary)

        ordersSplitViewController.setViewController(secondaryNavigationController, for: .secondary)
        showEmptyView()
    }

    func handleCollapsingSplitView(splitViewController _: UISplitViewController) -> UISplitViewController.Column {
        navigationStack.prepareForCollapsing(showsSecondaryContent: !isShowingEmptyView())
        return .primary
    }

    func handleDidExpand(splitViewController _: UISplitViewController) {
        navigationStack.didExpand()
        if navigationStack.contentViewControllers.isEmpty {
            showEmptyView()
            ordersViewController.restoreSelectedOrderDetails()
        }
    }

    func handleDidCollapse(splitViewController _: UISplitViewController) {
        navigationStack.didCollapse()
    }

    /// Set up properties for `self` as a root tab bar controller.
    ///
    func configureTabBarItem() {
        title = Localization.ordersTabTitle
        tabBarItem.title = Localization.ordersTabTitle
        tabBarItem.image = .pagesImage
        tabBarItem.accessibilityIdentifier = "tab-bar-orders-item"
    }

    func configureChildViewController() {
        let contentView = ordersSplitViewController.view!
        addChild(ordersSplitViewController)
        view.addSubview(contentView)
        ordersSplitViewController.didMove(toParent: self)

        contentView.translatesAutoresizingMaskIntoConstraints = false
        view.pinSubviewToAllEdges(contentView)
    }
}

extension OrdersSplitViewWrapperController: @MainActor TabReselectionHandling {
    /// Returns the orders list (primary column) to its root when the Orders tab is re-selected.
    func handleTabReselection() {
        primaryNavigationController.popToRootOrScrollToTop(animated: true)
    }
}

extension OrdersSplitViewWrapperController: @MainActor DeepLinkNavigator {
    func navigate(to destination: any DeepLinkDestinationProtocol) {
        guard let ordersDestination = destination as? OrdersDestination else {
            return
        }
        switch ordersDestination {
        case .createOrder:
            presentOrderCreationFlow()
        case .orderList:
            showOrderList()
        }
    }
}

extension OrdersSplitViewWrapperController {
    private enum Localization {
        static let ordersTabTitle = NSLocalizedString("Orders", comment: "The title of the Orders tab.")
        static let emptyOrderDetails = NSLocalizedString("No order selected",
                                                         comment: "Message on the detail view of the Orders tab before any order is selected")
    }
}
