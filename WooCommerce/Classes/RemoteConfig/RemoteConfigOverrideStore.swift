import Foundation

/// Debug overrides for remote config values, keyed by wire name.
final class RemoteConfigOverrideStore: Sendable {
    // Thread-safe but not `Sendable` in the SDK.
    nonisolated(unsafe) private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    /// The overrides as a JSON object, the shape `RemoteConfigService` merges.
    var overrides: Data? {
        userDefaults.dictionary(forKey: Keys.overrides).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
    }

    /// `value` is a `String`, number or `Bool`; `nil` removes it.
    func setOverride(_ value: Any?, forKey wireName: String) {
        var all = userDefaults.dictionary(forKey: Keys.overrides) ?? [:]
        all[wireName] = value
        userDefaults.set(all.isEmpty ? nil : all, forKey: Keys.overrides)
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
