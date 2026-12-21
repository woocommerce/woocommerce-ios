import Combine
import UIKit
import Gridicons
import Yosemite
import WordPressUI
import SafariServices
import SwiftUI
import StoreDesignSystem
import WooFoundation

private typealias SyncReason = OrderListSyncActionUseCase.SyncReason

@MainActor
protocol OrderListViewControllerDelegate: AnyObject {
    /// Called when `OrderListViewController` (or `OrdersViewController`) is about to fetch Orders from the API.
    ///
    func orderListViewControllerWillSynchronizeOrders(_ viewController: UIViewController)

    /// Called when new the order list has been synced and the sync timestamp changes.
    ///
    func orderListViewControllerSyncTimestampChanged(_ syncTimestamp: Date)

    /// Called when an order list `UIScrollView`'s `scrollViewDidScroll` event is triggered from the user.
    ///
    func orderListScrollViewDidScroll(_ scrollView: UIScrollView)

    /// Called when the hosted order-list header requests the filters flow.
    ///
    func orderListViewControllerDidRequestFilters(_ viewController: OrderListViewController)

    /// Called when the hosted order-list header's content or height changes.
    ///
    func orderListViewControllerHeaderDidChange(_ viewController: OrderListViewController)

    /// Called when a user press a clear filters button. Eg. the clear filters button in the empty screen.
    ///
    func clearFilters()
}

/// OrderListViewController: Displays the list of Orders associated to the active Store / Account.
///
@MainActor
final class OrderListViewController: UIViewController {
    /// Callback closure when an order is selected either manually (by the user) or automatically in multi-column view.
    /// `allViewModels` is a list of order details view models that are available in a stack when the split view is collapsed
    /// so that the user can navigate between order details easily. `index` is the default index of order details to be shown.
    /// `isSelectedManually` indicates whether the order details is selected manually, as the first order can be auto-selected when the split
    /// view has multiple columns but only if the empty view is shown.
    /// `onCompletion` is called after switching details completes, with a boolean that indicates if the order details has been selected.
    /// When multi-column split view is shown, auto-selection only works if the empty state isn't shown.
    typealias SelectOrderDetails = @MainActor @Sendable (_ allViewModels: [OrderDetailsViewModel],
                                                         _ index: Int,
                                                         _ isSelectedManually: Bool,
                                                         _ onCompletion: ((_ hasBeenSelected: Bool) -> Void)?) -> Void

    weak var delegate: OrderListViewControllerDelegate?

    private let viewModel: OrderListViewModel

    /// Main TableView.
    ///
    @IBOutlet weak var tableView: UITableView!
    @IBOutlet private weak var tableViewTopConstraint: NSLayoutConstraint!

    /// The data source that is bound to `tableView`.
    private var dataSource: UITableViewDiffableDataSource<Section, Item>?
    private var ordersSnapshot = FetchResultSnapshot()
    private let refreshUpdates = ListRefreshUpdates()

    /// Returns the first Order in the OrderList datasource
    ///
    var firstAvailableOrder: Order? {
        guard let objectID = ordersSnapshot.itemIdentifiers.first,
              let orderViewModel = viewModel.detailsViewModel(withID: objectID) else {
            return nil
        }
        return orderViewModel.order
    }

