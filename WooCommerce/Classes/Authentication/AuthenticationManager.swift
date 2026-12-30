import Foundation
import SafariServices
import KeychainAccess
import SwiftUI
import WordPressAuthenticator
import WordPressUI
import Yosemite
import UIKit
import class Networking.UserAgent
import enum Experiments.ABTest
import struct Networking.Settings
import protocol Storage.StorageManagerType
import protocol Networking.ApplicationPasswordUseCase
import class Networking.OneTimeApplicationPasswordUseCase
import struct Networking.ApplicationPasswordUseCaseFactory
import protocol Experiments.ABTestVariationProvider
import protocol WooFoundation.Analytics
import struct Experiments.CachedABTestVariationProvider
import struct NetworkingCore.WordPressAPIDiscovery

/// Encapsulates all of the interactions with the WordPress Authenticator
///
class AuthenticationManager: Authentication {
    typealias SiteCredentialLoginUseCaseFactory = @MainActor @Sendable (
        _ siteURL: String,
        _ endpoints: CookieNonceAuthenticationEndpoints?,
        _ verifyAdminDashboard: Bool
    ) -> SiteCredentialLoginProtocol

    static let defaultSiteCredentialLoginUseCaseFactory: SiteCredentialLoginUseCaseFactory = { siteURL, endpoints, verifyAdminDashboard in
        SiteCredentialLoginUseCase(siteURL: siteURL, endpoints: endpoints, verifyAdminDashboard: verifyAdminDashboard)
    }

    var displayAuthenticatorIfLoggedOut: (() -> UINavigationController?)?

    /// Store Picker Coordinator
    ///
    private var storePickerCoordinator: StorePickerCoordinator?

    /// Weak, so a root replacement that drops the check screen doesn't leave a dead controller behind.
    private weak var magicLinkLoginController: UIHostingController<MagicLinkLoginView>?

    /// Keychain access for SIWA auth token
    ///
    private lazy var keychain = Keychain(service: WooConstants.keychainServiceName)

    /// Apple ID is temporarily stored in memory until we can save it to Keychain when the authentication is complete.
    ///
    private var appleUserID: String?

    /// Info of the self-hosted site that was entered from the Enter a Site Address flow
    ///
    private var currentSelfHostedSite: WordPressComSiteInfo?

    /// App settings when the app is in logged out state.
    ///
    private var loggedOutAppSettings: LoggedOutAppSettingsProtocol?

    /// Storage manager to inject to account matcher
    ///
    private let storageManager: StorageManagerType

    private let stores: StoresManager

    private let analytics: Analytics

    private let abTestVariationProvider: ABTestVariationProvider

    /// Keeps a reference to the checker
    private var postSiteCredentialLoginChecker: PostSiteCredentialLoginChecker?

    /// Keeps a reference to the use case
    private var siteCredentialLoginUseCase: SiteCredentialLoginProtocol?
    private var credentialAttemptID = UUID()
    @MainActor private lazy var unexpectedResponsePresenter = LoginUnexpectedResponsePresenter(analytics: analytics)

    /// Keeps a reference to the QR-login coordinator while the flow is active.
    private var qrLoginCoordinator: QRLoginCoordinator?

    @MainActor
    var isShowingQRLogin: Bool {
        qrLoginCoordinator?.isNavigationStackShowingQRFlow ?? false
    }

    /// Whether site discovery was entered from the login epilogue rather than from an
    /// in-app store switch. Only the former is part of a login journey.
    private var isSiteDiscoveryFromLogin = false

    /// Availability gate for the QR-login prologue / deep link entry.
    private let qrLoginAvailability: QRLoginAvailabilityProvider

    /// Injected for unit test purposes
    private let switchStoreUseCase: SwitchStoreUseCaseProtocol?

    private let userDefaults: UserDefaults

    private let runtimeCookieJar: HTTPCookieStorage

    private let siteCredentialLoginUseCaseFactory: SiteCredentialLoginUseCaseFactory

    private let applicationPasswordUseCaseFactory: ApplicationPasswordUseCaseFactory

    init(stores: StoresManager = ServiceLocator.stores,
         storageManager: StorageManagerType = ServiceLocator.storageManager,
         analytics: Analytics = ServiceLocator.analytics,
         abTestVariationProvider: ABTestVariationProvider = CachedABTestVariationProvider(),
         switchStoreUseCase: SwitchStoreUseCaseProtocol? = nil,
         userDefaults: UserDefaults = .standard,
         qrLoginAvailability: QRLoginAvailabilityProvider = QRLoginAvailability(),
         runtimeCookieJar: HTTPCookieStorage = .shared,
         applicationPasswordUseCaseFactory: ApplicationPasswordUseCaseFactory = .init(),
         siteCredentialLoginUseCaseFactory: @escaping SiteCredentialLoginUseCaseFactory
             = AuthenticationManager.defaultSiteCredentialLoginUseCaseFactory) {
        self.stores = stores
        self.storageManager = storageManager
        self.analytics = analytics
        self.abTestVariationProvider = abTestVariationProvider
        self.switchStoreUseCase = switchStoreUseCase
        self.userDefaults = userDefaults
        self.qrLoginAvailability = qrLoginAvailability
        self.runtimeCookieJar = runtimeCookieJar
        self.siteCredentialLoginUseCaseFactory = siteCredentialLoginUseCaseFactory
        self.applicationPasswordUseCaseFactory = applicationPasswordUseCaseFactory
    }

    /// Initializes the WordPress Authenticator.
    ///
    @MainActor
    func initialize() {
        WordPressAuthenticator.initializeWithCustomConfigs()
        WordPressAuthenticator.shared.delegate = self
    }

    /// Returns the Login Flow view controller.
    ///
    /// When QR login is available, the primary "Log in" CTA on the standard prologue routes to
    /// the QR-login prologue — pushed onto the same navigation stack — rather than the standard
    /// site-address flow. The standard prologue stays as the app's first screen.
    ///
    @MainActor
    func authenticationUI() -> UIViewController {
        // A fresh authenticator replaces the previous navigation stack. Recovery paths
        // can log out before reaching `startStorePicker`, leaving its QR coordinator
        // alive and swallowing login taps because the old stack still has QR screens.
        qrLoginCoordinator = nil

        let loginUI = WordPressAuthenticator.loginUI(onPrimaryLoginCTA: { [weak self] in
            guard let self else { return false }
            // Resets Apple ID at the beginning of the authentication.
            self.appleUserID = nil
            guard await self.qrLoginAvailability.isAvailableForPrologue(),
                  let navigationController = self.displayAuthenticatorIfLoggedOut?() else {
                self.analytics.track(.loginPrologueContinueTapped)
                return false
            }
            // Reuse a coordinator only while its QR screens are still live (e.g.
            // a rapid second tap); release a stale one an error-screen restart
            // left behind, or its tap is swallowed forever.
            if let existingCoordinator = self.qrLoginCoordinator {
                guard existingCoordinator.isNavigationStackShowingQRFlow == false else {
                    return true
                }
                self.qrLoginCoordinator = nil
            }
            // Track the click while the active flow is still `prologue`;
            // the QR coordinator's `start()` switches it to `login_qr`.
            DefaultQRLoginAnalyticsTracking().trackClick(.loginWithQR)
            self.makeQRLoginCoordinator(mode: .camera, navigationController: navigationController).start()
            return true
        })
        guard let loginVC = loginUI else {
            fatalError("Cannot instantiate login UI from WordPressAuthenticator")
        }
        return loginVC
    }

    /// Builds a `QRLoginCoordinator` wired with the shared site-address
    /// fallback and success handlers, and retains it as `qrLoginCoordinator`.
    /// Starting it is the caller's responsibility.
    @MainActor
    private func makeQRLoginCoordinator(mode: QRLoginCoordinator.Mode,
                                        navigationController: UINavigationController) -> QRLoginCoordinator {
        let coordinator = QRLoginCoordinator(
            mode: mode,
            navigationController: navigationController,
            onEnterSiteURL: { [weak navigationController] in
                guard let navigationController else { return }
                NavigateToEnterSite().execute(from: navigationController)
            },
            onShowHelp: { [weak navigationController] in
                guard let navigationController else { return }
                let presenter = navigationController.topViewController ?? navigationController
                AuthenticationManager.presentHelpAndSupport(from: presenter,
                                                            sourceTagOrigin: WordPressSupportSourceTag.loginWithQRCode.origin,
                                                            siteURL: nil)
            },
            onSuccess: { [weak self, weak navigationController] in
                guard let self, let navigationController else { return }
                self.startStorePicker(with: WooConstants.placeholderStoreID, in: navigationController)
            },
            onFinished: { [weak self] in
                // Release the coordinator once its UI is left for good, so a
                // later deep link doesn't reuse a stale, dismissed instance.
                self?.qrLoginCoordinator = nil
            }
        )
        qrLoginCoordinator = coordinator
        return coordinator
    }

