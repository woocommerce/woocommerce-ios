import AVFoundation
import AuthenticationServices
import SwiftUI
import UIKit
import WordPressAuthenticator
import protocol WooFoundationCore.CrashLogger

/// Drives the QR-login UI flow end-to-end.
///
/// Modes:
///   - `.camera` (default): prologue → scanner → live flow. Used when the
///     coordinator is entered from the standard login surface.
///   - `.deepLink(payload:)`: skip prologue + scanner, feed the parsed
///     payload straight into the live flow. Used when a `woocommerce://qr-login`
///     URL arrives (Layer 6).
///
/// Cancel / scan-again behaviour differs by mode: camera mode
/// returns to the scanner; deep-link mode dismisses the QR-login UI entirely
/// so the merchant lands back where the deep link was opened from.
@MainActor
final class QRLoginCoordinator {

    enum Mode {
        case camera
        case deepLink(payload: QRLoginPayload)
    }

    private let mode: Mode
    private let navigationController: UINavigationController
    private let parser: QRLoginPayloadParser
    private let cameraPermissionChecker: QRLoginCameraPermissionCheckerProtocol
    private let analytics: QRLoginAnalyticsTracking
    private let crashLogging: CrashLogger
    private let onEnterSiteURL: () -> Void
    private let onShowHelp: () -> Void
    private let onSuccess: () -> Void

    /// Invoked once when the QR-login surface is left for good — success,
    /// back-out, deep-link exit, navigating to a fallback login, or a wp.com
    /// magic-link handoff — so the owner can release its reference to this
    /// coordinator. Scoping the lifetime here (not just on success) keeps a
    /// stale coordinator from being reused by the deep-link entry point.
    private let onFinished: () -> Void

    /// Guards `onFinished` so it fires at most once.
    private var didFinish = false

    /// Guards the camera-permission check + scanner presentation so a rapid
    /// double-tap on "Scan QR code" can't run the check twice and push two
    /// scanners onto the navigation stack. Cleared once the in-flight check
    /// resolves (scanner shown or a denial alert presented).
    private var isCheckingCameraPermission = false

    /// The prologue screen, held weakly so "Scan a new code" can pop back to it
    /// and present a fresh scanner. The previous scanner latches onto its
    /// consumed payload and the camera session keeps running, so it can never
    /// deliver a second result — it must be replaced, not reused.
    private weak var prologueViewController: UIViewController?

    /// Held weakly so `dropConsumedScanner()` can remove this scanner from the
    /// stack once it has delivered a payload. (WOOMOB-3136)
    private weak var scannerViewController: UIViewController?

    private weak var rootViewController: UIViewController?

    /// Held weakly so a newer code can take the place of the sign-in on screen.
    private weak var hostViewController: QRLoginHostingController<QRLoginHostView>?
    private weak var hostViewModel: QRLoginViewModel?

    init(mode: Mode = .camera,
         navigationController: UINavigationController,
         parser: QRLoginPayloadParser = QRLoginPayloadParser(),
         cameraPermissionChecker: QRLoginCameraPermissionCheckerProtocol = DefaultQRLoginCameraPermissionChecker(),
         analytics: QRLoginAnalyticsTracking? = nil,
         crashLogging: CrashLogger = ServiceLocator.crashLogging,
         onEnterSiteURL: @escaping () -> Void,
         onShowHelp: @escaping () -> Void,
         onSuccess: @escaping () -> Void,
         onFinished: @escaping () -> Void) {
        self.mode = mode
        self.navigationController = navigationController
        self.parser = parser
        self.cameraPermissionChecker = cameraPermissionChecker
        // `DefaultQRLoginAnalyticsTracking()` is @MainActor-isolated; can't be
        // a default parameter expression. The coordinator is @MainActor so
        // constructing it in the body is fine.
        self.analytics = analytics ?? DefaultQRLoginAnalyticsTracking()
        self.crashLogging = crashLogging
        self.onEnterSiteURL = onEnterSiteURL
        self.onShowHelp = onShowHelp
        self.onSuccess = onSuccess
        self.onFinished = onFinished
    }

