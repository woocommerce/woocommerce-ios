import AuthenticationServices
import UIKit
import WordPressShared
import WordPressUI

// MARK: - WordPressAuthenticator: Public API to deal with WordPress.com and WordPress.org authentication.
//
@objc public class WordPressAuthenticator: NSObject {

    /// (Private) Shared Instance.
    ///
    private static var privateInstance: WordPressAuthenticator?

    /// Observer for AppleID Credential State
    ///
    private var appleIDCredentialObserver: NSObjectProtocol?

    /// Optional sign in source that could be from the login prologue or the host app to track the entry point
    /// for customizations in the epilogue handling.
    var signInSource: SignInSource?

    /// Shared Instance.
    ///
    @objc public static var shared: WordPressAuthenticator {
        guard let privateInstance else {
            fatalError("WordPressAuthenticator wasn't initialized")
        }

        return privateInstance
    }

    /// Authenticator's Delegate.
    ///
    public weak var delegate: WordPressAuthenticatorDelegate?

    /// Authenticator's Configuration.
    ///
    public let configuration: WordPressAuthenticatorConfiguration

    /// Authenticator's Styles.
    ///
    public let style: WordPressAuthenticatorStyle

    /// Authenticator's Styles for unified flows.
    ///
    public let unifiedStyle: WordPressAuthenticatorUnifiedStyle?

    /// Authenticator's Display Images.
    ///
    public let displayImages: WordPressAuthenticatorDisplayImages

    /// Authenticator's Display Texts.
    ///
    public let displayStrings: WordPressAuthenticatorDisplayStrings

    /// Notification to be posted whenever the signing flow completes.
    ///
    @objc public static let WPSigninDidFinishNotification = "WPSigninDidFinishNotification"

    /// The host name that identifies magic link URLs
    ///
    private static let magicLinkUrlHostname = "magic-login"

    // MARK: - Initialization

    /// Designated Initializer
    ///
    init(configuration: WordPressAuthenticatorConfiguration,
                 style: WordPressAuthenticatorStyle,
                 unifiedStyle: WordPressAuthenticatorUnifiedStyle?,
                 displayImages: WordPressAuthenticatorDisplayImages,
                 displayStrings: WordPressAuthenticatorDisplayStrings) {
        self.configuration = configuration
        self.style = style
        self.unifiedStyle = unifiedStyle
        self.displayImages = displayImages
        self.displayStrings = displayStrings
    }

    /// Initializes the WordPressAuthenticator with the specified Configuration.
    ///
    public static func initialize(configuration: WordPressAuthenticatorConfiguration,
                                  style: WordPressAuthenticatorStyle,
                                  unifiedStyle: WordPressAuthenticatorUnifiedStyle?,
                                  displayImages: WordPressAuthenticatorDisplayImages = .defaultImages,
                                  displayStrings: WordPressAuthenticatorDisplayStrings = .defaultStrings) {
        guard privateInstance == nil else {
            if isRunningTests() == false { // avoid crashing in tests
                assertionFailure("Attempting to initialize WordPressAuthenticator more than once - this would cause the delegate to be reset. Aborting... 🙅⛔️")
            }
            return
        }
        privateInstance = WordPressAuthenticator(configuration: configuration,
                                                 style: style,
                                                 unifiedStyle: unifiedStyle,
                                                 displayImages: displayImages,
                                                 displayStrings: displayStrings)
    }

    // MARK: - Public Methods

    /// Indicates if the received URL is a WordPress.com Authentication Callback.
    ///
    @objc public func isWordPressAuthUrl(_ url: URL) -> Bool {
        let expectedPrefix = configuration.wpcomScheme + "://" + Self.magicLinkUrlHostname
        return url.absoluteString.hasPrefix(expectedPrefix)
    }

    /// Attempts to process the specified URL as a WordPress Authentication Link. Returns *true* on success.
    ///
    @objc public func handleWordPressAuthUrl(_ url: URL, rootViewController: UIViewController, restoresSiteAddress: Bool, automatedTesting: Bool = false) -> Bool {
        return WordPressAuthenticator.openAuthenticationURL(url, fromRootViewController: rootViewController, restoresSiteAddress: restoresSiteAddress, automatedTesting: automatedTesting)
    }

    // MARK: - Helpers for presenting the login flow

