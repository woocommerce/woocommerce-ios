import Combine
import UIKit
import WordPressUI
import Yosemite

final class CouponListViewController: UIViewController, GhostableViewController {
    @IBOutlet private weak var contentStackView: UIStackView!
    @IBOutlet private weak var searchBar: UISearchBar!
    @IBOutlet private weak var tableView: UITableView!
    private let viewModel: CouponListViewModel
    private let siteID: Int64
    private let isSearchEnabled: Bool

    /// Set when an empty state view controller is displayed.
    ///
    private var emptyStateViewController: UIViewController?

    lazy var ghostTableViewController = GhostTableViewController(options: GhostTableViewOptions(cellClass: TitleAndSubtitleAndStatusTableViewCell.self,
                                                                                                rowsPerSection: Constants.placeholderRowsPerSection,
                                                                                                estimatedRowHeight: Constants.estimatedRowHeight,
                                                                                                backgroundColor: .basicBackground))

    /// Pull To Refresh Support.
    ///
    private lazy var refreshControl: UIRefreshControl = {
        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(self, action: #selector(refreshCouponList), for: .valueChanged)
        return refreshControl
    }()

    /// Footer "Loading More" Spinner.
    ///
    private lazy var footerSpinnerView = FooterSpinnerView()

    /// Empty Footer Placeholder. Replaces spinner view and allows footer to collapse and be completely hidden.
    ///
    private lazy var footerEmptyView = UIView(frame: .zero)

    /// Shows the notices emitted by the view model, such as failed fetches or searches.
    ///
    private let noticePresenter = DefaultNoticePresenter()

    private var subscriptions: Set<AnyCancellable> = []

    private lazy var dataSource: UITableViewDiffableDataSource<Section, CouponListViewModel.CellViewModel> = makeDataSource()

    private var onDataLoaded: ((Bool) -> Void)?
    private let emptyStateAction: (() -> Void)
    private let emptyStateActionTitle: String
    private let onCouponSelected: ((Coupon) -> Void)

    init(siteID: Int64,
         emptyStateActionTitle: String,
         onDataLoaded: ((Bool) -> Void)? = nil,
         emptyStateAction: @escaping (() -> Void),
         onCouponSelected: @escaping ((Coupon) -> Void),
         isSearchEnabled: Bool = false) {
        self.siteID = siteID
        self.viewModel = CouponListViewModel(siteID: siteID)
        self.onDataLoaded = onDataLoaded
        self.emptyStateAction = emptyStateAction
        self.emptyStateActionTitle = emptyStateActionTitle
        self.onCouponSelected = onCouponSelected
        self.isSearchEnabled = isSearchEnabled
        super.init(nibName: type(of: self).nibName, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        noticePresenter.presentingViewController = self
        configureSearchBar()
        configureTableView()
        configureViewModel()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if isSearchEnabled {
            searchBar.searchTextField.textColor = .text
        }
    }

    /// Triggers a refresh for the coupon list
    ///
    @objc func refreshCouponList() {
        viewModel.refreshCoupons()
    }

    private func configureViewModel() {
        viewModel.$state
            .removeDuplicates()
            .sink { [weak self] state in
                guard let self else { return }
                self.resetViews()
                self.updateSearchBarVisibility(for: state)
                switch state {
                case .empty:
                    self.displayNoResultsOverlay()
                case .emptySearchResults(let query):
                    self.displaySearchEmptyStateOverlay(query: query)
                case .searchFailed:
                    self.displaySearchFailedOverlay()
                case .couponsDisabled:
                    self.displayCouponsDisabledOverlay()
                case .loading:
                    self.displayPlaceholderCoupons()
                case .coupons:
                    // the table view is reloaded when coupon view models are updated
                    // so there's no need to reload here
                    break
                case .refreshing:
                    self.refreshControl.beginRefreshing()
                case .loadingNextPage:
                    self.startFooterLoadingIndicator()
                case .initialized:
                    break
                }
            }
            .store(in: &subscriptions)

        viewModel.$couponViewModels
            .map { viewModels -> Bool in
                viewModels.isNotEmpty
            }
            .removeDuplicates()
            .sink { [weak self] hasData in
                self?.onDataLoaded?(hasData)
            }
            .store(in: &subscriptions)

        viewModel.$couponViewModels
            .sink { [weak self] viewModels in
                guard let self else { return }
                var snapshot = NSDiffableDataSourceSnapshot<Section, CouponListViewModel.CellViewModel>()
                snapshot.appendSections([.main])
                snapshot.appendItems(viewModels, toSection: Section.main)

                // minimally reloads the list without computing diff or animation
                self.dataSource.applySnapshotUsingReloadData(snapshot)
            }
            .store(in: &subscriptions)

        viewModel.notice
            .sink { [weak self] notice in
                self?.noticePresenter.enqueue(notice: notice)
            }
            .store(in: &subscriptions)

        // Call this after the state subscription for extra safety
        viewModel.viewDidLoad()
    }
}

// MARK: - Actions
private extension CouponListViewController {
    /// Removes overlays and loading indicators if present.
    ///
    func resetViews() {
        removeNoResultsOverlay()
        removePlaceholderCoupons()
        stopFooterLoadingIndicator()
        if refreshControl.isRefreshing {
            refreshControl.endRefreshing()
        }
    }

    /// Starts the loading indicator in the footer, to show that another page is being fetched
    ///
    func startFooterLoadingIndicator() {
        tableView?.tableFooterView = footerSpinnerView
        footerSpinnerView.startAnimating()
    }

    /// Stops the loading indicator in the footer
    ///
    func stopFooterLoadingIndicator() {
        footerSpinnerView.stopAnimating()
        tableView?.tableFooterView = footerEmptyView
    }

    /// Triggers the coupon creation flow
    ///
    func startCouponCreation(discountType: Coupon.DiscountType) {
        let viewModel = AddEditCouponViewModel(siteID: siteID,
                                               discountType: discountType,
                                               onSuccess: { [weak self] _ in
            self?.refreshCouponList()
        })
        let addEditHostingController = AddEditCouponHostingController(viewModel: viewModel, onDisappear: { [weak self] in
            guard let self else { return }
            self.dismiss(animated: true)
        })
        presentIfIdle(addEditHostingController)
    }
}

// MARK: - Search bar
//
extension CouponListViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        viewModel.updateSearchQuery(searchText)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
        viewModel.submitSearch(searchBar.text ?? "")
    }
}

