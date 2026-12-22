import SwiftUI
import UIKit
import Yosemite

// MARK: - HelpAndSupportViewController
//
final class HelpAndSupportViewController: UIViewController {

    /// Main TableView
    ///
    @IBOutlet private weak var tableView: UITableView!

    /// Table Sections to be rendered
    ///
    private var sections = [Section]()

    /// User's preferred email for support messages
    ///
    private var accountEmail: String {
        // A stored Zendesk email address is preferred
        if let zendeskEmail = ZendeskProvider.shared.retrieveUserInfoIfAvailable().emailAddress {
            return zendeskEmail
        }

        // If no preferred ZD email exists, try the account email
        if let mainEmail = ServiceLocator.stores.sessionManager.defaultAccount?.email {
            return mainEmail
        }

        // If that doesn't exist, indicate we need them to set an email.
        return NSLocalizedString("Set email", comment: "Tells user to set an email that support can use for replies")
    }

    /// Payment Gateway Accounts Results Controller: Loads Payment Gateway Accounts from the Storage Layer
    /// e.g. WooPayments, but eventually other in-person payment accounts too
    ///
    private var paymentGatewayAccountsResultsController: ResultsController<StoragePaymentGatewayAccount>? = {
        guard let siteID = ServiceLocator.stores.sessionManager.defaultStoreID else {
            return nil
        }

        let storageManager = ServiceLocator.storageManager
        let predicate = NSPredicate(format: "siteID == %lld", siteID)

        return ResultsController(storageManager: storageManager, matching: predicate, sortedBy: [])
    }()

    private var isPaymentsAvailable: Bool {
        guard let accounts = paymentGatewayAccountsResultsController?.fetchedObjects else {
            return false
        }

        return accounts.contains(where: \.isCardPresentEligible)
    }

    /// Indicates if the NavBar should display a dismiss button
    ///
    var displaysDismissAction = false

    /// Custom help center web page related properties
    /// If non-nil this web page is launched instead of Zendesk
    ///
    private let customHelpCenterContent: CustomHelpCenterContent?

    /// Source tag from where this request was originated.
    ///
    private let sourceTag: String?

    /// Site URL for the pre-login connectivity tool. Set when accessed from the login flow.
    ///
    private let loginSiteURL: URL?

    private lazy var viewModel = HelpAndSupportViewModel(
        isAuthenticated: ServiceLocator.stores.isAuthenticated,
        isZendeskEnabled: ZendeskProvider.shared.zendeskEnabled,
        isMacCatalyst: isMacCatalyst,
        hasLoginSiteURL: loginSiteURL != nil,
        developerFFPanelEnabled: !ServiceLocator.stores.isAuthenticated
            && ServiceLocator.featureFlagService.isFeatureFlagEnabled(.loggedOutFFPanel))

    /// Retains the support escalation coordinator while the flow is active.
    private var supportEscalationCoordinator: SupportEscalationCoordinator?

    private var isMacCatalyst: Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return false
        #endif
    }

    init?(customHelpCenterContent: CustomHelpCenterContent, sourceTag: String? = nil, loginSiteURL: URL? = nil, coder: NSCoder) {
        self.customHelpCenterContent = customHelpCenterContent
        self.sourceTag = sourceTag
        self.loginSiteURL = loginSiteURL
        super.init(coder: coder)
    }

    init?(sourceTag: String? = nil, loginSiteURL: URL? = nil, coder: NSCoder) {
        self.customHelpCenterContent = nil
        self.sourceTag = sourceTag
        self.loginSiteURL = loginSiteURL
        super.init(coder: coder)
    }

    required init?(coder: NSCoder) {
        self.customHelpCenterContent = nil
        self.sourceTag = nil
        self.loginSiteURL = nil
        super.init(coder: coder)
    }

    // MARK: - Overridden Methods
    //
    override func viewDidLoad() {
        super.viewDidLoad()

        configureNavigation()
        configureMainView()
        configureSections()
        configureTableView()
        registerTableViewCells()
        configureResultsControllers { [weak self] in
            self?.refreshViewContent()
        }
        warnDeveloperIfNeeded()
        refreshViewContent()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        tableView.restoreCollapsedLayoutMarginsIfNeeded(systemMinimumLayoutMargins: systemMinimumLayoutMargins)
    }
}

// MARK: - View Configuration
//
private extension HelpAndSupportViewController {