    /// Entry point. The coordinator manages its own UI from here on.
    ///
    /// `isStoreConfirmed` is true when the merchant already accepted the deep link's store address,
    /// so it isn't asked again.
    func start(isStoreConfirmed: Bool = false) {
        analytics.setFlow(.loginQR)
        switch mode {
        case .camera:
            showPrologue()
        case .deepLink(let payload):
            handleScanned(payload: payload, isStoreConfirmed: isStoreConfirmed)
        }
    }

    /// Feeds a deep-link payload into the live flow on an already-started
    /// coordinator. Used when a `woocommerce://qr-login` URL arrives while this
    /// coordinator is already presenting the prologue — reusing it avoids
    /// orphaning a second coordinator on the same navigation stack.
    func presentDeepLink(payload: QRLoginPayload, isStoreConfirmed: Bool = false) {
        handleScanned(payload: payload, isStoreConfirmed: isStoreConfirmed)
    }

    /// Whether this flow's own screens are still on the navigation stack, with nothing presented over it.
    /// An email login link presents its screens over this stack, so the QR flow is no longer what the merchant sees.
    var isNavigationStackShowingQRFlow: Bool {
        guard let rootViewController, navigationController.presentedViewController == nil else {
            return false
        }
        return navigationController.viewControllers.contains(rootViewController)
    }
}

// MARK: - Prologue + scanner

private extension QRLoginCoordinator {

    func showPrologue() {
        analytics.trackStep(.qrPrologue)
        let view = QRLoginPrologueView(
            onBackTapped: { [weak self] in self?.handlePrologueBack() },
            onHelpTapped: { [weak self] in self?.showHelp() },
            onScanTapped: { [weak self] in self?.handleScanCTA() },
            onSiteAddressTapped: { [weak self] in self?.handleEnterSiteURL() },
            onURLTapped: { Self.copyLoginURL() }
        )
        // The dark prologue hides the shared navigation bar and draws its own
        // light Back / Help controls over the bubble background.
        prologueViewController = pushScreen(view,
                                            analyticsStep: .qrPrologue,
                                            navigationBarStyle: .hidden,
                                            prefersLightStatusBar: true,
                                            showsHelpButton: false)
    }

    func handleScanCTA() {
        analytics.trackClick(.qrLoginScan)
        presentScannerAfterCameraPermissionCheck()
    }

    /// Checks camera permission — requesting it when undetermined — and either
    /// presents the scanner or the appropriate denial alert. Shared by the
    /// prologue "Scan QR code" CTA and the error "Scan a new code" CTA so both
    /// honour the permission gate rather than pushing a scanner
    /// that has no camera access.
    func presentScannerAfterCameraPermissionCheck() {
        // Reject a second tap that lands before the in-flight check resolves.
        // The set is synchronous here (before the Task) so the guard is atomic
        // on the main actor even when the `.notDetermined` path suspends on the
        // permission prompt.
        guard !isCheckingCameraPermission else {
            return
        }
        isCheckingCameraPermission = true
        Task { @MainActor in
            defer { isCheckingCameraPermission = false }
            switch cameraPermissionChecker.status {
            case .authorized:
                showScanner()
            case .notDetermined:
                analytics.trackClick(.qrCameraPermissionDialogShown)
                let granted = await cameraPermissionChecker.requestAccess()
                analytics.trackClick(granted ? .qrCameraPermissionGranted : .qrCameraPermissionDenied)
                if granted {
                    showScanner()
                } else {
                    showFirstDenialAlert()
                }
            case .denied:
                showPermanentlyDeniedAlert()
            case .restricted:
                showPermanentlyDeniedAlert()
            @unknown default:
                showPermanentlyDeniedAlert()
            }
        }
    }

    func popScanner() {
        navigationController.popViewController(animated: true)
    }

    static func copyLoginURL() {
        UIPasteboard.general.string = WooConstants.qrLoginInstructionsURL
        // Snackbar / toast is owned by the prologue view — for now a Notice via
        // NoticePresenter would belong, but presenting it requires a host
        // controller. Left as a follow-up — the clipboard side is the
        // load-bearing part.
    }
}

