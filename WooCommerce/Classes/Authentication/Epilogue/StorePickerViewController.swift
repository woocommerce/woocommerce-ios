import protocol WooFoundation.Analytics
import Combine
import Foundation
import SafariServices
import UIKit
import WordPressAuthenticator
import WordPressUI
import Yosemite
import Experiments
import enum NetworkingCore.DotcomError


typealias SelectStoreClosure = () -> Void

/// StorePickerViewControllerDelegate: the interface with operations related to the store picker
///
protocol StorePickerViewControllerDelegate: AnyObject {

    /// Notifies the delegate that the store selection is complete,
    /// - Parameter storeID: ID of the store selected by the user
    /// - Returns: a closure to be executed after the store selection
    ///
    func didSelectStore(with storeID: Int64, onCompletion: @escaping SelectStoreClosure)

    /// Shows a Role Error page using the provided error information.
    /// The error page is pushed to the navigation stack so the user is not locked out, and can go back to select another store.
    ///
    func showRoleErrorScreen(for siteID: Int64, errorInfo: StorageEligibilityErrorInfo, onCompletion: @escaping SelectStoreClosure)

    /// Notifies the delegate to dismiss the store picker and restart authentication.
    func restartAuthentication()
}


/// Configuration option enum for the StorePickerViewController
///
enum StorePickerConfiguration: Equatable {

    /// Setup the store picker for use in the login flow
    ///
    case login

    /// Setup the store picker for use in the store switching flow
    ///
    case switchingStores

    /// Setup the store picker for use as a basic modal in app
    ///
    case standard

    /// Setup the store picker for use as list of stores
    ///
    case listStores

    /// Login recovery screens also show connected stores before a store is selected.
    var detectsUnexpectedLoginResponses: Bool {
        switch self {
        case .login, .listStores:
            return true
        case .standard, .switchingStores:
            return false
        }
    }
}


/// Allows the user to pick which WordPress.com (OR) Jetpack-Connected-Store we should set up as the Main Store.
///
final class StorePickerViewController: UIViewController {
    typealias ErrorPresenter = (UIViewController, UIViewController, @escaping () -> Void) -> Void

    /// StorePickerViewController Delegate
    ///
    weak var delegate: StorePickerViewControllerDelegate?

    /// Selected configuration for the store picker
    ///
    private let configuration: StorePickerConfiguration

    /// Whether this picker is part of a login journey. `.listStores` is opened from the login
    /// error screens, which are themselves reachable outside a login, so the caller decides.
    private let isFromLogin: Bool

    /// View model for the controller
    ///
    private let viewModel: StorePickerViewModel

    private var subscriptions: Set<AnyCancellable> = []

    private lazy var requirementsChecker = RequirementsChecker(stores: stores)
    private var requirementCheckID = UUID()
    private var roleCheckID = UUID()
    private let analytics: Analytics
    private let errorPresenter: ErrorPresenter
    private(set) lazy var unexpectedResponsePresenter = LoginUnexpectedResponsePresenter(
        analytics: analytics, presentation: { [weak self] source, alert, completion in self?.errorPresenter(source, alert, completion) })

    // MARK: - Private Properties

    /// Default Action Button.
    ///
    @IBOutlet private var actionButton: FancyAnimatedButton! {
        didSet {
            actionButton.backgroundColor = .clear
            actionButton.titleFont = StyleManager.actionButtonTitleFont
            actionButton.accessibilityIdentifier = "login-epilogue-continue-button"
        }
    }

    /// Secondary Action Button.
    ///
    @IBOutlet private var secondaryActionButton: FancyAnimatedButton! {
        didSet {
            secondaryActionButton.backgroundColor = .clear
            secondaryActionButton.titleFont = StyleManager.actionButtonTitleFont
            secondaryActionButton.setTitle(Localization.tryAnotherAccount, for: .normal)
        }
    }

