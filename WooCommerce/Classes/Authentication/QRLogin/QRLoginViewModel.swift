import Foundation
import Observation
import WordPressAuthenticator

/// Drives the QR-login flow once the user has scanned a self-hosted or wp.com
/// payload. Owns the state machine — the UI layer just observes `state` and
/// renders accordingly.
///
/// State transitions:
///
///   confirmStore ─confirmStore()→ idle
///   idle ─start()→ authenticating ─/scan ok→ numberMatch ─poll terminal approved→ authenticating ─/exchange ok→ done
///                                                       ↘ poll terminal !approved | transient × 4 → error
///        ↘ scan fails → error
///
/// `/exchange` resolves to `done` for the self-hosted flow (the merchant is
/// fully signed in) or `handedOff` for wp.com (the magic link was opened in an
/// in-app browser; sign-in completes via the magic-login redirect, not here).
///
/// Retry semantics:
///   - error during scan   → retry runs scan again.
///   - error during poll   → retry resumes polling (same session_id + token_hash).
///   - error during exchange → retry runs exchange again with the retained grant
///     only if `/exchange` itself failed before an AP was minted.
///   - non-retryable error → primary CTA is "Scan a new code" — surfaced via
///     `error.primaryAction == .scanAgain`. If `retry()` is invoked for one of
///     those errors, it starts a fresh scan rather than reusing retained state.
@MainActor
@Observable
final class QRLoginViewModel {

    enum State: Equatable {
        /// Waiting for the merchant to accept the store's address. Nothing is sent to the store before that.
        case confirmStore(siteAddress: String)
        case idle
        case authenticating
        case numberMatch(scan: QRLoginScanResult)
        /// Self-hosted sign-in completed — the app can proceed to the store picker.
        case done
        /// wp.com magic link handed to an in-app browser — sign-in completes
        /// asynchronously via the magic-login redirect, so the QR-login surface
        /// must not route to the store picker itself.
        case handedOff
        case error(QRLoginUserFacingError)
    }

    private(set) var state: State

    /// Subtitle for the number-match screen. Convenience derived from `state`
    /// to keep the SwiftUI binding terse.
    var numberMatchSubtitle: QRLoginNumberMatchSubtitle? {
        if case let .numberMatch(scan) = state {
            return scan.subtitle
        }
        return nil
    }

    private let strategy: QRLoginStrategy
    private let analytics: QRLoginAnalyticsTracking
    private let pollIntervalSeconds: TimeInterval

    /// The run in progress: scan, poll and exchange, or the phases a retry repeats.
    /// Held so leaving the screen can cancel all of it.
    private var flowTask: Task<Void, Never>?

    /// Last successful scan; held so a poll-retry resumes against the same
    /// session.
    private var lastScan: QRLoginScanResult?

    /// Last approved grant; held so an exchange-retry doesn't re-run scan or
    /// poll.
    private var lastGrant: String?

    /// Both the Cancel button and the screen going away call `cancel()`, but the store is only declined once.
    private var hasTrackedDeclinedStore = false

    /// - Parameter siteAddressToConfirm: when set, the merchant has to accept this address before the flow starts.
    init(strategy: QRLoginStrategy,
         siteAddressToConfirm: String? = nil,
         analytics: QRLoginAnalyticsTracking? = nil,
         pollIntervalSeconds: TimeInterval = 2.0) {
        self.strategy = strategy
        self.state = siteAddressToConfirm.map { .confirmStore(siteAddress: $0) } ?? .idle
        // `DefaultQRLoginAnalyticsTracking()` is @MainActor-isolated, so it
        // can't be a default parameter expression (those are evaluated in
        // the caller's context). The view model is @MainActor so constructing
        // it in the body is fine.
        let analytics = analytics ?? DefaultQRLoginAnalyticsTracking()
        self.analytics = analytics
        self.pollIntervalSeconds = pollIntervalSeconds

        analytics.setFlow(.loginQR)
        if siteAddressToConfirm != nil {
            analytics.trackStep(.qrConfirmStore)
        }
    }

    /// The merchant accepted the store's address.
    func confirmStore() async {
        guard case .confirmStore = state else { return }
        analytics.trackClick(.submit)
        state = .idle
        await start()
    }

    /// Kicks the flow off from `idle`. Idempotent — calling `start()` while
    /// already running, or before the store is accepted, is a no-op.
    func start() async {
        guard state == .idle || isErrorState else { return }
        await run { await $0.runScan() }
    }

