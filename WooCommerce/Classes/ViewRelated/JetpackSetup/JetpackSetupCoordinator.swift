import UIKit
import Yosemite
import enum Networking.NetworkError
import class Networking.AlamofireNetwork
import WordPressAuthenticator
import WooFoundation

/// Coordinates the Jetpack setup flow in the authenticated state.
///
@MainActor
final class JetpackSetupCoordinator {
    let rootViewController: UIViewController

    /// Whether a magic link's account is being checked. Only one link can be checked at a time,
    /// because `JetpackConnectionStore` drops the result of the first account lookup when a second one starts.
    private(set) var isCheckingMagicLink = false

    private let site: Site
    /// Whether Jetpack is installed and activated and only connection needs to be handled.
    private var requiresConnectionOnly: Bool
    private var loginFlow: WPComLoginFlow {
        .jetpackSetup(requiresConnectionOnly: requiresConnectionOnly)
    }
    private var jetpackConnectedEmail: String?
    private let accountService: WordPressComAccountServiceProtocol
    private let stores: StoresManager
    private let jetpackConnectionService: JetpackConnectionServiceProtocol
    private let analytics: Analytics
    private let pushNotificationEligibilityChecker: WooPushNotificationEligibilityChecking
    private let pendingAuthFlowStorage: PendingAuthFlowStorage

    private let onCompletion: (() -> Void)?
    private var loginNavigationController: LoginNavigationController?
    private var setupStepsNavigationController: UINavigationController?

    private lazy var emailLoginViewModel: WPComEmailLoginViewModel = {
        .init(siteURL: site.url,
              flow: loginFlow,
              allowAccountCreation: true,
              accountService: accountService,
              onPasswordUIRequest: { email in self.showPasswordUI(email: email) },
              onMagicLinkRequest: { email in self.showMagicLinkRequestUI(email: email) },
              onMagicLinkSent: { email, isSignup in self.showMagicLinkSentUI(email: email, isSignup: isSignup) },
              onError: { [weak self] message in
            self?.showAlert(message: message)
        })
    }()

    /// Title for login views
    private var loginViewTitle: String {
        requiresConnectionOnly ? Localization.connectJetpack : Localization.installJetpack
    }

    init(site: Site,
         rootViewController: UIViewController,
         accountService: WordPressComAccountServiceProtocol = WordPressComAccountService(),
         stores: StoresManager = ServiceLocator.stores,
         analytics: Analytics = ServiceLocator.analytics,
         pushNotificationEligibilityChecker: WooPushNotificationEligibilityChecking = WooPushNotificationEligibilityCheck(),
         pendingAuthFlowStorage: PendingAuthFlowStorage = PendingAuthFlowStorage(),
         onCompletion: (() -> Void)? = nil) {
        self.site = site
        self.pendingAuthFlowStorage = pendingAuthFlowStorage
        self.requiresConnectionOnly = false // to be updated later after fetching Jetpack status
        self.rootViewController = rootViewController
        self.accountService = accountService
        self.stores = stores
        self.analytics = analytics
        self.pushNotificationEligibilityChecker = pushNotificationEligibilityChecker
        self.onCompletion = onCompletion
        self.jetpackConnectionService = JetpackConnectionService(siteID: site.siteID, stores: stores)
    }

    /// Single entry point for starting Jetpack setup.
    /// Skips the benefits modal when the self-driven push notifications feature is enabled.
    ///
    func startSetup() {
        Task {
            let isEligible = await pushNotificationEligibilityChecker.checkEligibility()
            if isEligible {
                await startSetupDirectly()
            } else {
                showBenefitModal()
            }
        }
    }

    func handleAuthenticationUrl(_ url: URL, dotcomAuthScheme: String = Bundle.main.dotcomAuthScheme) -> Bool {
        let expectedPrefix = dotcomAuthScheme + "://" + Constants.magicLinkUrlHostname
        guard url.absoluteString.hasPrefix(expectedPrefix) else {
            return false
        }

        guard let queryDictionary = url.query?.dictionaryFromQueryString() else {
            DDLogError("⛔️ Magic link error: we couldn't retrieve the query dictionary from the sign-in URL.")
            return false
        }

        guard let authToken = queryDictionary.string(forKey: "token") else {
            DDLogError("⛔️ Magic link error: we couldn't retrieve the authentication token from the sign-in URL.")
            return false
        }

        guard case let .jetpackSetup(requestedAccount) = pendingAuthFlowStorage.current else {
            DDLogWarn("⚠️ Magic link received without a pending Jetpack setup request.")
            return false
        }

        startJetpackSetupFlow(authToken: authToken, requestedAccount: requestedAccount)
        return true
    }

