import Foundation

/// Debug overrides for remote config values, stored as one JSON object of `{wire_name: value}`.
final class RemoteConfigOverrideStore: Sendable {
    // Thread-safe but not `Sendable` in the SDK.
    nonisolated(unsafe) private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    var overrides: Data? {
        userDefaults.data(forKey: Keys.overrides)
    }

    /// `value` is one JSON value's bytes, e.g. `"11.0"` with quotes, `5` or `true`; `nil` removes it.
    func setOverride(_ value: Data?, forKey wireName: String) {
        do {
            var object = try overrides.map { try JSONSerialization.jsonObject(with: $0) as? [String: Any] ?? [:] } ?? [:]
            object[wireName] = try value.map { try JSONSerialization.jsonObject(with: $0, options: .fragmentsAllowed) }
            guard !object.isEmpty else {
                return removeAll()
            }
            userDefaults.set(try JSONSerialization.data(withJSONObject: object), forKey: Keys.overrides)
        } catch {
            DDLogError("⛔️ Failed to save the remote config override for \(wireName): \(error)")
        }
    }

    func removeAll() {
        userDefaults.removeObject(forKey: Keys.overrides)
    }
}

private extension RemoteConfigOverrideStore {
    enum Keys {
        static let overrides = "remote-config-overrides"
    }
}