    /// Pull To Refresh Support.
    ///
    private lazy var refreshControl: UIRefreshControl = {
        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(self, action: #selector(pullToRefresh(sender:)), for: .valueChanged)
        return refreshControl
    }()

    /// Footer "Loading More" Spinner.
    ///
    private lazy var footerSpinnerView = FooterSpinnerView()

    private lazy var storeFooterSpinnerView = StoreOrderListFooterView()

    /// The view shown if the list is empty.
    ///
    private lazy var emptyStateView = ListEmptyView()

    private lazy var storeEmptyStateView = StoreOrderListFooterView(fillsAvailableHeight: true)

    /// SyncCoordinator: Keeps tracks of which pages have been refreshed, and encapsulates the "What should we sync now" logic.
    ///
    private let syncingCoordinator = SyncingCoordinator()

    /// Timestamp for last successful sync.
    /// Reads and feeds from `OrderListSyncBackgroundTask.latestSyncDate`
    ///
    private(set) var lastFullSyncTimestamp: Date {
        get {
            OrderListSyncBackgroundTask.latestSyncDate
        }
        set {
            OrderListSyncBackgroundTask.latestSyncDate = newValue
            updateStoreHeader()
            delegate?.orderListViewControllerSyncTimestampChanged(newValue)
        }
    }

    /// Minimum time interval allowed between full sync.
    ///
    private let minimalIntervalBetweenSync: TimeInterval = {
        return 30 * 60 // 30m
    }()

    /// UI Active State
    ///
    private var state: State = .results

    private var cancellables = Set<AnyCancellable>()

    private let siteID: Int64

    private let stores: StoresManager

    private let usesStoreDesignSystem: Bool

    lazy var storeHeaderView = StoreOrderListHeaderView(frame: .zero)

    private var isStoreBannerExpanded = true

    /// Current top banner that is displayed.
    ///
    private var topBannerView: UIView?

    /// Callback closure when an order is selected
    private let switchDetailsHandler: SelectOrderDetails

    /// Currently selected index path in the table view
    ///
    private var selectedIndexPath: IndexPath?

    /// Currently selected order ID in the table view
    ///
    private var selectedOrderID: Int64?

    /// Notice presentation handler
    ///
    private var noticePresenter: NoticePresenter = DefaultNoticePresenter()

    // MARK: - View Lifecycle

    /// Designated initializer.
    ///
    init(siteID: Int64,
         title: String,
         viewModel: OrderListViewModel,
         usesStoreDesignSystem: Bool = false,
         stores: StoresManager = ServiceLocator.stores,
         switchDetailsHandler: @escaping SelectOrderDetails) {
        self.siteID = siteID
        self.viewModel = viewModel
        self.usesStoreDesignSystem = usesStoreDesignSystem
        self.stores = stores
        self.switchDetailsHandler = switchDetailsHandler

        super.init(nibName: type(of: self).nibName, bundle: nil)

        self.title = title
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("Not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        createDataSource()

        registerUserActivity()

        registerTableViewHeadersAndCells()
        configureTableView()
        configureLiquidGlassTabBarUnderlap()
        configureDynamicTypeUpdates()

        configureViewModel()
        configureSyncingCoordinator()
    }

    private func createDataSource() {
        guard dataSource == nil else {
            return
        }

        let dataSource = UITableViewDiffableDataSource<Section, Item>(
            tableView: tableView,
            cellProvider: makeCellProvider()
        )
        dataSource.defaultRowAnimation = .fade

        self.dataSource = dataSource
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        syncingCoordinator.resynchronize(reason: SyncReason.viewWillAppear.rawValue)

        // Fix any _incomplete_ animation if the orders were deleted and refetched from
        // a different location (or Orders tab).
        //
        // We can remove this once we've replaced XLPagerTabStrip.
        tableView.reloadData()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        // Do not carry an active refresh animation across tab or navigation transitions.
        // The underlying synchronization continues and updates the list when it completes.
        refreshControl.endRefreshing()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        refreshUpdates.cancel()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        highlightSelectedRowIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !usesStoreDesignSystem {
            tableView.updateHeaderHeight()
        }
        updateEmptyStateHeight()

        // To fix this issue, the selected item checking is now called after `viewDidLayoutSubviews`, where `isCollapsed` value is
        // correctly set.
        // This additionally ensures that an order is selected when changing from horizontally compact to regular.
        // Select the first order if we're showing in an open split view (i.e. on iPad in some size classes)
        guard let splitViewController,
              !splitViewController.isCollapsed else {
            return
        }
        checkSelectedItem()
    }

    override func willTransition(to newCollection: UITraitCollection, with coordinator: UIViewControllerTransitionCoordinator) {
        super.willTransition(to: newCollection, with: coordinator)
        if selectedIndexPath != nil {
            // Reload table view to update selected state on the list when changing rotation
            tableView.reloadData()
        }
    }

    /// Called when an order is shown and the order should be selected in the order list.
    /// - Parameter orderID: ID of the order to be selected in the order list.
    /// - Parameter shouldScrollIfNeeded: Boolean flag to turn on scrolling if the newly selected row is not visible
    func onOrderSelected(id orderID: Int64, shouldScrollIfNeeded: Bool = false) {
        selectedOrderID = orderID
        selectedIndexPath = indexPath(for: orderID)
        highlightSelectedRowIfNeeded(shouldScrollIfNeeded: shouldScrollIfNeeded)
    }

    /// Returns a function that creates cells for `dataSource`.
    private func makeCellProvider() -> UITableViewDiffableDataSource<Section, Item>.CellProvider {
        return { [weak self] tableView, indexPath, item in
            if case .placeholder = item {
                if self?.usesStoreDesignSystem == true {
                    let cell = tableView.dequeueReusableCell(StoreOrderListTableViewCell.self, for: indexPath)
                    cell.configurePlaceholder()
                    return cell
                }
                let cell = tableView.dequeueReusableCell(withIdentifier: Constants.loadingCellIdentifier, for: indexPath)
                cell.stopGhostAnimation()
                cell.isUserInteractionEnabled = false
                cell.accessibilityElementsHidden = true
                cell.accessoryType = .none
                cell.layoutIfNeeded()
                return cell
            }

            let viewModel = item.objectID.flatMap { self?.viewModel.cellViewModel(withID: $0) }
            guard self?.usesStoreDesignSystem == true else {
                let cell = tableView.dequeueReusableCell(OrderTableViewCell.self, for: indexPath)
                cell.configureCell(viewModel: viewModel)
                cell.layoutIfNeeded()
                return cell
            }

            let cell = tableView.dequeueReusableCell(StoreOrderListTableViewCell.self, for: indexPath)
            cell.configure(viewModel: viewModel,
                           isFirstInSection: indexPath.row == 0,
                           isLastInSection: indexPath.row == tableView.numberOfRows(inSection: indexPath.section) - 1)
            cell.layoutIfNeeded()
            return cell
        }
    }
}


// MARK: - User Interface Initialization
//
private extension OrderListViewController {
    /// Initialize ViewModel operations
    ///
    func configureViewModel() {
        viewModel.onShouldResynchronize = { [weak self] reason in
            guard let self else { return }

            // New-order notifications should update storage even when Orders is not visible,
            // so the latest data is ready when the merchant returns to the list.
            guard reason == .pushNotification || self.viewIfLoaded?.window != nil else { return }

            // Send a delegate event in case the updated happened while the app was in the background.
            self.delegate?.orderListViewControllerSyncTimestampChanged(lastFullSyncTimestamp)

            self.syncingCoordinator.resynchronize(reason: reason.rawValue)
        }

        viewModel.onShouldResynchronizeIfNewFiltersAreApplied = { [weak self] in
            self?.syncingCoordinator.resynchronize(reason: SyncReason.newFiltersApplied.rawValue)
        }

        viewModel.activate()

        /// Update the `dataSource` whenever there is a new snapshot.
        viewModel.snapshot.sink { [weak self] snapshot in
            guard let self else { return }

            ordersSnapshot = snapshot
            refreshUpdates.perform {
                self.transitionToResultsUpdatedState(updateSnapshot: true)
            }
        }.store(in: &cancellables)

        /// Reconfigure visible cells when the stored order statuses change, so status labels
        /// pick up the latest server-provided names (e.g. after the first sync completes).
        viewModel.statusesDidChange
            .sink { [weak self] in
                guard let self else { return }
                refreshUpdates.perform { self.reconfigureOrderRows() }
            }
            .store(in: &cancellables)

        /// Update the top banner when needed
        viewModel.$topBanner
            .sink { [weak self] topBannerType in
                guard let self else { return }
                refreshUpdates.perform { self.renderTopBanner(topBannerType) }
            }
            .store(in: &cancellables)
    }

    /// Setup: Sync'ing Coordinator
    ///
    func configureSyncingCoordinator() {
        syncingCoordinator.delegate = self
    }

    /// Setup: TableView
    ///
    func configureTableView() {
        tableView.delegate = self
        tableView.dataSource = dataSource

        let backgroundColor = usesStoreDesignSystem ? UIColor(Color.storeSurface) : .listBackground
        view.backgroundColor = backgroundColor
        tableView.accessibilityIdentifier = "orders-table-view"
        tableView.backgroundColor = backgroundColor
        tableView.separatorStyle = usesStoreDesignSystem ? .none : .singleLine
        tableView.refreshControl = refreshControl
        if usesStoreDesignSystem {
            storeFooterSpinnerView.setContent(StoreOrderListProgressView(isAnimating: false))
            storeFooterSpinnerView.show(in: tableView)
        } else {
            tableView.tableFooterView = footerSpinnerView
        }
        tableView.estimatedSectionHeaderHeight = Constants.estimatedHeaderHeight
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.sectionFooterHeight = .leastNonzeroMagnitude
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = UITableView.automaticDimension
        tableView.allowsFocus = supportsFocus()
        updateStoreHeader()
    }

    func configureDynamicTypeUpdates() {
        guard usesStoreDesignSystem else { return }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: OrderListViewController, _: UITraitCollection) in
            controller.delegate?.orderListViewControllerHeaderDidChange(controller)
            controller.updateEmptyStateHeight()
        }
    }