    func startAuthentication(with emailOrUsername: String?) {
        if let emailOrUsername {
            Task {
                analytics.track(event: .JetpackSetup.loginFlow(step: .emailAddress))
                await emailLoginViewModel.checkWordPressComAccount(emailOrUsername: emailOrUsername)
            }
        } else {
            showWPComEmailLogin()
        }
    }
}

// MARK: - Private helpers
//
private extension JetpackSetupCoordinator {
    func showBenefitModal() {
        let benefitsController = JetpackBenefitsHostingController(isJetpackCPSite: site.isJetpackCPConnected, onSubmit: { [weak self] in
            await self?.handleBenefitModalCTA()
        }, onDismiss: { [weak self] in
            self?.rootViewController.dismiss(animated: true, completion: nil)
        })
        rootViewController.present(benefitsController, animated: true, completion: nil)
    }

    /// Starts the Jetpack setup flow directly, skipping the benefits modal.
    /// Used when the self-driven push notifications feature is enabled.
    ///
    func startSetupDirectly() async {
        guard proceedToSetupSteps() == false else {
            return
        }
        let progressView = InProgressViewController(viewProperties: .init(title: Localization.pleaseWait, message: ""))
        rootViewController.present(progressView, animated: true)
        await checkConnectionAndAuthenticateIfNeeded(dismissing: progressView)
    }

    func handleBenefitModalCTA() async {
        guard proceedToSetupSteps() == false else {
            return
        }
        await checkConnectionAndAuthenticateIfNeeded(dismissing: rootViewController.presentedViewController)
    }

    /// If user authenticated with WPCom to JCP site, skip checking connection state
    func proceedToSetupSteps() -> Bool {
        if let credentials = stores.sessionManager.defaultCredentials,
           case let .wpcom(username, authToken, _) = credentials {
            let network = AlamofireNetwork(credentials: credentials, selectedSite: nil, appPasswordSupportState: nil)
            stores.dispatch(JetpackConnectionAction.authenticate(siteURL: site.url, network: network))
            requiresConnectionOnly = false
            showSetupSteps(username: username, authToken: authToken)
            return true
        }
        return false
    }

    /// Checks Jetpack connection state, tracks analytics, and starts authentication.
    /// Optionally dismisses a presented view controller (e.g. a loading indicator) on completion.
    ///
    func checkConnectionAndAuthenticateIfNeeded(dismissing viewController: UIViewController? = nil) async {
        do {
            try await checkJetpackConnectionState()
            await viewController?.dismiss(animated: true)
            analytics.track(event: .JetpackSetup.connectionCheckCompleted(
                isAlreadyConnected: jetpackConnectedEmail != nil,
                requiresConnectionOnly: requiresConnectionOnly
            ))
            if let connectedEmail = jetpackConnectedEmail {
                startAuthentication(with: connectedEmail)
            } else {
                showWPComEmailLogin()
            }
        } catch JetpackCheckError.missingPermission {
            await viewController?.dismiss(animated: true)
            displayAdminRoleRequiredError()
            analytics.track(.jetpackSetupConnectionCheckFailed, withError: JetpackCheckError.missingPermission)
        } catch {
            await viewController?.dismiss(animated: true)
            DDLogError("⛔️ Jetpack status fetched error: \(error)")
            analytics.track(.jetpackSetupConnectionCheckFailed, withError: error)
            showAlert(message: Localization.errorCheckingJetpack)
        }
    }

    /// Checks the Jetpack connection status for non-Jetpack sites to save the status and connected email locally if available.
    /// Throws any error if the Jetpack user fetch failed.
    ///
    func checkJetpackConnectionState() async throws {
        do {
            let user = try await jetpackConnectionService.fetchConnectionData().currentUser
            jetpackConnectedEmail = user.wpcomUser?.email
        } catch NetworkError.notFound {
            /// 404 error means Jetpack is not installed or activated yet.
            requiresConnectionOnly = false
            jetpackConnectedEmail = nil
            /// Early return because we know that Jetpack is not installed
            /// We don't have to check installation status by checking with the system plugin list.
            return
        } catch let NetworkError.unacceptableStatusCode(statusCode, _) where statusCode == 403 {
            /// 403 means the site Jetpack connection is not established yet
            /// and the user has no permission to handle this.
            throw JetpackCheckError.missingPermission
        } catch {
            throw error
        }

        /// confirms Jetpack plugin status by checking with the system plugin list.
        /// this is to avoid the edge case when Jetpack user is returned even though Jetpack plugin is not installed.
        requiresConnectionOnly = try await isJetpackInstalledAndActive()
    }

