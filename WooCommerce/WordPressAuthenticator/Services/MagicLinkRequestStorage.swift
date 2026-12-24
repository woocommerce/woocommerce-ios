import Foundation

/// A login the merchant asked for in the app: the account and the store address they typed.
/// Kept in `UserDefaults` so it survives the magic-link cold launch (link opened from Mail).
public struct MagicLinkRequest: Codable, Equatable, Sendable {
    /// The WordPress.com email or username the link was requested for.
    public let account: String
    public let siteAddress: String?
    public let timestamp: Date

    public init(account: String, siteAddress: String?, timestamp: Date) {
        self.account = account
        self.siteAddress = siteAddress
        self.timestamp = timestamp
    }
}

/// Persists the latest `MagicLinkRequest`. A newer request replaces the older one.
public final class MagicLinkRequestStorage {
    public static let shared = MagicLinkRequestStorage()

    private let userDefaults: UserDefaults
    private let storageKey = "com.wordpress.authenticator.magicLinkSiteAddress"
    private let now: () -> Date

    /// Magic links expire in 60 minutes.
    private let expirationInterval: TimeInterval = 60 * 60

    init(userDefaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
        self.userDefaults = userDefaults
        self.now = now
    }

    /// The saved request, or nil when none is saved or it has expired.
    public var current: MagicLinkRequest? {
        guard let data = userDefaults.data(forKey: storageKey),
              let request = try? JSONDecoder().decode(MagicLinkRequest.self, from: data),
              now().timeIntervalSince(request.timestamp) < expirationInterval else {
            return nil
        }
        return request
    }

    public func save(account: String, siteAddress: String?) {
        let request = MagicLinkRequest(account: account, siteAddress: siteAddress, timestamp: now())
        userDefaults.set(try? JSONEncoder().encode(request), forKey: storageKey)
    }

    /// Returns the saved request and clears it; nil if none or expired.
    func consume() -> MagicLinkRequest? {
        defer { clear() }
        return current
    }

    func clear() {
        userDefaults.removeObject(forKey: storageKey)
    }
}