    /// Re-runs the failed phase.
    func retry() async {
        guard case .error(let error) = state else { return }

        guard error.primaryAction == .retryFailedPhase else {
            await run { await $0.runScan() }
            return
        }

        analytics.trackClick(.qrRetry)

        await run { viewModel in
            switch error.phase {
            case .scan, .prelude, .postExchange:
                await viewModel.runScan()
            case .poll:
                guard let lastScan = viewModel.lastScan else {
                    await viewModel.runScan()
                    return
                }
                await viewModel.runPolling(scan: lastScan)
            case .exchange:
                guard let lastGrant = viewModel.lastGrant else {
                    await viewModel.runScan()
                    return
                }
                await viewModel.runExchange(grant: lastGrant)
            }
        }
    }

    /// Cancel from number-match. Stops client-side polling and
    /// returns to idle — **no server call**. The server keeps the session in
    /// `scanned` until its 90-second window elapses; the matching browser
    /// polls itself into the "denied" terminal state.
    func cancelFromNumberMatch() {
        guard case .numberMatch = state else { return }
        analytics.trackClick(.qrCancelNumberMatch)
        cancel()
    }

    /// Cancels the run in progress, whatever its phase, without making a server call. Idempotent.
    ///
    /// Invoked both by the explicit number-match Cancel button and by the host
    /// view's `.onDisappear`: navigating back / swipe-back tears the view down
    /// without routing through the Cancel button, and the host's `.task`
    /// cancellation does not reach `flowTask`, which is unstructured. Without
    /// this, a request that finishes after the merchant left would carry on and
    /// sign them in "from nowhere".
    ///
    /// A run that already ended keeps its state: `.handedOff` is still needed
    /// while the magic-link screens cover the host, and an error stays on screen.
    func cancel() {
        flowTask?.cancel()
        flowTask = nil
        switch state {
        case .authenticating, .numberMatch:
            state = .idle
        case .confirmStore:
            // The question stays, as the caller closes the screen.
            if hasTrackedDeclinedStore == false {
                hasTrackedDeclinedStore = true
                analytics.trackClick(.dismiss)
            }
        case .idle, .done, .handedOff, .error:
            break
        }
    }
}

// MARK: - Internal pipeline

private extension QRLoginViewModel {

    var isErrorState: Bool {
        if case .error = state { return true }
        return false
    }

    /// Runs `phases` in a task that `cancel()` can stop, and waits for it so callers see the final state.
    /// Every phase checks for cancellation after each wait, before it changes the state or goes on.
    func run(_ phases: @escaping @MainActor (QRLoginViewModel) async -> Void) async {
        flowTask?.cancel()
        let task = Task {
            guard Task.isCancelled == false else { return }
            await phases(self)
        }
        flowTask = task
        await task.value
    }

    func runScan() async {
        setAuthenticatingIfNeeded()
        let result = await strategy.scan()
        guard Task.isCancelled == false else { return }
        switch result {
        case .success(let scan):
            lastScan = scan
            state = .numberMatch(scan: scan)
            analytics.trackStep(.qrNumberMatch)
            await runPolling(scan: scan)
        case .failure(let error):
            surface(error: error)
        }
    }

    func runPolling(scan: QRLoginScanResult) async {
        // Resume number-match presentation when retrying poll.
        if state != .numberMatch(scan: scan) {
            state = .numberMatch(scan: scan)
            analytics.trackStep(.qrNumberMatch)
        }

        let loop = QRLoginPollingLoop(
            protocol_: strategy.protocol_,
            pollInterval: pollIntervalSeconds,
            attempt: strategy.makePollAttempt()
        )

        let outcome = await loop.run()
        guard Task.isCancelled == false else { return }
        switch outcome {
        case .approved(let grant):
            lastGrant = grant
            await runExchange(grant: grant)
        case .error(let error):
            surface(error: error)
        case .cancelled:
            break
        }
    }

    func runExchange(grant: String) async {
        setAuthenticatingIfNeeded()
        let result = await strategy.exchange(grant: grant)
        guard Task.isCancelled == false else { return }
        switch result {
        case .success(.authenticated):
            state = .done
        case .success(.magicLinkHandedOff):
            state = .handedOff
        case .failure(let error):
            surface(error: error)
        }
    }

    func setAuthenticatingIfNeeded() {
        if state != .authenticating {
            state = .authenticating
            analytics.trackStep(.qrAuthenticating)
        }
    }

    func surface(error: QRLoginUserFacingError) {
        state = .error(error)
        analytics.trackStep(.qrError)
        analytics.trackFailure(QRLoginAnalyticsFailure.failureString(for: error))
    }
}
