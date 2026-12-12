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
        do {
            return try JSONDecoder().decode(RemoteConfigValues.self, from: data)
        } catch {
            DDLogError("⛔️ Could not decode the remote config overrides: \(error)")
            return [:]
        }
    }

    /// `nil` removes the key's override.
    public func setOverride(_ value: RemoteConfigValue?, forKey wireName: String) {
        var overrides = overrides
        overrides[wireName] = value
        guard !overrides.isEmpty else {
            return removeAll()
        }
        // Encoding fails only for a non-finite double; keep the existing overrides then.
        do {
            let data = try JSONEncoder().encode(overrides)
            userDefaults.set(data, forKey: Self.key)
        } catch {
            DDLogError("⛔️ Could not encode the remote config overrides: \(error)")
        }
    }

    public func removeAll() {
        userDefaults.removeObject(forKey: Self.key)
    }
}
