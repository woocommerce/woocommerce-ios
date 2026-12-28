import Foundation
import Testing
import NetworkingCore
import WordPressAuthenticator
import Yosemite
@testable import WooCommerce

/// Tests for the account check of a WordPress.com login link. The account lookup is captured
/// by `AccountLookups` so each test decides when the reply arrives.
@MainActor
struct MagicLinkLoginViewModelTests {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let account = Account(userID: 1, displayName: "Merchant", email: "merchant@example.com", username: "merchant", gravatarUrl: nil)
    private let otherAccount = Account(userID: 2, displayName: "Other", email: "other@example.com", username: "other", gravatarUrl: nil)

    @Test func test_start_when_requested_account_within_15_minutes_then_logs_in_without_asking() async {
        // Given a request for this account made 5 minutes ago
        let request = MagicLinkRequest(account: "merchant@example.com", siteAddress: "https://store.example.com", timestamp: now.addingTimeInterval(-5 * 60))
        let harness = makeHarness(request: request)

        // When the account loads
        harness.viewModel.start()
        harness.lookups.complete(with: .success(account))

        // Then the link signs in directly, without the question
        await eventually { harness.outcomes.values == [.logIn(isRequestedAccount: true)] }
        #expect(harness.viewModel.state == .checking)
        #expect(harness.analytics.receivedEvents.contains("login_magic_link_intercept_screen_viewed"))
        #expect(harness.analytics.receivedEvents.contains("login_magic_link_account_confirmation_shown") == false)
    }

    @Test func test_logIn_when_requested_account_after_15_minutes_then_asks_and_logs_in_as_requested_account() async {
        // Given a request for this account made 30 minutes ago
        let request = MagicLinkRequest(account: "merchant@example.com", siteAddress: "https://store.example.com", timestamp: now.addingTimeInterval(-30 * 60))
        let harness = makeHarness(request: request)

        // When the account loads
        harness.viewModel.start()
        harness.lookups.complete(with: .success(account))

        // Then the question is shown, and nothing is used before "Log in"
        await eventually { harness.viewModel.state == .confirmation(account) }
        #expect(harness.outcomes.values.isEmpty)
        #expect(harness.analytics.receivedEvents.contains("login_magic_link_account_confirmation_shown"))

        // When the merchant taps "Log in"
        harness.viewModel.logIn()

        // Then the request still counts as the requested account
        #expect(harness.outcomes.values == [.logIn(isRequestedAccount: true)])
    }

    @Test func test_start_when_request_is_dated_in_the_future_then_asks_instead_of_signing_in() async {
        // Given a request dated 5 minutes ahead, as after the clock was changed
        let request = MagicLinkRequest(account: "merchant@example.com", siteAddress: nil, timestamp: now.addingTimeInterval(5 * 60))
        let harness = makeHarness(request: request)

        // When the account loads
        harness.viewModel.start()
        harness.lookups.complete(with: .success(account))

        // Then the question is shown and nothing signs in
        await eventually { harness.viewModel.state == .confirmation(account) }
        #expect(harness.outcomes.values.isEmpty)
    }

    @Test func test_logIn_when_another_account_then_asks_and_logs_in_without_requested_account() async {
        // Given a request for a different account
        let request = MagicLinkRequest(account: "merchant@example.com", siteAddress: "https://store.example.com", timestamp: now.addingTimeInterval(-5 * 60))
        let harness = makeHarness(request: request)

        // When the link's account loads
        harness.viewModel.start()
        harness.lookups.complete(with: .success(otherAccount))

        // Then the question is shown and nothing is used before "Log in"
        await eventually { harness.viewModel.state == .confirmation(otherAccount) }
        #expect(harness.outcomes.values.isEmpty)

        // When the merchant taps "Log in"
        harness.viewModel.logIn()

        // Then the link logs in without the requested account's store address
        #expect(harness.outcomes.values == [.logIn(isRequestedAccount: false)])
    }

    @Test(arguments: [
        DotcomError.invalidToken(),
        DotcomError.unauthorized(),
        DotcomError.unknown(code: "authorization_required", message: nil, data: nil),
        DotcomError.unknown(code: "access_denied", message: nil, data: nil),
        NetworkError.unacceptableStatusCode(statusCode: 401),
        NetworkError.unacceptableStatusCode(statusCode: 403)
    ] as [any Error])
    func test_start_when_token_is_invalid_then_shows_expired(error: any Error) async {
        // Given
        let harness = makeHarness(request: nil)

        // When the lookup fails with an invalid-token error
        harness.viewModel.start()
        harness.lookups.complete(with: .failure(error))

        // Then the link is shown as expired, and the failure is tracked with its error
        await eventually { harness.viewModel.state == .expired }
        #expect(harness.analytics.receivedEvents.contains("login_magic_link_fetch_account_failed"))
        #expect(harness.analytics.receivedProperties.contains { $0["error_domain"] != nil })
    }

