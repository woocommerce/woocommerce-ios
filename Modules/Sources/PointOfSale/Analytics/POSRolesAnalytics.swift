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

enum POSSecurityOpenSource: String {
    case settings
    case recoveryReminder = "recovery_reminder"
}

enum POSDeviceSecurityGuideSource: String {
    case pinSetup = "pin_setup"
    case security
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
        track(.pointOfSaleUnlockFailed, parameters: failureProperties(for: error))
    }

    func trackApprovalRequested(_ request: POSManagerOverrideRequest) {
        track(.pointOfSaleApprovalRequested, parameters: approvalProperties(for: request))
    }

    func trackApprovalFailure(_ request: POSManagerOverrideRequest, error: POSAuthError) {
        var properties = failureProperties(for: error)
        properties["required_capability"] = request.capability.rawValue
        track(.pointOfSaleApprovalFailed, parameters: properties)
    }

    func trackApprovalGranted(_ request: POSManagerOverrideRequest) {
        track(.pointOfSaleApprovalGranted, parameters: approvalProperties(for: request))
    }

    func trackDeviceSecurityGuideOpened(source: POSDeviceSecurityGuideSource) {
        track(.pointOfSaleDeviceSecurityGuideOpened, parameters: ["method": "guided_access", "source": source.rawValue])
    }

    private func approvalProperties(for request: POSManagerOverrideRequest) -> [String: WooAnalyticsEventPropertyType] {
        var properties = operatorProperties(mode: request.accessControlMode, staff: request.requester)
        properties["required_capability"] = request.capability.rawValue
        return properties
    }

    private func failureProperties(for error: POSAuthError) -> [String: WooAnalyticsEventPropertyType] {
        switch error {
        case .invalidPIN: ["reason": "incorrect_pin"]
        case .rateLimited(let seconds): ["reason": "rate_limited", "wait_seconds_remaining": seconds]
        case .unknown: ["reason": "verification_error"]
        }
    }

    private func operatorProperties(mode: String?, staff: POSStaff?) -> [String: WooAnalyticsEventPropertyType] {
        var properties: [String: WooAnalyticsEventPropertyType] = [:]
        properties["access_control_mode"] = mode
        guard let staff else { return properties }
        // Reports include actions available to every local operator, even though POS never gates them.
        let sharedActions = ["woocommerce_pos_process_sales", "woocommerce_pos_view_orders", "woocommerce_pos_apply_coupons"]
        let capabilities = sharedActions + staff.capabilities.map(\.rawValue)
        if let data = try? JSONEncoder().encode(capabilities.sorted()) {
            properties["operator_pos_capabilities"] = String(decoding: data, as: UTF8.self)
        }
        return properties
    }
}

@MainActor
extension POSAccessSession {
    /// Roles properties for `pos_loaded`; unknown values and values hidden by the Roles flag are `nil` and omitted.
    func loadedAnalyticsProperties(isDeviceSecurityActive: Bool?) -> [String: WooAnalyticsEventPropertyType] {
        var properties: [String: WooAnalyticsEventPropertyType] = [:]
        properties["access_control_mode"] = accessControlMode
        properties["cashier_pin_configured"] = isCashierPINConfigured
        properties["device_security_active"] = isDeviceSecurityActive
        return properties
    }
}

extension POSInactivityLockTimeout {
    var analyticsValue: String { self == .never ? "never" : String(rawValue) }
}