// MARK: - Scanner presentation

extension QRLoginCoordinator {
    /// Pushes the QR scanner and records it for `dropConsumedScanner()`. Internal
    /// (not private) so navigation tests can place a scanner on the stack without
    /// the async camera-permission flow. (WOOMOB-3136)
    func showScanner() {
        analytics.trackStep(.qrScan)
        let view = QRLoginScannerView(
            onScannedPayload: { [weak self] payload in
                guard let self else { return }
                let parsed = self.parser.parse(payload)
                self.handleScanned(payload: parsed, isStoreConfirmed: false)
            },
            onCancel: { [weak self] in self?.popScanner() }
        )
        // The scanner is full-bleed camera UI with its own in-view chrome, so it
        // keeps the navigation bar hidden and does not use the toolbar Help item.
        scannerViewController = pushScreen(view, analyticsStep: .qrScan, navigationBarStyle: .hidden, showsHelpButton: false)
    }
}

// MARK: - Magic-link callback

extension QRLoginCoordinator {
    /// Hands the captured magic-link callback to `WordPressAuthenticator`. Internal
    /// (not private) so tests can drive it without an auth session.
    func handleMagicLinkCallback(_ callbackURL: URL) {
        guard let token = WordPressAuthenticator.shared.trackOpenedMagicLink(callbackURL) else {
            // Unwind so the merchant can retry instead of being stranded on "Signing you in…".
            // The URL carries the auth token, so it is never logged.
            DDLogError("⛔️ QR login: the magic-link callback could not be handled.")
            crashLogging.logMessage("QR login magic-link callback could not be handled", properties: nil, level: .error)
            handleMagicLinkCancelled()
            return
        }
        // Check the account before signing in. Push, don't present: the auth-session sheet is still
        // dismissing here, and a modal presented over it can be dropped, leaving "Signing you in…" up. (WOOMOB-4262)
        let viewModel = MagicLinkLoginViewModel(token: token, request: MagicLinkRequestStorage.shared.current) { [weak self] outcome in
            self?.handleMagicLinkLoginOutcome(outcome, callbackURL: callbackURL)
        }
        let controller = UIHostingController(rootView: MagicLinkLoginView(viewModel: viewModel))
        navigationController.pushViewController(controller, animated: true)
    }

    private func handleMagicLinkLoginOutcome(_ outcome: MagicLinkLoginViewModel.Outcome, callbackURL: URL) {
        navigationController.popViewController(animated: false)
        // QR login never saved a store address, so it must not restore one (would leak a stale address
        // from an abandoned email magic-link request into this account — wrong-store error).
        guard case .logIn = outcome,
              WordPressAuthenticator.shared.handleWordPressAuthUrl(callbackURL,
                                                                   pushingOnto: navigationController,
                                                                   restoresSiteAddress: false) else {
            handleMagicLinkCancelled()
            return
        }
        // Sign-in proceeds through WordPressAuthenticator from here —
        // release the coordinator; the login UI is about to be replaced.
        finish()
    }
}

// MARK: - Live flow

private extension QRLoginCoordinator {