    /// Handles an Authentication URL Callback. Returns *true* on success.
    ///
    @MainActor
    func handleAuthenticationUrl(_ url: URL, options: [UIApplication.OpenURLOptionsKey: Any], rootViewController: UIViewController) async -> Bool {
        if WordPressAuthenticator.shared.isWordPressAuthUrl(url) {
            return showMagicLinkLogin(url, rootViewController: rootViewController)
        }

        if isQRLoginUrl(url),
           let handled = await handleQRLoginUrl(url) {
            return handled
        }

        if isAppLoginUrl(url) {
            guard let navigationController = displayAuthenticatorIfLoggedOut?() else {
                DDLogWarn("App login link error: cannot display authenticator UI.")
                return false
            }

            // The same parser checks scanned codes, so a link is held to the same rules: a store
            // address that is not a plain scheme, host and path is refused before any screen names it.
            switch QRLoginPayloadParser().parse(url) {
            case let .appLoginWPCom(siteURL, email):
                analytics.track(event: .AppLoginDeepLink.appLoginLinkSuccess(flow: .wpCom))
                showWPCOMLogin(siteURL: siteURL, email: email, rootViewController: navigationController)
                return true
            case let .appLoginUsername(siteURL, username):
                analytics.track(event: .AppLoginDeepLink.appLoginLinkSuccess(flow: .noWpCom))
                showWPOrgLogin(siteURL: siteURL, username: username, rootViewController: navigationController)
                return true
            default:
                DDLogWarn("App login link error: the sign-in URL has no usable store address or account.")
            }
        }

        showLoginURLFailure(rootViewController: rootViewController)
        analytics.track(event: .AppLoginDeepLink.appLoginLinkMalformed(url: url))
        return false
    }

    /// A newer link replaces the check on screen.
    @MainActor
    private func showMagicLinkLogin(_ url: URL, rootViewController: UIViewController) -> Bool {
        guard let token = WordPressAuthenticator.shared.trackOpenedMagicLink(url) else {
            return false
        }

        let viewModel = MagicLinkLoginViewModel(token: token,
                                                request: MagicLinkRequestStorage.shared.current,
                                                stores: stores,
                                                analytics: analytics) { [weak self] outcome in
            self?.finishMagicLinkLogin(outcome, url: url, rootViewController: rootViewController)
        }
        let view = MagicLinkLoginView(viewModel: viewModel)

        // Clearing the reference first makes the old check's cancel dismiss nothing.
        let previous = magicLinkLoginController
        magicLinkLoginController = nil
        previous?.rootView.viewModel.cancel()

        if let previous, previous === rootViewController.topmostPresentedViewController {
            previous.rootView = view
            magicLinkLoginController = previous
            return true
        }

        let controller = UIHostingController(rootView: view)
        controller.modalPresentationStyle = .fullScreen
        rootViewController.topmostVisiblePresenter.present(controller, animated: false)
        magicLinkLoginController = controller
        return true
    }

    @MainActor
    private func finishMagicLinkLogin(_ outcome: MagicLinkLoginViewModel.Outcome, url: URL, rootViewController: UIViewController) {
        let controller = magicLinkLoginController
        magicLinkLoginController = nil
        let signIn = {
            guard case let .logIn(isRequestedAccount) = outcome else {
                return
            }
            _ = WordPressAuthenticator.shared.handleWordPressAuthUrl(url,
                                                                     rootViewController: rootViewController,
                                                                     restoresSiteAddress: isRequestedAccount)
        }
        guard let controller else {
            return signIn()
        }
        controller.dismiss(animated: outcome == .cancelled, completion: signIn)
    }

    @MainActor
    private func showWPCOMLogin(siteURL: String, email: String, rootViewController: UIViewController) {
        let loginFields = LoginFields()
        loginFields.siteAddress = siteURL
        loginFields.restrictToWPCom = true
        loginFields.username = email
        rootViewController.dismiss(animated: false)
        NavigateToEnterWPCOMPassword(loginFields: loginFields).execute(from: rootViewController)
    }

    @MainActor
    private func showWPOrgLogin(siteURL: String, username: String, rootViewController: UIViewController) {
        let loginFields = LoginFields()
        loginFields.siteAddress = siteURL
        loginFields.restrictToWPCom = false
        loginFields.username = username
        rootViewController.dismiss(animated: false)
        NavigateToEnterSiteCredentials(loginFields: loginFields).execute(from: rootViewController)
    }

    @MainActor
    private func showLoginURLFailure(rootViewController: UIViewController) {
        let contextNoticePresenter: NoticePresenter = {
            let noticePresenter = DefaultNoticePresenter()
            noticePresenter.presentingViewController = rootViewController
            return noticePresenter
        }()
        contextNoticePresenter.enqueue(notice: .init(title: AuthenticationConstants.appLinkLoginFailureMessage))
    }

    private func isAppLoginUrl(_ url: URL) -> Bool {
        let expectedPrefix = WooConstants.appLoginURLPrefix
        return url.absoluteString.hasPrefix(expectedPrefix)
    }

    /// Case-insensitive match for `woocommerce://qr-login` deep links
    /// (scheme + host check is case-insensitive). Uses a
    /// prefix check — matching `isAppLoginUrl` — because `URL.host` is
    /// unreliable for custom-scheme URLs across Foundation versions.
    private func isQRLoginUrl(_ url: URL) -> Bool {
        url.absoluteString.lowercased().hasPrefix(WooConstants.qrLoginURLPrefix)
    }

    /// Handles an inbound `woocommerce://qr-login?...` URL by driving the QR
    /// coordinator's deep-link flow.
    ///
    /// Returns `nil` when the feature isn't available — the caller falls
    /// through to the standard handlers so the user lands on the regular
    /// prologue instead of a no-op.
    ///
    /// Token / grant lifetime is not managed here: clearing the URL from the
    /// launch state is the OS / scene-delegate's job; this method makes a
    /// best-effort to not retain the payload anywhere persistent.
    ///
    /// `isStoreConfirmed` is true when the session-replace warning already named the store.
    @MainActor
    private func handleQRLoginUrl(_ url: URL, isStoreConfirmed: Bool = false) async -> Bool? {
        // The merchant chose this path by opening the link, so we just need
        // the remote flag (or debug override) on — bucket and camera are
        // bypassed. `false` (flag off, or not loaded yet) falls through to
        // the standard handlers.
        guard await qrLoginAvailability.isAvailableForDeepLink() else {
            return nil
        }

        guard let navigationController = displayAuthenticatorIfLoggedOut?() else {
            DDLogWarn("QR-login deep link: cannot display authenticator UI.")
            return false
        }

        let payload = QRLoginPayloadParser().parse(url)
        if let qrLoginCoordinator {
            // Displaying the authenticator already built the QR-login UI
            // and started a coordinator on the prologue. Reuse it for the
            // deep-link payload — starting a second coordinator would
            // orphan the first and leave a dead prologue underneath the
            // number-match screen.
            qrLoginCoordinator.presentDeepLink(payload: payload, isStoreConfirmed: isStoreConfirmed)
        } else {
            // The legacy authenticator UI is the root; start a standalone
            // deep-link coordinator on its navigation stack.
            makeQRLoginCoordinator(mode: .deepLink(payload: payload),
                                   navigationController: navigationController).start(isStoreConfirmed: isStoreConfirmed)
        }
        return true
    }

    /// Handles a `woocommerce://qr-login` deep link that arrived while the
    /// merchant is already signed in. Shows a warning; confirming
    /// signs the merchant out and resumes the QR sign-in, cancelling keeps the
    /// current session. Returns `true` when the URL was a QR-login deep link
    /// this method took over, `false` otherwise (the caller then drops it).
    @MainActor
    func handleSignedInQRLoginDeepLink(_ url: URL, rootViewController: UIViewController) async -> Bool {
        guard isQRLoginUrl(url) else {
            return false
        }
        guard await qrLoginAvailability.isAvailableForDeepLink() else {
            return false
        }
        presentSessionReplaceWarning(for: url, from: rootViewController)
        return true
    }

