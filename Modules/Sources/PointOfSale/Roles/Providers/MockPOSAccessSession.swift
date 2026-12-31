#if DEBUG

import Combine
import Observation

@Observable
@MainActor
final class MockPOSAccessSession: POSAccessSession {
    var currentStaff: POSStaff?
    var isLocked: Bool
    private let didLock = PassthroughSubject<POSLockReason, Never>()
    var lockEvents: AnyPublisher<POSLockReason, Never> { didLock.eraseToAnyPublisher() }
    var isPINProtectionEnabled: Bool
    var accessScope = POSPINSessionTokens.Token()
    @ObservationIgnored var rolesAnalytics: POSAnalyticsProviding = EmptyPOSAnalytics()
    var isCurrentPINSession = true
    var signInResult: Result<POSStaff, POSAuthError>
    var managerApprovalResult: Result<Void, POSAuthError>
    var checkLockoutResult: Result<Void, POSAuthError>
    var signInPINs: [String] = []
    var managerApprovalPINs: [String] = []
    var managerApprovalCapabilities: [POSCapability] = []
    var onSignIn: (() -> Void)?
    var onManagerApproval: (() async -> Void)?
    private(set) var lockCallCount: Int = 0

    init(currentStaff: POSStaff? = nil,
         isLocked: Bool = false,
         isPINProtectionEnabled: Bool = true,
         signInResult: Result<POSStaff, POSAuthError> = .success(POSLocalRole.admin.staff),
         managerApprovalResult: Result<Void, POSAuthError> = .success(()),
         checkLockoutResult: Result<Void, POSAuthError> = .success(())) {
        self.currentStaff = currentStaff
        self.isLocked = isLocked
        self.isPINProtectionEnabled = isPINProtectionEnabled
        self.signInResult = signInResult
        self.managerApprovalResult = managerApprovalResult
        self.checkLockoutResult = checkLockoutResult
    }

    func refreshPINProtection() throws(POSPINStoreError) {}
    func beginPINChange() -> POSPINChangeRegistration { POSPINChangeRegistration {} }

    func allows(_ capability: POSCapability) -> Bool {
        !isPINProtectionEnabled || currentStaff?.hasCapability(capability) == true
    }

    func signIn(withPIN pin: String) async throws(POSAuthError) {
        signInPINs.append(pin)
        onSignIn?()

        switch signInResult {
        case .success(let signedInStaff):
            accessScope = POSPINSessionTokens.Token()
            currentStaff = signedInStaff
            isLocked = false
        case .failure(let error):
            throw error
        }
    }

    func requestManagerApproval(withPIN pin: String, for requiredCapability: POSCapability) async throws(POSAuthError) {
        managerApprovalPINs.append(pin)
        managerApprovalCapabilities.append(requiredCapability)
        await onManagerApproval?()

        switch managerApprovalResult {
        case .success:
            break
        case .failure(let error):
            throw error
        }
    }

    func lock(reason: POSLockReason) {
        let wasLocked = isLocked
        isLocked = true
        accessScope = POSPINSessionTokens.Token()
        lockCallCount += 1
        if !wasLocked { didLock.send(reason) }
    }

    func endSession() {
        accessScope = POSPINSessionTokens.Token()
    }

    func saveElapsedTime() async {}

    func checkLockoutState() async throws(POSAuthError) {
        switch checkLockoutResult {
        case .success:
            break
        case .failure(let error):
            throw error
        }
    }
}

#endif