    /// Set the title and back button.
    ///
    func configureNavigation() {
        title = NSLocalizedString("Help", comment: "Help and Support navigation title")

        // Dismiss
        navigationItem.leftBarButtonItem = {
            guard displaysDismissAction else {
                return nil
            }

            let title = NSLocalizedString("Dismiss", comment: "Add a note screen - button title for closing the view")
            return UIBarButtonItem(title: title, style: .plain, target: self, action: #selector(dismissWasPressed))
        }()
    }

    /// Apply Woo styles.
    ///
    func configureMainView() {
        view.backgroundColor = .listBackground
    }

    /// Configure common table properties.
    ///
    func configureTableView() {
        tableView.estimatedRowHeight = Constants.rowHeight
        tableView.rowHeight = UITableView.automaticDimension
        tableView.backgroundColor = .listBackground
    }

    func configureResultsControllers(onReload: @escaping () -> Void) {
        guard paymentGatewayAccountsResultsController != nil else {
            return
        }

        paymentGatewayAccountsResultsController?.onDidChangeContent = {
            onReload()
        }

        paymentGatewayAccountsResultsController?.onDidResetContent = {
            onReload()
        }

        try? paymentGatewayAccountsResultsController?.performFetch()
    }

    /// Configure sections using ViewModel
    ///
    func configureSections() {
        let helpAndSupportTitle = NSLocalizedString("HOW CAN WE HELP?", comment: "My Store > Settings > Help & Support section title")
        var result = [Section(title: helpAndSupportTitle, rows: viewModel.getRows())]

        let developerRows = viewModel.getDeveloperRows()
        if !developerRows.isEmpty {
            let developerTitle = "DEVELOPER"
            result.append(Section(title: developerTitle, rows: developerRows))
        }

        sections = result
    }

    /// Register table cells.
    ///
    func registerTableViewCells() {
        for row in HelpAndSupportRow.allCases {
            tableView.registerNib(for: row.type)
        }
    }

    /// Warn devs that logged in with an Automattic email.
    ///
    func warnDeveloperIfNeeded() {
        let developerEmailChecker = DeveloperEmailChecker()
        guard developerEmailChecker.isDeveloperEmail(email: accountEmail) else {
            return
        }

        let alert = UIAlertController(title: "Warning",
                                      message: "Developer email account detected. Please log in with a non-Automattic email to submit or view support tickets.",
                                      preferredStyle: .alert)
        let cancel = UIAlertAction(title: "Dismiss", style: .cancel, handler: nil)
        alert.addAction(cancel)

        present(alert, animated: true, completion: nil)
    }

    /// Cells currently configured in the order they appear on screen
    ///
    func configure(_ cell: UITableViewCell, for row: HelpAndSupportRow, at indexPath: IndexPath) {
        switch cell {
        case let cell as ValueOneTableViewCell where row == .helpCenter:
            configureHelpCenter(cell: cell)
        case let cell as ValueOneTableViewCell where row == .contactSupport:
            configureContactSupport(cell: cell)
        case let cell as ValueOneTableViewCell where row == .contactEmail:
            configureMyContactEmail(cell: cell)
        case let cell as ValueOneTableViewCell where row == .applicationLog:
            configureApplicationLog(cell: cell)
        case let cell as ValueOneTableViewCell where row == .systemStatusReport:
            configureSystemStatusReport(cell: cell)
        case let cell as ValueOneTableViewCell where row == .mobileStatusReport:
            configureMobileStatusReport(cell: cell)
        case let cell as ValueOneTableViewCell where row == .siteCompatibility:
            configureSiteCompatibility(cell: cell)
        case let cell as ValueOneTableViewCell where row == .featureFlags:
            configureFeatureFlags(cell: cell)
        case let cell as ValueOneTableViewCell where row == .chatHistory:
            configureChatHistory(cell: cell)
        default:
            fatalError()
        }
    }

    /// Help Center cell.
    ///
    func configureHelpCenter(cell: ValueOneTableViewCell) {
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.textLabel?.text = NSLocalizedString("Help Center", comment: "Browse our help documentation website title")
        cell.detailTextLabel?.text = NSLocalizedString("Get answers to questions you have", comment: "Subtitle for Help Center")
    }

    /// Contact Support cell.
    ///
    func configureContactSupport(cell: ValueOneTableViewCell) {
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.textLabel?.text = NSLocalizedString("Contact Support", comment: "Contact Support title")
        cell.detailTextLabel?.text = NSLocalizedString(
            "helpAndSupport.contactSupport.subtitle",
            value: "Get help with app or store issues",
            comment: "Subtitle for Contact Support"
        )
    }

    /// Contact Email cell.
    ///
    func configureMyContactEmail(cell: ValueOneTableViewCell) {
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.textLabel?.text = NSLocalizedString("Contact Email", comment: "Contact Email title")
        cell.detailTextLabel?.text = accountEmail
    }

    /// Application Log cell.
    ///
    func configureApplicationLog(cell: ValueOneTableViewCell) {
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.textLabel?.text = NSLocalizedString("View Application Log", comment: "View application log cell title")
        cell.detailTextLabel?.text = NSLocalizedString(
            "Advanced tool to review the app status",
            comment: "Cell subtitle explaining why you might want to navigate to view the application log."
        )
    }

    /// Site Compatibility cell
    ///
    func configureSiteCompatibility(cell: ValueOneTableViewCell) {
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.textLabel?.text = NSLocalizedString(
            "helpAndSupport.siteCompatibility.title",
            value: "Check Site Compatibility",
            comment: "Title for the site compatibility check row on the Help screen"
        )
        cell.detailTextLabel?.text = NSLocalizedString(
            "helpAndSupport.siteCompatibility.subtitle",
            value: "Test if your site works with the app",
            comment: "Subtitle for the site compatibility check row on the Help screen"
        )
    }

    /// System Status Report cell
    ///
    func configureSystemStatusReport(cell: ValueOneTableViewCell) {
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.textLabel?.text = NSLocalizedString("System Status Report", comment: "View system status report cell title on Help screen")
        cell.detailTextLabel?.text = NSLocalizedString(
            "Various system information about your site",
            comment: "Description of the system status report on Help screen"
        )
    }

    /// Mobile status report cell.
    ///
    func configureMobileStatusReport(cell: ValueOneTableViewCell) {
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.textLabel?.text = NSLocalizedString(
            "helpAndSupport.mobileStatusReport.title",
            value: "Mobile Status Report",
            comment: "View mobile status report cell title on Help screen"
        )
        cell.detailTextLabel?.text = NSLocalizedString(
            "helpAndSupport.mobileStatusReport.description",
            value: "App, device and store information from this app",
            comment: "Description of the mobile status report on Help screen"
        )
    }

    /// Override Feature Flags cell
    ///
    func configureFeatureFlags(cell: ValueOneTableViewCell) {
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.textLabel?.text = "Override Feature Flags"
        cell.detailTextLabel?.text = "Toggle local feature flags"
    }

    /// Chat History cell
    ///
    func configureChatHistory(cell: ValueOneTableViewCell) {
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.textLabel?.text = NSLocalizedString(
            "helpAndSupport.chatHistory.title",
            value: "Chat History",
            comment: "Title for the support chat history row on the Help screen"
        )
        cell.detailTextLabel?.text = NSLocalizedString(
            "helpAndSupport.chatHistory.aiChatsSubtitle",
            value: "Revisit past AI support chats",
            comment: "Subtitle for the AI support chat history row on the Help screen"
        )
    }

    func refreshViewContent() {
        configureSections()
        tableView.reloadData()
    }
}

// MARK: - Convenience Methods
//
private extension HelpAndSupportViewController {