// MARK: - TableView Delegate
//
extension CouponListViewController: UITableViewDelegate {
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        viewModel.tableWillDisplayCell(at: indexPath)
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let coupon = viewModel.coupon(at: indexPath) else {
            return
        }

        onCouponSelected(coupon)
    }
}

// MARK: - View Configuration
//
private extension CouponListViewController {
    func configureSearchBar() {
        searchBar.isHidden = !isSearchEnabled
        guard isSearchEnabled else { return }
        searchBar.placeholder = Localization.searchPlaceholder
        searchBar.autocorrectionType = .no
        searchBar.autocapitalizationType = .none
        searchBar.returnKeyType = .search
        searchBar.accessibilityIdentifier = "coupon-picker-search-field"
        searchBar.delegate = self
    }

    func updateSearchBarVisibility(for state: CouponListState) {
        let isHidden = !isSearchEnabled || state == .couponsDisabled
        if isHidden { searchBar.resignFirstResponder() }
        if state == .couponsDisabled { searchBar.text = nil }
        searchBar.isHidden = isHidden
    }

    func configureTableView() {
        registerTableViewCells()
        tableView.dataSource = dataSource
        tableView.estimatedRowHeight = Constants.estimatedRowHeight
        tableView.rowHeight = UITableView.automaticDimension
        tableView.addSubview(refreshControl)
        tableView.delegate = self
        if isSearchEnabled {
            tableView.keyboardDismissMode = .onDrag
        }
    }

