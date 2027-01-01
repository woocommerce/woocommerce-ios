import Foundation
import SwiftUI
import Testing
import UIKit
import WordPressAuthenticator
@testable import WooCommerce

/// Tests for `QRLoginCoordinator` — the payload routing, mode branching, and
/// lifecycle that the manual test matrix otherwise covers end-to-end.
///
/// The coordinator drives a real `UINavigationController`; the tests keep it
/// out of a window so pushing a SwiftUI host view never triggers the live
/// flow's `.task`. Behaviour is observed through the pushed view-controller
/// stack, the injected callbacks, and the analytics spy.
@Suite(.timeLimit(.minutes(1)))
@MainActor
struct QRLoginCoordinatorTests {

    @Test func start_when_camera_mode_then_pushes_prologue_and_does_not_finish() {
        // Given
        let nav = UINavigationController()
        let spy = Spies()
        let coordinator = makeCoordinator(mode: .camera, navigationController: nav, spies: spy)

        // When
        coordinator.start()

        // Then — the dark prologue is the only screen and the coordinator stays
        // alive to keep driving the camera-mode stack.
        #expect(nav.viewControllers.count == 1)
        #expect(spy.finishedCount == 0)
        #expect(spy.analytics.flows == [.loginQR])
        #expect(spy.analytics.steps == [.qrPrologue])
    }