    func handleScanned(payload: QRLoginPayload, isStoreConfirmed: Bool) {
        // Drop the consumed scanner so no Back/Cancel can return to it. (WOOMOB-3136)
        dropConsumedScanner()
        dropPreviousHost()

        switch payload {
        case let .selfHosted(token, siteURL):
            // This payload signs in without any other input, so nothing is sent to the store
            // until the merchant accepts its address.
            let strategy = SelfHostedQRLoginStrategy(token: token, siteURL: siteURL)
            showHostView(with: strategy, siteAddressToConfirm: isStoreConfirmed ? nil : siteURL.qrLoginSiteAddress)

        case let .wpCom(token, encrypted):
            let strategy = WPComQRLoginStrategy(
                token: token,
                encrypted: encrypted,
                magicLinkOpener: { [weak self] url in
                    self?.openMagicLink(url)
                }
            )
            showHostView(with: strategy)

        case let .magicLink(url):
            // hand the URL to the in-app auth session. WP.com redirects
            // to woocommerce://magic-login, captured by the session. Finishing
            // is handled per outcome inside `openMagicLink`.
            openMagicLink(url)

        case let .siteURLOnly(url):
            // pre-fill the legacy site-address login screen with the URL
            // and auto-submit on entry so the merchant skips manual typing.
            let loginFields = LoginFields()
            loginFields.siteAddress = url.absoluteString
            loginFields.restrictToWPCom = false
            NavigateToEnterSite(loginFields: loginFields,
                                autoSubmitsPrefilledSiteAddress: true).execute(from: navigationController)
            finishIfDeepLink()

        case let .appLoginWPCom(siteURL, email):
            // pre-fill the WP.com email + password screen.
            let loginFields = LoginFields()
            loginFields.siteAddress = siteURL
            loginFields.restrictToWPCom = true
            loginFields.username = email
            NavigateToEnterWPCOMPassword(loginFields: loginFields).execute(from: navigationController)
            finishIfDeepLink()

        case let .appLoginUsername(siteURL, username):
            // pre-fill the wp-org site-credentials screen.
            let loginFields = LoginFields()
            loginFields.siteAddress = siteURL
            loginFields.restrictToWPCom = false
            loginFields.username = username
            NavigateToEnterSiteCredentials(loginFields: loginFields).execute(from: navigationController)
            finishIfDeepLink()

        case .installQR:
            // the "install QR" is useless here — app is already installed.
            let error = QRLoginUserFacingError(kind: .installQR, phase: .prelude, primaryAction: .scanAgain)
            showErrorOnly(error)

        case .invalid:
            let error = QRLoginUserFacingError(kind: .invalidPayload, phase: .prelude, primaryAction: .scanAgain)
            showErrorOnly(error)
        }
    }

    /// Hands a magic-link URL to an `ASWebAuthenticationSession`.
    ///
    /// The session runs the wp.com page in an in-app Safari sheet and captures
    /// the `woocommerce://magic-login` callback itself — the merchant never
    /// leaves Woo for the external browser, and there is no "Open in app?"
    /// system prompt on the redirect back. The QR "signing in" screen stays
    /// visible underneath the sheet.
    ///
    /// On a captured callback the URL runs through the existing
    /// `WordPressAuthenticator` handler, pushed onto the QR navigation stack —
    /// sign-in completes and the store picker follows — and the coordinator finishes. If
    /// the merchant dismisses the sheet instead, `handleMagicLinkCancelled`
    /// unwinds the QR surface so they can retry.
    func openMagicLink(_ url: URL) {
        let window = navigationController.view.window
        let runner = QRLoginMagicLinkAuthRunner(
            anchor: window,
            onCallback: { [weak self] callbackURL in
                self?.handleMagicLinkCallback(callbackURL)
            },
            onCancel: { [weak self] in
                self?.handleMagicLinkCancelled()
            }
        )
        runner.start(url: url, callbackURLScheme: Bundle.main.dotcomAuthScheme)
    }

    func showHostView(with strategy: QRLoginStrategy, siteAddressToConfirm: String? = nil) {
        let viewModel = QRLoginViewModel(strategy: strategy, siteAddressToConfirm: siteAddressToConfirm, analytics: analytics)
        let host = QRLoginHostView(
            viewModel: viewModel,
            onDone: { [weak self] in self?.handleSuccess() },
            onCancel: { [weak self] in self?.handleHostCancelled() },
            onScanAgain: { [weak self] in self?.handleScanAgain() },
            onEnterSiteURLTapped: { [weak self] in self?.handleEnterSiteURL() }
        )
        hostViewController = pushScreen(host)
        hostViewModel = viewModel
    }