    func configureLiquidGlassTabBarUnderlap() {
        guard #available(iOS 26.0, *) else {
            return
        }

        tableViewTopConstraint.isActive = false
        tableView.topAnchor.constraint(equalTo: view.topAnchor).isActive = true
        view.pinSubviewBottomToBottomAnchorReplacingSafeArea(tableView)
    }

    /// Registers all of the available table view cells and headers
    ///
    func registerTableViewHeadersAndCells() {
        tableView.registerNib(for: OrderTableViewCell.self)
        tableView.register(StoreOrderListTableViewCell.self)
        // Keep loading cells separate so their skeleton layout never inherits an order's content.
        tableView.register(OrderTableViewCell.loadNib(), forCellReuseIdentifier: Constants.loadingCellIdentifier)

        let headerType = TwoColumnSectionHeaderView.self
        tableView.register(headerType.loadNib(), forHeaderFooterViewReuseIdentifier: headerType.reuseIdentifier)
        tableView.register(StoreOrderListSectionHeaderView.self,
                           forHeaderFooterViewReuseIdentifier: StoreOrderListSectionHeaderView.reuseIdentifier)
    }
}

// MARK: - Actions
//
extension OrderListViewController {
    func updateFilters(_ filters: FilterOrderListViewModel.Filters?) {
        viewModel.updateFilters(filters: filters)
        updateStoreHeader()
    }

    func requestFilters() {
        delegate?.orderListViewControllerDidRequestFilters(self)
    }

    @objc func pullToRefresh(sender: UIRefreshControl) {
        ServiceLocator.analytics.track(.ordersListPulledToRefresh)
        delegate?.orderListViewControllerWillSynchronizeOrders(self)
        NotificationCenter.default.post(name: .ordersBadgeReloadRequired, object: nil)
        refreshUpdates.beginRefreshing { [weak self] in
            guard let self else { return }
            ordersSnapshot.reconfigureItems(ordersSnapshot.itemIdentifiers)
            transitionToResultsUpdatedState(updateSnapshot: true)
            renderTopBanner(viewModel.topBanner)
        }
        syncingCoordinator.resynchronize(reason: SyncReason.pullToRefresh.rawValue) { [weak self] in
            self?.refreshUpdates.endRefreshing(sender)
        }
    }

    func showErrorNotice(_ notice: Notice, in viewController: UIViewController) {
        noticePresenter.presentingViewController = viewController
        noticePresenter.enqueue(notice: notice)
    }

    private func markOrderAsCompleted(resultID: FetchResultSnapshotObjectID) {
        guard let orderDetailsViewModel = viewModel.detailsViewModel(withID: resultID) else {
            return DDLogError("⛔️ ViewModel for resultID: \(resultID) not found")
        }
        /// Actions that performs the mark completed request remotely.
        let fulfillmentProcess = orderDetailsViewModel.markCompleted(flow: .list)

        /// Messages configuration
        let noticeConfiguration = OrderFulfillmentNoticePresenter.NoticeConfiguration(
            successTitle: Localization.markCompletedNoticeTitle(orderID: orderDetailsViewModel.order.orderID),
            errorTitle: Localization.markCompletedErrorNoticeTitle(orderID: orderDetailsViewModel.order.orderID))

        /// Fires fulfillment action, observes its result and enqueue the appropriate notices.
        let presenter = OrderFulfillmentNoticePresenter(noticeConfiguration: noticeConfiguration)
        presenter.present(process: fulfillmentProcess)
    }
}

// MARK: - Sync'ing Helpers
//
extension OrderListViewController: SyncingCoordinatorDelegate {

    /// Synchronizes the Orders for the Default Store (if any).
    /// Sets `retryTimeout` as `true`.
    ///
    func sync(pageNumber: Int, pageSize: Int, reason: String?, onCompletion: ((Bool) -> Void)?) {
        sync(pageNumber: pageNumber, pageSize: pageSize, reason: reason, retryTimeout: true, onCompletion: onCompletion)
    }