    /// Enter site address / Add Store Button.
    ///
    @IBOutlet private var addStoreButton: FancyAnimatedButton! {
        didSet {
            addStoreButton.backgroundColor = .clear
            addStoreButton.titleFont = StyleManager.actionButtonTitleFont
            addStoreButton.setTitle(Localization.addStoreButton, for: .normal)
        }
    }

    /// Main tableView
    ///
    @IBOutlet private var tableView: UITableView! {
        didSet {
            tableView.tableHeaderView = accountHeaderView
        }
    }

    /// Header View: Displays all of the Account Details
    ///
    private let accountHeaderView: AccountHeaderView = {
        AccountHeaderView.instantiateFromNib()
    }()

    private lazy var addStoreFooterView: AddStoreFooterView = {
       AddStoreFooterView(addStoreHandler: { [weak self] in
           guard let self else { return }
           addStoreWasPressed()
       })
    }()

    /// Site Picker's dedicated NoticePresenter (use this here instead of ServiceLocator.noticePresenter)
    ///
    private lazy var noticePresenter: DefaultNoticePresenter = {
        let noticePresenter = DefaultNoticePresenter()
        noticePresenter.presentingViewController = self
        return noticePresenter
    }()

    /// Keep track of the (Autosizing Cell's) Height. This helps us prevent UI flickers, due to sizing recalculations.
    ///
    private var estimatedRowHeights = [IndexPath: CGFloat]()

    /// The currently selected site on this screen (NOT the current default site for the app).
    ///
    private var currentlySelectedSite: Site? {
        didSet {
            cancelChecks()
            guard let site = currentlySelectedSite else {
                return
            }

            displaySiteWCRequirementWarningIfNeeded(site: site)
        }
    }

    private lazy var closeAccountCoordinator =
    CloseAccountCoordinator(sourceViewController: self) { [weak self] in
        guard let self else { throw CloseAccountError.presenterDeallocated }
        return try await self.closeAccount()
    } onRemoveSuccess: { [weak self] in
        self?.restartAuthentication()
    }

    private let appleIDCredentialChecker: AppleIDCredentialCheckerProtocol
    private let stores: StoresManager
    private let featureFlagService: FeatureFlagService

    init(configuration: StorePickerConfiguration,
         isFromLogin: Bool? = nil,
         appleIDCredentialChecker: AppleIDCredentialCheckerProtocol = AppleIDCredentialChecker(),
         stores: StoresManager = ServiceLocator.stores,
         featureFlagService: FeatureFlagService = ServiceLocator.featureFlagService,
         analytics: Analytics = ServiceLocator.analytics,
         viewModel: StorePickerViewModel? = nil,
         errorPresenter: @escaping ErrorPresenter = { source, modal, completion in
             source.present(modal, animated: true, completion: completion)
         }) {
        self.configuration = configuration
        self.isFromLogin = isFromLogin ?? (configuration == .login)
        self.analytics = analytics
        self.errorPresenter = errorPresenter
        self.appleIDCredentialChecker = appleIDCredentialChecker
        self.stores = stores
        self.featureFlagService = featureFlagService
        self.viewModel = viewModel ?? StorePickerViewModel(configuration: configuration,
                                                           isFromLogin: self.isFromLogin,
                                                           stores: stores)
        super.init(nibName: Self.nibName, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - View Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        setupMainView()
        setupAccountHeader()
        setupTableView()
        refreshResults()
        observeStateChange()

        switch configuration {
        case .login:
            startListeningToNotifications()
        case .switchingStores:
            secondaryActionButton.isHidden = true
        default:
            break
        }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        tableView.updateHeaderHeight()
        tableView.updateFooterHeight()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        setupViewForCurrentConfiguration()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true { cancelChecks() }

        if configuration == .login {
            // This should be called here to address this issue:
            // https://github.com/woocommerce/woocommerce-ios/issues/693
            stopListeningToNotifications()
        }
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil { cancelChecks() }
    }

    private func cancelChecks() {
        requirementCheckID = UUID()
        roleCheckID = UUID()
        unexpectedResponsePresenter.invalidate()
    }
}


// MARK: - Setup Methods
//
private extension StorePickerViewController {