    /// Merchant cancelled from the store question or the number-match screen. In camera mode popping the
    /// host lands on the prologue (the consumed scanner was already dropped); in
    /// deep-link mode there's no scanner, so it exits the QR-login surface.
    func handleHostCancelled() {
        navigationController.popViewController(animated: true)
        finishIfDeepLink()
    }

    /// Primary CTA on a non-retryable error ("Scan a new code"). In
    /// camera mode this returns the merchant to a *fresh* scanner — the
    /// previous scanner already consumed its payload and can't deliver again,
    /// so it is dropped from the stack rather than reused. In deep-link mode
    /// there's no scanner to return to, so the QR-login surface is dismissed.
    func handleScanAgain() {
        analytics.trackClick(.qrStartOver)
        switch mode {
        case .camera:
            if let prologueViewController {
                navigationController.popToViewController(prologueViewController, animated: false)
            }
            presentScannerAfterCameraPermissionCheck()
        case .deepLink:
            navigationController.popViewController(animated: true)
            finish()
        }
    }

    // MARK: - Lifecycle

    /// The merchant backed out of the prologue — the QR-login surface is done.
    func handlePrologueBack() {
        navigationController.popViewController(animated: true)
        finish()
    }

    /// Routes the merchant to the legacy site-address login, pushed *on top* of
    /// the QR-login surface. The coordinator is deliberately kept alive: the QR
    /// screen underneath stays on the stack and is reachable by going back, so
    /// its controls must keep working. It is released later, when the QR screens
    /// are popped (`handlePrologueBack`) or replaced on a successful sign-in.
    ///
    /// Shared by every "Log in with site address" entry point — the prologue, the
    /// number-match host, and the scan-error screen — so all of them record the
    /// `login_qr_fallback` click under the QR flow, preserving the "came from QR"
    /// signal before the site-address screen switches to `login_site_address`.
    func handleEnterSiteURL() {
        analytics.trackClick(.qrLoginFallback)
        onEnterSiteURL()
    }

    /// Self-hosted sign-in completed — hand off to the store picker and end the
    /// QR-login flow.
    func handleSuccess() {
        onSuccess()
        finish()
    }

    /// The merchant dismissed the magic-link auth sheet without finishing
    /// sign-in. Unwind the QR surface so they can retry.
    ///
    /// In camera mode this pops to the prologue (the consumed scanner was already
    /// dropped). Deep-link mode has no prologue, so it pops the host view and
    /// exits the QR surface.
    func handleMagicLinkCancelled() {
        if let prologueViewController {
            navigationController.popToViewController(prologueViewController, animated: false)
        } else {
            navigationController.popViewController(animated: false)
        }
        finishIfDeepLink()
    }

    /// Removes the consumed scanner from the navigation stack so Back/Cancel can't
    /// return to it — a scanner is single-use and won't deliver again. Camera mode
    /// only; deep-link mode never pushes a scanner. (WOOMOB-3136)
    func dropConsumedScanner() {
        guard case .camera = mode, let scanner = scannerViewController else {
            return
        }
        let remaining = navigationController.viewControllers.filter { $0 !== scanner }
        if remaining.count != navigationController.viewControllers.count {
            navigationController.setViewControllers(remaining, animated: false)
        }
        scannerViewController = nil
    }

    /// Stops the sign-in of an older code and removes it from the navigation stack, so Back/Cancel can't return to it.
    func dropPreviousHost() {
        hostViewModel?.cancel()
        guard let hostViewController else {
            return
        }
        if rootViewController === hostViewController {
            rootViewController = nil
        }
        let remaining = navigationController.viewControllers.filter { $0 !== hostViewController }
        if remaining.count != navigationController.viewControllers.count {
            navigationController.setViewControllers(remaining, animated: false)
        }
        self.hostViewController = nil
    }

    /// Fires `onFinished` exactly once so the owner can release this coordinator.
    func finish() {
        guard didFinish == false else { return }
        didFinish = true
        onFinished()
    }

    /// Releases the coordinator only in deep-link mode. After a camera-mode
    /// navigation the scanner and prologue stay on the stack, so the coordinator
    /// must stay alive to keep driving them when the merchant navigates back.
    func finishIfDeepLink() {
        if case .deepLink = mode {
            finish()
        }
    }

