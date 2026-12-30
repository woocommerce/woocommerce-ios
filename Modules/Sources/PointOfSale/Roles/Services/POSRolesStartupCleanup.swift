import Foundation
import Synchronization

public final class POSRolesStartupCleanup: Sendable {
    private let isCancelled = Mutex(false)
    private let deletePINs: @Sendable (@Sendable () -> Bool) throws -> Void

    public convenience init() {
        self.init(deletePINs: { try KeychainPOSSecureStorage().removeAll(if: $0) })
    }

    init(deletePINs: @escaping @Sendable (@Sendable () -> Bool) throws -> Void) {
        self.deletePINs = deletePINs
    }

    public func cancel() {
        isCancelled.withLock { $0 = true }
    }

    @discardableResult
    public func start(userDefaults: UserDefaults = .standard, onError: @escaping @Sendable (Error) -> Void) -> Task<Void, Never> {
        // Clear preferences at the logged-out boundary, never after a new session can save settings.
        POSRolesPersistence.clearLockStateAndSettings(userDefaults: userDefaults)
        // Native deletion runs off the login caller; the storage fence still serializes PIN writes.
        return Task.detached(priority: .utility) {
            do {
                try self.deletePINs { self.isCancelled.withLock { !$0 } }
            } catch {
                onError(error)
            }
        }
    }
}