    @MainActor
    private func presentSessionReplaceWarning(for url: URL, from presentingViewController: UIViewController) {
        let analytics = DefaultQRLoginAnalyticsTracking()
        analytics.setFlow(.loginQR)
        analytics.trackStep(.qrSessionReplaceWarning)

        let siteAddress: String? = switch QRLoginPayloadParser().parse(url) {
        case let .selfHosted(_, siteURL), let .siteURLOnly(siteURL): siteURL.qrLoginSiteAddress
        default: nil
        }
        let warningView = QRLoginSessionReplaceView(
            siteAddress: siteAddress,
            onConfirm: { [weak self] in
                analytics.trackClick(.submit)
                presentingViewController.dismiss(animated: true) {
                    self?.signOutAndResumeQRLogin(url: url, isStoreConfirmed: siteAddress != nil)
                }
            },
            onCancel: {
                analytics.trackClick(.dismiss)
                presentingViewController.dismiss(animated: true)
            }
        )
        let hostingController = UIHostingController(rootView: warningView)
        hostingController.modalPresentationStyle = .fullScreen
        presentingViewController.present(hostingController, animated: true)
    }

    /// Signs the merchant out and resumes the QR sign-in. `deauthenticate()` is
    /// best-effort local teardown that always leaves the app signed out, so the
    /// QR sign-in can always resume. The deep link is re-handled on a later
    /// main-actor turn, once `AppCoordinator` has reacted to the deauthentication
    /// and installed the logged-out login UI — re-handling synchronously would
    /// race that Combine-driven swap.
    @MainActor
    private func signOutAndResumeQRLogin(url: URL, isStoreConfirmed: Bool) {
        ServiceLocator.stores.deauthenticate()
        Task { @MainActor [weak self] in
            _ = await self?.handleQRLoginUrl(url, isStoreConfirmed: isStoreConfirmed)
        }
    }

    /// Injects `loggedOutAppSettings`
    ///
    func setLoggedOutAppSettings(_ settings: LoggedOutAppSettingsProtocol) {
        loggedOutAppSettings = settings
    }

    /// Checks the given site address and see if it's valid
    /// and returns an error view controller if not.
    @MainActor
    func errorViewController(for siteURL: String,
                             with matcher: ULAccountMatcher,
                             credentials: AuthenticatorCredentials? = nil,
                             reportsLoginStep: Bool = false,
                             navigationController: UINavigationController,
                             onStorePickerDismiss: @escaping () -> Void) -> UIViewController? {

        // These screens are the epilogue, whether we arrived from a completed login or from a
        // relaunch onto a stored error site, so set the flow here rather than at one caller.
        AuthenticatorAnalyticsTracker.shared.set(flow: .epilogue)

        /// Account mismatched case
        guard matcher.match(originalURL: siteURL) else {
            DDLogWarn("⚠️ Present account mismatch error for site: \(String(describing: siteURL))")
            return accountMismatchUI(for: siteURL,
                                     siteCredentials: credentials?.wporg,
                                     with: matcher,
                                     reportsLoginStep: reportsLoginStep,
                                     in: navigationController)
        }

        /// No Woo found
        if let matchedSite = matcher.matchedSite(originalURL: siteURL),
           matchedSite.isWooCommerceActive == false {
            return noWooUI(for: matchedSite,
                           reportsLoginStep: reportsLoginStep,
                           with: matcher,
                           navigationController: navigationController,
                           onStorePickerDismiss: onStorePickerDismiss)
        }

        // All good!
        return nil
    }
}



// MARK: - WordPressAuthenticator Delegate
//
extension AuthenticationManager: @MainActor WordPressAuthenticatorDelegate {
    func userAuthenticatedWithAppleUserID(_ appleUserID: String) {
        self.appleUserID = appleUserID
    }

    var allowWPComLogin: Bool {
        return true
    }

    /// Indicates if the active Authenticator can be dismissed or not.
    ///
    var dismissActionEnabled: Bool {
        // TODO: Return *true* only if there is no default account already set.
        return false
    }

    /// Indicates whether the Support Action should be enabled, or not.
    ///
    var supportActionEnabled: Bool {
        return true
    }

    /// Indicates whether a link to WP.com TOS should be available, or not.
    ///
    var wpcomTermsOfServiceEnabled: Bool {
        return false
    }

    /// Indicates if Support is Enabled.
    ///
    var supportEnabled: Bool {
        return ZendeskProvider.shared.zendeskEnabled
    }

    /// Indicates if the Support notification indicator should be displayed.
    ///
    var showSupportNotificationIndicator: Bool {
        // TODO: Wire Zendesk
        return false
    }

    /// Executed whenever a new WordPress.com account has been created.
    /// Note: As of now, this is a NO-OP, we're not supporting any signup flows.
    ///
    func createdWordPressComAccount(username: String, authToken: String) { }

    func shouldHandleError(_ error: Error) -> Bool {
        updateUserDefaultsIfSuspendedSiteError(error)
        return isSupportedError(error)
    }

    @MainActor
    func handleError(_ error: Error, onCompletion: @escaping (UIViewController) -> Void) {
        guard let errorViewModel = viewModel(error) else {
            return
        }

        let noWPErrorUI = ULErrorViewController(viewModel: errorViewModel)

        onCompletion(noWPErrorUI)
    }

    /// Validates that the self-hosted site contains the correct information
    /// and can proceed to the self-hosted username and password view controller.
    ///
    @MainActor
    func shouldPresentUsernamePasswordController(for siteInfo: WordPressComSiteInfo?, onCompletion: @escaping (WordPressAuthenticatorResult) -> Void) {
        if let site = siteInfo {
            analytics.track(event: .Login.siteInfoFetched(
                exists: site.exists,
                hasWordPress: site.isWP,
                isWPCom: site.isWPCom,
                isCommerceGarden: site.isCommerceGarden,
                isJetpackInstalled: site.hasJetpack,
                isJetpackActive: site.isJetpackActive,
                isJetpackConnected: site.isJetpackConnected,
                urlAfterRedirects: site.url
            ))
        }

        /// WordPress must be present.
        guard let site = siteInfo, site.isWP else {
            let authenticationResult: WordPressAuthenticatorResult = .injectViewController(value: noWPUI)

            onCompletion(authenticationResult)

            return
        }

        /// save the site to memory to check for jetpack requirement in epilogue
        currentSelfHostedSite = site

        if site.isWPCom || site.isCommerceGarden || site.isJetpackConnected {
            let authenticationResult: WordPressAuthenticatorResult = .presentEmailController
            onCompletion(authenticationResult)
        } else {
            let authenticationResult: WordPressAuthenticatorResult = .presentPasswordController(value: true)
            onCompletion(authenticationResult)
        }
    }

    /// Displays appropriate error based on the input `siteInfo`.
    /// Data flow following ZwYqDGHdenvYZoPHXZ1SOf-fi
    ///
    @MainActor
    func troubleshootSite(_ siteInfo: WordPressComSiteInfo?, in navigationController: UINavigationController?) {
        analytics.track(event: .SitePicker.siteDiscovery(hasWordPress: siteInfo?.isWP ?? false,
                                                         isWPCom: siteInfo?.isWPCom ?? false,
                                                         isCommerceGarden: siteInfo?.isCommerceGarden ?? false,
                                                         isJetpackInstalled: siteInfo?.hasJetpack ?? false,
                                                         isJetpackActive: siteInfo?.isJetpackActive ?? false,
                                                         isJetpackConnected: siteInfo?.isJetpackConnected ?? false))

        guard let site = siteInfo, let navigationController else {
            navigationController?.show(noWPUI, sender: nil)
            return
        }

        // Check if the site already belongs to the current account before showing
        // an error. The user may have typed a URL for a site they already have.
        let matcher = ULAccountMatcher(storageManager: storageManager)
        matcher.refreshStoredSites()
        if let matchedSite = matcher.matchedSite(originalURL: site.url) {
            if matchedSite.isWooCommerceActive {
                switchToAlreadyConnectedSite(matchedSite, in: navigationController)
                return
            } else {
                let noWoo = noWooUI(for: matchedSite,
                                    reportsLoginStep: isSiteDiscoveryFromLogin,
                                    with: matcher,
                                    navigationController: navigationController,
                                    onStorePickerDismiss: {})
                navigationController.show(noWoo, sender: nil)
                return
            }
        }

        let errorUI = errorUI(for: site, in: navigationController)
        navigationController.show(errorUI, sender: nil)
    }

    /// Navigates back to the store picker and selects the site that the user
    /// entered via site discovery, as if they had tapped it in the list.
    @MainActor
    private func switchToAlreadyConnectedSite(_ site: Site, in navigationController: UINavigationController) {
        navigationController.popToRootViewController(animated: true)
        if let storePicker = navigationController.viewControllers
            .compactMap({ $0 as? StorePickerViewController })
            .first {
            storePicker.selectSite(site)
        }
    }