    func displayAdminRoleRequiredError() {
        let viewController = AdminRoleRequiredHostingController(siteID: site.siteID, onClose: { [weak self] in
            self?.rootViewController.dismiss(animated: true)
        }, onSuccess: { [weak self] in
            self?.rootViewController.dismiss(animated: true) {
                self?.showWPComEmailLogin()
            }
        })
        rootViewController.topmostPresentedViewController.present(UINavigationController(rootViewController: viewController), animated: true)
    }

    /// After magic link login, fetch the account and Jetpack connection details.
    /// The link is used only if its account is the one the merchant requested the link for.
    func startJetpackSetupFlow(authToken: String, requestedAccount: String) {
        isCheckingMagicLink = true

        /// Dismiss any existing login flow if possible.
        if rootViewController.presentedViewController != nil {
            return rootViewController.dismiss(animated: true) {
                self.startJetpackSetupFlow(authToken: authToken, requestedAccount: requestedAccount)
            }
        }
        let progressView = InProgressViewController(viewProperties: .init(title: Localization.pleaseWait, message: ""))
        rootViewController.topmostPresentedViewController.present(progressView, animated: true)
        Task { [weak self] in
            guard let self else { return }
            defer { isCheckingMagicLink = false }
            guard let account = await loadWPComAccount(authToken: authToken) else {
                await progressView.dismiss(animated: true)
                return showAlert(message: Localization.errorFetchingWPComAccount, onRetry: { [weak self] in
                    self?.startJetpackSetupFlow(authToken: authToken, requestedAccount: requestedAccount)
                })
            }
            guard isRequestedAccount(account, requestedAccount: requestedAccount) else {
                await progressView.dismiss(animated: true)
                DDLogWarn("⚠️ Magic link is for a different WordPress.com account than the one requested. The link was not used.")
                return showAlert(message: Localization.wrongAccount)
            }
            // The request is used up only now, so the right link still works after another link or an app restart.
            pendingAuthFlowStorage.clear()

            do {
                try await checkJetpackConnectionState()
                await progressView.dismiss(animated: true)
                showSetupSteps(username: account.username, authToken: authToken)
            } catch JetpackCheckError.missingPermission {
                await progressView.dismiss(animated: true)
                displayAdminRoleRequiredError()
            } catch {
                await progressView.dismiss(animated: true)
                DDLogError("⛔️ Jetpack status fetched error: \(error)")
                showAlert(message: Localization.errorCheckingJetpack)
            }
        }
    }

    func showSetupSteps(username: String, authToken: String) {
        analytics.track(.jetpackSetupLoginCompleted)

        /// WPCom credentials to authenticate the user in the Jetpack connection web view automatically
        let credentials: Credentials = .wpcom(username: username, authToken: authToken, siteAddress: site.url)
        let setupUI = JetpackSetupHostingController(siteURL: site.url,
                                                    siteID: site.siteID,
                                                    connectionOnly: requiresConnectionOnly,
                                                    wpcomCredentials: credentials,
                                                    onStoreNavigation: { [weak self] _ in
            DDLogInfo("🎉 Jetpack setup completes!")
            self?.rootViewController.topmostPresentedViewController.dismiss(animated: true, completion: {
                self?.authenticateUserAndRefreshSite(with: credentials)
            })
        })
        let navigationController = UINavigationController(rootViewController: setupUI)
        self.setupStepsNavigationController = navigationController
        if let loginNavigationController {
            loginNavigationController.dismiss(animated: true, completion: {
                self.rootViewController.topmostPresentedViewController.present(navigationController, animated: true)
            })
            self.loginNavigationController = nil
        } else {
            /// If user reaches this from the magic link flow, no loginNavigationController is available
            /// So present the Jetpack setup flow on the topmost presented controller.
            rootViewController.topmostPresentedViewController.present(navigationController, animated: true)
        }
    }

    func authenticateUserAndRefreshSite(with credentials: Credentials) {
        let previousCredentials = stores.sessionManager.defaultCredentials
        let previousAuthenticationEndpoints = previousCredentials.flatMap {
            stores.sessionManager.cookieNonceAuthenticationEndpoints(for: $0)
        }
        authenticateUserAndRefreshSite(
            with: credentials,
            replacing: previousCredentials,
            previousAuthenticationEndpoints: previousAuthenticationEndpoints
        )
    }