    func setupMainView() {
        view.backgroundColor = backgroundColor()
    }

    func setupTableView() {
        tableView.registerNib(for: EmptyStoresTableViewCell.self)
        tableView.registerNib(for: StoreTableViewCell.self)
        tableView.backgroundColor = backgroundColor()
        tableView.sectionFooterHeight = 0
    }

    func setupAccountHeader() {
        guard let defaultAccount = ServiceLocator.stores.sessionManager.defaultAccount else {
            return
        }

        accountHeaderView.email = defaultAccount.email
        accountHeaderView.downloadGravatar(with: defaultAccount.email)
        let showsActionButton: Bool = {
            switch configuration {
            case .login, .standard:
                return true
            case .switchingStores, .listStores:
                return false
            }
        }()
        accountHeaderView.isActionButtonEnabled = showsActionButton
        accountHeaderView.onActionButtonTapped = { [weak self] sourceView in
            guard let self else { return }
            self.presentActionMenu(from: sourceView)
        }
    }

    func setupNavigation() {
        title = NSLocalizedString("Select Store", comment: "Page title for the select a different store screen")
        let dismissLiteral = NSLocalizedString("Dismiss", comment: "Dismiss button in store picker")
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: dismissLiteral,
                                                           style: .plain,
                                                           target: self,
                                                           action: #selector(dismissStorePicker))
    }

    func setupNavigationForListOfConnectedStores() {
        title = NSLocalizedString("Connected Stores", comment: "Page title for the list of connected stores")
    }

    func setupViewForCurrentConfiguration() {
        guard isViewLoaded else {
            return
        }

        switch configuration {
        case .switchingStores:
            setupNavigation()
        case .listStores:
            setupNavigationForListOfConnectedStores()
        default:
            navigationController?.setNavigationBarHidden(true, animated: true)
        }
    }

    func refreshResults() {
        viewModel.refreshSites(currentlySelectedSiteID: currentlySelectedSite?.siteID) { [weak self] syncSucceeded in
            self?.viewModel.trackLoginOutcome(syncSucceeded: syncSucceeded)
        }
        viewModel.trackScreenView()
    }

