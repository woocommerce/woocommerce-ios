import Foundation
import Networking
import Synchronization

public protocol RemoteConfigProviding: Sendable {
    var values: RemoteConfigValues { get }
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
        var values: RemoteConfigValues
        var isFetching = false
    }

    private let remote: RemoteConfigRemoteProtocol
    private let identifier: String
    private let marketingVersion: String
    // Thread-safe but not `Sendable` in the SDK; the single fetch in flight serializes writes.
    nonisolated(unsafe) private let userDefaults: UserDefaults
    private let overrides: @Sendable () -> Data?
    private let state: Mutex<State>

    /// - Parameter overrides: a JSON object of `{wire_name: value}`, read on every merge.
    public init(remote: RemoteConfigRemoteProtocol,
                identifier: String,
                marketingVersion: String,
                userDefaults: UserDefaults = .standard,
                overrides: @escaping @Sendable () -> Data? = { nil }) {
        self.remote = remote
        self.identifier = identifier
        self.marketingVersion = marketingVersion
        self.userDefaults = userDefaults
        self.overrides = overrides
        let saved = Self.savedConfig(in: userDefaults, marketingVersion: marketingVersion)
        state = Mutex(State(values: Self.merge(defaults: RemoteConfigValues(), fetched: saved, overrides: overrides())))
    }

    public var values: RemoteConfigValues {
        state.withLock { $0.values }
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

        let config: Data
        do {
            config = try await remote.loadConfig(identifier: identifier, marketingVersion: marketingVersion)
        } catch {
            return Self.failure(for: error)
        }
        guard Self.jsonObject(config) != nil else {
            return .decoding
        }

        userDefaults.set([SavedConfig.marketingVersion: marketingVersion, SavedConfig.config: config], forKey: SavedConfig.key)
        let values = Self.merge(defaults: RemoteConfigValues(), fetched: config, overrides: overrides())
        state.withLock { $0.values = values }
        return nil
    }
}

extension RemoteConfigService {
    /// Defaults plus each fetched, then override, value that decodes alone into its key's type.
    static func merge<Values: Codable>(defaults: Values, fetched: Data?, overrides: Data?) -> Values {
        guard let base = jsonObject(try? JSONEncoder().encode(defaults)) else {
            return defaults
        }
        var accepted = base
        for (source, layer) in [("fetched", fetched), ("override", overrides)] {
            for (key, value) in jsonObject(layer) ?? [:] where base[key] != nil {
                var candidate = base
                candidate[key] = value
                if decode(Values.self, from: candidate) != nil {
                    accepted[key] = value
                } else {
                    DDLogWarn("⚠️ Remote config ignored \(source) value of the wrong type for \(key)")
                }
            }
        }
        return decode(Values.self, from: accepted) ?? defaults
    }
}

private extension RemoteConfigService {
    enum SavedConfig {
        static let key = "remote-config-saved-config"
        static let marketingVersion = "marketingVersion"
        static let config = "config"
    }

    static let unknownIdentifierCode = "unknown_identifier"

    static func savedConfig(in userDefaults: UserDefaults, marketingVersion: String) -> Data? {
        let saved = userDefaults.dictionary(forKey: SavedConfig.key)
        // Values saved by another app version may not be meant for this one.
        guard saved?[SavedConfig.marketingVersion] as? String == marketingVersion else {
            return nil
        }
        return saved?[SavedConfig.config] as? Data
    }

    static func failure(for error: Error) -> RemoteConfigFetchFailure {
        switch error {
        case WordPressApiError.unknown(let code, _) where code == unknownIdentifierCode:
            return .unknownIdentifier
        case WordPressApiError.unknown(let code, _):
            return .apiError(code: code)
        case let networkError as NetworkError:
            return networkError.responseCode.map { .httpStatus($0) } ?? .other
        case is RemoteConfigRemoteError, is CocoaError:
            return .decoding
        default:
            return .other
        }
    }

    static func jsonObject(_ data: Data?) -> [String: Any]? {
        guard let data else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func decode<Values: Decodable>(_ type: Values.Type, from object: [String: Any]) -> Values? {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let values = try? JSONDecoder().decode(type, from: data) else {
            return nil
        }
        // The contract's int is signed 32-bit, Swift's `Int` is 64-bit.
        let intsFit = Mirror(reflecting: values).children.allSatisfy { child in
            (child.value as? Int).map { Int32(exactly: $0) != nil } ?? true
        }
        return intsFit ? values : nil
    }
}