    /// Synchronizes the Orders for the Default Store (if any).
    /// When retry timeout is `true` it retires the request one time recursively when a timeout happens.
    ///
    func sync(pageNumber: Int, pageSize: Int, reason: String? = nil, retryTimeout: Bool, onCompletion: ((Bool) -> Void)? = nil) {
        // Decide if we need to continue with the sync depending on custom conditions between sync reason and latest sync
        if let syncReason = SyncReason(rawValue: reason ?? ""), pageNumber == syncingCoordinator.pageFirstIndex {

            switch syncReason {
            case .viewWillAppear where Date().timeIntervalSince(lastFullSyncTimestamp) < minimalIntervalBetweenSync:
                onCompletion?(true) // less than 30m from last full sync
                return
            case .viewWillAppear:
                refreshControl.showRefreshAnimation(on: self.tableView)
            default:
                break
            }
        }

        refreshUpdates.perform { transitionToSyncingState() }
        viewModel.dataLoadingError = nil

        let action = viewModel.synchronizationAction(
            siteID: siteID,
            pageNumber: pageNumber,
            pageSize: pageSize,
            reason: SyncReason(rawValue: reason ?? ""),
            lastFullSyncTimestamp: lastFullSyncTimestamp) { [weak self] totalDuration, error in
                guard let self else {
                    return
                }

                if let error {
                    ServiceLocator.analytics.track(event: .ordersListLoadError(error))
                    DDLogError("⛔️ Error synchronizing orders: \(error)")

                    // Recursively retries timeout errors when required.
                    if error.isTimeoutError && retryTimeout {

                        self.sync(pageNumber: pageNumber, pageSize: pageSize, reason: reason, retryTimeout: false, onCompletion: onCompletion)
                        ServiceLocator.analytics.track(event: .ConnectivityTool.automaticTimeoutRetry())
                        return
                    } else {
                        self.viewModel.dataLoadingError = error
                    }
                } else {
                    if pageNumber == self.syncingCoordinator.pageFirstIndex {
                        // save timestamp of last successful update
                        self.lastFullSyncTimestamp = Date()
                    }

                    let totalCompletedOrderCount = self.viewModel.totalCompletedOrderCount(pageNumber: pageNumber)
                    ServiceLocator.analytics.track(event: .ordersListLoaded(totalDuration: totalDuration,
                                                                            pageNumber: pageNumber,
                                                                            filters: self.viewModel.filters,
                                                                            totalCompletedOrders: totalCompletedOrderCount))
                }

                self.refreshUpdates.perform {
                    self.transitionToResultsUpdatedState()
                    self.refreshControl.endRefreshing()
                }
                onCompletion?(error == nil)
        }

        stores.dispatch(action)
    }

    /// Sets the current top banner in the table view header
    ///
    private func showTopBannerView() {
        guard let topBannerView else { return }

        // Configure header container view
        let headerContainer = UIView(frame: CGRect(x: 0, y: 0, width: Int(tableView.frame.width), height: 0))
        headerContainer.addSubview(topBannerView)
        headerContainer.pinSubviewToAllEdges(topBannerView)

        // Resolve the new banner's initial layout without animating its content from zero-sized frames.
        UIView.performWithoutAnimation {
            tableView.tableHeaderView = headerContainer
            tableView.updateHeaderHeight()
            headerContainer.layoutIfNeeded()
            updateEmptyStateHeight()
        }
    }

    /// Hide the top banner from the table view header
    ///
    private func hideTopBannerView() {
        topBannerView?.removeFromSuperview()
        topBannerView = nil
        if tableView.tableHeaderView != nil {
            // Setting tableHeaderView = nil when having a previous value keeps an extra header space (See p5T066-3c3#comment-12307)
            // This solution avoids it by adding an almost zero height header (Originally from https://stackoverflow.com/a/18938763/428353)
            tableView.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: tableView.bounds.size.width, height: CGFloat.leastNonzeroMagnitude))
        }

        tableView.updateHeaderHeight()
        updateEmptyStateHeight()
    }

    func updateStoreHeader(topBanner: OrderListViewModel.TopBanner? = nil) {
        guard usesStoreDesignSystem, isViewLoaded else { return }

        storeHeaderView.configure(state: makeStoreHeaderState(topBanner: topBanner ?? viewModel.topBanner),
                                  onFilter: { [weak self] in self?.requestFilters() },
                                  onToggleBanner: { [weak self] in self?.toggleStoreBannerExpansion() },
                                  onTroubleshoot: { [weak self] in self?.troubleshootTopBannerError() },
                                  onContactSupport: { [weak self] in self?.showTopBannerSupport() },
                                  onRetryCurrency: { [weak self] in self?.viewModel.retryStoreCurrencySync() })
        delegate?.orderListViewControllerHeaderDidChange(self)
        updateEmptyStateHeight()
    }

    func toggleStoreBannerExpansion() {
        guard usesStoreDesignSystem,
              let state = storeHeaderView.state,
              case .error = state.banner else {
            return
        }

        isStoreBannerExpanded.toggle()
        updateStoreHeader()
    }

    func makeStoreHeaderState(topBanner: OrderListViewModel.TopBanner) -> StoreOrderListHeaderState {
        let lastUpdatedText: String? = {
            guard lastFullSyncTimestamp != .distantPast else { return nil }
            let formatter = lastFullSyncTimestamp.isSameDay(as: Date.now) ? DateFormatter.timeFormatter : DateFormatter.dateAndTimeFormatter
            return OrderListLocalization.lastUpdatedText(time: formatter.string(from: lastFullSyncTimestamp))
        }()

        let banner: StoreOrderListHeaderState.Banner
        switch topBanner {
        case .none:
            banner = .none
        case .currencyUnavailable:
            banner = .currencyUnavailable
        case .error(let error):
            let errorType = ErrorTopBannerFactory.ErrorType(error: error)
            banner = .error(title: errorType.title, message: errorType.info)
        }

        return StoreOrderListHeaderState(activeFilterCount: viewModel.filters?.numberOfActiveFilters ?? 0,
                                         lastUpdatedText: lastUpdatedText,
                                         banner: banner,
                                         isBannerExpanded: isStoreBannerExpanded)
    }
}

// MARK: - Spinner Helpers
//
extension OrderListViewController {

    /// Starts the Footer Spinner animation, whenever `mustStartFooterSpinner` returns *true*.
    ///
    private func ensureFooterSpinnerIsStarted() {
        guard mustStartFooterSpinner() else {
            return
        }

        if usesStoreDesignSystem {
            storeFooterSpinnerView.setContent(StoreOrderListProgressView(isAnimating: true))
            storeFooterSpinnerView.updateHeight(in: tableView)
        } else {
            footerSpinnerView.startAnimating()
        }
    }