    /// Handles site credential login
    @MainActor
    func handleSiteCredentialLogin(credentials: WordPressOrgCredentials,
                                   onLoading: @escaping (Bool) -> Void,
                                   onSuccess: @escaping () -> Void,
                                   onFailure: @escaping  (Error, Bool) -> Void) {
        let useCase = siteCredentialLoginUseCaseFactory(
            credentials.siteURL,
            credentials.authenticationEndpoints,
            false
        )
        useCase.setupHandlers(onLoginSuccess: { _ in onSuccess() }, onLoginFailure: { [weak self] error, _, _ in
            guard let self else { return }
            onLoading(false)
            onFailure(error, false)
            self.trackSiteCredentialLoginFailure(error)
        })
        self.siteCredentialLoginUseCase = useCase

        useCase.handleLogin(username: credentials.username, password: credentials.password)
        onLoading(true)
    }

    /// Authenticates site credentials against explicitly configured endpoints, asking the merchant where
    /// the sign-in page or the dashboard lives when the standard addresses do not work.
    ///
    @MainActor
    func authenticateSiteCredentials(credentials: WordPressOrgCredentials,
                                     loginURL: String?,
                                     adminURL: String?,
                                     endpointUnderVerification: SiteCredentialRecoveryEndpoint?,
                                     retryingFailure: Error? = nil,
                                     onRetryResult: ((Bool) -> Void)? = nil,
                                     onLoading: @escaping (Bool) -> Void,
                                     onSuccess: @escaping (WordPressOrgCredentials) -> Void,
                                     onRecovery: @escaping (SiteCredentialRecovery) -> Bool,
                                     onFailure: @escaping (Error, Bool, String?, Bool) -> Void) {
        if onRetryResult == nil {
            unexpectedResponsePresenter.invalidate()
        }
        cancelSiteCredentialLoginAttempt()
        let attemptID = credentialAttemptID
        var retryFinished = false
        let finishRetry: (Bool) -> Void = { [weak self] success in
            guard self?.credentialAttemptID == attemptID, !retryFinished else {
                return
            }
            retryFinished = true
            onRetryResult?(success)
        }
        let retryStep: LoginUnexpectedResponseFailure.Step? = if case .unexpectedResponse(let failure) = retryingFailure as? SiteCredentialLoginError {
            failure.step
        } else {
            nil
        }
        let endpoints: CookieNonceAuthenticationEndpoints
        do {
            endpoints = try siteCredentialRecoveryEndpoints(
                siteURL: credentials.siteURL,
                loginURL: loginURL,
                adminURL: adminURL
            )
        } catch let error as SiteCredentialRecoveryValidationError {
            finishRetry(false)
            _ = onRecovery(error.recovery)
            return
        } catch {
            finishRetry(false)
            onFailure(SiteCredentialLoginError.invalidLoginResponse, false, nil, false)
            return
        }

        let useCase = siteCredentialLoginUseCaseFactory(
            credentials.siteURL,
            endpoints,
            endpointUnderVerification == .admin
        )
        useCase.onStageSuccess = { stage in
            if LoginUnexpectedResponseFailure(stage: stage).step == retryStep {
                finishRetry(true)
            }
        }
        useCase.setupHandlers(onLoginSuccess: { [weak self] provenEndpoints in
            guard self?.credentialAttemptID == attemptID else {
                return
            }
            finishRetry(true)
            // Deliberately no `onLoading(false)` here, unlike the failure branch below. The credential
            // transaction succeeding only starts the sign-in: `onSuccess` goes on to run the application
            // password, role eligibility and WooCommerce installation checks, and the form has to stay
            // disabled until one of those navigates away.
            onSuccess(credentials.replacingAuthenticationEndpoints(with: provenEndpoints))
        }, onLoginFailure: { [weak self] error, loginEntryVerified, offersBrowserAlternative in
            guard let self, credentialAttemptID == attemptID else {
                return
            }
            finishRetry(false)
            onLoading(false)
            let normalizedLoginURL = endpoints.loginEntryURL.absoluteString
            let normalizedAdminURL = endpoints.adminBaseURL.absoluteString
            switch error {
            case .unexpectedResponse(let failure) where failure.step == .loginPage &&
                failure.kind == .unexpectedContent && endpointUnderVerification == .login:
                _ = onRecovery(.login(draftURL: normalizedLoginURL, error: .notFound))
                analytics.track(event: .ApplicationPasswordAuthorization.invalidLoginPageDetected())
            case .unexpectedResponse(let failure) where failure.kind == .unexpectedContent && endpointUnderVerification == .admin &&
                loginEntryVerified && failure.step == .dashboardVerification:
                _ = onRecovery(.admin(verifiedLoginURL: normalizedLoginURL, draftURL: normalizedAdminURL, error: .notFound))
            case .unexpectedResponse(let failure):
                // Away from the credentials step, the link is only offered when no address is being verified, matching Android.
                // Offering it leaves the address prompt, which would drop a custom admin address that is still unproven.
                let offersBrowserLink = offersBrowserAlternative &&
                    (failure.step == .credentialsSubmission || endpointUnderVerification == nil)
                onFailure(error, false, loginEntryVerified ? normalizedLoginURL : nil, offersBrowserLink)
                trackSiteCredentialLoginFailure(error)
            case .inaccessibleLoginPage where endpointUnderVerification != .admin:
                let inlineError: SiteCredentialRecoveryError? = endpointUnderVerification == .login ? .notFound : nil
                _ = onRecovery(.login(draftURL: normalizedLoginURL, error: inlineError))
                analytics.track(event: .ApplicationPasswordAuthorization.invalidLoginPageDetected())
            case .invalidLoginResponse where endpointUnderVerification != .admin && loginEntryVerified == false:
                let inlineError: SiteCredentialRecoveryError? = endpointUnderVerification == .login ? .notFound : nil
                _ = onRecovery(.login(draftURL: normalizedLoginURL, error: inlineError))
                analytics.track(event: .ApplicationPasswordAuthorization.invalidLoginPageDetected())
            case .inaccessibleAdminPage where loginEntryVerified:
                let inlineError: SiteCredentialRecoveryError? = endpointUnderVerification == .admin ? .notFound : nil
                _ = onRecovery(.admin(verifiedLoginURL: normalizedLoginURL,
                                  draftURL: normalizedAdminURL,
                                  error: inlineError))
            default:
                let incorrectCredentials = if case .invalidCredentials = error { true } else { false }
                onFailure(error,
                          incorrectCredentials,
                          loginEntryVerified ? normalizedLoginURL : nil,
                          offersBrowserAlternative)
                trackSiteCredentialLoginFailure(error)
            }
        })
        siteCredentialLoginUseCase = useCase
        onLoading(true)
        useCase.handleLogin(username: credentials.username, password: credentials.password)
    }

    @MainActor
    func presentSiteCredentialBrowserAlternative(for siteURL: String, in viewController: UIViewController) {
        presentAppPasswordTutorial(error: SiteCredentialLoginError.inaccessibleLoginPage, for: siteURL, in: viewController)
    }

    /// Presents the failure without ever navigating to the browser flow on its own. The browser alternative
    /// is only ever offered as a button the merchant has to tap: on the credentials form after an unexpected
    /// response, matching Android, or in the alert for other errors.
    ///
    @MainActor
    @discardableResult
    func presentSiteCredentialLoginFailure(error: Error,
                                           offersBrowserAlternative: Bool,
                                           for siteURL: String,
                                           in viewController: UIViewController,
                                           onRetry: @escaping (@escaping (Bool) -> Void) -> Void = { _ in }) -> Bool {
        if case .unexpectedResponse(let failure) = error as? SiteCredentialLoginError {
            unexpectedResponsePresenter.present(failure: failure, flow: .siteCredentials, from: viewController, siteURL: siteURL, onRetry: onRetry)
            return offersBrowserAlternative
        }
        let browserAction: (() -> Void)? = offersBrowserAlternative ? { [weak self, weak viewController] in
            guard let self, let viewController else { return }
            presentAppPasswordTutorial(error: error, for: siteURL, in: viewController)
        } : nil
        presentSiteCredentialLoginErrorAlert(
            message: error.localizedDescription,
            defaultAction: browserAction,
            in: viewController
        )
        return false
    }

    @MainActor
    func cancelSiteCredentialLogin() {
        cancelSiteCredentialLoginAttempt()
        unexpectedResponsePresenter.invalidate()
    }

    @MainActor
    private func cancelSiteCredentialLoginAttempt() {
        postSiteCredentialLoginChecker?.cancel()
        credentialAttemptID = UUID()
        siteCredentialLoginUseCase?.cancel()
        siteCredentialLoginUseCase = nil
    }

