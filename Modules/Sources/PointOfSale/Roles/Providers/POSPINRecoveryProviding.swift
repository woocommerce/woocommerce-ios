@MainActor
public protocol POSPINRecoveryProviding {
    func signOut()
    var isPINSetupReminderPending: Bool { get }
    func acknowledgePINSetupReminder()
}

struct EmptyPOSPINRecovery: POSPINRecoveryProviding {
    func signOut() {}
    var isPINSetupReminderPending: Bool { false }
    func acknowledgePINSetupReminder() {}
}