    @Test func test_retry_when_lookup_failed_then_shows_failed_and_checks_again_on_retry() async {
        // Given a lookup that fails for a reason other than an invalid token
        let harness = makeHarness(request: nil)
        harness.viewModel.start()
        harness.lookups.complete(with: .failure(NetworkError.unacceptableStatusCode(statusCode: 500)))
        await eventually { harness.viewModel.state == .failed }
        #expect(harness.analytics.receivedEvents.contains("login_magic_link_fetch_account_failed"))

        // When the merchant taps Retry
        harness.viewModel.retry()

        // Then the account is looked up again, and the question is shown
        #expect(harness.viewModel.state == .checking)
        #expect(harness.lookups.count == 2)

        // And another Retry does nothing while that lookup is running
        harness.viewModel.retry()
        #expect(harness.lookups.count == 2)
        #expect(harness.analytics.receivedEvents.contains("login_magic_link_intercept_retry_tapped"))
        harness.lookups.complete(with: .success(otherAccount))
        await eventually { harness.viewModel.state == .confirmation(otherAccount) }
    }

    @Test func test_cancel_when_reply_arrives_later_then_outcome_is_cancelled_only() async throws {
        // Given a check that is still running
        let request = MagicLinkRequest(account: "merchant@example.com", siteAddress: nil, timestamp: now.addingTimeInterval(-5 * 60))
        let harness = makeHarness(request: request)
        harness.viewModel.start()

        // When the merchant cancels and the reply arrives afterwards
        harness.viewModel.cancel()
        harness.lookups.complete(with: .success(account))
        try await Task.sleep(nanoseconds: 50_000_000)

        // Then the late reply does nothing
        #expect(harness.outcomes.values == [.cancelled])
    }

    @Test func test_logIn_when_signed_in_meanwhile_then_link_is_not_used() async {
        // Given the account question is shown
        let harness = makeHarness(request: nil)
        harness.viewModel.start()
        harness.lookups.complete(with: .success(account))
        await eventually { harness.viewModel.state == .confirmation(account) }

        // When someone signs in before the merchant taps "Log in"
        harness.stores.authenticate(credentials: .wpcom(username: "merchant", authToken: "token", siteAddress: "https://store.example.com"))
        harness.viewModel.logIn()

        // Then the link is dropped instead of replacing that session
        #expect(harness.outcomes.values == [.cancelled])
    }

    // MARK: - Helpers

    private func makeHarness(request: MagicLinkRequest?) -> Harness {
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: false))
        let lookups = AccountLookups()
        stores.whenReceivingAction(ofType: JetpackConnectionAction.self) { action in
            if case let .loadWPComAccount(_, onCompletion) = action {
                lookups.record(onCompletion)
            }
        }
        let outcomes = Outcomes()
        let analytics = MockAnalyticsProvider()
        let viewModel = MagicLinkLoginViewModel(token: "token",
                                                request: request,
                                                stores: stores,
                                                analytics: WooAnalytics(analyticsProvider: analytics),
                                                now: { self.now },
                                                onOutcome: { outcomes.values.append($0) })
        return Harness(viewModel: viewModel, lookups: lookups, outcomes: outcomes, stores: stores, analytics: analytics)
    }

    /// Polls on the main actor until `condition` holds, failing the test after a short timeout.
    private func eventually(_ condition: @MainActor () -> Bool) async {
        var attempts = 0
        while !condition(), attempts < 200 {
            attempts += 1
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(condition())
    }
}

// MARK: - Test doubles

@MainActor
private struct Harness {
    let viewModel: MagicLinkLoginViewModel
    let lookups: AccountLookups
    let outcomes: Outcomes
    let stores: MockStoresManager
    let analytics: MockAnalyticsProvider
}

@MainActor
private final class AccountLookups {
    private var completions: [@Sendable (Result<Account, Error>) -> Void] = []

    var count: Int {
        completions.count
    }

    func record(_ completion: @escaping @Sendable (Result<Account, Error>) -> Void) {
        completions.append(completion)
    }

    /// Replies to the most recent lookup.
    func complete(with result: Result<Account, Error>) {
        completions.last?(result)
    }
}

@MainActor
private final class Outcomes {
    var values: [MagicLinkLoginViewModel.Outcome] = []
}
