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

/// Holds remote config values, resolved per key as last fetched value, then default.
public final class RemoteConfigService: RemoteConfigProviding {
    private struct State {
        var fetched: RemoteConfigValues?
        var isFetching = false
    }

    private let remote: RemoteConfigRemoteProtocol
    private let identifier: String
    private let fetchedStore: FetchedConfigStore
    private let state: Mutex<State>

    public init(remote: RemoteConfigRemoteProtocol,
                identifier: String,
                fetchedStore: FetchedConfigStore) {
        self.remote = remote
        self.identifier = identifier
        self.fetchedStore = fetchedStore
        state = Mutex(State(fetched: fetchedStore.config))
    }

    public func value<Value>(for key: RemoteConfigKey<Value>) -> Value {
        Value(remoteConfigValue: value(for: AnyRemoteConfigKey(key))) ?? key.defaultValue
    }

    /// The fetched value, then the default, skipping a fetched value of the wrong type.
    public func value(for key: AnyRemoteConfigKey) -> RemoteConfigValue {
        guard let value = state.withLock({ $0.fetched?[key.wireName] }) else {
            return key.defaultValue
        }
        if let value = key.convert(value) {
            return value
        }
        DDLogWarn("⚠️ Remote config ignored fetched value of the wrong type for \(key.wireName)")
        return key.defaultValue
    }

    /// The values last fetched for this marketing version.
    public var fetchedConfig: RemoteConfigValues? {
        state.withLock { $0.fetched }
    }

    /// Fetches and applies the latest config. Any failure keeps the last values.
    /// - Returns: the failure, or `nil` on success or when a fetch is already running.
    @discardableResult
    public func refresh() async -> RemoteConfigFetchFailure? {
        let canStart = state.withLock { state in
            guard !state.isFetching else {
                return false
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
        state.withLock { $0.fetched = config }
        return nil
    }
}

private extension RemoteConfigService {
    static let unknownIdentifierCode = "unknown_identifier"

    static func failure(for error: Error) -> RemoteConfigFetchFailure {
        switch error {
        case WordPressApiError.unknown(let code, _) where code == unknownIdentifierCode:
            return .unknownIdentifier
        case WordPressApiError.unknown(let code, _):
            return .apiError(code: code)
        case let networkError as NetworkError:
            return networkError.responseCode.map { .httpStatus($0) } ?? .other
        case is RemoteConfigRemoteError:
            return .decoding
        default:
            return .other
        }
    }
}
