import Foundation
import Networking
import Synchronization

public protocol RemoteConfigProviding: Sendable {
    func value<Value>(for key: RemoteConfigKey<Value>) -> Value
}

public enum RemoteConfigFetchFailure: Equatable, Sendable {
    case httpStatus(Int)
    case unknownIdentifier
    /// A wpcom error with a JSON body, which loses its HTTP status on the way.
    case apiError(code: String)
    case decoding
    /// Connectivity and any other error that is not worth reporting.
    case other
}

/// Holds remote config values, resolved per key as override, then last fetched value, then default.
public final class RemoteConfigService: RemoteConfigProviding {
    private struct State {
        var fetched: RemoteConfigValues?
        var overrides: RemoteConfigValues
        var isFetching = false
        var lastSuccessfulFetch: Date?
    }

    private let remote: MobileConfigRemoteProtocol
    private let identifier: String
    private let fetchedStore: FetchedConfigStore
    private let overrideStore: RemoteConfigOverrideStore?
    private let currentDate: @Sendable () -> Date
    private let state: Mutex<State>

    public init(remote: MobileConfigRemoteProtocol,
                identifier: String,
                fetchedStore: FetchedConfigStore,
                overrideStore: RemoteConfigOverrideStore? = nil,
                currentDate: @escaping @Sendable () -> Date = { Date() }) {
        self.remote = remote
        self.identifier = identifier
        self.fetchedStore = fetchedStore
        self.overrideStore = overrideStore
        self.currentDate = currentDate
        state = Mutex(State(fetched: fetchedStore.config, overrides: overrideStore?.overrides ?? [:]))
    }

    public func value<Value>(for key: RemoteConfigKey<Value>) -> Value {
        Value(remoteConfigValue: value(for: AnyRemoteConfigKey(key))) ?? key.defaultValue
    }

    /// The override, then the fetched value, then the default, skipping values of the wrong type.
    public func value(for key: AnyRemoteConfigKey) -> RemoteConfigValue {
        let (overrides, fetched) = state.withLock { ($0.overrides, $0.fetched) }
        for (layer, values) in [("override", overrides), ("fetched", fetched ?? [:])] {
            guard let value = values[key.wireName] else {
                continue
            }
            if let value = key.convert(value) {
                return value
            }
            DDLogWarn("⚠️ Remote config ignored \(layer) value of the wrong type for \(key.wireName)")
        }
        return key.defaultValue
    }

    /// The values last fetched for this marketing version.
    public var fetchedConfig: RemoteConfigValues? {
        state.withLock { $0.fetched }
    }

    /// The stored overrides, including values of the wrong type.
    public var overrides: RemoteConfigValues {
        state.withLock { $0.overrides }
    }

    /// `nil` removes the key's override. Does nothing without an override store.
    public func setOverride(_ value: RemoteConfigValue?, forKey wireName: String) {
        guard let overrideStore else {
            return
        }
        state.withLock { state in
            overrideStore.setOverride(value, forKey: wireName)
            state.overrides = overrideStore.overrides
        }
    }

    /// Does nothing without an override store.
    public func removeAllOverrides() {
        guard let overrideStore else {
            return
        }
        state.withLock { state in
            overrideStore.removeAll()
            state.overrides = [:]
        }
    }

    /// Fetches and applies the latest config. Any failure keeps the last values.
    /// - Returns: the failure, or `nil` on success or a skip (throttled unless `force`, or already fetching).
    @discardableResult
    public func refresh(force: Bool = false) async -> RemoteConfigFetchFailure? {
        let now = currentDate()
        let canStart = state.withLock { state in
            guard !state.isFetching else {
                return false
            }
            if !force, let last = state.lastSuccessfulFetch {
                let elapsed = now.timeIntervalSince(last)
                guard elapsed < 0 || elapsed >= Self.minimumFetchInterval else {
                    return false
                }
            }
            state.isFetching = true
            return true
        }
        guard canStart else {
            return nil
        }
        defer { state.withLock { $0.isFetching = false } }

        let config: RemoteConfigValues
        do {
            config = try await remote.loadConfig(identifier: identifier, marketingVersion: fetchedStore.marketingVersion)
        } catch {
            return Self.failure(for: error)
        }

        fetchedStore.save(config)
        state.withLock { state in
            state.fetched = config
            state.lastSuccessfulFetch = now
        }
        return nil
    }
}

public extension RemoteConfigService {
    /// Unauthenticated, so config is fetched before login too.
    convenience init(identifier: String, marketingVersion: String, allowsOverrides: Bool) {
        let network = AlamofireNetwork(credentials: nil, selectedSite: nil, appPasswordSupportState: nil)
        self.init(remote: MobileConfigRemote(network: network),
                  identifier: identifier,
                  fetchedStore: FetchedConfigStore(marketingVersion: marketingVersion),
                  overrideStore: allowsOverrides ? RemoteConfigOverrideStore() : nil)
    }
}

private extension RemoteConfigService {
    // A constant, not a remote key, so a bad server value can never stop fetches.
    static let minimumFetchInterval: TimeInterval = 5 * 60
}

extension RemoteConfigService {
    private static let unknownIdentifierCode = "unknown_identifier"

    static func failure(for error: Error) -> RemoteConfigFetchFailure {
        switch error {
        case WordPressApiError.unknown(let code, _) where code == unknownIdentifierCode:
            return .unknownIdentifier
        case WordPressApiError.unknown(let code, _):
            return .apiError(code: code)
        case let networkError as NetworkError:
            return networkError.responseCode.map { .httpStatus($0) } ?? .other
        case is MobileConfigRemoteError, is DecodingError:
            return .decoding
        default:
            return .other
        }
    }
}