    @MainActor
    func handleSiteCredentialLoginFailure(error: Error,
                                          for siteURL: String,
                                          in viewController: UIViewController) {
        let isAppPasswordAuthError = {
            switch error {
            case SiteCredentialLoginError.genericFailure,
                 SiteCredentialLoginError.invalidCredentials,
                 SiteCredentialLoginError.basicAuthenticationRequired:
                return false
            case is SiteCredentialLoginError:
                return true
            default:
                return false
            }
        }()

        // Show the tutorial immediately if it's obvious that the error can be solved by the app password flow.
        if isAppPasswordAuthError {
            presentAppPasswordTutorial(error: error, for: siteURL, in: viewController)
        } else {
            presentAppPasswordAlert(error: error, for: siteURL, in: viewController)
        }
    }

    /// Presents the Login Epilogue, in the specified NavigationController.
    ///
    @MainActor
    func presentLoginEpilogue(in navigationController: UINavigationController,
                              for credentials: AuthenticatorCredentials,
                              source: SignInSource?,
                              onDismiss: @escaping () -> Void) {

        guard let siteURL = credentials.wpcom?.siteURL ?? credentials.wporg?.siteURL else {
            // This should not happen since the resulting credentials should be either `wpcom` or `wporg`
            return DDLogError("⛔️ No site URL found to present Login Epilogue.")
        }

        /// If the user logged in with site credentials,
        /// check if they can use the app and navigates to the home screen.
        if let siteCredentials = credentials.wporg {
            return didAuthenticateUser(to: siteURL,
                                       with: siteCredentials,
                                       in: navigationController)
        }

        let matcher = ULAccountMatcher(storageManager: storageManager)
        matcher.refreshStoredSites()

        if let vc = errorViewController(for: siteURL,
                                        with: matcher,
                                        credentials: credentials,
                                        reportsLoginStep: true,
                                        navigationController: navigationController,
                                        onStorePickerDismiss: onDismiss) {
            loggedOutAppSettings?.setErrorLoginSiteAddress(siteURL)
            navigationController.show(vc, sender: nil)
        } else {
            loggedOutAppSettings?.setErrorLoginSiteAddress(nil)
            let matchedSite = matcher.matchedSite(originalURL: siteURL)
            startStorePicker(with: matchedSite?.siteID, source: source, in: navigationController, onDismiss: onDismiss)
        }
    }

    /// Presents the Signup Epilogue, in the specified NavigationController.
    ///
    @MainActor
    func presentSignupEpilogue(in navigationController: UINavigationController, for credentials: AuthenticatorCredentials, socialUser: SocialUser?) {
        // NO-OP: The current WC version does not support Signup. Let SIWA through.
        guard case .apple = socialUser?.service else {
            return
        }

        // For SIWA, signups are treating like signing in for now.
        // Signup code in Authenticator normally synchronizes the auth credentials but
        // since we're hacking in SIWA, that's never called in the pod. Call here so the
        // person's name and user ID show up on the picker screen.
        //
        // This is effectively a useless screen for them other than telling them to install Jetpack.
        sync(credentials: credentials) { [weak self] in
            self?.startStorePicker(in: navigationController)
        }
    }

    /// Presents the Support Interface
    ///
    /// - Parameters:
    ///     - from: UIViewController instance from which to present the support interface
    ///     - screen: A case from `CustomHelpCenterContent.Screen` enum. This represents authentication related screens from WCiOS.
    ///
    func presentSupport(from sourceViewController: UIViewController, screen: CustomHelpCenterContent.Screen, siteURL: URL?) {
        let customHelpCenterContent = CustomHelpCenterContent(screen: screen,
                                                              flow: AuthenticatorAnalyticsTracker.shared.state.lastFlow)
        Self.performOnMainActor {
            AuthenticationManager.presentHelpAndSupport(from: sourceViewController, customHelpCenterContent: customHelpCenterContent,
                                                        sourceTagOrigin: nil, siteURL: siteURL)
        }
    }

    /// Presents the Support Interface from a given ViewController, with a specified SourceTag.
    ///
    func presentSupport(from sourceViewController: UIViewController, sourceTag: WordPressSupportSourceTag, siteURL: URL?) {
        let sourceTagOrigin = sourceTag.origin
        Self.performOnMainActor {
            AuthenticationManager.presentHelpAndSupport(from: sourceViewController, sourceTagOrigin: sourceTagOrigin, siteURL: siteURL)
        }
    }

    /// Presents the Support Interface from a given ViewController.
    ///
    /// - Parameters:
    ///     - from: ViewController from which to present the support interface from
    ///     - sourceTag: Support source tag of the view controller.
    ///     - lastStep: Last `Step` tracked in `AuthenticatorAnalyticsTracker`
    ///     - lastFlow: Last `Flow` tracked in `AuthenticatorAnalyticsTracker`
    ///
    @MainActor
    func presentSupport(from sourceViewController: UIViewController,
                        sourceTag: WordPressSupportSourceTag,
                        lastStep: AuthenticatorAnalyticsTracker.Step,
                        lastFlow: AuthenticatorAnalyticsTracker.Flow,
                        siteURL: String?) {
        let parsedURL: URL? = {
            // swiftlint:disable:next control_statement
            guard let siteURL, let url = URL(string: siteURL),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  url.host != nil else {
                return nil
            }
            return url
        }()
        guard let customHelpCenterContent = CustomHelpCenterContent(step: lastStep, flow: lastFlow) else {
            Self.presentHelpAndSupport(from: sourceViewController, sourceTagOrigin: sourceTag.origin, siteURL: parsedURL)
            return
        }

        Self.presentHelpAndSupport(from: sourceViewController, customHelpCenterContent: customHelpCenterContent,
                                   sourceTagOrigin: sourceTag.origin, siteURL: parsedURL)
    }

    /// Presents the Support new request, from a given ViewController, with a specified SourceTag.
    ///
    @MainActor
    func presentSupportRequest(from sourceViewController: UIViewController, sourceTag: WordPressSupportSourceTag) {
        let sourceTagOrigin = sourceTag.origin
        Task { @MainActor in
            let supportForm = SupportFormHostingController(viewModel: .init(sourceTag: sourceTagOrigin,
                                                                            mobileStatusReportProvider: MobileStatusReportProvider()))
            supportForm.show(from: sourceViewController)
        }
    }

    /// Indicates if the Login Epilogue should be presented.
    ///
    func shouldPresentLoginEpilogue(isJetpackLogin: Bool) -> Bool {
        return true
    }

    /// Indicates if the Signup Epilogue should be displayed.
    /// Note: As of now, this is a NO-OP, we're not supporting any signup flows.
    ///
    func shouldPresentSignupEpilogue() -> Bool {
        false
    }

    /// Synchronizes the specified WordPress Account.
    ///
    @MainActor
    func sync(credentials: AuthenticatorCredentials, onCompletion: @escaping () -> Void) {
        if let wporg = credentials.wporg {
            stores.authenticate(
                credentials: .wporg(username: wporg.username, password: wporg.password, siteAddress: wporg.siteURL),
                cookieNonceAuthenticationEndpoints: wporg.authenticationEndpoints
            )
            return onCompletion()
        }

        guard let wpcom = credentials.wpcom else {
            fatalError("No valid credentials found!")
        }

        // If Apple ID is previously set, saves it to Keychain now that authentication is complete.
        if let appleUserID {
            keychain.wooAppleID = appleUserID
        }
        appleUserID = nil

        ServiceLocator.stores.authenticate(credentials: .init(authToken: wpcom.authToken))
        let action = AccountAction.synchronizeAccount { result in
            switch result {
            case .success(let account):
                let credentials = Credentials.wpcom(username: account.username, authToken: wpcom.authToken, siteAddress: wpcom.siteURL)
                ServiceLocator.stores
                    .authenticate(credentials: credentials)
                    .synchronizeEntities(onCompletion: onCompletion)
            case .failure:
                ServiceLocator.stores.synchronizeEntities(onCompletion: onCompletion)
            }
        }
        ServiceLocator.stores.dispatch(action)
    }

    @MainActor
    func handleSiteInfoFailure(siteURL: String, error: Error, completion: @escaping (Bool) -> Void) {
        DDLogError("⚠️ Site info check failed for \(siteURL): \(error.localizedDescription)")

        let resolver = WordPressAPIDiscovery()
        Task { @MainActor in
            let resolvedRoot = await resolver.resolveRESTAPIRootURL(for: siteURL)
            let hasRESTAPI = resolvedRoot != nil

            DDLogInfo("🔍 API root resolution for \(siteURL): REST API \(hasRESTAPI ? "found" : "not found")")
            completion(hasRESTAPI)
        }
    }

