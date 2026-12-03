import Foundation
import WooFoundationCore

enum POSLockReason: String {
    case entry
    case manual
    case background
    case inactivity
    case afterSale = "after_sale"
    case failClosed = "fail_closed"
}

@MainActor
extension POSAnalyticsProviding {
    func trackLock(reason: POSLockReason) {
        track(.pointOfSaleLocked, parameters: ["reason": reason.rawValue])
    }

    func trackUnlock(staff: POSStaff, preferences: POSLockPreferences) {
        var properties = operatorProperties(mode: "local", staff: staff)
        properties["lock_on_background"] = preferences.locksInBackground
        properties["lock_after_sale"] = preferences.locksAfterSale
        properties["inactivity_timeout"] = preferences.inactivityTimeout.analyticsValue
        track(.pointOfSaleUnlockSuccess, parameters: properties)
    }

    func trackUnlockFailure(_ error: POSAuthError) {
        var properties: [String: WooAnalyticsEventPropertyType]
        switch error {
        case .invalidPIN: properties = ["reason": "incorrect_pin"]
        case .rateLimited(let seconds): properties = ["reason": "rate_limited", "wait_seconds_remaining": seconds]
        case .unknown: properties = ["reason": "unavailable"]
        }
        track(.pointOfSaleUnlockFailed, parameters: properties)
    }

    func trackApprovalGranted(for capability: POSCapability, mode: String?, requester: POSStaff?) {
        var properties = operatorProperties(mode: mode, staff: requester)
        properties["required_capability"] = capability.rawValue
        track(.pointOfSaleApprovalGranted, parameters: properties)
    }

    private func operatorProperties(mode: String?, staff: POSStaff?) -> [String: WooAnalyticsEventPropertyType] {
        var properties: [String: WooAnalyticsEventPropertyType] = [:]
        properties["access_control_mode"] = mode
        if let staff, let data = try? JSONEncoder().encode(staff.capabilities.map(\.rawValue).sorted()) {
            properties["operator_pos_capabilities"] = String(decoding: data, as: UTF8.self)
        }
        return properties
    }
}

extension POSInactivityLockTimeout {
    var analyticsValue: String { self == .never ? "never" : String(rawValue) }
}
