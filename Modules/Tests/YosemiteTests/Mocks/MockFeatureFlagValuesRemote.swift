import Foundation
import Networking
import Synchronization
import Testing

final class MockFeatureFlagValuesRemote: FeatureFlagRemoteProtocol, @unchecked Sendable {
    private struct State {
        var result: Result<[String: Bool], Error> = .success([:])
        var invocationCount = 0
    }

    private let state = Mutex(State())

    /// Runs after an invocation is recorded and before the result returns, to hold a fetch in flight.
    var onLoad: (@Sendable () async -> Void)?

    var invocationCount: Int {
        state.withLock { $0.invocationCount }
    }

    func whenLoading(thenReturn result: Result<[String: Bool], Error>) {
        state.withLock { $0.result = result }
    }

    func loadFeatureFlagValues() async throws -> [String: Bool] {
        state.withLock { $0.invocationCount += 1 }
        await onLoad?()
        return try state.withLock { $0.result }.get()
    }

    func loadAllFeatureFlags() async throws -> [RemoteFeatureFlag: Bool] {
        Issue.record("FetchedFeatureFlagService should only load raw values.")
        return [:]
    }
}
