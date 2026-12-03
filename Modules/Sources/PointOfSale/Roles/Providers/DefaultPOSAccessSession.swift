import Foundation
import Observation

@Observable
@MainActor
final class DefaultPOSAccessSession: POSAccessSession {
    private(set) var currentStaff: POSStaff?
    private(set) var isLocked: Bool
    private(set) var isPINProtectionEnabled: Bool
    @ObservationIgnored private(set) var accessScope = POSPINSessionTokens.Token()

    @ObservationIgnored private let credentialProvider: POSPINCredentialProviding
    @ObservationIgnored private let siteID: Int64
    @ObservationIgnored private let authenticator: POSPINAuthenticating
    @ObservationIgnored private let rateLimiter: POSLocalRateLimiter
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private var generation: POSPINSessionTokens.Token
    @ObservationIgnored private var hasKnownProtection: Bool

    init(siteID: Int64,
         authenticator: POSPINAuthenticating,
         rateLimiter: POSLocalRateLimiter,
         credentialProvider: POSPINCredentialProviding,
         userDefaults: UserDefaults = .standard) {
        self.credentialProvider = credentialProvider
        self.siteID = siteID
        self.authenticator = authenticator
        self.rateLimiter = rateLimiter
        self.generation = rateLimiter.sessionTokens.invalidate()
        self.userDefaults = userDefaults
        let hasCredentials = (try? credentialProvider.credentials()).map { !$0.isEmpty }
        self.hasKnownProtection = hasCredentials == true
        let isProtected = hasCredentials ?? true
        self.isPINProtectionEnabled = isProtected
        self.currentStaff = nil
        self.isLocked = isProtected
        if hasCredentials != nil { persistReopenRequirement(isProtected) }
    }

    func refreshPINProtection() throws(POSPINStoreError) {
        guard let request = rateLimiter.sessionTokens.invalidate(ifCurrent: generation) else {
            accessScope = POSPINSessionTokens.Token()
            currentStaff = nil
            isPINProtectionEnabled = true
            isLocked = true
            throw .storageFailure
        }
        generation = request
        do {
            let isProtected = try !credentialProvider.credentials().isEmpty
            hasKnownProtection = isProtected
            if isProtected != isPINProtectionEnabled {
                accessScope = POSPINSessionTokens.Token()
            }
            let isEnablingPINProtection = isProtected && !isPINProtectionEnabled
            if isEnablingPINProtection && !isLocked {
                currentStaff = POSLocalRole.admin.staff
            } else if !isProtected {
                currentStaff = nil
                isLocked = false
            }
            isPINProtectionEnabled = isProtected
            persistReopenRequirement(isProtected)
        } catch {
            accessScope = POSPINSessionTokens.Token()
            isPINProtectionEnabled = true
            currentStaff = nil
            isLocked = true
            if hasKnownProtection { persistReopenRequirement(true) }
            throw error
        }
    }

    func allows(_ capability: POSCapability) -> Bool {
        guard rateLimiter.sessionTokens.isCurrent(generation) else { return false }
        // Without an Admin PIN there is nobody to sign in or approve, so every action is allowed.
        guard isPINProtectionEnabled else {
            return true
        }
        return currentStaff?.hasCapability(capability) == true
    }

    func beginPINChange() -> POSPINChangeRegistration {
        rateLimiter.pendingPINChanges.begin()
    }

    func signIn(withPIN pin: String) async throws(POSAuthError) {
        let request = generation
        let staff = try await rateLimiter.authenticate(pin: pin, using: authenticator, token: request)
        guard rateLimiter.sessionTokens.isCurrent(request), !Task.isCancelled else { throw .unknown }
        accessScope = POSPINSessionTokens.Token()
        currentStaff = staff
        isLocked = false
        // A matching PIN proves protection, even when the first credentials read failed.
        hasKnownProtection = true
        persistReopenRequirement(true)
    }

    func requestManagerApproval(withPIN pin: String, for requiredCapability: POSCapability) async throws(POSAuthError) {
        let request = generation
        _ = try await rateLimiter.authenticate(pin: pin, using: authenticator, capability: requiredCapability, token: request)
        guard rateLimiter.sessionTokens.isCurrent(request), !Task.isCancelled else { throw .unknown }
    }

    func lock() {
        guard isPINProtectionEnabled else { return }
        accessScope = POSPINSessionTokens.Token()
        currentStaff = nil
        isLocked = true
        guard let request = rateLimiter.sessionTokens.invalidate(ifCurrent: generation) else { return }
        generation = request
        persistReopenRequirement(true)
    }

    func endSession() {
        accessScope = POSPINSessionTokens.Token()
        currentStaff = nil
        guard rateLimiter.sessionTokens.invalidate(ifCurrent: generation) != nil else { return }
        persistReopenRequirement(false)
    }

    func checkLockoutState() async throws(POSAuthError) {
        try await rateLimiter.checkAllowed(token: generation)
    }

    func saveElapsedTime() async {
        await rateLimiter.saveElapsedTime(token: generation)
    }
}

private extension DefaultPOSAccessSession {
    /// Stays set while protected POS is open, so a killed app reopens to the PIN on the next launch.
    /// Only a normal POS close (`endSession`) or turning PIN protection off clears it.
    func persistReopenRequirement(_ isRequired: Bool) {
        userDefaults.set(isRequired, forKey: POSLockStateKey.key(for: siteID))
    }
}
