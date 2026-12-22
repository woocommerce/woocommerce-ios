import Experiments
import Foundation
import Networking
import Synchronization

/// Resolves each flag as override, then last fetched value, then compiled default.
public final class FetchedFeatureFlagService: FeatureFlagService, Sendable {
    private struct State {
        var remote: FeatureFlagRemoteProtocol
        var fetched: [String: Bool]
        var inFlight: Task<Void, Never>?
        /// `nil` until a fetch succeeds for the current login state.
        var lastSuccessfulFetch: Date?
    }

    /// Builds the remote for a login state: authenticated with a network, anonymous with `nil`.
    private let makeRemote: @Sendable (Network?) -> FeatureFlagRemoteProtocol
    private let defaults: FeatureFlagService & Sendable
    private let overrideStore: (FeatureFlagOverrideStore & Sendable)?
    nonisolated(unsafe) private let userDefaults: UserDefaults
    private let currentDate: @Sendable () -> Date
    private let onFetchFailed: @Sendable (RemoteConfigFetchFailure) -> Void
    private let state: Mutex<State>

    public init(makeRemote: @escaping @Sendable (Network?) -> FeatureFlagRemoteProtocol,
                defaults: FeatureFlagService & Sendable,
                overrideStore: (FeatureFlagOverrideStore & Sendable)?,
                userDefaults: UserDefaults = .standard,
                currentDate: @escaping @Sendable () -> Date = { Date() },
                onFetchFailed: @escaping @Sendable (RemoteConfigFetchFailure) -> Void = { _ in }) {
        self.makeRemote = makeRemote
        self.defaults = defaults
        self.overrideStore = overrideStore
        self.userDefaults = userDefaults
        self.currentDate = currentDate
        self.onFetchFailed = onFetchFailed
        let saved = userDefaults.dictionary(forKey: Constants.savedFlagsKey) as? [String: Bool]
        state = Mutex(State(remote: makeRemote(nil), fetched: saved ?? [:]))
    }

    public func isFeatureFlagEnabled(_ featureFlag: FeatureFlag) -> Bool {
        if let override = overrideStore?.overrideValue(for: featureFlag) {
            return override
        }
        if let fetched = state.withLock({ $0.fetched[featureFlag.rawValue] }) {
            return fetched
        }
        return defaults.isFeatureFlagEnabled(featureFlag)
    }

    /// Fetches unless the last success is under 5 minutes old, or joins the fetch already running.
    public func refresh() async {
        await state.withLock({ startFetchIfNeeded(&$0) })?.value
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
    convenience init(defaults: FeatureFlagService & Sendable,
                     overrideStore: (FeatureFlagOverrideStore & Sendable)?,
                     onFetchFailed: @escaping @Sendable (RemoteConfigFetchFailure) -> Void) {
        self.init(makeRemote: { network in
            FeatureFlagRemote(network: network ?? AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil))
        }, defaults: defaults, overrideStore: overrideStore, onFetchFailed: onFetchFailed)
    }

    /// Never fetches and saves to a throwaway store, so the unit-test host doesn't depend on the server.
    static func offline(defaults: FeatureFlagService & Sendable, overrideStore: (FeatureFlagOverrideStore & Sendable)?) -> FetchedFeatureFlagService {
        FetchedFeatureFlagService(makeRemote: { _ in OfflineFeatureFlagRemote() },
                                  defaults: defaults,
                                  overrideStore: overrideStore,
                                  userDefaults: UserDefaults(suiteName: Constants.offlineSuiteName) ?? .standard)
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
    func startLoginState(remote: FeatureFlagRemoteProtocol, clearingSaved: Bool) {
        state.withLock { state in
            state.remote = remote
            // A cancelled fetch never saves its flags, so they can't leak into the new login state.
            state.inFlight?.cancel()
            state.inFlight = nil
            state.lastSuccessfulFetch = nil
            if clearingSaved {
                state.fetched = [:]
                userDefaults.removeObject(forKey: Constants.savedFlagsKey)
            }
            _ = startFetchIfNeeded(&state)
        }
    }

    private func startFetchIfNeeded(_ state: inout State) -> Task<Void, Never>? {
        if let inFlight = state.inFlight {
            return inFlight
        }
        let now = currentDate()
        if let last = state.lastSuccessfulFetch {
            let elapsed = now.timeIntervalSince(last)
            guard elapsed < 0 || elapsed >= Constants.minimumFetchInterval else {
                return nil
            }
        }
        let remote = state.remote
        let task = Task { await fetch(remote: remote, startedAt: now) }
        state.inFlight = task
        return task
    }

    func fetch(remote: FeatureFlagRemoteProtocol, startedAt: Date) async {
        let result: Result<[String: Bool], Error>
        do {
            result = .success(try await remote.loadFeatureFlagValues())
        } catch {
            result = .failure(error)
        }
        let failure: RemoteConfigFetchFailure? = state.withLock { state in
            guard !Task.isCancelled else {
                return nil
            }
            state.inFlight = nil
            switch result {
            case .success(let flags):
                state.fetched = flags
                state.lastSuccessfulFetch = startedAt
                userDefaults.set(flags, forKey: Constants.savedFlagsKey)
                return nil
            case .failure(let error):
                return RemoteConfigService.failure(for: error)
            }
        }
        if let failure {
            onFetchFailed(failure)
        }
    }
}

fileprivate enum Constants {
    // Not keyed by app version: early reads after an update use the previous version's values.
    static let savedFlagsKey = "fetched-feature-flags"
    static let offlineSuiteName = "offline-feature-flags"
    static let minimumFetchInterval: TimeInterval = 5 * 60
}