    func observeStateChange() {
        viewModel.$state.sink { [weak self] _ in
            guard let self else { return }
            self.preselectStoreIfPossible()
            self.reloadInterface()
            self.updateFooterViewIfNeeded()
        }.store(in: &subscriptions)

        viewModel.$shouldEnableHidingStores
            .removeDuplicates()
            .sink { [weak self] shouldEnable in
                guard let self else { return }
                if shouldEnable {
                    ServiceLocator.analytics.track(event: .SitePicker.editButtonShown())
                }
                navigationItem.rightBarButtonItem = !shouldEnable ? nil : UIBarButtonItem(title: Localization.editListButton,
                                                                                          style: .plain,
                                                                                          target: self,
                                                                                          action: #selector(editList))
            }
            .store(in: &subscriptions)
    }

    func backgroundColor() -> UIColor {
        return WordPressAuthenticator.shared.unifiedStyle?.viewControllerBackgroundColor ?? .listBackground
    }

    func presentActionMenu(from sourceView: UIView) {
        let actionSheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        actionSheet.view.tintColor = .text

        let logOutAction = UIAlertAction(title: Localization.ActionMenu.logOut, style: .default) { [weak self] _ in
            self?.restartAuthentication()
        }
        actionSheet.addAction(logOutAction)

        let helpAction = UIAlertAction(title: Localization.ActionMenu.help, style: .default) { [weak self] _ in
            guard let self else { return }
            ServiceLocator.analytics.track(.sitePickerHelpButtonTapped)
            self.presentHelp()
        }
        actionSheet.addAction(helpAction)

        let isCloseAccountButtonVisible: Bool = {
            let hasEmptyStores: Bool = {
                if case .empty = viewModel.state {
                    return true
                }
                return false
            }()
            return appleIDCredentialChecker.hasAppleUserID() && hasEmptyStores
        }()
        if isCloseAccountButtonVisible {
            let closeAccountAction = UIAlertAction(title: Localization.ActionMenu.closeAccount, style: .destructive) { [weak self] _ in
                guard let self else { return }
                ServiceLocator.analytics.track(event: .closeAccountTapped(source: .emptyStores))
                self.closeAccountCoordinator.start()
            }
            actionSheet.addAction(closeAccountAction)
        }

        let cancelAction = UIAlertAction(title: Localization.cancel, style: .cancel)
        actionSheet.addAction(cancelAction)

        if let popoverController = actionSheet.popoverPresentationController {
            popoverController.sourceView = sourceView
            popoverController.sourceRect = sourceView.bounds
        }

        present(actionSheet, animated: true)
    }

    func presentHelp() {
        ServiceLocator.authenticationManager.presentSupport(from: self, screen: .storePicker)
    }

    func presentSiteDiscovery() {
        // One predicate for both gates, so the address screen's step and the outcome steps
        // that follow it cannot disagree about whether this is a login.
        ServiceLocator.authenticationManager.noteSiteDiscoveryOrigin(isFromLogin: isFromLogin)
        guard let viewController = WordPressAuthenticator.siteDiscoveryUI(tracksLoginSteps: isFromLogin) else {
            return
        }
        navigationController?.show(viewController, sender: nil)
    }
}


// MARK: - Site Discovery Support
//
extension StorePickerViewController {
    /// Selects a site programmatically, updating the UI as if the user tapped it.
    /// Also unhides the site if it was hidden, so it remains visible in the picker.
    func selectSite(_ site: Site) {
        viewModel.unhideStoreIfNeeded(site.siteID)
        currentlySelectedSite = site
        tableView.reloadData()
    }
}


// MARK: - Notifications
//
extension StorePickerViewController {

    /// Wires all of the Notification Hooks
    ///
    func startListeningToNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(applicationTerminating), name: .applicationTerminating, object: nil)
    }

    /// Stops listening to all related Notifications
    ///
    func stopListeningToNotifications() {
        NotificationCenter.default.removeObserver(self)
    }

    /// Runs whenever the application is about to terminate.
    ///
    @objc func applicationTerminating() {
        guard ServiceLocator.stores.isAuthenticated else {
            return
        }

        // If we are on this screen and the app is about to terminate, it means a default store
        // was never selected so force the user to go through the auth flow again.
        //
        // For more deets, see: https://github.com/woocommerce/woocommerce-ios/issues/466
        ServiceLocator.stores.deauthenticate()
    }
}


// MARK: - Convenience Methods
//
private extension StorePickerViewController {

    /// Preselects a Store when there is an unambiguous choice.
    ///
    func preselectStoreIfPossible() {

        guard case let .available(sites) = viewModel.state else {
            return
        }
        guard currentlySelectedSite == nil else {
            return
        }

        currentlySelectedSite = viewModel.siteToPreselect(from: sites)
    }

    /// Reloads the UI.
    ///
    func reloadInterface() {
        actionButton.setTitle(Localization.continueButton, for: .normal)
        switch viewModel.state {
        case .empty:
            updateActionButtonAndTableState(animating: false, enabled: false)
            addStoreButton.isHidden = false
            secondaryActionButton.isHidden = true
        case .available(let sites):
            addStoreButton.isHidden = true
            if sites.allSatisfy({ $0.isWooCommerceActive == false }) {
                updateActionButtonAndTableState(animating: false, enabled: false)
            }
        }

        tableView.separatorStyle = viewModel.separatorStyle
        tableView.reloadData()
    }

