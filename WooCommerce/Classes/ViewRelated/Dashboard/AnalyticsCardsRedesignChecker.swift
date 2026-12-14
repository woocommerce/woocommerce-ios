import Yosemite

protocol AnalyticsCardsRedesignCheckerProtocol {
    @MainActor
    func isEnabled() async -> Bool
}

/// Decides whether My store shows the redesigned analytics cards instead of the current ones.
struct AnalyticsCardsRedesignChecker: AnalyticsCardsRedesignCheckerProtocol {
    private let remoteFeatureFlagService: RemoteFeatureFlagServiceProtocol

    init(stores: StoresManager = ServiceLocator.stores) {
        self.remoteFeatureFlagService = RemoteFeatureFlagService(stores: stores)
    }

    @MainActor
    func isEnabled() async -> Bool {
        await remoteFeatureFlagService.isEnabled(.analyticsCardsRedesign, defaultValue: false)
    }
}
