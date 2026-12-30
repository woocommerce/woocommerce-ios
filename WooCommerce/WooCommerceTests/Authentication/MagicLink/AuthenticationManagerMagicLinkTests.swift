import SwiftUI
import Testing
import UIKit
import WordPressAuthenticator
import Yosemite
@testable import WooCommerce

/// Tests for WordPress.com login links opened while another link's check is on screen or being dismissed.
@Suite(.timeLimit(.minutes(1)))
@MainActor
struct AuthenticationManagerMagicLinkTests {

    init() {
        WordPressAuthenticator.initializeAuthenticator()
    }

    @Test func test_handleAuthenticationUrl_when_three_links_open_in_a_row_then_one_check_shows_the_last_link_and_cancel_dismisses_it() async throws {
        // Given
        let setup = makeSetup()
        defer { setup.window.isHidden = true }

        // When three links are opened one after another, without waiting for any reply
        for token in ["first", "second", "third"] {
            let url = try #require(URL(string: "woocommerce://magic-login?token=\(token)&flow=login"))
            #expect(await setup.manager.handleAuthenticationUrl(url, options: [:], rootViewController: setup.root))
        }

        // Then exactly one check screen is presented
        let checks = presentedChecks(from: setup.root)
        #expect(checks.count == 1)
        let check = try #require(checks.first)

        // When the last lookup replies with another account, the screen shows the question for it
        #expect(await waitUntil { !setup.lookups.completions.isEmpty })
        setup.lookups.completions.last?(.success(Self.stranger))
        #expect(await waitUntil { check.rootView.viewModel.state == .confirmation(Self.stranger) })

        // And Cancel dismisses the screen
        check.rootView.viewModel.cancel()
        #expect(await waitUntil { setup.root.presentedViewController == nil })
    }

    @Test func test_handleAuthenticationUrl_when_link_opens_while_cancelled_check_is_dismissing_then_new_check_is_presented() async throws {
        // Given a check that has finished appearing, so a person could tap Cancel on it
        let setup = makeSetup()
        defer { setup.window.isHidden = true }
        let first = try #require(URL(string: "woocommerce://magic-login?token=first&flow=login"))
        let second = try #require(URL(string: "woocommerce://magic-login?token=second&flow=login"))
        #expect(await setup.manager.handleAuthenticationUrl(first, options: [:], rootViewController: setup.root))
        let oldCheck = try #require(presentedChecks(from: setup.root).first)
        #expect(await waitUntil { oldCheck.isBeingPresented == false && oldCheck.viewIfLoaded?.window != nil })

        // When Cancel is tapped and a new link opens while the old screen is still being dismissed
        oldCheck.rootView.viewModel.cancel()
        #expect(oldCheck.isBeingDismissed)
        #expect(await setup.manager.handleAuthenticationUrl(second, options: [:], rootViewController: setup.root))

        // Then, once the old dismissal has finished, the new check is the only one presented
        #expect(await waitUntil { oldCheck.presentingViewController == nil })
        let checks = presentedChecks(from: setup.root)
        #expect(checks.count == 1)
        #expect(checks.first !== oldCheck)
    }

    // MARK: - Helpers

    private static let stranger = Account(userID: 7, displayName: "Stranger", email: "stranger-5212@example.com", username: "stranger", gravatarUrl: nil)

    private struct Setup {
        let window: UIWindow
        let root: UIViewController
        let lookups: LookupRecorder
        let manager: AuthenticationManager
    }

    /// A window with a root controller, and a manager whose account lookups the test answers itself.
    private func makeSetup() -> Setup {
        let window = UIWindow(frame: UIScreen.main.bounds)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: false))
        let lookups = LookupRecorder()
        stores.whenReceivingAction(ofType: JetpackConnectionAction.self) { action in
            if case let .loadWPComAccount(_, onCompletion) = action {
                lookups.completions.append(onCompletion)
            }
        }
        let manager = AuthenticationManager(stores: stores)
        return Setup(window: window, root: root, lookups: lookups, manager: manager)
    }

    /// The check screens in the presentation chain that starts at `root`.
    private func presentedChecks(from root: UIViewController) -> [UIHostingController<MagicLinkLoginView>] {
        var checks: [UIHostingController<MagicLinkLoginView>] = []
        var presented = root.presentedViewController
        while let controller = presented {
            if let check = controller as? UIHostingController<MagicLinkLoginView> {
                checks.append(check)
            }
            presented = controller.presentedViewController
        }
        return checks
    }

    /// Polls on the main actor until `condition` holds, for up to about two seconds.
    private func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }
}

@MainActor
private final class LookupRecorder {
    var completions: [@Sendable (Result<Account, Error>) -> Void] = []
}
