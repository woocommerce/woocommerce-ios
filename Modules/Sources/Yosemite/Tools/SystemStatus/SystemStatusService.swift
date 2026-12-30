import Foundation

public protocol SystemStatusServiceProtocol {
    @MainActor
    func synchronizeSystemInformation(siteID: Int64) async throws -> SystemInformation
}

public struct SystemStatusService: SystemStatusServiceProtocol {
    let stores: StoresManager

    public init(stores: StoresManager) {
        self.stores = stores
    }

    @MainActor
    public func synchronizeSystemInformation(siteID: Int64) async throws -> SystemInformation {
        try await withCheckedThrowingContinuation { continuation in
            let action = SystemStatusAction.synchronizeSystemInformation(siteID: siteID) { result in
                continuation.resume(with: result)
            }
            stores.dispatch(action)
        }
    }
}
