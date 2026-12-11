import Foundation
@testable import NetworkingCore

final class MockApplicationPasswordStorage: ApplicationPasswordStorageType {
    private(set) var applicationPassword: ApplicationPassword?
    private(set) var owner: ApplicationPasswordOwner?

    /// Saves a password without an owner, like the app did before owners were recorded.
    func saveLegacyApplicationPassword(_ password: ApplicationPassword) {
        applicationPassword = password
        owner = nil
    }

    func applicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? {
        self.owner == owner ? applicationPassword : nil
    }

    func claimApplicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? {
        if self.owner == nil, let applicationPassword, owner.canClaim(applicationPassword) {
            self.owner = owner
        }
        return applicationPassword(for: owner)
    }

    func saveApplicationPassword(_ password: ApplicationPassword, for owner: ApplicationPasswordOwner) {
        applicationPassword = password
        self.owner = owner
    }

    @discardableResult
    func removeApplicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? {
        guard self.owner == nil || self.owner == owner else {
            return nil
        }
        let removedPassword = self.owner == nil ? nil : applicationPassword
        applicationPassword = nil
        self.owner = nil
        return removedPassword
    }
}
