import Experiments
import Foundation
import Networking
import Synchronization

/// Resolves each flag as override, then last fetched value, then compiled default.
public final class FetchedFeatureFlagService: FeatureFlagService, Sendable {
    private struct State {
        var remote: FeatureFlagRemoteProtocol
        var fetched: [String: Bool]
        /// Bumped on login and logout, so a response for an earlier login state is discarded.
        var generation = 0
        var inFlight: Task<RemoteConfigFetchFailure?, Never>?
        /// `nil` until a fetch succeeds for the current login state.
        var lastSuccessfulFetch: Date?
    }

    /// Builds the remote for a login state: authenticated with a network, anonymous with `nil`.
    private let makeRemote: @Sendable (Network?) -> FeatureFlagRemoteProtocol
    private let remoteKey: @Sendable (FeatureFlag) -> String?
    private let defaults: FeatureFlagService & Sendable
    private let overrideStore: (FeatureFlagOverrideStore & Sendable)?
    // Thread-safe but not `Sendable` in the SDK.
    nonisolated(unsafe) private let userDefaults: UserDefaults
    private let currentDate: @Sendable () -> Date
    private let state: Mutex<State>

    public init(makeRemote: @escaping @Sendable (Network?) -> FeatureFlagRemoteProtocol,
                remoteKey: @escaping @Sendable (FeatureFlag) -> String? = { $0.remoteKey },
                defaults: FeatureFlagService & Sendable,
                overrideStore: (FeatureFlagOverrideStore & Sendable)?,
                userDefaults: UserDefaults = .standard,
                currentDate: @escaping @Sendable () -> Date = { Date() }) {
        self.makeRemote = makeRemote
        self.remoteKey = remoteKey
        self.defaults = defaults
        self.overrideStore = overrideStore
        self.userDefaults = userDefaults
        self.currentDate = currentDate
        let saved = userDefaults.dictionary(forKey: Self.savedFlagsKey) as? [String: Bool]
        state = Mutex(State(remote: makeRemote(nil), fetched: saved ?? [:]))
    }

    public func isFeatureFlagEnabled(_ featureFlag: FeatureFlag) -> Bool {
        if let override = overrideStore?.overrideValue(for: featureFlag) {
            return override
        }
        if let key = remoteKey(featureFlag), let fetched = state.withLock({ $0.fetched[key] }) {
            return fetched
        }
        return defaults.isFeatureFlagEnabled(featureFlag)
    }

    /// Fetches unless the last success is under 5 minutes old, or joins the fetch already running.
    /// - Returns: the failure, or `nil` on success or a throttled skip.
    @discardableResult
    public func refresh() async -> RemoteConfigFetchFailure? {
        guard let task = state.withLock({ startFetchIfNeeded(&$0) }) else {
            return nil
        }
        return await task.value
    }

    /// Keeps the saved flags until the account's own fetch lands.
    public func startLoggedInState(network: Network) {
        startLoginState(remote: makeRemote(network), clearingSaved: false)
    }

    /// Drops the previous account's flags straight away.
    public func startLoggedOutState() {
        startLoginState(remote: makeRemote(nil), clearingSaved: true)
    }
}

public extension FetchedFeatureFlagService {
    /// Anonymous until the first login state starts.
    convenience init(defaults: FeatureFlagService & Sendable, overrideStore: (FeatureFlagOverrideStore & Sendable)?) {
        self.init(makeRemote: { network in
            FeatureFlagRemote(network: network ?? AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil))
        }, defaults: defaults, overrideStore: overrideStore)
    }

    /// Never fetches and saves to a throwaway store, so the unit-test host doesn't depend on the server.
    static func offline(defaults: FeatureFlagService & Sendable, overrideStore: (FeatureFlagOverrideStore & Sendable)?) -> FetchedFeatureFlagService {
        FetchedFeatureFlagService(makeRemote: { _ in OfflineFeatureFlagRemote() },
                                  defaults: defaults,
                                  overrideStore: overrideStore,
                                  userDefaults: UserDefaults(suiteName: "offline-feature-flags") ?? .standard)
    }
}

private struct OfflineFeatureFlagRemote: FeatureFlagRemoteProtocol {
    func loadAllFeatureFlags() async throws -> [RemoteFeatureFlag: Bool] {
        throw URLError(.notConnectedToInternet)
    }

    func loadFeatureFlagValues() async throws -> [String: Bool] {
        throw URLError(.notConnectedToInternet)
    }
}

private extension FetchedFeatureFlagService {
    // Not keyed by app version: early reads after an update use the previous version's values.
    static let savedFlagsKey = "fetched-feature-flags"
    static let minimumFetchInterval: TimeInterval = 5 * 60

    func startLoginState(remote: FeatureFlagRemoteProtocol, clearingSaved: Bool) {
        state.withLock { state in
            state.remote = remote
            state.generation += 1
            state.inFlight = nil
            state.lastSuccessfulFetch = nil
            if clearingSaved {
                state.fetched = [:]
                userDefaults.removeObject(forKey: Self.savedFlagsKey)
            }
            _ = startFetchIfNeeded(&state)
        }
    }

    private func startFetchIfNeeded(_ state: inout State) -> Task<RemoteConfigFetchFailure?, Never>? {
        if let inFlight = state.inFlight {
            return inFlight
        }
        let now = currentDate()
        if let last = state.lastSuccessfulFetch {
            let elapsed = now.timeIntervalSince(last)
            guard elapsed < 0 || elapsed >= Self.minimumFetchInterval else {
                return nil
            }
        }
        let (remote, generation) = (state.remote, state.generation)
        let task = Task { await fetch(remote: remote, generation: generation, startedAt: now) }
        state.inFlight = task
        return task
    }

    func fetch(remote: FeatureFlagRemoteProtocol, generation: Int, startedAt: Date) async -> RemoteConfigFetchFailure? {
        let result: Result<[String: Bool], Error>
        do {
            result = .success(try await remote.loadFeatureFlagValues())
        } catch {
            result = .failure(error)
        }
        return state.withLock { state in
            guard state.generation == generation else {
                return nil
            }
            state.inFlight = nil
            switch result {
            case .success(let flags):
                state.fetched = flags
                state.lastSuccessfulFetch = startedAt
                userDefaults.set(flags, forKey: Self.savedFlagsKey)
                return nil
            case .failure(let error):
                return RemoteConfigService.failure(for: error)
            }
        }
    }
}