    /// Returns the view controller for the login flow.
    /// The caller is responsible for tracking `.openedLogin` event when displaying the view controller as in `showLogin`.
    ///
    /// - Parameters:
    ///   - showCancel: Whether a cancel CTA is shown on the login prologue screen.
    ///   - restrictToWPCom: Whether only WordPress.com login is enabled.
    ///   - onLoginButtonTapped: Called when the login button on the prologue screen is tapped.
    /// - Returns: The root view controller for the login flow.
    public class func loginUI(showCancel: Bool = false, restrictToWPCom: Bool = false, onLoginButtonTapped: (() -> Void)? = nil) -> UIViewController? {
        let storyboard = Storyboard.login.instance
        guard let controller = storyboard.instantiateInitialViewController() else {
            assertionFailure("Cannot instantiate initial login controller from Login.storyboard")
            return nil
        }

        if let loginNavController = controller as? LoginNavigationController, let loginPrologueViewController = loginNavController.viewControllers.first as? LoginPrologueViewController {
            loginPrologueViewController.showCancel = showCancel
        }

        controller.modalPresentationStyle = .fullScreen
        return controller
    }

    /// WooCommerce addition — a `loginUI` variant whose primary-CTA callback can take over navigation.
    ///
    /// Returning `true` from `onPrimaryLoginCTA` tells the prologue the host app handled navigation,
    /// so it skips its default login action (used to route into the QR-login flow). Returning `false`
    /// lets the default login navigation proceed.
    ///
    /// - Parameters:
    ///   - showCancel: Whether a cancel CTA is shown on the login prologue screen.
    ///   - restrictToWPCom: Whether only WordPress.com login is enabled.
    ///   - onPrimaryLoginCTA: Called when the primary login CTA on the prologue is tapped.
    /// - Returns: The root view controller for the login flow.
    public class func loginUI(showCancel: Bool = false,
                              restrictToWPCom: Bool = false,
                              onPrimaryLoginCTA: @escaping @MainActor () async -> Bool) -> UIViewController? {
        let storyboard = Storyboard.login.instance
        guard let controller = storyboard.instantiateInitialViewController() else {
            assertionFailure("Cannot instantiate initial login controller from Login.storyboard")
            return nil
        }

        if let loginNavController = controller as? LoginNavigationController,
           let loginPrologueViewController = loginNavController.viewControllers.first as? LoginPrologueViewController {
            loginPrologueViewController.showCancel = showCancel
            loginPrologueViewController.onPrimaryLoginCTA = onPrimaryLoginCTA
        }

        controller.modalPresentationStyle = .fullScreen
        return controller
    }

    /// Used to present the new wpcom-only login flow from the app delegate
    @objc public class func showLoginForJustWPCom(from presenter: UIViewController, jetpackLogin: Bool = false, connectedEmail: String? = nil, siteURL: String? = nil) {
        defer {
            trackOpenedLogin()
        }
        guard WordPressAuthenticator.shared.configuration.enableUnifiedAuth else {
            showEmailLogin(from: presenter, jetpackLogin: jetpackLogin, connectedEmail: connectedEmail, siteURL: siteURL)
            return
        }

        showGetStarted(from: presenter, jetpackLogin: jetpackLogin, connectedEmail: connectedEmail, siteURL: siteURL)
    }

    /// Used to present the Verify Email flow from the app delegate.
    ///
    /// - Parameters:
    ///     - presenter: The view controller that presents the Verify Email view.
    ///     - xmlrpc: The URL to reach the XMLRPC file of the site to log in to.
    ///     - connectedEmail: The email address used to authorized Jetpack connection with the site.
    ///     - siteURL: The URL of the site to log in to.
    ///
    @objc public class func showVerifyEmailForWPCom(from presenter: UIViewController, xmlrpc: String, connectedEmail: String, siteURL: String) {
        let loginFields = LoginFields()
        loginFields.meta.xmlrpcURL = NSURL(string: xmlrpc)
        loginFields.username = connectedEmail
        loginFields.siteAddress = siteURL

        guard let vc = VerifyEmailViewController.instantiate(from: .verifyEmail) else {
            WPAuthenticatorLogError("Failed to navigate to VerifyEmailViewController")
            return
        }