    func registerTableViewCells() {
        TitleAndSubtitleAndStatusTableViewCell.register(for: tableView)
    }

    func makeDataSource() -> UITableViewDiffableDataSource<Section, CouponListViewModel.CellViewModel> {
        let reuseIdentifier = TitleAndSubtitleAndStatusTableViewCell.reuseIdentifier
        return UITableViewDiffableDataSource(
            tableView: tableView,
            cellProvider: {  tableView, indexPath, cellViewModel in
                let cell = tableView.dequeueReusableCell(withIdentifier: reuseIdentifier, for: indexPath)
                if let cell = cell as? TitleAndSubtitleAndStatusTableViewCell {
                    cell.configureCell(viewModel: cellViewModel)
                }
                return cell
            }
        )
    }
}


// MARK: - Placeholder cells
//
extension CouponListViewController {
    /// Renders the Placeholder Coupons
    ///
    func displayPlaceholderCoupons() {
        isSearchEnabled ? displayGhostContent(over: tableView) : displayGhostContent()
    }

    /// Removes the Placeholder Coupons
    ///
    func removePlaceholderCoupons() {
        removeGhostContent()
    }
}


// MARK: - Empty state view controller
//
private extension CouponListViewController {
    /// Displays the overlay when there are no results.
    ///
    func displayNoResultsOverlay() {
        let emptyStateViewController = EmptyStateViewController(style: .list)
        displayEmptyStateViewController(emptyStateViewController, isBelowSearchBar: isSearchEnabled)

        let configuration = EmptyStateViewController.Config.withButton(
            message: .init(string: Localization.couponCreationSuggestionMessage),
            image: .couponsImage,
            details: Localization.emptyStateDetails,
            buttonTitle: emptyStateActionTitle
        ) { [weak self] _ in
            self?.emptyStateAction()
        }

        emptyStateViewController.configure(configuration)
    }

    /// Displays the overlay when a search has no matching coupons. Pulling to refresh reloads the search.
    ///
    func displaySearchEmptyStateOverlay(query: String) {
        let emptyStateViewController = EmptyStateViewController(style: .list)
        displayEmptyStateViewController(emptyStateViewController, isBelowSearchBar: isSearchEnabled)

        let boldQuery = NSAttributedString(string: query,
                                           attributes: [.font: EmptyStateViewController.Config.messageFont.bold])
        let message = NSMutableAttributedString(string: CouponSearchUICommand.Localization.emptyResultMessage)
        message.replaceFirstOccurrence(of: "%@", with: boldQuery)

        emptyStateViewController.configure(.simple(message: message, image: .magnifyingGlassNotFound, onPullToRefresh: { [weak self] refreshControl in
            refreshControl.endRefreshing()
            self?.refreshCouponList()
        }))
    }

    /// Displays the overlay when the first page of a search fails. The Retry button searches again.
    ///
    func displaySearchFailedOverlay() {
        let emptyStateViewController = EmptyStateViewController(style: .list)
        displayEmptyStateViewController(emptyStateViewController, isBelowSearchBar: isSearchEnabled)
        emptyStateViewController.configure(.withButton(message: .init(string: CouponListViewModel.Localization.searchFailed),
                                                       image: .errorImage,
                                                       details: "",
                                                       buttonTitle: Localization.searchRetryAction) { [weak self] _ in
            self?.refreshCouponList()
        })
    }

