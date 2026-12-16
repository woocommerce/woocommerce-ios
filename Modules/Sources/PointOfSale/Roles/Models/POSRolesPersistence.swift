import Foundation

/// Wipes the persisted POS roles state — the local PINs, lock-state flags and lock settings for every site.
/// Public so the app target can call it at logout and logged-out startup.
///
/// Clears *all* sites, not just the active one: a single login can visit several stores (via
/// site-switching without logging out), so on logout we purge everything rather than guess which
/// stores have PINs. Safe to call when POS roles are disabled or nothing was ever stored.
public enum POSRolesPersistence {
    /// Clears the lock flags and settings even when removing the PINs fails, then rethrows that failure.
    public static func clearAll(userDefaults: UserDefaults = .standard) throws {
        try clearAll(pinStorage: KeychainPOSSecureStorage(), userDefaults: userDefaults)
    }

    static func clearAll(pinStorage: POSSecureStorage, userDefaults: UserDefaults) throws {
        defer {
            clearLockStateAndSettings(userDefaults: userDefaults)
        }
        try POSLocalPINStore.removeAll(storage: pinStorage)
    }

    static func clearLockStateAndSettings(userDefaults: UserDefaults) {
        POSLockStateKey.clearAll(in: userDefaults)
        POSLockSettings.clearAll(in: userDefaults)
    }
}
