import Combine

@MainActor
final class UnrestrictedPOSAccessSession: POSAccessSession {
    nonisolated init() {}

    var currentStaff: POSStaff? { nil }
    var isLocked: Bool { false }
    var lockEvents: AnyPublisher<POSLockReason, Never> { Empty().eraseToAnyPublisher() }
    var isPINProtectionEnabled: Bool { false }
    let accessScope = POSPINSessionTokens.Token()

    func refreshPINProtection() throws(POSPINStoreError) {}
    func beginPINChange() -> POSPINChangeRegistration { POSPINChangeRegistration {} }

    func allows(_ capability: POSCapability) -> Bool { true }
    func signIn(withPIN pin: String) async throws(POSAuthError) {}
    func requestManagerApproval(withPIN pin: String, for requiredCapability: POSCapability) async throws(POSAuthError) {}
    func lock(reason: POSLockReason) {}
    func endSession() {}
    func saveElapsedTime() async {}

    func checkLockoutState() async throws(POSAuthError) {}
}