    func authenticateUserAndRefreshSite(with credentials: Credentials,
                                        replacing previousCredentials: Credentials?,
                                        previousAuthenticationEndpoints: CookieNonceAuthenticationEndpoints?) {
        analytics.track(.jetpackSetupCompleted)

        if stores.sessionManager.defaultCredentials != credentials {
            stores.authenticate(credentials: credentials)
        }

        let progressView = InProgressViewController(viewProperties: .init(title: Localization.syncingData, message: ""))
        rootViewController.topmostPresentedViewController.present(progressView, animated: true)

        let resultHandler: @MainActor @Sendable (Result<Site, Error>) -> Void = { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let site):
                if case .wpcom = previousCredentials {
                    stores.updateDefaultStore(site)
                    dismiss()
                } else {
                    stores.updateDefaultStore(storeID: site.siteID)
                    stores.sessionManager.deleteApplicationPassword(
                        using: previousCredentials,
                        cookieNonceAuthenticationEndpoints: previousAuthenticationEndpoints,
                        locally: true
                    )
                    stores.synchronizeEntities(preservingSelectedSite: true) { [weak self] in
                        self?.stores.updateDefaultStore(site)
                        dismiss()
                    }
                }

                @MainActor func dismiss() {
                    rootViewController.dismiss(animated: true, completion: { [weak self] in
                        self?.analytics.track(.jetpackSetupSynchronizationCompleted)
                        self?.registerForPushNotifications()
                        self?.onCompletion?()
                        progressView.dismiss(animated: true)
                    })
                }

            case .failure(let error):
                DDLogError("⛔️ Error fetching sites after Jetpack setup: \(error)")
                progressView.dismiss(animated: true, completion: { [weak self] in
                    self?.showAlert(message: Localization.errorFetchingSites, onRetry: {
                        self?.authenticateUserAndRefreshSite(
                            with: credentials,
                            replacing: previousCredentials,
                            previousAuthenticationEndpoints: previousAuthenticationEndpoints
                        )
                    }, onCancel: {
                        // Revert the change to credentials
                        if let previousCredentials {
                            self?.restoreAuthentication(
                                credentials: previousCredentials,
                                cookieNonceAuthenticationEndpoints: previousAuthenticationEndpoints
                            )
                        }
                    })
                })
            }
        }

        if site.isJetpackCPConnected {
            stores.dispatch(AccountAction.synchronizeSitesAndReturnSelectedSiteInfo(siteAddress: site.url) { result in
                runOnMainActor { resultHandler(result.map(\.site)) }
            })
        } else {
            stores.dispatch(SiteAction.syncSiteByDomain(domain: site.url.trimHTTPScheme()) { result in
                runOnMainActor { resultHandler(result) }
            })
        }
    }

    func restoreAuthentication(credentials: Credentials,
                               cookieNonceAuthenticationEndpoints: CookieNonceAuthenticationEndpoints?) {
        if let cookieNonceAuthenticationEndpoints {
            stores.sessionManager.saveCookieNonceAuthenticationEndpoints(
                cookieNonceAuthenticationEndpoints,
                for: credentials
            )
        }
        stores.authenticate(
            credentials: credentials,
            cookieNonceAuthenticationEndpoints: cookieNonceAuthenticationEndpoints
        )
    }

    func registerForPushNotifications() {
        #if targetEnvironment(simulator)
            DDLogVerbose("👀 Push Notifications are not supported in the Simulator!")
        #else
            let pushNotesManager = ServiceLocator.pushNotesManager
            pushNotesManager.registerForRemoteNotifications()
            pushNotesManager.ensureAuthorizationIsRequested(includesProvisionalAuth: false, onCompletion: nil)
        #endif
    }
}

// MARK: - WPCom Login flow
//
private extension JetpackSetupCoordinator {

    func loadWPComAccount(authToken: String) async -> Account? {
        await withCheckedContinuation { continuation in
            let network = AlamofireNetwork(credentials: Credentials(authToken: authToken), selectedSite: nil, appPasswordSupportState: nil)
            let accountAction = JetpackConnectionAction.loadWPComAccount(network: network) { account in
                continuation.resume(returning: account)
            }
            stores.dispatch(accountAction)
        }
    }

