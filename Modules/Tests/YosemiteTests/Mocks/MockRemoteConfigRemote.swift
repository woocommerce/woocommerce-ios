import Foundation
import Networking
import Synchronization

final class MockRemoteConfigRemote: RemoteConfigRemoteProtocol, @unchecked Sendable {
    private struct State {
        var result: Result<Data, Error> = .success(Data("{}".utf8))
        var invocations: [(identifier: String, marketingVersion: String)] = []
    }

    private let state = Mutex(State())

    /// Runs after an invocation is recorded and before the result returns, to hold a fetch in flight.
    var onLoadConfig: (@Sendable () async -> Void)?

    var invocations: [(identifier: String, marketingVersion: String)] {
        state.withLock { $0.invocations }
    }

    func whenLoadingConfig(thenReturn result: Result<Data, Error>) {
        state.withLock { $0.result = result }
    }

    func loadConfig(identifier: String, marketingVersion: String) async throws -> Data {
        state.withLock { $0.invocations.append((identifier, marketingVersion)) }
        await onLoadConfig?()
        return try state.withLock { $0.result }.get()
    }
}