    /// Whenever we're sync'ing an Orders Page that's beyond what we're currently displaying, this method will return *true*.
    ///
    private func mustStartFooterSpinner() -> Bool {
        guard let highestPageBeingSynced = syncingCoordinator.highestPageBeingSynced else {
            return false
        }

        return highestPageBeingSynced * SyncingCoordinator.Defaults.pageSize > ordersSnapshot.numberOfItems
    }

    /// Stops animating the Footer Spinner.
    ///
    private func ensureFooterSpinnerIsStopped() {
        if usesStoreDesignSystem {
            storeFooterSpinnerView.setContent(StoreOrderListProgressView(isAnimating: false))
            storeFooterSpinnerView.updateHeight(in: tableView)
        } else {
            footerSpinnerView.stopAnimating()
        }
    }
}

// MARK: - Split view helpers
//
private extension OrderListViewController {
    /// Highlights the selected row if any row has been selected and the split view is not collapsed.
    /// Removes the selected state otherwise.
    ///
    func highlightSelectedRowIfNeeded(shouldScrollIfNeeded: Bool = false) {
        guard let selectedOrderID, let orderIndexPath = indexPath(for: selectedOrderID) else {
            tableView.deselectSelectedRowWithAnimation(true)
            return
        }
        if splitViewController?.isCollapsed == true {
            tableView.deselectRow(at: orderIndexPath, animated: false)
        } else {
            tableView.selectRow(at: orderIndexPath, animated: false, scrollPosition: .none)
            if shouldScrollIfNeeded {
                tableView.scrollToRow(at: orderIndexPath, at: .none, animated: true)
            }
        }
    }

    /// Focus code crashes on iPadOS 16 and 16.1 versions
    /// peaMlT-Ng-p2
    /// https://github.com/woocommerce/woocommerce-ios/issues/13485
    private func supportsFocus() -> Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            return true
        }

        if #available(iOS 16.2, *) {
            return true
        } else {
            return false
        }
    }

    /// Checks to see if there is a selected order ID, and selects its order.
    /// Otherwise, try to select first item.
    ///
    func checkSelectedItem(forceShowingDetails: Bool = false) {
        guard let orderID = selectedOrderID else {
            selectFirstItemIfPossible()
            return
        }
        let selected = selectOrderFromListIfPossible(for: orderID, isTriggeredByUserAction: forceShowingDetails)
        if !selected {
            selectedIndexPath = nil
            switchDetailsHandler([], 0, true, nil)
        }
    }

    /// Attempts setting the first item in the list as selected if there's any item at all.
    /// Otherwise, triggers closure to remove the current selected item from the split view's secondary column.
    ///
    func selectFirstItemIfPossible() {
        guard let objectID = dataSource?.snapshot().itemIdentifiers.compactMap(\.objectID).first,
              let orderDetailsViewModel = viewModel.detailsViewModel(withID: objectID),
                state != .empty else {
            selectedOrderID = nil
            selectedIndexPath = nil
            return switchDetailsHandler([], 0, false, nil)
        }
        switchDetailsHandler([orderDetailsViewModel], 0, false) { [weak self] hasBeenSelected in
            guard let self else { return }
            if hasBeenSelected {
                onOrderSelected(id: orderDetailsViewModel.order.orderID)
            }
        }
    }

    func indexPath(for orderID: Int64) -> IndexPath? {
        guard let dataSource else {
            return nil
        }
        for identifier in dataSource.snapshot().itemIdentifiers {
            if let objectID = identifier.objectID,
               let detailsViewModel = viewModel.detailsViewModel(withID: objectID),
               detailsViewModel.order.orderID == orderID,
               let indexPath = dataSource.indexPath(for: identifier) {
                return indexPath
            }
        }
        return nil
    }
}

extension OrderListViewController {
    /// Recreates the selected detail without changing the selected row.
    func restoreSelectedOrderDetails() {
        checkSelectedItem(forceShowingDetails: true)
    }

    /// Adds ability to select any order
    /// Used when opening an order with deep link
    /// - Parameter orderID: ID of the order to select in the list.
    /// - Parameter isTriggeredByUserAction: Reflects if the order selection was triggered by a manual user action and not a view lifecycle update
    /// Practically if the `isTriggeredByUserAction` is true, then the order details will be force presented
    /// even if `selectedOrderID` is the same as the new `orderID`
    /// - Parameter shouldScrollIfNeeded: Whether to scroll the list to the selected row if it is not visible.
    /// - Returns: Whether the order to select is in the list already (i.e. the order has been fetched and exists locally).
    func selectOrderFromListIfPossible(
        for orderID: Int64,
        isTriggeredByUserAction: Bool = false,
        shouldScrollIfNeeded: Bool = false,
    ) -> Bool {
        guard let dataSource else {
            return false
        }
        for identifier in dataSource.snapshot().itemIdentifiers {
            if let objectID = identifier.objectID,
               let detailsViewModel = viewModel.detailsViewModel(withID: objectID),
               detailsViewModel.order.orderID == orderID {
                let orderNotAlreadySelected = selectedOrderID != orderID
                let indexPath = dataSource.indexPath(for: identifier)
                let indexPathNotAlreadySelected = selectedIndexPath != indexPath
                let shouldSwitchDetails = orderNotAlreadySelected || indexPathNotAlreadySelected || isTriggeredByUserAction
                if shouldSwitchDetails {
                    showOrderDetails(detailsViewModel.order, shouldScrollIfNeeded: shouldScrollIfNeeded)
                }
                else {
                    onOrderSelected(id: orderID, shouldScrollIfNeeded: shouldScrollIfNeeded)
                }
                return true
            }
        }
        return false
    }

    /// Selects and scrolls to an order shown outside of the list, like a loaded notification order,
    /// when the list contains it. Otherwise, the current selection is kept.
    func selectShownOrderIfListed(id orderID: Int64) {
        guard indexPath(for: orderID) != nil else {
            return
        }
        onOrderSelected(id: orderID, shouldScrollIfNeeded: true)
    }