        vc.loginFields = loginFields
        let navController = LoginNavigationController(rootViewController: vc)
        navController.modalPresentationStyle = .fullScreen
        presenter.present(navController, animated: true, completion: nil)
    }

    /// Used to present the site credential login flow directly from the delegate.
    ///
    /// - Parameters:
    ///     - presenter: The view controller that presents the site credential login flow.
    ///     - siteURL: The URL of the site to log in to.
    ///     - onCompletion: The closure to be trigged when the login succeeds with the input credentials.
    ///
    public class func showSiteCredentialLogin(from presenter: UIViewController, siteURL: String, onCompletion: @escaping (WordPressOrgCredentials) -> Void) {
        let controller = SiteCredentialsViewController.instantiate(from: .siteAddress) { coder in
            SiteCredentialsViewController(coder: coder, isDismissible: true, onCompletion: onCompletion)
        }
        guard let controller else {
            WPAuthenticatorLogError("Failed to navigate from GetStartedViewController to SiteCredentialsViewController")
            return
        }

        let loginFields = LoginFields()
        loginFields.siteAddress = siteURL
        controller.loginFields = loginFields
        controller.dismissBlock = { _ in
            controller.navigationController?.dismiss(animated: true)
        }

        let navController = LoginNavigationController(rootViewController: controller)
        navController.modalPresentationStyle = .fullScreen
        presenter.present(navController, animated: true, completion: nil)
    }

    /// A helper method to fetch site info for a given URL.
    /// - Parameters:
    ///     - siteURL: The URL of the site to fetch information for.
    ///     - onCompletion: The closure to be triggered when fetching site info is done.
    ///
    public class func fetchSiteInfo(for siteURL: String, onCompletion: @escaping (Result<WordPressComSiteInfo, Error>) -> Void) {
        let service = WordPressComBlogService()
        service.fetchUnauthenticatedSiteInfoForAddress(for: siteURL, success: { siteInfo in
            onCompletion(.success(siteInfo))
        }, failure: { error in
            onCompletion(.failure(error))
        })
    }

    /// Shows the unified Login/Signup flow.
    ///
    private class func showGetStarted(from presenter: UIViewController, jetpackLogin: Bool, connectedEmail: String? = nil, siteURL: String? = nil) {
        guard let controller = GetStartedViewController.instantiate(from: .getStarted) else {
            WPAuthenticatorLogError("Failed to navigate from LoginPrologueViewController to GetStartedViewController")
            return
        }

        controller.loginFields.restrictToWPCom = true
        controller.loginFields.username = connectedEmail ?? String()
        controller.loginFields.meta.jetpackLogin = jetpackLogin
        if let siteURL {
            controller.loginFields.siteAddress = siteURL
        }

        let navController = LoginNavigationController(rootViewController: controller)
        navController.modalPresentationStyle = .fullScreen
        presenter.present(navController, animated: true, completion: nil)
    }

    /// Shows the Email Login view with Signup option.
    ///
    private class func showEmailLogin(from presenter: UIViewController, jetpackLogin: Bool, connectedEmail: String? = nil, siteURL: String? = nil) {
        guard let controller = LoginEmailViewController.instantiate(from: .login) else {
            return
        }

        controller.loginFields.restrictToWPCom = true
        controller.loginFields.meta.jetpackLogin = jetpackLogin
        if let siteURL {
            controller.loginFields.siteAddress = siteURL
        }

        if let email = connectedEmail {
            controller.loginFields.username = email
        } else {
            controller.offerSignupOption = true
        }

        let navController = LoginNavigationController(rootViewController: controller)
        navController.modalPresentationStyle = .fullScreen
        presenter.present(navController, animated: true, completion: nil)
    }

    /// Returns a Site Address view controller and triggers the protocol method `troubleshootSite` after fetching the site info.
    ///
    /// - Parameter tracksLoginSteps: whether the screen belongs to a login journey. The store
    ///   switcher opens site discovery too, and a login step is wrong there.
    @objc public class func siteDiscoveryUI(tracksLoginSteps: Bool) -> UIViewController? {
        let controller = SiteAddressViewController.instantiate(from: .siteAddress) { coder in
            SiteAddressViewController(isSiteDiscovery: true, coder: coder)
        }
        controller?.tracksLoginSteps = tracksLoginSteps
        return controller
    }