    func rowAtIndexPath(_ indexPath: IndexPath) -> HelpAndSupportRow {
        return sections[indexPath.section].rows[indexPath.row]
    }

    /// Opens custom help center URL in a web view
    ///
    func launchCustomHelpCenterWebPage(_ customHelpCenterContent: CustomHelpCenterContent) {
        WebviewHelper.launch(customHelpCenterContent.url, with: self)

        ServiceLocator.analytics.track(.supportHelpCenterViewed,
                                       withProperties: customHelpCenterContent.trackingProperties)
    }
}

// MARK: - Actions
//
private extension HelpAndSupportViewController {

    /// Help Center action
    ///
    func helpCenterWasPressed() {
        if let customHelpCenterContent {
            launchCustomHelpCenterWebPage(customHelpCenterContent)
        } else {
            ZendeskProvider.shared.showHelpCenter(from: self)
        }
    }

    /// Contact Support action
    ///
    func contactSupportWasPressed() {
        aiSupportChatWasPressed()
    }

    /// User's contact email action
    ///
    func contactEmailWasPressed() {
        guard let navController = navigationController else {
            return
        }

        ZendeskProvider.shared.showSupportEmailPrompt(from: navController) { [weak self] success, _ in
            guard success else {
                return
            }

            guard let self else {
                return
            }

            self.warnDeveloperIfNeeded()

            // Tracking when the dialog's "OK" button is pressed, not necessarily if the value changed.
            ServiceLocator.analytics.track(.supportIdentitySet)
            self.tableView.reloadData()
        }
    }

