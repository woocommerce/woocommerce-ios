import Foundation
import Observation

@Observable
@MainActor
final class DefaultPOSAccessSession: POSAccessSession {
    private(set) var currentStaff: POSStaff?
    private(set) var isLocked: Bool
    private(set) var isPINProtectionEnabled: Bool
    private(set) var accessControlMode: String?
    @ObservationIgnored private(set) var accessScope = POSPINSessionTokens.Token()

    @ObservationIgnored let rolesAnalytics: POSAnalyticsProviding
    @ObservationIgnored private let lockSettings: POSLockSettings
    @ObservationIgnored private var hasPendingEntryLock: Bool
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
         userDefaults: UserDefaults = .standard,
         analytics: POSAnalyticsProviding = EmptyPOSAnalytics(),
         lockSettings: POSLockSettings? = nil) {
        self.rolesAnalytics = analytics
        self.lockSettings = lockSettings ?? POSLockSettings(siteID: siteID, userDefaults: userDefaults)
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
        self.hasPendingEntryLock = isProtected
        self.accessControlMode = hasCredentials.map { $0 ? "local" : "none" }
        if hasCredentials != nil { persistReopenRequirement(isProtected) }
    }

    func refreshPINProtection() throws(POSPINStoreError) {
        guard let request = rateLimiter.sessionTokens.invalidate(ifCurrent: generation) else {
            accessControlMode = nil
            accessScope = POSPINSessionTokens.Token()
            currentStaff = nil
            isPINProtectionEnabled = true
            isLocked = true
            throw .storageFailure
        }
        generation = request
        do {
            let isProtected = try !credentialProvider.credentials().isEmpty
            accessControlMode = isProtected ? "local" : "none"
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
            accessControlMode = nil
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
        let staff: POSStaff
        do {
            staff = try await rateLimiter.authenticate(pin: pin, using: authenticator, token: request)
        } catch {
            if isLocked, rateLimiter.sessionTokens.isCurrent(request), !Task.isCancelled {
                rolesAnalytics.trackUnlockFailure(error)
            }
            throw error
        }
        guard rateLimiter.sessionTokens.isCurrent(request), !Task.isCancelled else { throw .unknown }
        let wasLocked = isLocked
        accessScope = POSPINSessionTokens.Token()
        currentStaff = staff
        isLocked = false
        hasPendingEntryLock = false
        hasKnownProtection = true
        accessControlMode = "local"
        persistReopenRequirement(true)
        if wasLocked { rolesAnalytics.trackUnlock(staff: staff, preferences: lockSettings.preferences) }
    }

    func requestManagerApproval(withPIN pin: String, for requiredCapability: POSCapability) async throws(POSAuthError) {
        let request = generation
        let scope = accessScope
        let requester = currentStaff
        _ = try await rateLimiter.authenticate(pin: pin, using: authenticator, capability: requiredCapability, token: request)
        guard rateLimiter.sessionTokens.isCurrent(request), !Task.isCancelled else { throw .unknown }
        if isCurrent(scope) {
            rolesAnalytics.trackApprovalGranted(for: requiredCapability, mode: accessControlMode, requester: requester)
        }
    }

    func lockScreenPresented() {
        guard hasPendingEntryLock, isLocked, rateLimiter.sessionTokens.isCurrent(generation) else { return }
        hasPendingEntryLock = false
        rolesAnalytics.track(.pointOfSaleLocked, parameters: ["reason": POSLockReason.entry.rawValue])
    }

    func lock(reason: POSLockReason) {
        guard isPINProtectionEnabled else { return }
        let wasLocked = isLocked
        accessScope = POSPINSessionTokens.Token()
        currentStaff = nil
        isLocked = true
        guard let request = rateLimiter.sessionTokens.invalidate(ifCurrent: generation) else { return }
        generation = request
        persistReopenRequirement(true)
        if !wasLocked { rolesAnalytics.track(.pointOfSaleLocked, parameters: ["reason": reason.rawValue]) }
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
    func persistReopenRequirement(_ isRequired: Bool) {
        userDefaults.set(isRequired, forKey: POSLockStateKey.key(for: siteID))
    }
}