    func showErrorOnly(_ error: QRLoginUserFacingError) {
        analytics.trackStep(.qrError)
        analytics.trackFailure(QRLoginAnalyticsFailure.failureString(for: error))
        // `showErrorOnly` only ever carries a `.scanAgain` error (`.installQR`
        // / `.invalidPayload`), so the primary CTA always routes to a fresh
        // scanner.
        let view = QRLoginErrorView(
            error: error,
            onPrimaryTapped: { [weak self] in self?.handleScanAgain() },
            onEnterSiteURLTapped: { [weak self] in self?.handleEnterSiteURL() }
        )
        pushScreen(view, analyticsStep: .qrError)
    }
}

// MARK: - Navigation

private extension QRLoginCoordinator {
    /// Wraps `view` in a `QRLoginHostingController` and pushes it onto the login
    /// navigation stack, showing the navigation bar with a "Help" item by default.
    ///
    /// Every appearance re-asserts `flow: login_qr` (and `analyticsStep`, when
    /// given) as tracker state without tracking an event. A screen pushed on top —
    /// e.g. the site-address fallback — switches the shared flow to its own, so
    /// without this, events from a QR screen the merchant went back to would be
    /// attributed to that other flow.
    @discardableResult
    func pushScreen<Content: View>(_ view: Content,
                                   analyticsStep: AuthenticatorAnalyticsTracker.Step? = nil,
                                   navigationBarStyle: QRLoginNavigationBarStyle = .inherited,
                                   prefersLightStatusBar: Bool = false,
                                   showsHelpButton: Bool = true) -> QRLoginHostingController<Content> {
        let hosting = QRLoginHostingController(rootView: view)
        hosting.navigationBarStyle = navigationBarStyle
        hosting.prefersLightStatusBar = prefersLightStatusBar
        hosting.onViewDidAppear = { [weak self] in
            self?.analytics.setFlow(.loginQR)
            if let analyticsStep {
                self?.analytics.setStep(analyticsStep)
            }
        }
        if showsHelpButton {
            hosting.navigationItem.rightBarButtonItem = UIBarButtonItem(
                title: Localization.help,
                primaryAction: UIAction { [weak self] _ in self?.showHelp() }
            )
        }
        if rootViewController == nil {
            rootViewController = hosting
        }
        navigationController.pushViewController(hosting, animated: true)
        return hosting
    }
}

// MARK: - Camera permission alerts

private extension QRLoginCoordinator {

    func showFirstDenialAlert() {
        let alert = UIAlertController(
            title: Localization.cameraFirstDenialTitle,
            message: Localization.cameraFirstDenialBody,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: Localization.cameraFirstDenialPrimary, style: .default) { [weak self] _ in
            self?.handleScanCTA() // re-request OS permission
        })
        alert.addAction(UIAlertAction(title: Localization.cancel, style: .cancel))
        navigationController.present(alert, animated: true)
    }

    func showPermanentlyDeniedAlert() {
        let alert = UIAlertController(
            title: Localization.cameraPermanentlyDeniedTitle,
            message: Localization.cameraPermanentlyDeniedBody,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: Localization.cameraPermanentlyDeniedPrimary, style: .default) { _ in
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url)
        })
        alert.addAction(UIAlertAction(title: Localization.cancel, style: .cancel))
        navigationController.present(alert, animated: true)
    }

    func showHelp() {
        analytics.trackClick(.showHelp)
        onShowHelp()
    }
}

// MARK: - Localization

