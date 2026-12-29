import Combine
import Foundation
import os

/// A store that refuses the app's requests for a reason only the merchant can fix on their site.
///
public struct StoreConnectionError: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// Jetpack's `rest_invalid_signature`: the site couldn't verify the signature of a tunneled request.
        case invalidSignature

        /// The store's own rules refuse the application password of a site signed in without WordPress.com.
        case applicationPasswordRejected(ApplicationPasswordRejection)
    }

    public let siteID: Int64
    public let reason: Reason

    public init(siteID: Int64, reason: Reason) {
        self.siteID = siteID
        self.reason = reason
    }
}

/// Read-only access to the store currently affected by a connection error.
///
public protocol StoreConnectionErrorMonitoring {
    /// The error of the store currently affected, or `nil` when no store is affected.
    ///
    var connectionError: StoreConnectionError? { get }

    /// Emits the error on the main queue on every change, starting with the current value.
    ///
    @MainActor var connectionErrorPublisher: AnyPublisher<StoreConnectionError?, Never> { get }
}

public extension StoreConnectionErrorMonitoring {
    /// Identifier of the store currently affected, or `nil` when no store is affected.
    ///
    var affectedSiteID: Int64? {
        connectionError?.siteID
    }
}

/// Write-only counterpart used by the networking layer to report the outcome of a request.
///
protocol StoreConnectionErrorRecording: Sendable {
    /// Records that a request for the given store was rejected with `rest_invalid_signature`.
    ///
    func recordInvalidSignature(siteID: Int64)

    /// Records that the given store refused the application password it was asked about.
    ///
    func recordApplicationPasswordRejection(_ rejection: ApplicationPasswordRejection, siteID: Int64)

    /// Records that a request for the given store succeeded, clearing any error recorded for it.
    ///
    func recordSuccessfulConnection(siteID: Int64)
}

/// App-wide holder for a store that refuses our requests for a reason on the merchant's own site: Jetpack's
/// `rest_invalid_signature` error, or an application password refused by the store's rules.
///
/// The app cannot fix either and cannot retry its way out of them. They are recorded here so the app can stop
/// syncing in the background and tell the merchant what is going on instead of failing silently.
///
/// The state is keyed by site so it only affects the store that is actually unreachable, and it clears
/// itself as soon as a request to that store succeeds again — through the Jetpack tunnel, or directly for a
/// site signed in without WordPress.com — with no manual reset once the merchant fixes their site. Not
/// persisted: a relaunch starts clean and re-detects if the store is still unreachable.
///
public final class StoreConnectionErrorMonitor: StoreConnectionErrorMonitoring, StoreConnectionErrorRecording, Sendable {
    public static let shared = StoreConnectionErrorMonitor()

    /// The value itself, guarded by a lock because the networking layer writes it from whatever queue a
    /// response arrives on while the app reads it from the main thread.
    ///
    private let storedError = OSAllocatedUnfairLock<StoreConnectionError?>(initialState: nil)

    /// The notification channel. It belongs to the main actor because a Combine subject is not
    /// `Sendable`; every announcement is queued from inside the lock, so the main queue receives the
    /// changes in the order they were applied and what it last announces always matches `connectionError`.
    ///
    @MainActor private let subject = CurrentValueSubject<StoreConnectionError?, Never>(nil)

    init() {}

    public var connectionError: StoreConnectionError? {
        storedError.withLock { $0 }
    }

    @MainActor
    public var connectionErrorPublisher: AnyPublisher<StoreConnectionError?, Never> {
        subject.receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    func recordInvalidSignature(siteID: Int64) {
        record(StoreConnectionError(siteID: siteID, reason: .invalidSignature))
    }

    func recordApplicationPasswordRejection(_ rejection: ApplicationPasswordRejection, siteID: Int64) {
        record(StoreConnectionError(siteID: siteID, reason: .applicationPasswordRejected(rejection)))
    }

    func recordSuccessfulConnection(siteID: Int64) {
        updateError(to: nil) { $0?.siteID == siteID }
    }
}

private extension StoreConnectionErrorMonitor {
    func record(_ error: StoreConnectionError) {
        updateError(to: error) { $0 != error }
    }

    /// Applies a change only when `shouldUpdate` accepts the current value, and queues its announcement in
    /// the same breath.
    ///
    /// The announcement is queued inside the critical section on purpose. Two requests to the same store
    /// can finish at once, and queueing after unlocking lets their sends overtake each other, leaving the
    /// publisher's last value disagreeing with `connectionError`. Subscribers never run here: the send runs
    /// later on the main queue, so holding the lock cannot reach anyone else's code.
    ///
    func updateError(to newValue: StoreConnectionError?, if shouldUpdate: @Sendable (StoreConnectionError?) -> Bool) {
        storedError.withLock { storedError in
            guard shouldUpdate(storedError) else {
                return
            }
            storedError = newValue
            DispatchQueue.main.async {
                self.subject.send(newValue)
            }
        }
    }
}