    /// Shows the Add a Store button at the end of the store list if possible
    ///
    func updateFooterViewIfNeeded() {
        switch viewModel.state {
        case .available:
            tableView.tableFooterView = addStoreFooterView
        case .empty:
            tableView.tableFooterView = UIView()
        }
    }

    /// Dismiss this VC
    ///
    @objc func dismissStorePicker() {
        dismiss()
    }

    func dismiss() {
        switch configuration {
        case .switchingStores:
            dismiss(animated: true)
        default:
            dismiss(animated: true)
        }
    }

    /// Toggles the dismiss button, if it exists
    ///
    func toggleDismissButton(enabled: Bool) {
        guard let dismissButton = navigationItem.leftBarButtonItem else {
            return
        }

        dismissButton.isEnabled = enabled
    }

    /// Re-initializes the Login Flow, forcing a logout. This may be required if the WordPress.com Account has no Stores available.
    ///
    func restartAuthentication() {
        guard ServiceLocator.stores.needsDefaultStore else {
            return
        }

        ServiceLocator.analytics.track(.sitePickerLogoutButtonTapped)

        delegate?.restartAuthentication()
    }

    /// If the provided site's WC version is not valid, display a warning to the user.
    ///
    func displaySiteWCRequirementWarningIfNeeded(site: Site, onRetryResult: ((Bool) -> Void)? = nil) {
        updateActionButtonAndTableState(animating: true, enabled: false)
        let checkID = UUID()
        requirementCheckID = checkID
        requirementsChecker.checkSiteEligibility(for: site, detectUnexpectedResponses: configuration.detectsUnexpectedLoginResponses) { [weak self] result in
            guard self?.requirementCheckID == checkID else { return }
            switch result {
            case .success(.validWCVersion):
                onRetryResult?(true)
                self?.updateUIForValidSite()
            case .success(.invalidWCVersion):
                onRetryResult?(true)
                self?.updateUIForInvalidSite(named: site.name)
            case .success(.expiredWPComPlan):
                onRetryResult?(true)
                self?.updateUIForExpiredWPComPlan(site: site)
            case .failure(let error):
                onRetryResult?(false)
                if self?.presentUnexpectedFailure(error: error, step: .wooPluginCheck, siteURL: site.url, onRetry: { [weak self] result in
                    self?.displaySiteWCRequirementWarningIfNeeded(site: site, onRetryResult: result)
                }, canContinue: false) == true { return }
                self?.updateUIForEmptyOrErroredSite(named: site.name, with: site.siteID)
            }
        }
    }

    /// Update the UI upon receiving a response for a valid WC site
    ///
    func updateUIForValidSite() {
        toggleDismissButton(enabled: true)
        updateActionButtonAndTableState(animating: false, enabled: true)
    }

    /// Update the UI upon receiving a response for an invalid WC site
    ///
    func updateUIForInvalidSite(named siteName: String) {
        toggleDismissButton(enabled: false)
        switch viewModel.state {
        case .empty:
            updateUIForNoSitesFound(named: siteName)
        default:
            updateUIForInvalidSiteFound(named: siteName)
        }
    }

    /// Update the UI upon receiving a response for an invalid WC site
    ///
    func updateUIForExpiredWPComPlan(site: Site) {
        updateActionButtonAndTableState(animating: false, enabled: false)
        displayExpiredWPComPlanAlert(site: site)
    }

    /// Update the UI upon receiving an error or empty response instead of site info
    ///
    func updateUIForEmptyOrErroredSite(named siteName: String, with siteID: Int64) {
        toggleDismissButton(enabled: false)
        updateActionButtonAndTableState(animating: false, enabled: false)
        displayUnknownErrorModal()
    }