    /// Tracks a given Analytics Event.
    ///
    func track(event: WPAnalyticsStat) {
        guard let wooEvent = WooAnalyticsStat.valueOf(stat: event) else {
            DDLogWarn("⚠️ Could not convert WPAnalyticsStat with value: \(event.rawValue)")
            return
        }
        analytics.track(wooEvent)
    }

    /// Tracks a given Analytics Event, with the specified properties.
    ///
    func track(event: WPAnalyticsStat, properties: [AnyHashable: Any]) {
        guard let wooEvent = WooAnalyticsStat.valueOf(stat: event) else {
            DDLogWarn("⚠️ Could not convert WPAnalyticsStat with value: \(event.rawValue)")
            return
        }
        analytics.track(wooEvent, withProperties: properties)
    }

    /// Tracks a given Analytics Event, with the specified error.
    ///
    func track(event: WPAnalyticsStat, error: Error) {
        guard let wooEvent = WooAnalyticsStat.valueOf(stat: event) else {
            DDLogWarn("⚠️ Could not convert WPAnalyticsStat with value: \(event.rawValue)")
            return
        }
        analytics.track(wooEvent, withError: error)
    }

    @MainActor
    func showSiteCreationGuide(in navigationController: UINavigationController) {
        analytics.track(event: .StoreCreation.loginPrologueStartingANewStoreTapped())

        guard let url = try? AuthenticationConstants.hostingURL.asURL() else {
            return
        }
        let webView = SFSafariViewController(url: url)
        navigationController.present(webView, animated: true)
    }
}

// MARK: - Application password
extension AuthenticationManager {
    func makeApplicationPasswordUseCase(for credentials: WordPressOrgCredentials) throws -> ApplicationPasswordUseCase {
        if let siteURL = URL(string: credentials.siteURL) {
            runtimeCookieJar.removeCookies(forHostOf: siteURL)
        }
        return try applicationPasswordUseCaseFactory.makeForWordPressOrg(
            username: credentials.username,
            password: credentials.password,
            siteAddress: credentials.siteURL,
            authenticationEndpoints: credentials.authenticationEndpoints,
            detectUnexpectedResponses: true
        )
    }

    static func credentials(for applicationPassword: ApplicationPassword, siteURL: String) -> Credentials {
        .applicationPassword(
            username: applicationPassword.wpOrgUsername,
            password: applicationPassword.password.secretValue,
            siteAddress: siteURL
        )
    }
}

/// Signals that a candidate endpoint was rejected locally, before any request was made.
///
private struct SiteCredentialRecoveryValidationError: Error {
    let recovery: SiteCredentialRecovery
}

// MARK: - Private helpers
private extension AuthenticationManager {

    /// Builds normalized, same-site endpoints from the addresses the merchant supplied so far.
    ///
    /// Throws `SiteCredentialRecoveryValidationError` when a supplied address cannot be used, so the caller
    /// can ask for it again instead of starting a doomed login.
    ///
    func siteCredentialRecoveryEndpoints(siteURL: String,
                                         loginURL: String?,
                                         adminURL: String?) throws -> CookieNonceAuthenticationEndpoints {
        guard let canonicalURL = URL(string: siteURL) else {
            throw SiteCredentialLoginError.invalidLoginResponse
        }
        var endpoints = try CookieNonceAuthenticationEndpoints(siteURL: canonicalURL)
        if let loginURL {
            guard let url = URL(string: loginURL), url.scheme != nil, url.host != nil else {
                throw recoveryValidation(.login, .invalidURL, loginURL, endpoints)
            }
            do {
                endpoints = try CookieNonceAuthenticationEndpoints(siteURL: endpoints.siteURL, loginEntryURL: url)
            } catch let error as CookieNonceAuthenticationEndpoints.ValidationError {
                throw recoveryValidation(.login, recoveryError(error), loginURL, endpoints)
            }
        }
        if let adminURL {
            guard let url = URL(string: adminURL), url.scheme != nil, url.host != nil else {
                throw recoveryValidation(.admin, .invalidURL, adminURL, endpoints)
            }
            do {
                endpoints = try CookieNonceAuthenticationEndpoints(
                    siteURL: endpoints.siteURL,
                    loginEntryURL: endpoints.loginEntryURL,
                    adminBaseURL: url
                )
            } catch let error as CookieNonceAuthenticationEndpoints.ValidationError {
                throw recoveryValidation(.admin, recoveryError(error), adminURL, endpoints)
            }
        }
        return endpoints
    }

    func recoveryError(_ error: CookieNonceAuthenticationEndpoints.ValidationError) -> SiteCredentialRecoveryError {
        switch error {
        case .invalidURL, .unsupportedScheme, .missingHost:
            .invalidURL
        case .userInfoNotAllowed, .queryNotAllowed, .originMismatch, .insecureDowngrade:
            .differentSite
        }
    }

    func recoveryValidation(_ endpoint: SiteCredentialRecoveryEndpoint,
                            _ error: SiteCredentialRecoveryError,
                            _ draftURL: String,
                            _ endpoints: CookieNonceAuthenticationEndpoints) -> SiteCredentialRecoveryValidationError {
        let recovery: SiteCredentialRecovery = switch endpoint {
        case .login: .login(draftURL: draftURL, error: error)
        case .admin: .admin(verifiedLoginURL: endpoints.loginEntryURL.absoluteString, draftURL: draftURL, error: error)
        }
        return SiteCredentialRecoveryValidationError(recovery: recovery)
    }

    func trackSiteCredentialLoginFailure(_ error: SiteCredentialLoginError) {
        let challengeType: String? = if case .basicAuthenticationRequired = error {
            "basic_auth"
        } else {
            nil
        }
        analytics.track(event: .Login.siteCredentialFailed(step: .authentication,
                                                           error: error.underlyingError,
                                                           challengeType: challengeType))
    }

    func getAvailableStores() async -> [Site] {
        let storePickerViewModel = StorePickerViewModel(configuration: .switchingStores,
                                                        stores: stores,
                                                        storageManager: storageManager)
        await storePickerViewModel.refreshSites(currentlySelectedSiteID: nil)

        guard case let .available(sites) = storePickerViewModel.state, sites.isNotEmpty else {
            return []
        }

        return sites
    }

    /// Presents an error if the user tries to log in to a site without Jetpack.
    ///
    @MainActor
    func presentJetpackError(for siteURL: String,
                             with credentials: AuthenticatorCredentials,
                             in navigationController: UINavigationController,
                             onDismiss: @escaping () -> Void) {
        let viewModel = JetpackErrorViewModel(siteURL: siteURL,
                                              siteCredentials: credentials.wporg,
                                              onJetpackSetupCompletion: { [weak self] authorizedEmailAddress in
            guard let self else { return }
            // Resets the referenced site since the setup completed now.
            self.currentSelfHostedSite = nil
            guard credentials.wpcom != nil else {
                return WordPressAuthenticator.showLoginForJustWPCom(
                    from: navigationController,
                    jetpackLogin: true,
                    connectedEmail: authorizedEmailAddress,
                    siteURL: siteURL
                )
            }
            // Tries re-syncing to get an updated store list,
            // then attempts to present epilogue again.
            ServiceLocator.stores.synchronizeEntities { [weak self] in
                self?.presentLoginEpilogue(in: navigationController, for: credentials, source: nil, onDismiss: onDismiss)
            }
        })
        let installJetpackUI = ULErrorViewController(viewModel: viewModel)
        navigationController.show(installJetpackUI, sender: nil)
    }

    @MainActor
    func startStorePicker(with siteID: Int64? = nil,
                          source: SignInSource? = nil,
                          in navigationController: UINavigationController,
                          onDismiss: @escaping () -> Void = {}) {
        // Reaching the store picker means a sign-in completed and the login surface
        // (including any QR-login flow) is being replaced — release the QR-login
        // coordinator here. This is the "or replaced on a successful sign-in" half
        // promised in `QRLoginCoordinator.handleEnterSiteURL`: the site-address
        // fallback never calls `finish()`. `startStorePicker` is the single chokepoint
        // every successful sign-in funnels through (wp.com & wp-org epilogues,
        // application-password recovery, QR success), so clearing here covers them all.
        // Without it, the stale coordinator (this is a process-lifetime singleton)
        // makes the prologue "Log in" CTA a silent no-op after a later logout
        // (`authenticationUI()` returns early while `qrLoginCoordinator != nil`) and
        // poisons later `woocommerce://qr-login` deep links.
        qrLoginCoordinator = nil

        // Every route here has finished signing in, so the steps that follow belong to the
        // epilogue. `errorViewController` sets this too, but it is skipped on the signup
        // epilogue, which would otherwise leave the social-login flow in place.
        AuthenticatorAnalyticsTracker.shared.set(flow: .epilogue)

        // Start the store picker
        let config = StorePickerConfiguration.login
        storePickerCoordinator = StorePickerCoordinator(navigationController,
                                                        config: config,
                                                        switchStoreUseCase: switchStoreUseCase)
        storePickerCoordinator?.onDismiss = onDismiss
        if let siteID {
            storePickerCoordinator?.didSelectStore(with: siteID, onCompletion: onDismiss)
        } else {
            storePickerCoordinator?.start()
        }
    }