    func showOrderDetails(_ order: Order, shouldScrollIfNeeded: Bool = false, onCompletion: ((Bool) -> Void)? = nil) {
        let viewModel = OrderDetailsViewModel(order: order)
        switchDetailsHandler([viewModel], 0, true) { [weak self] hasBeenSelected in
            guard let self else { return }
            if hasBeenSelected {
                onOrderSelected(id: order.orderID, shouldScrollIfNeeded: shouldScrollIfNeeded)
            }
            onCompletion?(hasBeenSelected)
        }
    }
}

// MARK: - Empty state view configuration
//
private extension OrderListViewController {
    func configureEmptyStateView() {
        guard let filters = viewModel.filters, filters.numberOfActiveFilters != 0 else {
            if usesStoreDesignSystem {
                storeEmptyStateView.setContent(StoreOrderListEmptyView(title: Localization.allOrdersEmptyStateMessage,
                                                                       titleIsStrong: true,
                                                                       emphasizedTitle: nil,
                                                                       details: Localization.allOrdersEmptyStateDetail,
                                                                       image: .boxesImage,
                                                                       actionTitle: Localization.learnMore,
                                                                       action: showLearnMore))
                return
            }
            emptyStateView.configure(message: NSAttributedString(string: Localization.allOrdersEmptyStateMessage),
                                     image: .boxesImage,
                                     details: Localization.allOrdersEmptyStateDetail,
                                     buttonTitle: Localization.learnMore) { [weak self] _ in
                guard let self else { return }
                WebviewHelper.launch(WooConstants.URLs.blog.asURL(), with: self)
            }
            return
        }

        if usesStoreDesignSystem {
            let title = String.localizedStringWithFormat(Localization.filteredOrdersEmptyStateMessage, filters.readableString)
            storeEmptyStateView.setContent(StoreOrderListEmptyView(title: title,
                                                                   titleIsStrong: false,
                                                                   emphasizedTitle: filters.readableString,
                                                                   details: nil,
                                                                   image: .magnifyingGlassNotFound,
                                                                   actionTitle: Localization.clearButton,
                                                                   action: clearFilters))
            return
        }

        let boldSearchKeyword = NSAttributedString(string: filters.readableString,
                                                   attributes: [.font: EmptyStateViewController.Config.messageFont.bold])
        let message = NSMutableAttributedString(string: Localization.filteredOrdersEmptyStateMessage)
        message.replaceFirstOccurrence(of: "%@", with: boldSearchKeyword)

        emptyStateView.configure(message: message,
                                 image: .magnifyingGlassNotFound,
                                 details: "",
                                 buttonTitle: Localization.clearButton) { [weak self] _ in
            self?.delegate?.clearFilters()
        }
    }

    func updateEmptyStateHeight() {
        if usesStoreDesignSystem {
            storeEmptyStateView.updateHeight(in: tableView)
        } else {
            emptyStateView.updateHeight(in: tableView)
        }
    }

    func showLearnMore() {
        WebviewHelper.launch(WooConstants.URLs.blog.asURL(), with: self)
    }

    func clearFilters() {
        delegate?.clearFilters()
    }
}

// MARK: - UITableViewDelegate Conformance
//
extension OrderListViewController: UITableViewDelegate {

    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        dataSource?.itemIdentifier(for: indexPath)?.objectID == nil ? nil : indexPath
    }

    func tableView(_ tableView: UITableView, canFocusRowAt indexPath: IndexPath) -> Bool {
        dataSource?.itemIdentifier(for: indexPath)?.objectID != nil
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if splitViewController?.isCollapsed == true {
            tableView.deselectRow(at: indexPath, animated: true)
        }

        guard state != .placeholder else {
            return
        }

        guard let objectID = dataSource?.itemIdentifier(for: indexPath)?.objectID,
              let orderDetailsViewModel = viewModel.detailsViewModel(withID: objectID) else {
            return
        }

        selectedIndexPath = indexPath
        let order = orderDetailsViewModel.order
        ServiceLocator.analytics.track(event: WooAnalyticsEvent.Orders.orderOpen(order: order))
        selectedOrderID = order.orderID
        let allViewModels = allViewModels()
        let currentIndex = allViewModels.firstIndex(where: { $0.order.orderID == order.orderID })

        guard let currentIndex else { return }

        let allowOrderNavigation = splitViewController?.isCollapsed ?? true
        // There is no point of having order navigation in the order details view when we have a split screen,
        // because orders can be easily selected in the left view (orders list).
        // Passing just one order (the selected one) disables navigation
        allowOrderNavigation ? switchDetailsHandler(allViewModels, currentIndex, true, nil) :
        switchDetailsHandler([orderDetailsViewModel], 0, true, nil)
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard let item = dataSource?.itemIdentifier(for: indexPath) else { return }
        if case .placeholder = item {
            if !usesStoreDesignSystem {
                cell.layoutIfNeeded()
                cell.startGhostAnimation(style: .wooDefaultGhostStyle)
            }
            return
        }
        guard let objectID = item.objectID,
              let itemIndex = ordersSnapshot.indexOfItem(objectID) else {
            return
        }

        syncingCoordinator.ensureNextPageIsSynchronized(lastVisibleIndex: itemIndex)
    }

    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        if !usesStoreDesignSystem {
            cell.stopGhostAnimation()
        }
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard case .orders(let sectionIdentifier) = dataSource?.sectionIdentifier(for: section) else { return nil }
        if usesStoreDesignSystem {
            let reuseIdentifier = StoreOrderListSectionHeaderView.reuseIdentifier
            guard let title = viewModel.sectionTitleFor(sectionIdentifier: sectionIdentifier),
                  let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: reuseIdentifier) as? StoreOrderListSectionHeaderView else {
                return nil
            }
            header.configure(title: title)
            return header
        }
        let reuseIdentifier = TwoColumnSectionHeaderView.reuseIdentifier
        guard let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: reuseIdentifier) as? TwoColumnSectionHeaderView else {
            return nil
        }

        header.leftText = viewModel.sectionTitleFor(sectionIdentifier: sectionIdentifier)
        header.rightText = nil

        if #available(iOS 26.0, *) {
            header.backgroundConfiguration = .clear()
        }

        return header
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        guard case .orders = dataSource?.sectionIdentifier(for: section) else { return .leastNonzeroMagnitude }
        return UITableView.automaticDimension
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        delegate?.orderListScrollViewDidScroll(scrollView)
    }

    /// Provide an implementation to show cell swipe actions. Return `nil` to provide no action.
    ///
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        /// Fetch the order view model and make sure the order is not marked as completed before proceeding.
        ///
        guard let objectID = dataSource?.itemIdentifier(for: indexPath)?.objectID,
              let cellViewModel = viewModel.cellViewModel(withID: objectID),
              cellViewModel.status != .completed else {
                  return nil
              }
        let markAsCompletedAction = UIContextualAction(style: .normal, title: Localization.markCompleted, handler: { [weak self] _, _, completionHandler in
            self?.markOrderAsCompleted(resultID: objectID)
            completionHandler(true) // Tells the table that the action was performed and forces it to go back to its original state (un-swiped)
        })
        markAsCompletedAction.backgroundColor = usesStoreDesignSystem ? UIColor(Color.storePrimary) : .brand
        markAsCompletedAction.image = .checkmarkImage

        return UISwipeActionsConfiguration(actions: [markAsCompletedAction])
    }
}

