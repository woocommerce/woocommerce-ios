import Foundation
import KeychainAccess
import os

/// The store and account that a saved application password belongs to.
///
/// Every store shares one keychain slot, so a password is only used for requests from the owner that saved it.
/// Stores are identified by their domain, as on Android.
public struct ApplicationPasswordOwner: Codable, Equatable, Sendable {
    private let domain: String
    private let username: String?

    /// A store reached through WordPress.com.
    ///
    /// The WordPress.com username isn't recorded: extensions and the login flow can use a placeholder username,
    /// and logging out deletes the saved password.
    public static func wpcomSite(address: String) -> ApplicationPasswordOwner {
        ApplicationPasswordOwner(domain: domain(of: address), username: nil)
    }

    /// A site authenticated directly, and the site user the password belongs to.
    public static func site(address: String, username: String) -> ApplicationPasswordOwner {
        ApplicationPasswordOwner(domain: domain(of: address), username: username)
    }

    /// The owner of passwords used with `credentials`.
    ///
    /// WordPress.com credentials carry a placeholder address, so they need the store's `siteAddress`
    /// and have no owner without it.
    public init?(credentials: Credentials, siteAddress: String?) {
        switch credentials {
        case .wpcom:
            guard let siteAddress else {
                return nil
            }
            self = .wpcomSite(address: siteAddress)
        case let .wporg(username, _, siteAddress), let .applicationPassword(username, _, siteAddress):
            self = .site(address: siteAddress, username: username)
        }
    }

    /// Whether a password saved before owners were recorded can be claimed: it must belong to the owner's site user.
    func canClaim(_ password: ApplicationPassword) -> Bool {
        username == password.wpOrgUsername
    }

    private init(domain: String, username: String?) {
        self.domain = domain
        self.username = username
    }

    /// The address without its scheme or surrounding slashes. Only the host is lowercased, as paths are case-sensitive.
    private static func domain(of address: String) -> String {
        let withoutScheme = address.range(of: "://").map { String(address[$0.upperBound...]) } ?? address
        let trimmed = withoutScheme.trimSlashes()
        guard let pathStart = trimmed.firstIndex(of: "/") else {
            return trimmed.lowercased()
        }
        return trimmed[..<pathStart].lowercased() + trimmed[pathStart...]
    }
}

public protocol ApplicationPasswordStorageType {
    /// Returns the saved application password if it belongs to `owner`.
    ///
    /// A password saved before owners were recorded isn't returned: it may belong to a store the user switched away from.
    func applicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword?

    /// Like `applicationPassword(for:)`, but a password saved before owners were recorded is recorded as `owner`'s
    /// when it belongs to `owner`'s site user.
    ///
    /// Only for logins that can't create a new password. They're tied to one site, so the saved password is that site's.
    func claimApplicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword?

    /// Saves the application password into keychain, replacing any other owner's password.
    func saveApplicationPassword(_ password: ApplicationPassword, for owner: ApplicationPasswordOwner)

    /// Removes the saved password if it belongs to `owner`, and returns it.
    ///
    /// Reading and removing happen together, so a password saved in between is never removed unseen.
    /// A password saved before owners were recorded is removed too, but isn't returned, as it may belong to another store.
    @discardableResult
    func removeApplicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword?
}

public struct ApplicationPasswordStorage: ApplicationPasswordStorageType {
    /// Shared by every instance, so each read, save and removal in this process is one step
    /// over the separate keychain items. Other processes are covered by `Keychain.ownerBeingWritten`.
    /// Only synchronous keychain calls run while it's held, so it never waits on async work.
    private static let lock = OSAllocatedUnfairLock()

    /// Stores the application password
    ///
    private let keychain: Keychain

    public init(keychain: Keychain = Keychain(service: WooConstants.keychainServiceName)) {
        self.keychain = keychain
    }

    /// Returns the saved application password if it belongs to `owner`.
    ///
    /// A password saved before owners were recorded isn't returned: it may belong to a store the user switched away from.
    ///
    public func applicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? {
        Self.lock.withLockUnchecked {
            guard let savedOwner = keychain.owner, Self.decodeOwner(savedOwner) == owner else {
                return nil
            }
            return savedPassword()
        }
    }