    /// View application log action
    ///
    func applicationLogWasPressed() {
        let identifier = ApplicationLogViewController.classNameWithoutNamespaces
        guard let applicationLogVC = UIStoryboard.settings.instantiateViewController(identifier: identifier) as? ApplicationLogViewController else {
            DDLogError("Error: attempted to instantiate ApplicationLogViewController. Instantiation failed.")
            return
        }
        navigationController?.pushViewController(applicationLogVC, animated: true)
    }

    /// Site compatibility action
    ///
    func siteCompatibilityWasPressed() {
        guard let loginSiteURL else {
            DDLogWarn("⚠️ Site compatibility tapped but loginSiteURL is nil")
            return
        }
        let controller = PreLoginConnectivityToolViewController(siteURL: loginSiteURL)
        navigationController?.pushViewController(controller, animated: true)
    }

    /// System status report action
    ///
    func systemStatusReportWasPressed() {
        guard let siteID = ServiceLocator.stores.sessionManager.defaultStoreID else {
            return
        }
        let controller = SystemStatusReportHostingController(siteID: siteID)
        controller.setDismissAction { [weak self] in
            self?.navigationController?.popViewController(animated: true)
        }
        navigationController?.pushViewController(controller, animated: true)
        ServiceLocator.analytics.track(.supportSSROpened)
    }

    /// Mobile status report action
    ///
    func mobileStatusReportWasPressed() {
        navigationController?.pushViewController(
            MobileStatusReportHostingController(reportProvider: MobileStatusReportProvider()),
            animated: true
        )
        ServiceLocator.analytics.track(.supportMobileStatusReportOpened)
    }

    /// Override Feature Flags action
    ///
    func featureFlagsWasPressed() {
        let controller = UIHostingController(rootView: OverrideFeatureFlagsView(loadsRemoteValues: false))
        navigationController?.pushViewController(controller, animated: true)
    }

    /// AI Support Chat action
    ///
    func aiSupportChatWasPressed() {
        let entryPoint: SupportChatViewModel.EntryPoint = ServiceLocator.stores.isAuthenticated
            ? .helpAndSupport
            : .preLogin
        let initialContext: RequestParameterDictionary? = loginSiteURL.map {
            ["site_url": .string($0.absoluteString)]
        }
        weak var viewModelHolder: SupportChatViewModel?
        let viewModel = SupportChatViewModel(
            entryPoint: entryPoint,
            initialContext: initialContext,
            onContactHumanSupport: { [weak self] handoff, transcript, supportAreaInfo, entryPoint, hasReceivedBotResponse in
                guard let self else { return }
                handleContactHumanSupport(handoff: handoff,
                                          transcript: transcript,
                                          supportAreaInfo: supportAreaInfo,
                                          entryPoint: entryPoint,
                                          siteAddress: loginSiteURL?.absoluteString,
                                          hasReceivedBotResponse: hasReceivedBotResponse,
                                          onTicketCreated: {
                    viewModelHolder?.markChatTicketCreated()
                })
            }
        )
        viewModelHolder = viewModel
        let controller = SupportChatHostingController(viewModel: viewModel)
        navigationController?.pushViewController(controller, animated: true)
    }

    private func handleContactHumanSupport(handoff: SupportChatHandoff?,
                                           transcript: String,
                                           supportAreaInfo: SupportAreaInfo?,
                                           entryPoint: SupportChatViewModel.EntryPoint,
                                           siteAddress: String? = nil,
                                           hasReceivedBotResponse: Bool,
                                           onTicketCreated: @escaping () -> Void) {
        supportEscalationCoordinator = SupportEscalationCoordinator(navigationController: navigationController,
                                                                    mobileStatusReportProvider: MobileStatusReportProvider(),
                                                                    onTicketCreated: onTicketCreated,
                                                                    originTag: sourceTag)
        supportEscalationCoordinator?.handleEscalation(handoff: handoff,
                                                       transcript: transcript,
                                                       supportAreaInfo: supportAreaInfo,
                                                       entryPoint: entryPoint,
                                                       siteAddress: siteAddress,
                                                       hasReceivedBotResponse: hasReceivedBotResponse)
    }

