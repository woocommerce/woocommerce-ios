import Foundation

// UserDefaults is thread-safe; both stored properties are immutable.
// Use checked Sendable when the SDK marks UserDefaults as Sendable.
public final class POSRolesRemoteFeatureFlag: @unchecked Sendable {
    public static let shared = POSRolesRemoteFeatureFlag()

    public let valueAtLaunch: Bool?
    private let userDefaults: UserDefaults
    private static let key = "woo_pos_roles"

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.valueAtLaunch = userDefaults.object(forKey: Self.key) as? Bool
    }

    // Missing keys and failed fetches must not erase the last known remote value.
    func saveForNextLaunch(_ value: Bool?) {
        guard let value else { return }
        userDefaults.set(value, forKey: Self.key)
    }
}