    /// Like `applicationPassword(for:)`, but a password saved before owners were recorded is recorded as `owner`'s
    /// when it belongs to `owner`'s site user.
    ///
    /// Only for logins that can't create a new password. They're tied to one site, so the saved password is that site's.
    ///
    public func claimApplicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? {
        Self.lock.withLockUnchecked {
            guard let password = savedPassword() else {
                return nil
            }
            if let savedOwner = keychain.owner {
                guard Self.decodeOwner(savedOwner) == owner else {
                    return nil
                }
            } else {
                guard owner.canClaim(password) else {
                    return nil
                }
                keychain.owner = Self.encodeOwner(owner)
            }
            return password
        }
    }

    /// Saves application password into keychain
    ///
    /// - Parameters:
    ///   - password: `ApplicationPassword` to be saved
    ///   - owner: The store and account the password was created for
    ///
    public func saveApplicationPassword(_ password: ApplicationPassword, for owner: ApplicationPasswordOwner) {
        Self.lock.withLockUnchecked {
            // Extensions share the slot from other processes, so the owner is only recorded once the password is complete.
            keychain.owner = Keychain.ownerBeingWritten
            keychain.username = password.wpOrgUsername
            keychain.password = password.password.secretValue
            keychain.uuid = password.uuid
            // An owner that can't be recorded leaves the password unusable rather than claimable by anyone.
            keychain.owner = Self.encodeOwner(owner) ?? Keychain.ownerBeingWritten
        }
    }

    /// Removes the saved password if it belongs to `owner`, and returns it.
    ///
    /// A password saved before owners were recorded is removed too, but isn't returned, as it may belong to another store.
    ///
    @discardableResult
    public func removeApplicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? {
        Self.lock.withLockUnchecked {
            guard let savedOwner = keychain.owner else {
                clear()
                return nil
            }
            guard Self.decodeOwner(savedOwner) == owner else {
                return nil
            }
            let removedPassword = savedPassword()
            clear()
            return removedPassword
        }
    }

    /// Removes the saved password whoever it belongs to.
    ///
    public func removeApplicationPassword() {
        Self.lock.withLockUnchecked {
            clear()
        }
    }
}

private extension ApplicationPasswordStorage {
    /// Must be called while holding `lock`.
    func savedPassword() -> ApplicationPassword? {
        guard let password = keychain.password,
              let username = keychain.username,
              let uuid = keychain.uuid else {
            return nil
        }
        return ApplicationPassword(wpOrgUsername: username, password: Secret(password), uuid: uuid)
    }

    /// Must be called while holding `lock`.
    func clear() {
        keychain.owner = Keychain.ownerBeingWritten
        keychain.username = nil
        keychain.password = nil
        keychain.uuid = nil
        keychain.owner = nil
    }

    static func encodeOwner(_ owner: ApplicationPasswordOwner) -> String? {
        guard let data = try? JSONEncoder().encode(owner) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Returns `nil` for `Keychain.ownerBeingWritten`, so a half-written password matches no owner.
    static func decodeOwner(_ value: String) -> ApplicationPasswordOwner? {
        try? JSONDecoder().decode(ApplicationPasswordOwner.self, from: Data(value.utf8))
    }
}

// MARK: - For storing the application password in keychain
//
private extension Keychain {
    private static let keychainApplicationPassword = "ApplicationPassword"
    private static let keychainApplicationPasswordUsername = "ApplicationPasswordUsername"
    private static let keychainApplicationPasswordUUID = "ApplicationPasswordUUID"
    private static let keychainApplicationPasswordOwner = "ApplicationPasswordOwner"

    static let ownerBeingWritten = "being-written"

    var password: String? {
        get { self[Keychain.keychainApplicationPassword] }
        set { self[Keychain.keychainApplicationPassword] = newValue }
    }

    var username: String? {
        get { self[Keychain.keychainApplicationPasswordUsername] }
        set { self[Keychain.keychainApplicationPasswordUsername] = newValue }
    }

    var uuid: String? {
        get { self[Keychain.keychainApplicationPasswordUUID] }
        set { self[Keychain.keychainApplicationPasswordUUID] = newValue }
    }

    var owner: String? {
        get { self[Keychain.keychainApplicationPasswordOwner] }
        set { self[Keychain.keychainApplicationPasswordOwner] = newValue }
    }
}