    /// `requestedAccount` is what the merchant typed: an email or a username, possibly with different case or stray spaces.
    func isRequestedAccount(_ account: Account, requestedAccount: String) -> Bool {
        // `caseInsensitiveCompare` is too loose here: it treats "ß" and "ss" as equal, which are different addresses.
        let requested = requestedAccount.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return requested.isNotEmpty && [account.email, account.username].contains { $0.lowercased() == requested }
    }

    func isJetpackInstalledAndActive() async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(SystemStatusAction.synchronizeSystemInformation(siteID: 0) { result in
                switch result {
                case let .success(systemInformation):
                    if systemInformation.systemPlugins.contains(where: { Plugin(systemPlugin: $0) == .jetpack && $0.active }) {
                        continuation.resume(returning: true)
                    } else {
                        continuation.resume(returning: false)
                    }
                case let .failure(error):
                    DDLogError("⛔️ Failed to sync system plugins. Error: \(error)")
                    continuation.resume(throwing: error)
                }
            })
        }
    }

    func showWPComEmailLogin() {
        analytics.track(event: .JetpackSetup.loginFlow(step: .emailAddress))
        emailLoginViewModel.usernameOnly = false
        let emailLoginController = WPComEmailLoginHostingController(viewModel: emailLoginViewModel)
        pushOrInitLoginViewController(emailLoginController)
    }

    func showWPComUsernameLogin() {
        emailLoginViewModel.usernameOnly = true
        emailLoginViewModel.emailOrUsername = ""

        let emailViewController = loginNavigationController?.viewControllers.first(where: { $0 is WPComEmailLoginHostingController })
        if let emailViewController {
            loginNavigationController?.popToViewController(emailViewController, animated: true)
        } else {
            loginNavigationController?.dismiss(animated: true, completion: nil)
            pushOrInitLoginViewController(WPComEmailLoginHostingController(viewModel: emailLoginViewModel))
        }
    }

    func showMagicLinkRequestUI(email: String) {
        let magicLinkRequestController = WPComMagicLinkRequestHostingController(title: loginViewTitle,
                                                                                flow: loginFlow,
                                                                                viewModel: .init(email: email,
                                                                                                 onMagicLinkSent: { [weak self] email in
            self?.showMagicLinkSentUI(email: email, isSignup: false)
        },
                                                                                                 onUseUsernamePassword: { self.showWPComUsernameLogin() },
                                                                                                 onError: { [weak self] message in
            self?.showAlert(message: message)
        }))
        pushOrInitLoginViewController(magicLinkRequestController)
    }

    func showMagicLinkSentUI(email: String, isSignup: Bool) {
        analytics.track(event: .JetpackSetup.loginFlow(step: .magicLink, isSignup: isSignup))
        pendingAuthFlowStorage.updateCurrentFlow(.jetpackSetup(requestedAccount: email))
        let viewController = WPComMagicLinkHostingController(email: email,
                                                             title: loginViewTitle,
                                                             flow: loginFlow,
                                                             isSignup: isSignup)
        pushOrInitLoginViewController(viewController)
    }

    func showPasswordUI(email: String) {
        analytics.track(event: .JetpackSetup.loginFlow(step: .password))

        let viewModel = WPComPasswordLoginViewModel(
            siteURL: site.url,
            email: email,
            onMagicLinkRequest: { [weak self] email in
                guard let self else { return }
                await self.emailLoginViewModel.requestAuthenticationLink(email: email)
            },
            onMultifactorCodeRequest: { [weak self] loginFields in
                self?.show2FALoginUI(with: loginFields)
            },
            onLoginFailure: { [weak self] error in
                guard let self else { return }
                self.analytics.track(event: .JetpackSetup.loginFlow(step: .password, failure: error))
                let message = (error as? WordPressComOAuthError)?.loginErrorMessage ?? error.localizedDescription
                self.showAlert(message: message)
            },
            onLoginSuccess: { @MainActor [weak self] authToken in
                self?.showSetupSteps(username: email, authToken: authToken)
            })
        let viewController = WPComPasswordLoginHostingController(
            title: loginViewTitle,
            flow: loginFlow,
            viewModel: viewModel)

        pushOrInitLoginViewController(viewController)
    }

    func show2FALoginUI(with loginFields: LoginFields) {
        analytics.track(event: .JetpackSetup.loginFlow(step: .verificationCode))
        guard let window = rootViewController.view.window else {
            logErrorAndExit("⛔️ Error finding window for security key login")
        }
        guard let loginNavigationController else {
            logErrorAndExit("⛔️ Error finding loginNavigationController for security key login")
        }

        let viewModel = WPCom2FALoginViewModel(
            loginFields: loginFields,
            onAuthWindowRequest: { window },
            onLoginFailure: { [weak self] error in
                guard let self else { return }
                self.analytics.track(event: .JetpackSetup.loginFlow(step: .verificationCode, failure: error))
                self.showAlert(message: error.errorMessage)
            },
            onLoginSuccess: { @MainActor [weak self] authToken in
                self?.showSetupSteps(username: loginFields.username, authToken: authToken)
            })
        let viewController = WPCom2FALoginHostingController(title: loginViewTitle,
                                                            flow: loginFlow,
                                                            viewModel: viewModel)
        loginNavigationController.pushViewController(viewController, animated: true)
    }

    func pushOrInitLoginViewController(_ viewController: UIViewController) {
        if let loginNavigationController {
            loginNavigationController.pushViewController(viewController, animated: true)
        } else {
            let loginNavigationController = LoginNavigationController(rootViewController: viewController)
            if rootViewController.presentedViewController != nil {
                rootViewController.dismiss(animated: true) {
                    self.rootViewController.present(loginNavigationController, animated: true)
                }
            } else {
                rootViewController.present(loginNavigationController, animated: true)
            }
            self.loginNavigationController = loginNavigationController
        }
    }
}

