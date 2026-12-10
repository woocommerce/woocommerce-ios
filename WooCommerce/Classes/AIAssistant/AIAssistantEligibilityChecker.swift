import Foundation
import Yosemite

protocol AIAssistantEligibilityCheckerProtocol {
    @MainActor
    func isEligible(for site: Site?) -> Bool

    @MainActor
    func isEligible(for site: Site?, useCache: Bool) async -> Bool
}

struct AIAssistantEligibilityChecker: AIAssistantEligibilityCheckerProtocol {
    private let remoteFeatureFlagService: RemoteFeatureFlagServiceProtocol

    init(stores: StoresManager = ServiceLocator.stores) {
        self.remoteFeatureFlagService = RemoteFeatureFlagService(stores: stores)
    }

    func isEligible(for site: Site?) -> Bool {
        localEligibility(for: site)
    }

    func isEligible(for site: Site?, useCache: Bool = true) async -> Bool {
        guard localEligibility(for: site) else {
            return false
        }
        return await remoteFeatureFlagService.isEnabled(.wooAIAssistant, defaultValue: true, useCache: useCache)
    }

    private func localEligibility(for site: Site?) -> Bool {
        guard let site else { return false }
        return site.isWordPressComStore || site.isAIAssistantFeatureActive
    }
}
