import UIKit
import Yosemite
import class PointOfSale.POSRolesStartupCleanup

protocol POSRolesLoginCleanupProtocol: Sendable {
    @MainActor func cleanUpIfNeeded()
    func cancel()
}

@MainActor
final class POSRolesLoginCleanup: POSRolesLoginCleanupProtocol {
    private let stores: StoresManager
    private let cleanup: POSRolesStartupCleanup
    private let userDefaults: UserDefaults
    private let protectedDataAvailableProvider: @MainActor () -> Bool
    private let onError: @Sendable (Error) -> Void
    private var didCheck = false

    init(stores: StoresManager,
         cleanup: POSRolesStartupCleanup = POSRolesStartupCleanup(),
         userDefaults: UserDefaults = .standard,
         protectedDataAvailableProvider: @escaping @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable },
         onError: @escaping @Sendable (Error) -> Void = { ServiceLocator.crashLogging.logError($0) }) {
        self.stores = stores
        self.cleanup = cleanup
        self.userDefaults = userDefaults
        self.protectedDataAvailableProvider = protectedDataAvailableProvider
        self.onError = onError
    }

    func cleanUpIfNeeded() {
        guard !didCheck else { return }
        didCheck = true

        guard protectedDataAvailableProvider(),
              !stores.isAuthenticated,
              stores.needsDefaultStore,
              // Authentication may have been initialized before protected data became available.
              stores.sessionManager.defaultCredentials == nil else {
            return
        }
        cleanup.start(userDefaults: userDefaults, onError: onError)
    }

    nonisolated func cancel() {
        cleanup.cancel()
    }
}
