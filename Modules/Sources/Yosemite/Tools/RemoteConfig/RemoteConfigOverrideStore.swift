import Foundation
import Networking

/// Debug overrides by wire name.
public final class RemoteConfigOverrideStore: Sendable {
    private static let key = "remote-config-overrides"

    // Thread-safe but not `Sendable` in the SDK.
    nonisolated(unsafe) private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    /// Empty when nothing is set.
    public var overrides: RemoteConfigValues {
        guard let data = userDefaults.data(forKey: Self.key) else {
            return [:]
        }
        return (try? JSONDecoder().decode(RemoteConfigValues.self, from: data)) ?? [:]
    }

    /// `nil` removes the key's override.
    public func setOverride(_ value: RemoteConfigValue?, forKey wireName: String) {
        var overrides = overrides
        overrides[wireName] = value
        guard !overrides.isEmpty else {
            return removeAll()
        }
        // Encoding fails only for a non-finite double; keep the existing overrides then.
        guard let data = try? JSONEncoder().encode(overrides) else {
            return
        }
        userDefaults.set(data, forKey: Self.key)
    }

    public func removeAll() {
        userDefaults.removeObject(forKey: Self.key)
    }
}