    @Test func start_when_deepLink_selfHosted_then_asks_to_confirm_the_store_address() throws {
        // Given
        let nav = UINavigationController()
        let spy = Spies()
        let payload = QRLoginPayload.selfHosted(token: Self.selfHostedToken,
                                                siteURL: try #require(URL(string: "https://example.com/shop")))
        let coordinator = makeCoordinator(mode: .deepLink(payload: payload), navigationController: nav, spies: spy)

        // When
        coordinator.start()

        // Then
        #expect(nav.viewControllers.count == 1)
        #expect(try hostView(in: nav).viewModel.state == .confirmStore(siteAddress: "example.com/shop"))
        #expect(spy.analytics.steps == [.qrConfirmStore])
        #expect(spy.finishedCount == 0)
    }

    @Test func start_when_deepLink_selfHosted_and_store_already_confirmed_then_does_not_ask_again() throws {
        // Given
        let nav = UINavigationController()
        let spy = Spies()
        let coordinator = makeCoordinator(mode: .deepLink(payload: try selfHostedPayload()), navigationController: nav, spies: spy)

        // When
        coordinator.start(isStoreConfirmed: true)

        // Then
        #expect(nav.viewControllers.count == 1)
        #expect(try hostView(in: nav).viewModel.state == .idle)
        #expect(spy.analytics.steps.contains(.qrConfirmStore) == false)
    }

    @Test func confirmStore_when_deepLink_mode_and_cancelled_then_leaves_only_login_root_and_finishes() throws {
        // Given
        let loginRoot = UIViewController()
        let nav = UINavigationController(rootViewController: loginRoot)
        let spy = Spies()
        let coordinator = makeCoordinator(mode: .deepLink(payload: try selfHostedPayload()), navigationController: nav, spies: spy)
        coordinator.start()

        // When
        try hostView(in: nav).onCancel()

        // Then
        #expect(nav.viewControllers == [loginRoot])
        #expect(spy.finishedCount == 1)
    }

    @Test func presentDeepLink_when_another_store_is_waiting_then_only_the_newer_store_is_asked_about() throws {
        // Given
        let loginRoot = UIViewController()
        let nav = UINavigationController(rootViewController: loginRoot)
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = nav
        let spy = Spies()
        let coordinator = makeCoordinator(mode: .deepLink(payload: try selfHostedPayload()), navigationController: nav, spies: spy)
        coordinator.start()

        // When
        coordinator.presentDeepLink(payload: try selfHostedPayload(siteURL: "https://other.example"))

        // Then
        #expect(nav.viewControllers.count == 2)
        #expect(nav.viewControllers.first === loginRoot)
        #expect(try hostView(in: nav).viewModel.state == .confirmStore(siteAddress: "other.example"))
        #expect(spy.analytics.clicks == [.dismiss])
        #expect(coordinator.isNavigationStackShowingQRFlow)
    }

    @Test func start_when_deepLink_wpCom_then_pushes_host_and_stays_alive() {
        // Given
        let nav = UINavigationController()
        let spy = Spies()
        let payload = QRLoginPayload.wpCom(token: "abc:def", encrypted: "blob")
        let coordinator = makeCoordinator(mode: .deepLink(payload: payload),
                                          navigationController: nav,
                                          spies: spy)

        // When
        coordinator.start()

        // Then
        #expect(nav.viewControllers.count == 1)
        #expect(spy.finishedCount == 0)
    }

    @Test func start_when_deepLink_invalid_then_shows_error_and_tracks_failure() {
        // Given
        let nav = UINavigationController()
        let spy = Spies()
        let coordinator = makeCoordinator(mode: .deepLink(payload: .invalid),
                                          navigationController: nav,
                                          spies: spy)

        // When
        coordinator.start()

        // Then — an error screen is shown and a failure is tracked; the
        // coordinator waits on the "Scan a new code" CTA rather than finishing.
        #expect(nav.viewControllers.count == 1)
        #expect(spy.analytics.steps.last == .qrError)
        #expect(spy.analytics.failures.isEmpty == false)
        #expect(spy.finishedCount == 0)
    }

    @Test func start_when_deepLink_installQR_then_shows_error_and_tracks_failure() {
        // Given
        let nav = UINavigationController()
        let spy = Spies()
        let coordinator = makeCoordinator(mode: .deepLink(payload: .installQR),
                                          navigationController: nav,
                                          spies: spy)

        // When
        coordinator.start()

        // Then
        #expect(nav.viewControllers.count == 1)
        #expect(spy.analytics.steps.last == .qrError)
        #expect(spy.analytics.failures.isEmpty == false)
        #expect(spy.finishedCount == 0)
    }

    @Test func start_when_deepLink_siteURLOnly_then_finishes_coordinator() {
        // Given — a legacy site-URL-only payload routes to the WPA site-address
        // screen and, in deep-link mode, exits the QR-login surface.
        WordPressAuthenticator.initializeAuthenticator()
        let nav = UINavigationController()
        let spy = Spies()
        let payload = QRLoginPayload.siteURLOnly(siteURL: URL(string: "https://example.com")!)
        let coordinator = makeCoordinator(mode: .deepLink(payload: payload),
                                          navigationController: nav,
                                          spies: spy)

        // When
        coordinator.start()

        // Then — `finishIfDeepLink` releases the coordinator once routing is done.
        #expect(spy.finishedCount == 1)
    }

    @Test func finish_fires_onFinished_exactly_once_across_repeated_exits() {
        // Given — a deep-link self-hosted flow keeps the coordinator alive...
        let nav = UINavigationController()
        let spy = Spies()
        let firstPayload = QRLoginPayload.selfHosted(token: Self.selfHostedToken,
                                                     siteURL: URL(string: "https://example.com")!)
        let coordinator = makeCoordinator(mode: .deepLink(payload: firstPayload),
                                          navigationController: nav,
                                          spies: spy)
        coordinator.start()
        #expect(spy.finishedCount == 0)

        // When — re-feeding a terminal legacy payload routes + finishes, and a
        // second terminal payload would finish again if the one-shot guard
        // weren't there.
        let terminalPayload = QRLoginPayload.siteURLOnly(siteURL: URL(string: "https://example.com")!)
        WordPressAuthenticator.initializeAuthenticator()
        coordinator.presentDeepLink(payload: terminalPayload)
        coordinator.presentDeepLink(payload: terminalPayload)

        // Then — `onFinished` fired at most once.
        #expect(spy.finishedCount == 1)
    }

    @Test func presentDeepLink_when_camera_started_then_pushes_screen_on_top() {
        // Given — a camera-mode coordinator already presenting the prologue.
        let nav = UINavigationController()
        let spy = Spies()
        let coordinator = makeCoordinator(mode: .camera, navigationController: nav, spies: spy)
        coordinator.start()
        #expect(nav.viewControllers.count == 1)

        // When — a deep link arrives and is fed into the same coordinator.
        let payload = QRLoginPayload.selfHosted(token: Self.selfHostedToken,
                                                siteURL: URL(string: "https://example.com")!)
        coordinator.presentDeepLink(payload: payload)

        // Then — the store question is pushed on top of the prologue; no second
        // coordinator is needed.
        #expect(nav.viewControllers.count == 2)
        #expect(spy.finishedCount == 0)
    }

    @Test func camera_scan_installQR_then_drops_scanner_so_back_returns_to_prologue() {
        // Given — a camera scanner on top of the prologue.
        let (nav, spy, coordinator, scanner) = makeCameraCoordinatorWithScanner()

        // When — an install-app QR is scanned, routing to the error screen.
        coordinator.presentDeepLink(payload: .installQR)

        // Then — the consumed scanner is dropped and the error sits on the
        // prologue, so Back returns to the prologue, not a frozen scanner. (WOOMOB-3136)
        #expect(nav.viewControllers.count == 2)
        #expect(nav.viewControllers.contains { $0 === scanner } == false)
        #expect(spy.analytics.steps.last == .qrError)
    }

    @Test func camera_scan_validQR_then_drops_scanner_so_cancel_returns_to_prologue() {
        // Given — a camera scanner on top of the prologue.
        let (nav, _, coordinator, scanner) = makeCameraCoordinatorWithScanner()

        // When — a valid self-hosted QR is scanned, routing to the store question.
        coordinator.presentDeepLink(payload: .selfHosted(token: Self.selfHostedToken,
                                                         siteURL: URL(string: "https://example.com")!))

        // Then — the consumed scanner is dropped, so cancelling returns
        // to the prologue, not a frozen scanner. (WOOMOB-3136)
        #expect(nav.viewControllers.count == 2)
        #expect(nav.viewControllers.contains { $0 === scanner } == false)
    }

    @Test(arguments: [
        QRLoginPayload.appLoginUsername(siteURL: "https://example.com", username: "merchant"),
        QRLoginPayload.appLoginWPCom(siteURL: "https://example.com", email: "merchant@example.com")
    ])
    func legacy_app_login_payload_when_handed_off_from_bar_less_prologue_then_shows_navigation_bar(payload: QRLoginPayload) {
        // Given — the bar-less prologue on screen. A window is needed here so UIKit
        // drives the appearance callbacks that hide and show the bar.
        WordPressAuthenticator.initializeAuthenticator()
        let nav = UINavigationController()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = nav
        window.isHidden = false
        let coordinator = makeCoordinator(mode: .camera, navigationController: nav, spies: Spies())
        coordinator.start()
        nav.view.layoutIfNeeded()
        #expect(nav.isNavigationBarHidden)

        // When — a legacy app-login QR routes to the pre-filled password screen.
        coordinator.presentDeepLink(payload: payload)
        nav.view.layoutIfNeeded()

        // Then — the merchant gets a navigation bar to go back with. (WOOMOB-4858)
        #expect(nav.viewControllers.count == 2)
        #expect(nav.isNavigationBarHidden == false)
        withExtendedLifetime(window) {}
    }

    @Test func prologue_when_reappears_then_reasserts_loginQR_flow_and_step_without_tracking() {
        // Given — the prologue is shown, and a screen pushed on top of it (e.g. the
        // site-address fallback) has since switched the shared flow to its own.
        let nav = UINavigationController()
        let spy = Spies()
        let coordinator = makeCoordinator(mode: .camera, navigationController: nav, spies: spy)
        coordinator.start()
        let prologue = nav.viewControllers.first

        // When — the merchant goes back and the prologue appears again.
        prologue?.viewDidAppear(false)

        // Then — `login_qr` + `qr_prologue` are re-set as state, with no extra step event.
        #expect(spy.analytics.flows == [.loginQR, .loginQR])
        #expect(spy.analytics.setSteps == [.qrPrologue])
        #expect(spy.analytics.steps == [.qrPrologue])
    }

    @Test func error_screen_when_reappears_then_reasserts_loginQR_flow_and_qrError_step() {
        // Given — the scan-error screen, which also offers the site-address fallback.
        let nav = UINavigationController()
        let spy = Spies()
        let coordinator = makeCoordinator(mode: .deepLink(payload: .invalid), navigationController: nav, spies: spy)
        coordinator.start()
        let errorScreen = nav.viewControllers.last

        // When
        errorScreen?.viewDidAppear(false)

        // Then
        #expect(spy.analytics.flows == [.loginQR, .loginQR])
        #expect(spy.analytics.setSteps == [.qrError])
    }

    @Test func magicLinkCallback_when_camera_mode_and_url_unhandled_then_returns_to_prologue_and_stays_alive() {
        // Given — the prologue with the live flow's screen on top.
        let nav = UINavigationController()
        let spy = Spies()
        let coordinator = makeCoordinator(mode: .camera, navigationController: nav, spies: spy)
        coordinator.start()
        let prologue = nav.viewControllers.first
        nav.pushViewController(UIViewController(), animated: false)

        // When — a callback without a token can't be handed off.
        coordinator.handleMagicLinkCallback(URL(string: "woocommerce://magic-login?flow=login")!)

        // Then — the merchant can retry from the prologue instead of being stranded.
        #expect(nav.viewControllers.count == 1)
        #expect(nav.viewControllers.first === prologue)
        #expect(spy.finishedCount == 0)
    }

    @Test func isNavigationStackShowingQRFlow_when_login_link_is_presented_over_the_stack_then_is_false() {
        // Given — the QR prologue on the login stack, on screen.
        let nav = UINavigationController(rootViewController: UIViewController())
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        let coordinator = makeCoordinator(mode: .camera, navigationController: nav, spies: Spies())
        coordinator.start()
        #expect(coordinator.isNavigationStackShowingQRFlow)

        // When — an email login link presents its own screens.
        nav.present(UINavigationController(), animated: false)

        // Then — logging out from those screens can replace the login UI.
        #expect(coordinator.isNavigationStackShowingQRFlow == false)
    }

    @Test func magicLinkCallback_when_token_present_then_pushes_account_check_and_does_not_finish() {
        // Given — a deep-link host pushed on the existing login stack.
        let loginRoot = UIViewController()
        let nav = UINavigationController(rootViewController: loginRoot)
        let spy = Spies()
        let payload = QRLoginPayload.wpCom(token: "abc:def", encrypted: "blob")
        let coordinator = makeCoordinator(mode: .deepLink(payload: payload), navigationController: nav, spies: spy)
        coordinator.start()

        // When — a callback with a token arrives.
        coordinator.handleMagicLinkCallback(URL(string: "woocommerce://magic-login?token=token&flow=login")!)

        // Then — the account check is on top, and nothing signs in before the merchant confirms.
        #expect(nav.topViewController is UIHostingController<MagicLinkLoginView>)
        #expect(spy.finishedCount == 0)
    }

    @Test func magicLinkCallback_when_deepLink_mode_and_account_check_is_cancelled_then_leaves_only_login_root() throws {
        // Given — a deep-link host on the login stack, and an account check pushed by a token-bearing callback.
        let loginRoot = UIViewController()
        let nav = UINavigationController(rootViewController: loginRoot)
        let spy = Spies()
        let payload = QRLoginPayload.wpCom(token: "abc:def", encrypted: "blob")
        let coordinator = makeCoordinator(mode: .deepLink(payload: payload), navigationController: nav, spies: spy)
        coordinator.start()
        coordinator.handleMagicLinkCallback(URL(string: "woocommerce://magic-login?token=token&flow=login")!)
        let check = try #require(nav.topViewController as? UIHostingController<MagicLinkLoginView>)

        // When — the merchant cancels the check.
        check.rootView.viewModel.cancel()

        // Then — no QR screen is left behind, and the coordinator finished once.
        #expect(nav.viewControllers == [loginRoot])
        #expect(spy.finishedCount == 1)
    }

    @Test func magicLinkCallback_when_deepLink_mode_and_url_unhandled_then_exits_qr_surface_and_finishes() {
        // Given — a deep-link host pushed on the existing login stack.
        let loginRoot = UIViewController()
        let nav = UINavigationController(rootViewController: loginRoot)
        let spy = Spies()
        let payload = QRLoginPayload.wpCom(token: "abc:def", encrypted: "blob")
        let coordinator = makeCoordinator(mode: .deepLink(payload: payload), navigationController: nav, spies: spy)
        coordinator.start()
        #expect(nav.viewControllers.count == 2)

        // When
        coordinator.handleMagicLinkCallback(URL(string: "woocommerce://magic-login?flow=login")!)

        // Then
        #expect(nav.viewControllers == [loginRoot])
        #expect(spy.finishedCount == 1)
    }
}

// MARK: - Helpers

private extension QRLoginCoordinatorTests {