// MARK: - Error handling
//
private extension JetpackSetupCoordinator {
    /// Shows an error alert with a button to retry the failed action.
    ///
    func showAlert(message: String,
                   onRetry: (() -> Void)? = nil,
                   onCancel: (() -> Void)? = nil) {
        let alert = UIAlertController(title: message,
                                      message: nil,
                                      preferredStyle: .alert)
        if let onRetry {
            let retryAction = UIAlertAction(title: Localization.retryButton, style: .default) { _ in
                onRetry()
            }
            alert.addAction(retryAction)
        }
        let cancelAction = UIAlertAction(title: Localization.cancelButton, style: .cancel) { _ in
            onCancel?()
        }
        alert.addAction(cancelAction)
        rootViewController.topmostPresentedViewController.present(alert, animated: true)
    }
}

// MARK: - Subtypes
extension JetpackSetupCoordinator {
    enum JetpackCheckError: Int, Error {
        case missingPermission = 403
    }
}

private extension JetpackSetupCoordinator {
    enum Constants {
        static let magicLinkUrlHostname = "magic-login"
    }

    enum Localization {
        static let retryButton = NSLocalizedString("Try Again", comment: "Button to retry a failed action in the Jetpack setup flow")
        static let cancelButton = NSLocalizedString("Cancel", comment: "Button to dismiss an error alert in the Jetpack setup flow")
        static let errorCheckingJetpack = NSLocalizedString(
            "Error checking the Jetpack connection on your site",
            comment: "Message shown on the error alert displayed when checking Jetpack connection fails during the Jetpack setup flow."
        )
        static let pleaseWait = NSLocalizedString(
            "Please wait",
            comment: "Message on the loading view displayed when the magic link authentication for Jetpack setup is in progress"
        )
        static let syncingData = NSLocalizedString(
            "Syncing data",
            comment: "Message on the loading view displayed when the data is being synced after Jetpack setup completes"
        )
        static let errorFetchingWPComAccount = NSLocalizedString(
            "Unable to fetch the logged in WordPress.com account. Please try again.",
            comment: "Error message when failing to fetch the WPCom account after logging in with magic link.")
        static let wrongAccount = NSLocalizedString(
            "jetpackSetupCoordinator.wrongAccount",
            value: "This login link is for a different WordPress.com account and wasn't used.",
            comment: "Error alert shown during Jetpack setup when the magic link belongs to a different WordPress.com account " +
                "than the one the merchant asked to sign in with."
        )
        static let errorFetchingSites = NSLocalizedString(
            "Unable to refresh current site info",
            comment: "Error message displayed when failing to fetch the current site info."
        )
        static let installJetpack = NSLocalizedString(
            "jetpackSetupCoordinator.loginTitle",
            value: "Install Jetpack",
            comment: "Title for the WPCom login screens when Jetpack is not installed yet"
        )
        static let connectJetpack = NSLocalizedString(
            "jetpackSetupCoordinator.loginSubtitle",
            value: "Connect Jetpack",
            comment: "Title for the WPCom login screens when Jetpack is not connected yet"
        )
    }
}
