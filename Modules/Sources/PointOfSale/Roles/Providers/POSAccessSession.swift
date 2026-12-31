import Combine

@MainActor
protocol POSAccessSession: AnyObject, Sendable {
    var currentStaff: POSStaff? { get }
    var isLocked: Bool { get }
    var lockEvents: AnyPublisher<POSLockReason, Never> { get }
    /// Whether an Admin PIN protects POS for this store on this device. Stays `true` when the stored
    /// PINs can't be read, so POS remains locked instead of opening with every action allowed.
    var isPINProtectionEnabled: Bool { get }
    var accessControlMode: String? { get }
    /// Whether the local Cashier PIN slot is set, from the last successful credentials read; `nil` when unknown.
    var isCashierPINConfigured: Bool? { get }
    var rolesAnalytics: POSAnalyticsProviding { get }
    /// Remains current through a lock and becomes stale when the session ends or PIN storage is cleared.
    var isCurrentPINSession: Bool { get }
    /// Changes when the operator or PIN protection changes, including lock and session end, so an approval
    /// requested before can't act after.
    var accessScope: POSPINSessionTokens.Token { get }

    func refreshPINProtection() throws(POSPINStoreError)
    func beginPINChange() -> POSPINChangeRegistration

    func allows(_ capability: POSCapability) -> Bool
    func signIn(withPIN pin: String) async throws(POSAuthError)
    /// Verifies the manager PIN and confirms the approver holds `capability`; throws if the PIN is
    /// invalid or the holder lacks it.
    func requestManagerApproval(withPIN pin: String, for requiredCapability: POSCapability) async throws(POSAuthError)
    func lock(reason: POSLockReason)
    func lockScreenPresented()
    func endSession()
    func saveElapsedTime() async
    func checkLockoutState() async throws(POSAuthError)
}

extension POSAccessSession {
    var accessControlMode: String? { isPINProtectionEnabled ? "local" : "none" }
    var isCashierPINConfigured: Bool? { nil }
    var rolesAnalytics: POSAnalyticsProviding { EmptyPOSAnalytics() }
    var isCurrentPINSession: Bool { false }

    func lock() { lock(reason: .manual) }
    func lockScreenPresented() {}

    func isCurrent(_ scope: POSPINSessionTokens.Token) -> Bool {
        !isLocked && accessScope == scope
    }
}