    /// Little helper func that helps manage the actionButton and Table state while checking on a
    /// site's WC requirements.
    ///
    func updateActionButtonAndTableState(animating: Bool, enabled: Bool) {
        actionButton.isEnabled = enabled
        actionButton.showActivityIndicator(animating)

        // Wait till the requirement check is complete before allowing the user to select another store
        tableView.allowsSelection = !animating
    }

    /// Update the UI when the user has a valid login but no WC sites.
    ///
    func updateUIForNoSitesFound(named siteName: String) {
        hideActionButton()
        displayFancyWCRequirementAlert(siteName: siteName)
        addStoreButton.isHidden = false
    }

    /// Update the UI when the user has a valid login
    /// but the currently selected WC site is not valid.
    ///
    func updateUIForInvalidSiteFound(named siteName: String) {
        updateActionButtonAndTableState(animating: false, enabled: false)
        displayFancyWCRequirementAlert(siteName: siteName)
    }

    /// Helper function that hides the "Continue" action button
    /// upon finding a valid WP login and no valid WC sites.
    func hideActionButton() {
        actionButton.isHidden = true
        actionButton.showActivityIndicator(false)
    }

    /// Displays an error view as a modal with options to see troubleshooting tips and to contact support.
    ///
    func displayUnknownErrorModal(isPermissionError: Bool = false) {
        let viewController = StorePickerErrorHostingController.createWithActions(
            presenting: self,
            isPermissionError: isPermissionError,
            siteAddress: currentlySelectedSite?.url
        )
        viewController.modalPresentationStyle = .custom
        viewController.transitioningDelegate = self
        errorPresenter(self, viewController) {}
    }

    func presentUnexpectedFailure(error: Error, step: LoginUnexpectedResponseFailure.Step, siteURL: String,
                                  onRetry: @escaping LoginUnexpectedResponsePresenter.Retry, canContinue: Bool) -> Bool {
        guard configuration.detectsUnexpectedLoginResponses,
              let failure = LoginUnexpectedResponseFailure(error: error, step: step) else { return false }
        toggleDismissButton(enabled: true)
        updateActionButtonAndTableState(animating: false, enabled: canContinue)
        unexpectedResponsePresenter.present(failure: failure, flow: .storePicker, from: self, siteURL: siteURL, onRetry: onRetry)
        return true
    }

    /// Displays the Fancy Alert notice for a failed WC requirement check
    ///
    func displayFancyWCRequirementAlert(siteName: String) {
        let fancyAlert = FancyAlertViewController.makewWooUpgradeAlertControllerForSitePicker(siteName: siteName)
        fancyAlert.modalPresentationStyle = .custom
        fancyAlert.transitioningDelegate = AppDelegate.shared.tabBarController
        present(fancyAlert, animated: true)
    }

    func displayExpiredWPComPlanAlert(site: Site) {
        UIAlertController.presentExpiredWPComPlanAlert(from: self, siteName: site.name, siteAddress: site.url.trimHTTPScheme())
    }
}

// MARK: Transition Controller Delegate
extension StorePickerViewController: UIViewControllerTransitioningDelegate {
    func presentationController(forPresented presented: UIViewController,
                                presenting: UIViewController?,
                                source: UIViewController) -> UIPresentationController? {
        ModalHostingPresentationController(presentedViewController: presented, presenting: presenting)
    }
}

// MARK: - Action Handlers
//
private extension StorePickerViewController {

    /// Proceeds with the Login Flow.
    ///
    @IBAction func actionWasPressed() {
        switch viewModel.state {
        case .empty:
            restartAuthentication()
        default:
            guard let site = currentlySelectedSite else {
                return
            }

            checkRoleEligibility(for: site)
        }
    }

    /// Button to allow connecting to an existing store.
    ///
    @IBAction private func addStoreWasPressed() {
        ServiceLocator.analytics.track(.sitePickerConnectExistingStoreTapped)
        self.presentSiteDiscovery()
    }

    /// Proceeds with the Logout Flow.
    ///
    @IBAction func secondaryActionWasPressed() {
        restartAuthentication()
    }