    /// Chat History action
    ///
    func chatHistoryWasPressed() {
        guard let siteID = ServiceLocator.stores.sessionManager.defaultStoreID else {
            return
        }
        let historyViewModel = SupportChatHistoryViewModel(siteID: siteID)
        let rootView = SupportChatHistoryView(viewModel: historyViewModel) { [weak self] summary in
            self?.resumeChat(for: summary)
        }
        let controller = UIHostingController(rootView: rootView)
        navigationController?.pushViewController(controller, animated: true)
    }

    /// Pushes the support chat UI seeded with a prior `chatID` so the conversation
    /// continues on the assistant's side when the merchant sends the next message.
    private func resumeChat(for summary: SupportChatSummary) {
        weak var viewModelHolder: SupportChatViewModel?
        let chatViewModel = SupportChatViewModel(
            botSlug: summary.botSlug,
            entryPoint: .chatHistory,
            chatID: summary.chatID,
            sessionID: summary.sessionID,
            hasCreatedTicket: summary.hasCreatedTicket,
            isChatResolved: summary.isResolved,
            onContactHumanSupport: { [weak self] handoff, transcript, supportAreaInfo, entryPoint, hasReceivedBotResponse in
                guard let self else { return }
                handleContactHumanSupport(handoff: handoff,
                                          transcript: transcript,
                                          supportAreaInfo: supportAreaInfo,
                                          entryPoint: entryPoint,
                                          hasReceivedBotResponse: hasReceivedBotResponse,
                                          onTicketCreated: {
                    viewModelHolder?.markChatTicketCreated()
                })
            }
        )
        viewModelHolder = chatViewModel
        let controller = SupportChatHostingController(viewModel: chatViewModel)
        navigationController?.pushViewController(controller, animated: true)
    }

    @objc func dismissWasPressed() {
        dismiss(animated: true, completion: nil)
    }
}

// MARK: - UITableViewDataSource Conformance
//
extension HelpAndSupportViewController: UITableViewDataSource {

    func numberOfSections(in tableView: UITableView) -> Int {
        return sections.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return sections[section].rows.count
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        return UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = rowAtIndexPath(indexPath)
        let cell = tableView.dequeueReusableCell(withIdentifier: row.reuseIdentifier, for: indexPath)
        configure(cell, for: row, at: indexPath)

        return cell
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return sections[section].title
    }
}

// MARK: - UITableViewDelegate Conformance
//
extension HelpAndSupportViewController: UITableViewDelegate {

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch rowAtIndexPath(indexPath) {
        case .helpCenter:
            helpCenterWasPressed()
        case .contactSupport:
            contactSupportWasPressed()
        case .contactEmail:
            contactEmailWasPressed()
        case .applicationLog:
            applicationLogWasPressed()
        case .systemStatusReport:
            systemStatusReportWasPressed()
        case .mobileStatusReport:
            mobileStatusReportWasPressed()
        case .siteCompatibility:
            siteCompatibilityWasPressed()
        case .featureFlags:
            featureFlagsWasPressed()
        case .chatHistory:
            chatHistoryWasPressed()
        }
    }
}

// MARK: - Private Types
//
private struct Constants {
    static let rowHeight = CGFloat(44)
    static let footerHeight = 44
}

private struct Section {
    let title: String?
    let rows: [HelpAndSupportRow]
}

// MARK: - Row type
//
enum HelpAndSupportRow: CaseIterable {
    case helpCenter
    case contactSupport
    case contactEmail
    case applicationLog
    case systemStatusReport
    case mobileStatusReport
    case siteCompatibility
    case featureFlags
    case chatHistory

    var type: UITableViewCell.Type {
        switch self {
        case .helpCenter, .contactSupport, .contactEmail, .applicationLog,
             .systemStatusReport, .mobileStatusReport, .siteCompatibility, .featureFlags, .chatHistory:
            return ValueOneTableViewCell.self
        }
    }

    var reuseIdentifier: String {
        return type.reuseIdentifier
    }
}