    /// The error screen to be displayed when the user tries to enter a site
    /// whose Jetpack is not associated with their account.
    /// - Parameters:
    ///     - siteURL: URL for the site to log in to.
    ///     - siteCredentials: WP.org credentials used to log in to the site if available.
    ///     - matcher: the matcher used to check for matching sites.
    ///     - navigationController: the controller that will present the view.
    ///
    @MainActor
    func accountMismatchUI(for siteURL: String,
                           siteCredentials: WordPressOrgCredentials?,
                           with matcher: ULAccountMatcher,
                           reportsLoginStep: Bool = false,
                           in navigationController: UINavigationController) -> UIViewController {
        let viewModel = WrongAccountErrorViewModel(siteURL: siteURL,
                                                   showsConnectedStores: matcher.hasConnectedStores,
                                                   siteCredentials: siteCredentials,
                                                   reportsLoginStep: reportsLoginStep,
                                                   onJetpackSetupCompletion: { email, xmlrpc in
            WordPressAuthenticator.showVerifyEmailForWPCom(
                from: navigationController,
                xmlrpc: xmlrpc,
                connectedEmail: email,
                siteURL: siteURL
            )
        })
        let mismatchAccountUI = ULAccountMismatchViewController(viewModel: viewModel)
        return mismatchAccountUI
    }

    /// The error screen to be displayed when the user tries to enter a site without WooCommerce.
    ///
    @MainActor
    func noWooUI(for site: Site,
                 reportsLoginStep: Bool = false,
                 with matcher: ULAccountMatcher = .init(),
                 navigationController: UINavigationController,
                 onStorePickerDismiss: @escaping () -> Void) -> UIViewController {
        let viewModel = NoWooErrorViewModel(
            site: site,
            showsConnectedStores: matcher.hasConnectedStores,
            reportsLoginStep: reportsLoginStep,
            onSetupCompletion: { [weak self] siteID in
                guard let self else { return }
                self.startStorePicker(with: siteID, in: navigationController, onDismiss: onStorePickerDismiss)
        })
        let noWooUI = ULErrorViewController(viewModel: viewModel)
        return noWooUI
    }

    /// The error screen to be displayed when the user tries to enter a site without WordPress.
    ///
    @MainActor
    var noWPUI: UIViewController {
        let viewModel = NotWPErrorViewModel()
        return ULErrorViewController(viewModel: viewModel)
    }

    /// Web view to authorize application password for a given site.
    ///
    @MainActor
    func applicationPasswordWebView(for siteURL: String, previousVC: UIViewController?) -> UIViewController {
        let viewModel = ApplicationPasswordAuthorizationViewModel(siteURL: siteURL)
        let controller = ApplicationPasswordAuthorizationWebViewController(viewModel: viewModel,
                                                                           previousViewController: previousVC,
                                                                           onCancel: { [weak self] in self?.postSiteCredentialLoginChecker?.cancel() },
                                                                           onSuccess: { [weak self] applicationPassword, navigationController in
            guard let navigationController else {
                DDLogInfo("⚠️ No navigation controller found")
                return
            }
            guard let self else {
                return
            }
            didAuthorizeApplicationPassword(applicationPassword, for: siteURL, in: navigationController, previousViewController: previousVC)
        })
        return controller
    }

    @MainActor
    func didAuthorizeApplicationPassword(_ applicationPassword: ApplicationPassword,
                                         for siteURL: String,
                                         in navigationController: UINavigationController,
                                         previousViewController: UIViewController? = nil) {
        let credentials = Self.credentials(for: applicationPassword, siteURL: siteURL)
        let useCase = OneTimeApplicationPasswordUseCase(applicationPassword: applicationPassword, siteAddress: siteURL)
        /// IMPORTANT: authenticate after creating the use case above to make sure that
        /// the application password is saved into keychain.
        stores.authenticate(credentials: credentials)
        checkSiteCredentialLogin(to: siteURL, with: useCase, loginFlow: .appPassword, in: navigationController,
                                 previousViewController: previousViewController)
    }

    /// The error screen to be displayed when Jetpack setup for a site is required.
    /// This is the entry point to the native Jetpack setup flow.
    ///
    @MainActor
    func jetpackSetupUI(for siteURL: String,
                        connectionMissingOnly: Bool,
                        reportsLoginStep: Bool = false,
                        in navigationController: UINavigationController) -> UIViewController {
        let viewModel = JetpackSetupRequiredViewModel(siteURL: siteURL,
                                                      connectionOnly: connectionMissingOnly,
                                                      reportsLoginStep: reportsLoginStep)
        let jetpackSetupUI = ULErrorViewController(viewModel: viewModel)
        return jetpackSetupUI
    }

    /// Appropriate error to display for a site when entered from the site discovery flow.
    /// More about this flow: pe5sF9-mz-p2
    ///
    @MainActor
    func errorUI(for site: WordPressComSiteInfo, in navigationController: UINavigationController) -> UIViewController {
        guard site.isWP else {
            return noWPUI
        }

        let matcher = ULAccountMatcher(storageManager: storageManager)
        matcher.refreshStoredSites()

        guard !site.isWPCom && !site.isCommerceGarden else {
            // The site doesn't belong to the current account since it was not included in the site picker.
            return accountMismatchUI(for: site.url,
                                     siteCredentials: nil,
                                     with: matcher,
                                     reportsLoginStep: isSiteDiscoveryFromLogin,
                                     in: navigationController)
        }

        // Shows the native Jetpack flow during the site discovery flow.
        return jetpackSetupUI(for: site.url,
                              connectionMissingOnly: site.hasJetpack && site.isJetpackActive,
                              reportsLoginStep: isSiteDiscoveryFromLogin,
                              in: navigationController)
    }
}

extension AuthenticationManager {
    /// Records whether the store picker about to present site discovery belongs to the login
    /// epilogue. Site discovery is also reachable from an in-app store switch, which is not one.
    func noteSiteDiscoveryOrigin(isFromLogin: Bool) {
        isSiteDiscoveryFromLogin = isFromLogin
    }

    /// Checks if the authenticated user is eligible to use the app and navigates to the home screen.
    /// Internal so tests can verify that the authentication callback forwards its validated endpoint context.
    ///
    @MainActor
    func didAuthenticateUser(to siteURL: String,
                             with siteCredentials: WordPressOrgCredentials,
                             in navigationController: UINavigationController) {
        let useCase: ApplicationPasswordUseCase
        do {
            useCase = try makeApplicationPasswordUseCase(for: siteCredentials)
        } catch {
            // Authenticated credentials without a constructible canonical site cannot safely enter the eligibility flow.
            // Nothing further along clears the sign-in loading state, so plainly returning would strand the merchant on a
            // credential form whose fields, submit button and back button all stay disabled. Report the broken invariant
            // and restart login, which is the same escape the post-login eligibility alerts already offer.
            ServiceLocator.crashLogging.logError(error,
                                                 userInfo: ["site_url": siteURL],
                                                 level: .error)
            stores.deauthenticate()
            navigationController.popToRootViewController(animated: true)
            return
        }
        let credentials = Credentials.wporg(
            username: siteCredentials.username,
            password: siteCredentials.password,
            siteAddress: siteCredentials.siteURL
        )
        let endpointPersistence = siteCredentials.authenticationEndpoints.flatMap {
            SiteCredentialAuthenticationEndpointPersistence(credentials: credentials, endpoints: $0)
        }
        checkSiteCredentialLogin(
            to: siteURL,
            with: useCase,
            loginFlow: .siteCredentials,
            in: navigationController,
            authenticationEndpointPersistence: endpointPersistence,
            previousViewController: navigationController.topViewController
        )
    }
}