    @objc func editList() {
        ServiceLocator.analytics.track(event: .SitePicker.editButtonTapped())
        let editViewModel = EditStoreListViewModel(availableSites: viewModel.allFetchedSites,
                                                   displayedSites: viewModel.displayedStores,
                                                   currentlySelectedSite: currentlySelectedSite,
                                                   onCompletion: { [weak self] in
            guard let self else { return }
            viewModel.updateDisplayedStores()
            tableView.reloadData()
            presentedViewController?.dismiss(animated: true)
        })
        let viewController = EditStoreListViewController(viewModel: editViewModel)
        present(viewController, animated: true)
    }
}


// MARK: - UITableViewDataSource Conformance
//
extension StorePickerViewController: UITableViewDataSource {

    func numberOfSections(in tableView: UITableView) -> Int {
        return viewModel.numberOfSections
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return viewModel.numberOfRows(inSection: section)
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return viewModel.titleForSection(at: section)?.uppercased()
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let site = viewModel.site(at: indexPath) else {
            hideActionButton()
            let cell = tableView.dequeueReusableCell(EmptyStoresTableViewCell.self, for: indexPath)
            return cell
        }
        let cell = tableView.dequeueReusableCell(StoreTableViewCell.self, for: indexPath)

        cell.name = site.name
        cell.url = site.url
        cell.allowsCheckmark = viewModel.multipleStoresAvailable && site.isWooCommerceActive
        cell.displaysCheckmark = currentlySelectedSite?.siteID == site.siteID && site.isWooCommerceActive
        cell.displaysNotice = site.isWooCommerceActive == false

        return cell
    }
}


// MARK: - UITableViewDelegate Conformance
//
extension StorePickerViewController: UITableViewDelegate {

    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        return estimatedRowHeights[indexPath] ?? StorePickerConstants.estimatedRowHeight
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        return UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        guard viewModel.multipleStoresAvailable else {
            // If we only have a single store available, don't allow the row to be selected
            return false
        }
        return true
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard let site = viewModel.site(at: indexPath) else {
            tableView.deselectRow(at: indexPath, animated: true)
            return
        }

        guard site.isWooCommerceActive else {
            let isNonAtomicSite = !site.isJetpackConnected
            ServiceLocator.analytics.track(.sitePickerNonWooSiteTapped, withProperties: ["is_non_atomic": isNonAtomicSite])

            if isNonAtomicSite {
                showNonAtomicSiteError(for: site)
            } else {
                showNoWooError(for: site)
            }

            return tableView.deselectRow(at: indexPath, animated: true)
        }

        currentlySelectedSite = site
        tableView.reloadData()
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {

        // Preserve the Cell Height
        // Why: Because Autosizing Cells, upon reload, will need to be laid out yet again. This might cause
        // UI glitches / unwanted animations. By preserving it, *then* the estimated will be extremely close to
        // the actual value. AKA no flicker!
        //
        estimatedRowHeights[indexPath] = cell.frame.height
    }
}

private extension StorePickerViewController {
    func closeAccount() async throws {
        try await withCheckedThrowingContinuation { [weak self] continuation in
            guard let self else { return }
            let action = AccountAction.closeAccount { result in
                continuation.resume(with: result)
            }
            self.stores.dispatch(action)
        }
    }

    func showNonAtomicSiteError(for site: Site) {
        let viewModel = NonAtomicSiteViewModel(site: site, stores: stores)
        let errorController = ULErrorViewController(viewModel: viewModel)
        navigationController?.show(errorController, sender: nil)
        navigationController?.setNavigationBarHidden(false, animated: true)
    }