// MARK: - Finite State Machine Management
//
private extension OrderListViewController {

    func reconfigureOrderRows() {
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        let orders = snapshot.itemIdentifiers.filter { $0.objectID != nil }
        guard orders.isNotEmpty else { return }
        snapshot.reconfigureItems(orders)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // Keep loading, empty, and error content in the tracked scroll view so UIKit applies
    // the same navigation bar and filter insets in every state. Overlay views cover the large title on iOS 26.
    func updateTableContent() {
        guard let dataSource else { return }

        let previousSnapshot = dataSource.snapshot()
        let existingItems = Set(previousSnapshot.itemIdentifiers)
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if state == .placeholder {
            snapshot.appendSections([.placeholder])
            snapshot.appendItems((0..<Constants.placeholderRowCount).map(Item.placeholder))
        } else {
            for section in ordersSnapshot.sectionIdentifiers {
                snapshot.appendSections([.orders(section)])
                snapshot.appendItems(ordersSnapshot.itemIdentifiers(inSection: section).map(Item.order), toSection: .orders(section))
            }
            let updatedItems = ordersSnapshot.reloadedItemIdentifiers + ordersSnapshot.reconfiguredItemIdentifiers
            var itemsToReconfigure = Set(updatedItems.map(Item.order)).intersection(existingItems)
            if usesStoreDesignSystem {
                itemsToReconfigure.formUnion(Self.itemsWithChangedSectionBoundaries(from: previousSnapshot, to: snapshot))
            }
            snapshot.reconfigureItems(Array(itemsToReconfigure))
        }

        let hadOrders = existingItems.contains { $0.objectID != nil }
        dataSource.apply(snapshot, animatingDifferences: hadOrders && state == .results && view.window != nil)

        if state == .empty {
            configureEmptyStateView()
            if usesStoreDesignSystem {
                storeEmptyStateView.show(in: tableView)
            } else {
                emptyStateView.show(in: tableView)
            }
        } else if usesStoreDesignSystem, tableView.tableFooterView !== storeFooterSpinnerView {
            storeFooterSpinnerView.show(in: tableView)
        } else if !usesStoreDesignSystem, tableView.tableFooterView !== footerSpinnerView {
            tableView.tableFooterView = footerSpinnerView
        }
        ensureFooterSpinnerIsStopped()
    }

    /// Should be called before Sync'ing. Transitions to either `results` or `placeholder` state, depending on whether if
    /// we've got cached results, or not.
    ///
    func transitionToSyncingState() {
        state = ordersSnapshot.numberOfItems == 0 ? .placeholder : .syncing
        if state == .placeholder {
            updateTableContent()
        } else {
            ensureFooterSpinnerIsStarted()
        }
    }

    /// Should be called whenever the results are updated: after Sync'ing (or after applying a filter).
    /// Transitions to `.results` or `.empty`.
    ///
    func transitionToResultsUpdatedState(updateSnapshot: Bool = false) {
        state = ordersSnapshot.numberOfItems == 0 ? .empty : .results
        if updateSnapshot || state == .empty {
            updateTableContent()
        } else {
            ensureFooterSpinnerIsStopped()
        }

        // Check that view is loaded and displayed to prevent UI tests failing while synching orders from other screens.
        if updateSnapshot, isViewLoaded, view.window != nil,
           splitViewController?.isCollapsed == false {
            checkSelectedItem()
        }
    }
}

extension OrderListViewController {
    static func itemsWithChangedSectionBoundaries<SectionIdentifier: Hashable & Sendable, ItemIdentifier: Hashable & Sendable>(
        from previousSnapshot: NSDiffableDataSourceSnapshot<SectionIdentifier, ItemIdentifier>,
        to snapshot: NSDiffableDataSourceSnapshot<SectionIdentifier, ItemIdentifier>
    ) -> Set<ItemIdentifier> {
        let previousItems = Set(previousSnapshot.itemIdentifiers)
        let currentItems = Set(snapshot.itemIdentifiers)
        let survivingItems = previousItems.intersection(currentItems)

        let previousFirstItems = Set(previousSnapshot.sectionIdentifiers.compactMap { previousSnapshot.itemIdentifiers(inSection: $0).first })
        let previousLastItems = Set(previousSnapshot.sectionIdentifiers.compactMap { previousSnapshot.itemIdentifiers(inSection: $0).last })
        let currentFirstItems = Set(snapshot.sectionIdentifiers.compactMap { snapshot.itemIdentifiers(inSection: $0).first })
        let currentLastItems = Set(snapshot.sectionIdentifiers.compactMap { snapshot.itemIdentifiers(inSection: $0).last })
        let boundaryItems = previousFirstItems.union(previousLastItems).union(currentFirstItems).union(currentLastItems)

        return boundaryItems.intersection(survivingItems).filter { item in
            previousFirstItems.contains(item) != currentFirstItems.contains(item) ||
                previousLastItems.contains(item) != currentLastItems.contains(item)
        }
    }
}

// MARK: Top Banner Factories
private extension OrderListViewController {
    func renderTopBanner(_ topBanner: OrderListViewModel.TopBanner) {
        if usesStoreDesignSystem {
            let nextBanner = makeStoreHeaderState(topBanner: topBanner).banner
            if storeHeaderView.state?.banner != nextBanner {
                isStoreBannerExpanded = true
            }
            updateStoreHeader(topBanner: topBanner)
            return
        }

        switch topBanner {
        case .none:
            hideTopBannerView()
        case .error(let error):
            setErrorTopBanner(for: error)
        case .currencyUnavailable:
            setCurrencyUnavailableTopBanner()
        }
    }

