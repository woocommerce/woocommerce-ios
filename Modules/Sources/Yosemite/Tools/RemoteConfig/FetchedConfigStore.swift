import Foundation
import Networking

/// The last fetched `config`, readable only by the app version that fetched it.
public final class FetchedConfigStore: Sendable {
    private enum Keys {
        static let saved = "remote-config-saved-config"
        static let marketingVersion = "marketingVersion"
        static let config = "config"
    }

    public let marketingVersion: String
    // Thread-safe but not `Sendable` in the SDK.
    nonisolated(unsafe) private let userDefaults: UserDefaults

    public init(marketingVersion: String, userDefaults: UserDefaults = .standard) {
        self.marketingVersion = marketingVersion
        self.userDefaults = userDefaults
    }

    /// nil when nothing was saved, it was saved by another marketing version, or it can't be read.
    public var config: RemoteConfigValues? {
        let saved = userDefaults.dictionary(forKey: Keys.saved)
        // Values saved by another app version may not be meant for this one.
        guard saved?[Keys.marketingVersion] as? String == marketingVersion,
              let data = saved?[Keys.config] as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(RemoteConfigValues.self, from: data)
    }

    public func save(_ config: RemoteConfigValues) {
        guard let data = try? JSONEncoder().encode(config) else {
            return
        }
        userDefaults.set([Keys.marketingVersion: marketingVersion, Keys.config: data], forKey: Keys.saved)
    }
}
