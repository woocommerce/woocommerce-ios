import Foundation
import os

/// Lets one application password creation run at a time for each site and account, across every `RequestProcessor`.
///
/// Each `AlamofireNetwork` has its own `RequestProcessor`, but they all save the password in the same keychain slot.
/// Without this gate, networks that need a password at the same moment each create one, and some requests then go out
/// with a password the site rejects.
///
/// Callers create the password themselves between `join(key:)` and `finish(key:with:)`, so the non-`Sendable`
/// authenticator never leaves the caller's isolation.
final class ApplicationPasswordCreationGate: Sendable {
    static let shared = ApplicationPasswordCreationGate()

    private typealias Waiter = CheckedContinuation<Result<Void, Error>?, Never>

    private struct State {
        /// Keys with a running creation, and the callers waiting for its result.
        var waiting: [String: [Waiter]] = [:]
        /// When the last successful creation for each key finished.
        var lastSuccess: [String: ContinuousClock.Instant] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Callers waiting for a creation that another caller started. Lets tests wait for a caller to join.
    var joinedCallers: Int {
        state.withLock { $0.waiting.values.reduce(0) { $0 + $1.count } }
    }

    /// Waits for the creation already running for `key` and returns its result.
    ///
    /// Returns `nil` when no creation is running. The caller then owns the creation for `key`,
    /// and must call `finish(key:with:)` once it ends, whatever the outcome.
    func join(key: String) async -> Result<Void, Error>? {
        await withCheckedContinuation { (waiter: Waiter) in
            // Checking for a running creation and joining it happen under one lock, so its result can't be missed.
            let joined = state.withLock { state in
                guard state.waiting[key] != nil else {
                    state.waiting[key] = []
                    return false
                }
                state.waiting[key]?.append(waiter)
                return true
            }
            if !joined {
                waiter.resume(returning: nil)
            }
        }
    }

    /// Ends the creation for `key` and passes its result to every caller that joined it.
    func finish(key: String, with result: Result<Void, Error>) {
        let waiters = state.withLock { state in
            if case .success = result {
                state.lastSuccess[key] = .now
            }
            return state.waiting.removeValue(forKey: key) ?? []
        }
        waiters.forEach { $0.resume(returning: result) }
    }

    /// Whether a creation for `key` succeeded after `instant`.
    ///
    /// The key identifies the site and account, so the password that creation saved belongs to them.
    func hasSucceeded(key: String, since instant: ContinuousClock.Instant) -> Bool {
        state.withLock { state in
            guard let lastSuccess = state.lastSuccess[key] else {
                return false
            }
            return lastSuccess >= instant
        }
    }
}