    // Helper used by WPAuthTokenIssueSolver
    @objc
    public class func signinForWPCom(dotcomEmailAddress: String?, dotcomUsername: String?, onDismissed: ((_ cancelled: Bool) -> Void)? = nil) -> UIViewController {
        let loginFields = LoginFields()
        loginFields.emailAddress = dotcomEmailAddress ?? String()
        loginFields.username = dotcomUsername ?? String()

        guard WordPressAuthenticator.shared.configuration.enableUnifiedAuth else {
            guard let controller = LoginWPComViewController.instantiate(from: .login) else {
                WPAuthenticatorLogError("WordPressAuthenticator: Failed to instantiate LoginWPComViewController")
                return UIViewController()
            }

            controller.loginFields = loginFields
            controller.dismissBlock = onDismissed

            return NUXNavigationController(rootViewController: controller)
        }

        AuthenticatorAnalyticsTracker.shared.set(source: .reauthentication)
        AuthenticatorAnalyticsTracker.shared.set(flow: .loginWithPassword)

        guard let controller = PasswordViewController.instantiate(from: .password) else {
            WPAuthenticatorLogError("WordPressAuthenticator: Failed to instantiate PasswordViewController")
            return UIViewController()
        }

        controller.loginFields = loginFields
        controller.dismissBlock = onDismissed
        controller.trackAsPasswordChallenge = false

        return NUXNavigationController(rootViewController: controller)
    }

    /// Returns an instance of LoginEmailViewController.
    /// This allows the host app to configure the controller's features.
    ///
    public class func signinForWPCom() -> LoginEmailViewController {
        guard let controller = LoginEmailViewController.instantiate(from: .login) else {
            fatalError()
        }

        return controller
    }

    private class func trackOpenedLogin() {
        WordPressAuthenticator.track(.openedLogin)
    }

    // MARK: - Authentication Link Helpers

    /// Present a signin view controller to handle an authentication link.
    ///
    /// - Parameters:
    ///     - url: The authentication URL
    ///     - rootViewController: The view controller to act as the presenter for the signin view controller. By convention this is the app's root vc.
    ///     - automatedTesting: for calling this method for automated testing. It won't sync the account or load any other VCs.
    ///
    @objc public class func openAuthenticationURL(
        _ url: URL,
        fromRootViewController rootViewController: UIViewController,
        restoresSiteAddress: Bool,
        automatedTesting: Bool = false) -> Bool {

        guard let link = parseAuthenticationURL(url, restoresSiteAddress: restoresSiteAddress) else {
            return false
        }

        if !automatedTesting {
            guard let loginVC = makeLinkAuthViewController(loginFields: link.loginFields) else {
                return false
            }

            let navController = LoginNavigationController(rootViewController: loginVC)
            navController.modalPresentationStyle = .fullScreen

            // The way the magic link flow works some view controller might
            // still be presented when the app is resumed by tapping on the auth link.
            // We need to do a little work to present the SigninLinkAuth controller
            // from the right place.
            // - If the rootViewController is not presenting another vc then just
            // present the auth controller.
            // - If the rootViewController is presenting another NUX vc, dismiss the
            // NUX vc then present the auth controller.
            // - If the rootViewController is presenting *any* other vc, present the
            // auth controller from the presented vc.
            let presenter = rootViewController.topmostPresentedViewController
            if presenter.isKind(of: NUXNavigationController.self) || presenter.isKind(of: LoginNavigationController.self),
                let parent = presenter.presentingViewController {
                parent.dismiss(animated: false, completion: {
                    parent.present(navController, animated: false, completion: nil)
                })
            } else {
                presenter.present(navController, animated: false, completion: nil)
            }

            loginVC.syncAndContinue(authToken: link.authToken, flow: link.flow, isJetpackConnect: url.isJetpackConnect)
        }

        return true
    }