    func showNoWooError(for site: Site) {
        let viewModel = NoWooErrorViewModel(
            site: site,
            showsConnectedStores: false, // avoid looping from store picker > no woo > store picker
            hasConnectedStores: self.viewModel.allFetchedSites.contains(where: \.isWooCommerceActive),
            reportsLoginStep: isFromLogin,
            onSetupCompletion: { [weak self] siteID in
                guard let self else { return }
                self.navigationController?.popViewController(animated: true)
                self.viewModel.refreshSites(currentlySelectedSiteID: siteID)
                self.delegate?.didSelectStore(with: siteID) { [weak self] in
                    self?.dismiss()
                }
        })
        let noWooUI = ULErrorViewController(viewModel: viewModel)
        navigationController?.show(noWooUI, sender: nil)
        navigationController?.setNavigationBarHidden(false, animated: true)
    }

    func checkRoleEligibility(for site: Site, onRetryResult: ((Bool) -> Void)? = nil) {
        guard let delegate else {
            return
        }

        updateActionButtonAndTableState(animating: true, enabled: false)

        let checkID = UUID()
        roleCheckID = checkID
        viewModel.checkEligibility(for: site.siteID) { [weak self] result in
            guard let self, roleCheckID == checkID else { return }

            self.updateActionButtonAndTableState(animating: false, enabled: true)

            switch result {
            case .success:
                onRetryResult?(true)
                // if user is eligible, then switch to the desired store.
                delegate.didSelectStore(with: site.siteID) { [weak self] in
                    self?.dismiss()
                }
            case .failure(let error):
                onRetryResult?(false)
                if presentUnexpectedFailure(error: error, step: .userRoleCheck, siteURL: site.url, onRetry: { [weak self] result in
                    self?.checkRoleEligibility(for: site, onRetryResult: result)
                }, canContinue: true) { return }
                if case let RoleEligibilityError.insufficientRole(errorInfo) = error {
                    ServiceLocator.analytics.track(event: .Login.insufficientRole(currentRoles: errorInfo.roles))
                    delegate.showRoleErrorScreen(for: site.siteID, errorInfo: errorInfo) { [weak self] in
                        self?.dismiss()
                    }
                } else {
                    let underlyingError = error.underlyingError ?? error
                    let isPermissionError = underlyingError is DotcomError
                    self.displayUnknownErrorModal(isPermissionError: isPermissionError)
                }
            }
        }
    }
}

private extension StorePickerViewController {
    enum Localization {
        static let continueButton = NSLocalizedString("Continue", comment: "Button on the Store Picker screen to select a store")
        static let tryAnotherAccount = NSLocalizedString("Log In With Another Account",
                                                         comment: "Button to trigger connection to another account in store picker")
        static let cancel = NSLocalizedString("Cancel",
                                              comment: "Button to dismiss the action sheet on the store picker")
        static let addStoreButton = NSLocalizedString("storePickerViewController.addStoreButton",
                                                      value: "Connect existing store",
                                                      comment: "Button title on the store picker for store connection")
        static let editListButton = NSLocalizedString(
            "storePicker.editList",
            value: "Edit",
            comment: "Button to edit the items to be displayed on the store picker"
        )

        enum ActionMenu {
            static let logOut = NSLocalizedString("Log out",
                                                  comment: "Button to log out from the current account from the store picker")
            static let help = NSLocalizedString("Help",
                                                comment: "Button to get help from the store picker")
            static let closeAccount = NSLocalizedString(
                "Close account",
                comment: "Button to close the WordPress.com account on the store picker."
            )
        }
    }
}

// MARK: - StorePickerConstants: Contains all of the constants required by the Picker.
//
private enum StorePickerConstants {
    static let estimatedRowHeight = CGFloat(50)
}


// MARK: - Represents the StorePickerViewController's Internal State.
//
enum StorePickerState {

    /// No Stores onScreen
    ///
    case empty

    /// Stores Available!
    ///
    case available(sites: [Yosemite.Site])


    /// Designated Initializer
    ///
    init(sites: [Yosemite.Site]) {
        if sites.isEmpty {
            self = .empty
        } else {
            self = .available(sites: sites)
        }
    }
}