    /// Displays the overlay when coupons are disabled for the store.
    ///
    func displayCouponsDisabledOverlay() {
        let emptyStateViewController = EmptyStateViewController(style: .list)
        let config: EmptyStateViewController.Config = .withButton(message: .init(string: Localization.couponsDisabledMessage),
                                                                  image: .couponsImage,
                                                                  details: Localization.couponsDisabledDetail,
                                                                  buttonTitle: Localization.couponsDisabledAction) { [weak self] _ in
            Task { [weak self] in
                await self?.viewModel.enableCoupons()
            }
        }
        displayEmptyStateViewController(emptyStateViewController, isBelowSearchBar: false)
        emptyStateViewController.configure(config)
    }

    /// Shows the EmptyStateViewController as a child view controller.
    /// When `isBelowSearchBar` is true, it covers only the table so the search bar stays usable.
    /// It's inserted above the content stack, so an active notice stays on top of it.
    ///
    func displayEmptyStateViewController(_ emptyStateViewController: EmptyStateViewController, isBelowSearchBar: Bool) {
        self.emptyStateViewController = emptyStateViewController
        addChild(emptyStateViewController)

        emptyStateViewController.view.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(emptyStateViewController.view, aboveSubview: contentStackView)
        if isSearchEnabled { emptyStateViewController.scrollable.keyboardDismissMode = .onDrag }
        (isBelowSearchBar ? tableView : view).pinSubviewToAllEdges(emptyStateViewController.view)

        emptyStateViewController.didMove(toParent: self)
    }

    /// Removes EmptyStateViewController child view controller if applicable.
    ///
    func removeNoResultsOverlay() {
        guard let emptyStateViewController,
              emptyStateViewController.parent == self
        else { return }

        emptyStateViewController.willMove(toParent: nil)
        emptyStateViewController.view.removeFromSuperview()
        emptyStateViewController.removeFromParent()
        self.emptyStateViewController = nil
    }
}


// MARK: - Nested Types
//
private extension CouponListViewController {
    enum Constants {
        static let estimatedRowHeight = CGFloat(86)
        static let placeholderRowsPerSection = [3]
    }

    enum Section: Int {
        case main
    }
}


// MARK: - Localization
//
private extension CouponListViewController {
    enum Localization {
        static let title = NSLocalizedString(
            "Coupons",
            comment: "Coupon management coupon list screen title")

        static let emptyStateMessage = NSLocalizedString(
                "No coupons found",
                comment: "The title on the placeholder overlay when there are no coupons on the coupon list screen.")

        static let couponsDisabledMessage = NSLocalizedString(
            "Everyone loves a deal",
            comment: "The title on the placeholder overlay on the coupon list screen when coupons are disabled for the store."
        )
        static let couponsDisabledDetail = NSLocalizedString(
            "You currently have Coupons disabled for this store. Enable coupons to get started.",
            comment: "The description on the placeholder overlay on the coupon list screen when coupons are disabled for the store."
        )
        static let couponsDisabledAction = NSLocalizedString(
            "Enable Coupons",
            comment: "The action button on the placeholder overlay on the coupon list screen when coupons are disabled for the store."
        )

        static let giveFeedbackAction = NSLocalizedString("Give feedback", comment: "Title of the feedback action button on the coupon list screen")
        static let dismissAction = NSLocalizedString("Dismiss", comment: "Title of the dismiss action button on the coupon list screen")

        static let couponCreationSuggestionMessage = NSLocalizedString(
            "Everyone loves a deal",
            comment: "The title on the placeholder overlay when there are no coupons on the coupon list screen and creating a coupon is possible.")
        static let emptyStateDetails = NSLocalizedString(
            "Boost your business by sending customers special offers and discounts.",
            comment: "The details text on the placeholder overlay when there are no coupons on the coupon list screen.")

        static let searchPlaceholder = NSLocalizedString(
            "couponList.search.placeholder",
            value: "Search coupons",
            comment: "Placeholder of the search field on the coupon list screen, which filters coupons by code")

        static let searchRetryAction = NSLocalizedString(
            "couponList.search.error.retry",
            value: "Retry",
            comment: "Button to search again after searching coupons failed on the coupon list screen")
    }
}
