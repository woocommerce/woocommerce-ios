import Foundation
import Yosemite
import protocol WooFoundation.Analytics
import protocol PointOfSale.POSPINRecoveryProviding

@MainActor
final class POSPINRecoveryService: POSPINRecoveryProviding {
    struct Identity: Codable, Equatable {
        let account: String
        let store: String
    }

    private let userDefaults: UserDefaults
    private let currentIdentity: @MainActor () -> Identity?
    private let performSignOut: @MainActor () -> Void
    private let analytics: Analytics
    private static let reminderKey = "pos.pinRecovery.pendingSetupReminders"

    init(userDefaults: UserDefaults = .standard,
         currentIdentity: @escaping @MainActor () -> Identity? = { POSPINRecoveryService.identity() },
         performSignOut: @escaping @MainActor () -> Void = { ServiceLocator.stores.deauthenticate() },
         analytics: Analytics = ServiceLocator.analytics) {
        self.userDefaults = userDefaults
        self.currentIdentity = currentIdentity
        self.performSignOut = performSignOut
        self.analytics = analytics
    }

    func signOut() {
        analytics.track(.pointOfSaleForgotPINSignOutTapped)
        if let identity = currentIdentity(), !reminders.contains(identity) {
            reminders.append(identity)
        }
        performSignOut()
    }

    var isPINSetupReminderPending: Bool {
        guard let identity = currentIdentity() else { return false }
        return reminders.contains(identity)
    }

    func acknowledgePINSetupReminder() {
        guard let identity = currentIdentity() else { return }
        reminders.removeAll { $0 == identity }
    }

    static func identity(credentials: Credentials?, accountID: Int64?, siteID: Int64?, siteURL: String?) -> Identity? {
        guard let credentials else { return nil }
        switch credentials {
        case .wpcom:
            guard let accountID, let siteID else { return nil }
            return Identity(account: "wpcom:\(accountID)", store: "wpcom:\(siteID)")
        case let .wporg(username, _, _), let .applicationPassword(username, _, _):
            guard let siteURL, var url = URLComponents(string: siteURL), let host = url.host else { return nil }
            url.user = nil
            url.password = nil
            url.host = host.lowercased()
            url.scheme = url.scheme?.lowercased()
            while url.path.hasSuffix("/") { url.path.removeLast() }
            url.query = nil
            url.fragment = nil
            guard let address = url.string else { return nil }
            return Identity(account: username.lowercased(), store: address)
        }
    }

    private static func identity() -> Identity? {
        let session = ServiceLocator.stores.sessionManager
        return identity(credentials: session.defaultCredentials,
                        accountID: session.defaultAccountID,
                        siteID: session.defaultStoreID,
                        siteURL: session.defaultSite?.url)
    }

    private var reminders: [Identity] {
        get {
            guard let data = userDefaults.data(forKey: Self.reminderKey) else { return [] }
            do {
                return try JSONDecoder().decode([Identity].self, from: data)
            } catch {
                DDLogError("Unable to read the POS PIN setup reminders: \(error)")
                return []
            }
        }
        set {
            do {
                userDefaults.set(try JSONEncoder().encode(newValue), forKey: Self.reminderKey)
            } catch {
                DDLogError("Unable to save the POS PIN setup reminders: \(error)")
            }
        }
    }
}
