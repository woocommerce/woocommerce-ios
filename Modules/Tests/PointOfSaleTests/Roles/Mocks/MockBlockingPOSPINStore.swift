import Dispatch
@testable import PointOfSale

final class MockBlockingPOSPINStore: POSPINManaging, Sendable {
    private let store: POSLocalPINStore
    private let fails: Bool
    private let blocksValidation: Bool
    private let blocksRemovalAfterCommit: Bool
    private let entered = DispatchSemaphore(value: 0)
    private let release = DispatchSemaphore(value: 0)

    init(store: POSLocalPINStore, fails: Bool = false, blocksValidation: Bool = false, blocksRemovalAfterCommit: Bool = false) {
        self.store = store
        self.fails = fails
        self.blocksValidation = blocksValidation
        self.blocksRemovalAfterCommit = blocksRemovalAfterCommit
    }

    func configuredRoles() throws(POSPINStoreError) -> Set<POSLocalRole> { try store.configuredRoles() }

    func validatePIN(_ pin: String, for role: POSLocalRole) throws(POSPINStoreError) {
        if blocksValidation { try waitForRelease() }
        try store.validatePIN(pin, for: role)
    }

    func preparePIN(_ pin: String, for role: POSLocalRole) throws(POSPINStoreError) -> POSPINCommit {
        try waitForRelease()
        return try store.preparePIN(pin, for: role)
    }

    func removePIN(for role: POSLocalRole) throws(POSPINStoreError) {
        if !blocksRemovalAfterCommit { try waitForRelease() }
        try store.removePIN(for: role)
        if blocksRemovalAfterCommit { try waitForRelease() }
    }

    func waitUntilEntered() async throws {
        let _: Void = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async { [entered] in
                guard entered.wait(timeout: .now() + Self.stuckMutationTimeout) == .success else {
                    continuation.resume(throwing: Failure.mutationDidNotStart)
                    return
                }
                continuation.resume()
            }
        }
    }

    private enum Failure: Error { case mutationDidNotStart }
    private static let stuckMutationTimeout: DispatchTimeInterval = .seconds(30)

    func releaseMutation() { release.signal() }

    private func waitForRelease() throws(POSPINStoreError) {
        entered.signal()
        guard release.wait(timeout: .now() + Self.stuckMutationTimeout) == .success, !fails else { throw .storageFailure }
    }
}
