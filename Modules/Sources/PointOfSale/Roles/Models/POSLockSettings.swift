import CocoaLumberjackSwift
import Foundation
import Observation
import WooFoundationCore

enum POSInactivityLockTimeout: Int, CaseIterable, Codable, Sendable {
    case never = 0
    case oneMinute = 1
    case twoMinutes = 2
    case fiveMinutes = 5
    case tenMinutes = 10
    case fifteenMinutes = 15

    var interval: TimeInterval? {
        self == .never ? nil : TimeInterval(rawValue * 60)
    }
}

struct POSLockPreferences: Codable, Equatable, Sendable {
    var locksInBackground = true
    var locksAfterSale = false
    var inactivityTimeout: POSInactivityLockTimeout = .fiveMinutes
}

@MainActor
@Observable
final class POSLockSettings {
    private(set) var preferences: POSLockPreferences

    @ObservationIgnored private let key: String
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let analytics: POSAnalyticsProviding

    init(siteID: Int64, userDefaults: UserDefaults = .standard, analytics: POSAnalyticsProviding = EmptyPOSAnalytics()) {
        self.key = Self.key(for: siteID)
        self.userDefaults = userDefaults
        self.analytics = analytics
        self.preferences = Self.load(key: key, from: userDefaults)
    }

    func update(_ change: (inout POSLockPreferences) -> Void) {
        let previous = preferences
        var updated = previous
        change(&updated)
        guard updated != preferences else { return }
        preferences = updated
        do {
            userDefaults.set(try JSONEncoder().encode(updated), forKey: key)
            if updated.locksInBackground != previous.locksInBackground {
                trackChange("lock_on_background", to: updated.locksInBackground)
            }
            if updated.locksAfterSale != previous.locksAfterSale {
                trackChange("lock_after_sale", to: updated.locksAfterSale)
            }
            if updated.inactivityTimeout != previous.inactivityTimeout {
                trackChange("inactivity_timeout", to: updated.inactivityTimeout.analyticsValue)
            }
        } catch {
            DDLogError("POS lock settings could not be saved (error: \(error))")
        }
    }

    private func trackChange(_ setting: String, to value: WooAnalyticsEventPropertyType) {
        analytics.track(.pointOfSaleLockSettingChanged, parameters: ["setting": setting, "new_value": value])
    }

    nonisolated static func clearAll(in userDefaults: UserDefaults) {
        let prefix = "\(baseKey)."
        for key in userDefaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            userDefaults.removeObject(forKey: key)
        }
    }
}

private extension POSLockSettings {
    nonisolated static let baseKey = "com.woocommerce.pos.lockSettings"

    static func key(for siteID: Int64) -> String {
        "\(baseKey).\(siteID)"
    }

    static func load(key: String, from userDefaults: UserDefaults) -> POSLockPreferences {
        guard let data = userDefaults.data(forKey: key) else { return POSLockPreferences() }
        do {
            return try JSONDecoder().decode(POSLockPreferences.self, from: data)
        } catch {
            DDLogError("POS lock settings could not be read; using defaults (error: \(error))")
            return POSLockPreferences()
        }
    }
}