    /// WooCommerce addition — handles an authentication link by pushing the signin view controller onto
    /// `navigationController` rather than presenting it modally. Used by QR login, whose auth-session sheet
    /// is still dismissing when the link arrives, so a modal presentation there can be silently dropped.
    ///
    /// - Returns: *true* when the URL was a valid authentication link.
    ///
    public func handleWordPressAuthUrl(_ url: URL, pushingOnto navigationController: UINavigationController, restoresSiteAddress: Bool) -> Bool {
        guard let link = Self.parseAuthenticationURL(url, restoresSiteAddress: restoresSiteAddress),
              let loginVC = Self.makeLinkAuthViewController(loginFields: link.loginFields) else {
            return false
        }

        // Going back mid-sync would orphan the controller before the epilogue runs.
        loginVC.navigationItem.hidesBackButton = true
        // The screen underneath may have hidden the bar; the presented variant always showed one.
        navigationController.setNavigationBarHidden(false, animated: true)
        navigationController.pushViewController(loginVC, animated: true)
        loginVC.syncAndContinue(authToken: link.authToken, flow: link.flow, isJetpackConnect: url.isJetpackConnect)
        return true
    }

    /// Checks that a WordPress.com link has a token and a supported flow, and counts it as opened.
    /// Call it once when the link arrives, before the account is checked. Every later step (sign-in,
    /// cancel, expiry) happens without tracking the link again.
    ///
    /// - Returns: the link's token, or nil when the link can't be used.
    ///
    public func trackOpenedMagicLink(_ url: URL) -> String? {
        guard let link = Self.parseAuthenticationURL(url, restoresSiteAddress: false) else {
            return nil
        }
        switch link.flow {
        case .signup:
            Self.track(.signupMagicLinkOpened)
        case .login:
            Self.track(.loginMagicLinkOpened)
        }
        return link.authToken
    }

    private class func parseAuthenticationURL(
        _ url: URL,
        restoresSiteAddress: Bool) -> (authToken: String, flow: NUXLinkAuthViewController.Flow, loginFields: LoginFields)? {

        guard let queryDictionary = url.query?.dictionaryFromQueryString() else {
            WPAuthenticatorLogError("Magic link error: we couldn't retrieve the query dictionary from the sign-in URL.")
            return nil
        }

        guard let authToken = queryDictionary.string(forKey: "token") else {
            WPAuthenticatorLogError("Magic link error: we couldn't retrieve the authentication token from the sign-in URL.")
            return nil
        }

        // A magic-login callback is a login unless it explicitly says `signup`,
        // so default a missing `flow` to `login`. The email magic-link login
        // always sets it (the `auth/send-login-email` request injects
        // `flow=login`), but the wp.com QR-login `/exchange` endpoint mints its
        // magic link without `flow` — without this default that callback would
        // be dropped.
        let flowRawValue = queryDictionary.string(forKey: "flow") ?? "login"

        let loginFields = LoginFields()

        if url.isJetpackConnect {
            loginFields.meta.jetpackLogin = true
        }

        // We could just use the flow, but since `MagicLinkFlow` is an ObjC enum, it always
        // allows a `default` value. By mapping the ObjC enum to a Swift enum we can avoid that afterwards.
        let flow: NUXLinkAuthViewController.Flow

        switch MagicLinkFlow(rawValue: flowRawValue) {
        case .signup:
            flow = .signup
            loginFields.meta.emailMagicLinkSource = .signup
        case .login:
            flow = .login
            loginFields.meta.emailMagicLinkSource = .login
            // Restore the entered store address only for the email magic-link flow. QR login shares
            // this case (its callback carries no `flow`) but never saved an address, so it must not
            // consume a stale one — hence the explicit opt-in rather than always consuming here.
            if restoresSiteAddress, let siteAddress = MagicLinkRequestStorage.shared.consume()?.siteAddress {
                loginFields.siteAddress = siteAddress
            }
        default:
            WPAuthenticatorLogError("Magic link error: the flow should be either `signup` or `login`. We can't handle an unsupported flow.")
            return nil
        }

        return (authToken, flow, loginFields)
    }

    private class func makeLinkAuthViewController(loginFields: LoginFields) -> NUXLinkAuthViewController? {
        let storyboard = Storyboard.emailMagicLink.instance
        guard let loginVC = storyboard.instantiateViewController(withIdentifier: "LinkAuthView") as? NUXLinkAuthViewController else {
            WPAuthenticatorLogInfo("App opened with authentication link but couldn't create login screen.")
            return nil
        }
        loginVC.loginFields = loginFields
        return loginVC
    }

    // MARK: - Site URL helper

    /// The base site URL path derived from `loginFields.siteUrl`
    ///
    /// - Parameter string: The source URL as a string.
    ///
    /// - Returns: The base URL or an empty string.
    ///
    class func baseSiteURL(string: String) -> String {