private extension AuthenticationManager {
    @MainActor
    func checkSiteCredentialLogin(to siteURL: String,
                                  with useCase: ApplicationPasswordUseCase,
                                  loginFlow: LoginUnexpectedResponseFailure.LoginFlow,
                                  in navigationController: UINavigationController,
                                  authenticationEndpointPersistence: SiteCredentialAuthenticationEndpointPersistence? = nil,
                                  previousViewController: UIViewController? = nil) {
        postSiteCredentialLoginChecker?.cancel()
        let checker = PostSiteCredentialLoginChecker(applicationPasswordUseCase: useCase,
                                                     loginFlow: loginFlow,
                                                     stores: stores,
                                                     analytics: analytics,
                                                     authenticationEndpointPersistence: authenticationEndpointPersistence,
                                                     previousViewController: previousViewController)
        checker.checkEligibility(for: siteURL, from: navigationController) { [weak self] in
            guard let self else { return }
            // Tracking `signedIn` after the user logged in using site creds & application password is created
            // to ensure that we are measuring only the users who can actually start using the app
            WordPressAuthenticator.track(.signedIn)

            // navigates to home screen immediately with a placeholder store ID
            self.startStorePicker(with: WooConstants.placeholderStoreID, in: navigationController)
        }
        self.postSiteCredentialLoginChecker = checker
    }

    /// Presents Application Passwords tutorial before redirecting user to the site login using a web view.
    ///
    @MainActor
    private func presentAppPasswordTutorial(error: Error, for siteURL: String, in viewController: UIViewController) {
        let tutorialVC = ApplicationPasswordTutorialViewController(error: error)
        tutorialVC.continueButtonTapped = { [weak self] in
            self?.presentApplicationPasswordWebView(for: siteURL, in: viewController)
            self?.analytics.track(event: .ApplicationPasswordAuthorization.explanationContinueButtonTapped())
        }
        tutorialVC.contactSupportButtonTapped = { [weak self] in
            Task { @MainActor in
                let supportController = SupportFormHostingController(
                    viewModel: .init(sourceTag: WordPressSupportSourceTag.loginUsernamePassword.origin,
                                     mobileStatusReportProvider: MobileStatusReportProvider())
                )
                supportController.show(from: viewController)
                self?.analytics.track(event: .ApplicationPasswordAuthorization.explanationContactSupportTapped())
            }
        }
        viewController.show(tutorialVC, sender: viewController)
    }

    /// Presents login error alert before redirecting user to the site login using a web view.
    ///
    @MainActor
    private func presentAppPasswordAlert(error: Error, for siteURL: String, in viewController: UIViewController) {
        let shouldEnableWebFlow: Bool = {
            /// Since our detection of invalid credentials error might be inaccurate,
            /// adding the fallback to web flow would unblock users from login.
            if let siteCredentialError = error as? SiteCredentialLoginError,
               case .invalidCredentials = siteCredentialError {
                return true
            }
            return false
        }()
        let defaultAction = shouldEnableWebFlow ? { [weak self] in
            guard let self else { return }
            presentApplicationPasswordWebView(for: siteURL, in: viewController)
        } : nil
        presentSiteCredentialLoginErrorAlert(
            message: (error as NSError).localizedDescription,
            defaultAction: defaultAction,
            in: viewController
        )
    }

    /// Presents the site credential failure using the authenticator's centered, dimmed alert treatment.
    ///
    /// Without the custom presentation configuration, UIKit presents the alert as a page sheet on iOS 26.
    @MainActor
    private func presentSiteCredentialLoginErrorAlert(message: String,
                                                      defaultAction: (() -> Void)?,
                                                      in viewController: UIViewController,
                                                      completion: (() -> Void)? = nil) {
        let alert = FancyAlertViewController.makeSiteCredentialLoginErrorAlert(
            message: message,
            defaultAction: defaultAction
        )
        if let transitioningDelegate = viewController as? UIViewControllerTransitioningDelegate {
            alert.modalPresentationStyle = .custom
            alert.transitioningDelegate = transitioningDelegate
        }
        viewController.present(alert, animated: true, completion: completion)
    }

    /// Presents app password site login using a web view.
    ///
    @MainActor
    private func presentApplicationPasswordWebView(for siteURL: String, in viewController: UIViewController) {
        let webViewController = applicationPasswordWebView(for: siteURL, previousVC: viewController)
        viewController.navigationController?.pushViewController(webViewController, animated: true)
    }
}

// MARK: - ViewModel Factory
extension AuthenticationManager {
    /// This is only exposed for testing.
    func viewModel(_ error: Error) -> ULErrorViewModel? {
        let wooAuthError = AuthenticationError.make(with: error)

        switch wooAuthError {
        case .emailDoesNotMatchWPAccount, .invalidEmailFromWPComLogin, .invalidEmailFromSiteAddressLogin:
            return NotWPAccountViewModel()
        case .notWPSite,
             .notValidAddress:
            return NotWPErrorViewModel()
        case .noSecureConnection:
            return NoSecureConnectionErrorViewModel()
        case .unknown, .invalidPasswordFromWPComLogin, .invalidPasswordFromSiteAddressWPComLogin:
            return nil
        }
    }
}

// MARK: - Error handling
private extension AuthenticationManager {

    /// Maps error codes emitted by WPAuthenticator to a domain error object
    enum AuthenticationError: Int, Error {
        case emailDoesNotMatchWPAccount
        case invalidEmailFromSiteAddressLogin
        case invalidEmailFromWPComLogin
        case invalidPasswordFromSiteAddressWPComLogin
        case invalidPasswordFromWPComLogin
        case notWPSite
        case notValidAddress
        case noSecureConnection
        case unknown

        static func make(with error: Error) -> AuthenticationError {
            if let error = error as? SignInError {
                switch error {
                case .invalidWPComEmail(let source):
                    switch source {
                    case .wpCom, .custom:
                        return .invalidEmailFromWPComLogin
                    case .wpComSiteAddress:
                        return .invalidEmailFromSiteAddressLogin
                    }
                case .invalidWPComPassword(let source):
                    switch source {
                    case .wpCom, .custom:
                        return .invalidPasswordFromWPComLogin
                    case .wpComSiteAddress:
                        return .invalidPasswordFromSiteAddressWPComLogin
                    }
                }
            }

            let error = error as NSError

            switch error.code {
            case NSURLErrorCannotFindHost,
                 NSURLErrorCannotConnectToHost:
                // The site cannot be found. This can mean that the domain is invalid.
                return .notValidAddress
            case NSURLErrorSecureConnectionFailed:
                // The site does not have a valid SSL. It could be that it is only HTTP.
                return .noSecureConnection
            default:
                let restAPIErrorCode = error.userInfo["WordPressComRestApiErrorCodeKey"] as? String
                if restAPIErrorCode == "unknown_user" {
                    return .emailDoesNotMatchWPAccount
                }
                return .unknown
            }
        }
    }

    func updateUserDefaultsIfSuspendedSiteError(_ error: Error) {
        if let serviceError = error as? WordPressComBlogServiceError,
           serviceError == .wpcomSiteSuspended {
            analytics.track(event: .WPCOMSiteSuspended.siteSuspended(event: .login))
            userDefaults.setWPCOMSiteSuspended(true)
        }
    }

    func isSupportedError(_ error: Error) -> Bool {
        let wooAuthError = AuthenticationError.make(with: error)
        return wooAuthError != .unknown
    }
}


// MARK: - User defaults helpers
//
extension UserDefaults {
    func setWPCOMSiteSuspended(_ suspended: Bool) {
        self[.wpcomSiteSuspended] = suspended
    }

    @objc dynamic var wpcomSiteSuspended: Bool {
        bool(forKey: Key.wpcomSiteSuspended.rawValue)
    }
}

// MARK: - Help and support helpers
private extension AuthenticationManager {

    /// The `presentSupport` overloads that `Authentication` declares are nonisolated because some of their
    /// callers are, and those callers run on the main thread. Run there synchronously, as before, and hop otherwise.
    static func performOnMainActor(_ operation: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                operation()
            }
        } else {
            Task { @MainActor in
                operation()
            }
        }
    }

    @MainActor
    static func presentHelpAndSupport(from sourceViewController: UIViewController,
                                      customHelpCenterContent: CustomHelpCenterContent? = nil,
                                      sourceTagOrigin: String?,
                                      siteURL: URL?) {
        let identifier = HelpAndSupportViewController.classNameWithoutNamespaces
        let supportViewController = UIStoryboard.settings.instantiateViewController(identifier: identifier,
                                                                                     creator: { coder -> HelpAndSupportViewController? in
            if let customHelpCenterContent {
                return HelpAndSupportViewController(customHelpCenterContent: customHelpCenterContent,
                                                    sourceTag: sourceTagOrigin,
                                                    loginSiteURL: siteURL,
                                                    coder: coder)
            }
            return HelpAndSupportViewController(sourceTag: sourceTagOrigin,
                                                loginSiteURL: siteURL,
                                                coder: coder)
        })
        supportViewController.displaysDismissAction = true

        let navController = WooNavigationController(rootViewController: supportViewController)
        navController.modalPresentationStyle = .formSheet

        sourceViewController.present(navController, animated: true, completion: nil)
    }
}