    /// Sets the `topBannerView` property to an error banner.
    ///
    func setErrorTopBanner(for error: Error) {
        topBannerView = ErrorTopBannerFactory.createTopBanner(for: error,
                                                              expandedStateChangeHandler: { [weak self] in
            self?.view.setNeedsLayout()
        },
        onTroubleshootButtonPressed: { [weak self] in
            self?.troubleshootTopBannerError()
        },
        onContactSupportButtonPressed: { [weak self] in
            self?.showTopBannerSupport()
        })
        showTopBannerView()
    }

    func troubleshootTopBannerError() {
        guard case .error(let error) = viewModel.topBanner else { return }

        if ordersSnapshot.numberOfItems == 0 {
            WebviewHelper.launch(ErrorTopBannerFactory.troubleshootUrl(for: error), with: self)
            return
        }

        ServiceLocator.analytics.track(event: .ConnectivityTool.topBannerTroubleshootTapped())
        let connectivityToolViewController = ConnectivityToolViewController()
        show(connectivityToolViewController, sender: self)
    }

    func showTopBannerSupport() {
        let supportForm = SupportFormHostingController(viewModel: .init(mobileStatusReportProvider: MobileStatusReportProvider()))
        supportForm.show(from: self)
    }

    /// Sets the `topBannerView` property to a warning banner shown when the store currency couldn't be loaded.
    ///
    func setCurrencyUnavailableTopBanner() {
        let retryAction = TopBannerViewModel.ActionButton(title: OrderListLocalization.currencyUnavailableRetry) { [weak self] _ in
            self?.viewModel.retryStoreCurrencySync()
        }
        let bannerViewModel = TopBannerViewModel(title: OrderListLocalization.currencyUnavailableTitle,
                                                 infoText: OrderListLocalization.currencyUnavailableInfo,
                                                 icon: .infoOutlineImage,
                                                 isExpanded: true,
                                                 shouldResizeInfo: false,
                                                 topButton: .chevron(handler: { [weak self] in
                                                     self?.view.setNeedsLayout()
                                                 }),
                                                 actionButtons: [retryAction],
                                                 type: .warning)
        let banner = TopBannerView(viewModel: bannerViewModel)
        banner.translatesAutoresizingMaskIntoConstraints = false
        topBannerView = banner
        showTopBannerView()
    }

    func allViewModels() -> [OrderDetailsViewModel] {
        ordersSnapshot.itemIdentifiers.compactMap { viewModel.detailsViewModel(withID: $0) }
    }
}

// MARK: - Constants
//
private extension OrderListViewController {
    enum Localization {
        static let allOrdersEmptyStateMessage = NSLocalizedString("Waiting for your first order",
                                                                  comment: "The message shown in the Orders → All Orders tab if the list is empty.")
        static let allOrdersEmptyStateDetail = NSLocalizedString("Explore how you can increase your store sales.",
                                                                 comment: "The detailed message shown in the Orders → All Orders tab if the list is empty.")
        static let learnMore = NSLocalizedString("Learn more", comment: "Title of button shown in the Orders → All Orders tab if the list is empty.")
        static let filteredOrdersEmptyStateMessage = NSLocalizedString("We're sorry, we couldn't find any order that match %@",
                   comment: "Message for empty Orders filtered results. The %@ is a placeholder for the filters entered by the user.")
        static let clearButton = NSLocalizedString("Clear Filters",
                                 comment: "Action to remove filters orders on the placeholder overlay when no orders match the filter on the Order List")

        static let markCompleted = NSLocalizedString("Mark Completed", comment: "Title for the swipe order action to mark it as completed")

        static let shareFeedbackButton = NSLocalizedString("Share feedback",
                                                           comment: "Title of the feedback action button on the In-Person Payments feedback banner"
        )

        static let remindMeLater = NSLocalizedString("Remind me later",
                                                     comment: "Title of the button shown when the In-Person Payments feedback banner is dismissed."
        )

        static let dontShowAgain = NSLocalizedString("Don't show again",
                                                     comment: "Title of the button shown when the In-Person Payments feedback banner is dismissed."
        )

        static func markCompletedNoticeTitle(orderID: Int64) -> String {
            let format = NSLocalizedString(
                "Order #%1$d marked as completed",
                comment: "Notice title when an order is marked as completed via a swipe action. Parameter: Order Number"
            )
            return String.localizedStringWithFormat(format, orderID)
        }

        static func markCompletedErrorNoticeTitle(orderID: Int64) -> String {
            let format = NSLocalizedString(
                "Error updating Order #%1$d",
                comment: "Notice title when marking an order as completed via a swipe action fails. Parameter: Order Number"
            )
            return String.localizedStringWithFormat(format, orderID)
        }
    }

    enum Constants {
        static let loadingCellIdentifier = "OrderLoadingCell"
        static let placeholderRowCount = 3
        static let estimatedHeaderHeight = CGFloat(43)
    }

    enum Section: Hashable {
        case orders(String)
        case placeholder
    }

    enum Item: Hashable {
        case order(FetchResultSnapshotObjectID)
        case placeholder(Int)

        var objectID: FetchResultSnapshotObjectID? {
            guard case .order(let objectID) = self else { return nil }
            return objectID
        }
    }

    enum State {
        case placeholder
        case syncing
        case results
        case empty
    }
}