        guard !string.isEmpty,
              let siteURL = NSURL(string: NSURL.idnEncodedURL(string)),
              var path = siteURL.absoluteString else {
            return ""
        }

        let isSiteURLSchemeEmpty = siteURL.scheme == nil || siteURL.scheme!.isEmpty

        if isSiteURLSchemeEmpty {
            path = "https://\(path)"
        } else if path.isWordPressComPath() && path.contains("http://") {
            path = path.replacingOccurrences(of: "http://", with: "https://")
        }

        path.removeSuffix("/wp-login.php")

        // Remove wp-admin and everything after it.
        try? path.removeSuffix(pattern: "/wp-admin(.*)")

        path.removeSuffix("/")

        return path
    }

    /// The site address as login screens show it: the host that requests to the site go to,
    /// then the port and the path, if any.
    ///
    /// The host is read from the parsed address, the way the login request reads it, so the
    /// name shown is always the host of the request.
    ///
    /// - Returns: The address without its scheme, or the whole text when it has no host.
    ///
    public class func displaySiteAddress(for siteAddress: String) -> String {
        // `baseSiteURL` only helps with text that has no scheme yet. It encodes the host with its
        // own rules, so an address that already parses is read as it is.
        guard let components = webAddressComponents(siteAddress) ?? webAddressComponents(baseSiteURL(string: siteAddress)),
              let host = components.encodedHost?.lowercased() else {
            return siteAddress
        }
        let defaultPort = components.scheme?.lowercased() == "https" ? 443 : 80
        let port = components.port.flatMap { $0 == defaultPort ? nil : ":\($0)" } ?? ""
        var path = components.percentEncodedPath
        while path.hasSuffix("/") {
            path.removeLast()
        }
        return host + port + path
    }

    private class func webAddressComponents(_ string: String) -> URLComponents? {
        guard let url = URL(string: string),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              components.encodedHost?.isEmpty == false else {
            return nil
        }
        return components
    }

    // MARK: - Other Helpers

    /// Opens Safari to display the forgot password page for a wpcom or self-hosted
    /// based on the passed LoginFields instance.
    ///
    /// - Parameter loginFields: A LoginFields instance.
    ///
    public class func openForgotPasswordURL(_ loginFields: LoginFields) {
        let baseURL = loginFields.meta.userIsDotCom ? "https://wordpress.com" : WordPressAuthenticator.baseSiteURL(string: loginFields.siteAddress)
        let forgotPasswordURL = URL(string: baseURL + "/wp-login.php?action=lostpassword&redirect_to=wordpress%3A%2F%2F")!
        UIApplication.shared.open(forgotPasswordURL)
    }

    /// Returns the WordPressAuthenticator Bundle
    /// If installed via CocoaPods, this will be WordPressAuthenticator.bundle,
    /// otherwise it will be the framework bundle.
    ///
    public class var bundle: Bundle {
        let defaultBundle = Bundle(for: WordPressAuthenticator.self)
        // If installed with CocoaPods, resources will be in WordPressAuthenticator.bundle
        if let bundleURL = defaultBundle.resourceURL,
            let resourceBundle = Bundle(url: bundleURL.appendingPathComponent("WordPressAuthenticatorResources.bundle")) {
            return resourceBundle
        }
        // Otherwise, the default bundle is used for resources
        return defaultBundle
    }
}

public extension WordPressAuthenticator {

    func getAppleIDCredentialState(for userID: String, completion: @escaping (ASAuthorizationAppleIDProvider.CredentialState, Error?) -> Void) {
        AppleAuthenticator.sharedInstance.getAppleIDCredentialState(for: userID) { state, error in
            // If credentialState == .notFound, error will have a value.
            completion(state, error)
        }
    }

    func startObservingAppleIDCredentialRevoked(completion: @escaping () -> Void) {
        appleIDCredentialObserver = NotificationCenter.default.addObserver(forName: AppleAuthenticator.credentialRevokedNotification, object: nil, queue: nil) { _ in
            completion()
        }
    }

    func stopObservingAppleIDCredentialRevoked() {
        if let observer = appleIDCredentialObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        appleIDCredentialObserver = nil
    }
}

private extension WordPressAuthenticator {
    static func isRunningTests() -> Bool {
        return NSClassFromString("XCTestCase") != nil
    }
}