private extension QRLoginCoordinator {
    enum Localization {
        static let help = NSLocalizedString(
            "qrLogin.help",
            value: "Help",
            comment: "Navigation-bar Help button on the QR-login screens."
        )
        static let cancel = NSLocalizedString(
            "qrLogin.cameraPermission.cancel",
            value: "Cancel",
            comment: "Cancel button on the camera-permission alerts."
        )
        static let cameraFirstDenialTitle = NSLocalizedString(
            "qrLogin.cameraPermission.firstDenial.title",
            value: "Camera access needed",
            comment: "Title of the alert shown the first time the user denies camera access."
        )
        static let cameraFirstDenialBody = NSLocalizedString(
            "qrLogin.cameraPermission.firstDenial.body",
            value: "Without camera access, you can still log in by entering your store address.",
            comment: "Body of the alert shown the first time the user denies camera access."
        )
        static let cameraFirstDenialPrimary = NSLocalizedString(
            "qrLogin.cameraPermission.firstDenial.primary",
            value: "Allow camera access",
            comment: "Primary action on the first-denial camera-permission alert."
        )
        static let cameraPermanentlyDeniedTitle = NSLocalizedString(
            "qrLogin.cameraPermission.permanentlyDenied.title",
            value: "Camera access is turned off",
            comment: "Title of the alert shown when the OS will no longer prompt for camera access."
        )
        static let cameraPermanentlyDeniedBody = NSLocalizedString(
            "qrLogin.cameraPermission.permanentlyDenied.body",
            value: "Enable camera access in Settings or cancel to sign in with your store address instead.",
            comment: "Body of the alert shown when the OS will no longer prompt for camera access."
        )
        static let cameraPermanentlyDeniedPrimary = NSLocalizedString(
            "qrLogin.cameraPermission.permanentlyDenied.primary",
            value: "Open Permissions Settings",
            comment: "Primary action on the permanently-denied camera-permission alert."
        )
    }
}

// MARK: - Magic-link auth session

/// Runs the wp.com QR magic-link handoff inside an `ASWebAuthenticationSession`.
///
/// `ASWebAuthenticationSession` opens the magic link in an in-app Safari sheet
/// and captures the `woocommerce://magic-login` callback itself — no external
/// browser, and no "Open in app?" system prompt on the redirect back.
///
/// The runner retains itself for the lifetime of the session and releases once
/// it ends — delivering the captured callback URL (`onCallback`), or signalling
/// cancellation (`onCancel`) if the merchant dismissed the sheet. The self-retain
/// decouples the session's lifetime from the `QRLoginCoordinator`.
@MainActor
private final class QRLoginMagicLinkAuthRunner: NSObject, ASWebAuthenticationPresentationContextProviding {

    private let anchor: ASPresentationAnchor?
    private let onCallback: @MainActor (URL) -> Void
    private let onCancel: @MainActor () -> Void
    private var session: ASWebAuthenticationSession?
    private var retainedSelf: QRLoginMagicLinkAuthRunner?

    init(anchor: ASPresentationAnchor?,
         onCallback: @escaping @MainActor (URL) -> Void,
         onCancel: @escaping @MainActor () -> Void) {
        self.anchor = anchor
        self.onCallback = onCallback
        self.onCancel = onCancel
    }

    /// Opens `url` in the auth session. `callbackURLScheme` is the custom scheme
    /// the wp.com page redirects to — the session ends the moment it sees it.
    func start(url: URL, callbackURLScheme: String) {
        retainedSelf = self
        let session = ASWebAuthenticationSession(url: url,
                                                 callbackURLScheme: callbackURLScheme) { [weak self] callbackURL, _ in
            Task { @MainActor in
                // Hold a strong reference before clearing the self-retain:
                // releasing `retainedSelf` first would deallocate the runner
                // mid-closure and the callbacks below would be dropped.
                guard let self else { return }
                self.retainedSelf = nil
                if let callbackURL {
                    self.onCallback(callbackURL)
                } else {
                    // A nil callbackURL means the merchant dismissed the sheet
                    // (or it failed) — hand back so the QR surface can recover.
                    self.onCancel()
                }
            }
        }
        // A magic link is self-authenticating, so the session needs no shared
        // Safari cookies — an ephemeral session also avoids the data-sharing
        // consent prompt.
        session.prefersEphemeralWebBrowserSession = true
        session.presentationContextProvider = self
        self.session = session
        session.start()
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            anchor ?? ASPresentationAnchor()
        }
    }
}
