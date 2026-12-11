import Foundation

/// Reads local PIN protection and clears POS roles state at app-owned lifecycle boundaries.
///
/// Clears *all* sites, not just the active one: a single login can visit several stores (via
/// site-switching without logging out), so on logout we purge everything rather than guess which
/// stores have PINs. Safe to call when POS roles are disabled or nothing was ever stored.
public enum POSRolesPersistence {
    public static func hasPINs(siteID: Int64) -> Bool {
        hasPINs(siteID: siteID, storage: KeychainPOSSecureStorage())
    }

    static func hasPINs(siteID: Int64, storage: POSSecureStorage) -> Bool {
        // An unreadable Keychain must never disable PIN protection.
        (try? POSLocalPINStore(siteID: siteID, storage: storage).configuredRoles().isEmpty) != true
    }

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
