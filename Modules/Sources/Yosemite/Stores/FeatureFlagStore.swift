import Foundation
import Networking
import Storage

public final class FeatureFlagStore: Store {
    private let remote: FeatureFlagRemoteProtocol
    private let overrideStore: RemoteFeatureFlagOverrideStore?
    private let cache = Cache()
    private let cacheMaxAge: TimeInterval
    private let currentDate: @MainActor @Sendable () -> Date

    @MainActor
    private final class Cache {
        var flags: [RemoteFeatureFlag: Bool]?
        var timestamp: Date?

        nonisolated init() {}
    }

    init(dispatcher: Dispatcher,
         storageManager: StorageManagerType,
         network: Network,
         remote: FeatureFlagRemoteProtocol,
         overrideStore: RemoteFeatureFlagOverrideStore? = nil,
         cacheMaxAge: TimeInterval = 24 * 60 * 60,
         currentDate: @escaping @MainActor @Sendable () -> Date = { Date() }) {
        self.remote = remote
        self.cacheMaxAge = cacheMaxAge
        self.currentDate = currentDate
        self.overrideStore = overrideStore
        super.init(dispatcher: dispatcher, storageManager: storageManager, network: network)
    }

    override public convenience init(dispatcher: Dispatcher,
                                     storageManager: StorageManagerType,
                                     network: Network) {
        self.init(dispatcher: dispatcher,
                  storageManager: storageManager,
                  network: network,
                  remote: FeatureFlagRemote(network: network),
                  overrideStore: nil)
    }

    public convenience init(dispatcher: Dispatcher,
                            storageManager: StorageManagerType,
                            network: Network,
                            overrideStore: RemoteFeatureFlagOverrideStore?) {
        self.init(dispatcher: dispatcher,
                  storageManager: storageManager,
                  network: network,
                  remote: FeatureFlagRemote(network: network),
                  overrideStore: overrideStore)
    }

    // MARK: - Actions

    /// Registers for supported Actions.
    ///
    override public func registerSupportedActions(in dispatcher: Dispatcher) {
        dispatcher.register(processor: self, for: FeatureFlagAction.self)
    }

    /// Receives and executes Actions.
    /// - Parameters:
    ///   - action: An action to handle. Must be a `FeatureFlagAction`
    ///
    override public func onAction(_ action: Action) {
        guard let action = action as? FeatureFlagAction else {
            assertionFailure("FeatureFlagStore received an unsupported action")
            return
        }

        switch action {
        case let .isRemoteFeatureFlagEnabled(featureFlag, defaultValue, useCache, completion):
            isRemoteFeatureFlagEnabled(featureFlag, defaultValue: defaultValue, useCache: useCache, completion: completion)
        case let .loadRemoteFeatureFlagsInEffect(completion):
            completion(remoteFeatureFlagsInEffect)
        }
    }
}

// MARK: - Services
//
private extension FeatureFlagStore {

    /// Mirrors exactly what `isRemoteFeatureFlagEnabled` would consult, so a report built from this can never
    /// contradict the values the app is actually acting on: `nil` unless a fetch succeeded and has not aged out.
    var remoteFeatureFlagsInEffect: [RemoteFeatureFlag: Bool]? {
        // Dispatcher delivers actions on the main thread. Cache hits must complete synchronously.
        MainActor.assumeIsolated { [cache, currentDate, cacheMaxAge] in
            guard let timestamp = cache.timestamp, currentDate().timeIntervalSince(timestamp) < cacheMaxAge else {
                return nil
            }
            return cache.flags
        }
    }

    func isRemoteFeatureFlagEnabled(_ featureFlag: RemoteFeatureFlag,
                                    defaultValue: Bool,
                                    useCache: Bool,
                                    completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        // Check for override first
        if let overrideValue = overrideStore?.overrideValue(for: featureFlag) {
            MainActor.assumeIsolated { completion(overrideValue) }
            return
        }

        if useCache, let cachedFlags = remoteFeatureFlagsInEffect {
            MainActor.assumeIsolated { completion(cachedFlags[featureFlag] ?? defaultValue) }
            return
        }

        Task { @MainActor [remote, cache, currentDate] in
            do {
                let featureFlags = try await remote.loadAllFeatureFlags()
                cache.flags = featureFlags
                cache.timestamp = currentDate()
                completion(featureFlags[featureFlag] ?? defaultValue)
            } catch {
                DDLogError("⛔️ FeatureFlagStore: Failed to load feature flags with error: \(error)")
                completion(defaultValue)
            }
        }
    }
}