    /// A 64-char alphanumeric token, the minimum the self-hosted parser accepts.
    static let selfHostedToken = String(repeating: "a", count: 64)

    func selfHostedPayload(siteURL: String = "https://example.com") throws -> QRLoginPayload {
        .selfHosted(token: Self.selfHostedToken, siteURL: try #require(URL(string: siteURL)))
    }

    func hostView(in navigationController: UINavigationController) throws -> QRLoginHostView {
        try #require(navigationController.topViewController as? QRLoginHostingController<QRLoginHostView>).rootView
    }

    /// Camera-mode coordinator with the prologue and a live scanner already
    /// pushed — the starting point for the "drop the consumed scanner" tests.
    func makeCameraCoordinatorWithScanner()
    -> (nav: UINavigationController, spy: Spies, coordinator: QRLoginCoordinator, scanner: UIViewController?) {
        let nav = UINavigationController()
        let spy = Spies()
        let coordinator = makeCoordinator(mode: .camera, navigationController: nav, spies: spy)
        coordinator.start()
        coordinator.showScanner()
        #expect(nav.viewControllers.count == 2)
        return (nav, spy, coordinator, nav.viewControllers.last)
    }

    /// Bundles the injected coordinator callbacks + analytics so tests can spy
    /// on lifecycle and tracking without reaching into the coordinator.
    @MainActor
    final class Spies {
        let analytics = SpyQRLoginAnalytics()
        private(set) var finishedCount = 0
        private(set) var successCount = 0
        private(set) var enterSiteURLCount = 0
        private(set) var showHelpCount = 0

        func onFinished() { finishedCount += 1 }
        func onSuccess() { successCount += 1 }
        func onEnterSiteURL() { enterSiteURLCount += 1 }
        func onShowHelp() { showHelpCount += 1 }
    }

    func makeCoordinator(mode: QRLoginCoordinator.Mode,
                         navigationController: UINavigationController,
                         spies: Spies) -> QRLoginCoordinator {
        QRLoginCoordinator(
            mode: mode,
            navigationController: navigationController,
            analytics: spies.analytics,
            onEnterSiteURL: { spies.onEnterSiteURL() },
            onShowHelp: { spies.onShowHelp() },
            onSuccess: { spies.onSuccess() },
            onFinished: { spies.onFinished() }
        )
    }
}

@MainActor
final class SpyQRLoginAnalytics: QRLoginAnalyticsTracking {
    private(set) var flows: [AuthenticatorAnalyticsTracker.Flow] = []
    private(set) var steps: [AuthenticatorAnalyticsTracker.Step] = []
    private(set) var setSteps: [AuthenticatorAnalyticsTracker.Step] = []
    private(set) var clicks: [AuthenticatorAnalyticsTracker.ClickTarget] = []
    private(set) var failures: [String] = []

    func setFlow(_ flow: AuthenticatorAnalyticsTracker.Flow) { flows.append(flow) }
    func setStep(_ step: AuthenticatorAnalyticsTracker.Step) { setSteps.append(step) }
    func trackStep(_ step: AuthenticatorAnalyticsTracker.Step) { steps.append(step) }
    func trackClick(_ click: AuthenticatorAnalyticsTracker.ClickTarget) { clicks.append(click) }
    func trackFailure(_ failure: String) { failures.append(failure) }
}
