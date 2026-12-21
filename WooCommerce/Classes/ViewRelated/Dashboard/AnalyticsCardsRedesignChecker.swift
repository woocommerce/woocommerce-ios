import Foundation
import Yosemite
import protocol Experiments.FeatureFlagService

protocol AnalyticsCardsRedesignCheckerProtocol {
    /// Saved value, so callers never wait on the network.
    var isEnabled: Bool { get }

    /// Fetches the remote value and saves it for the next read.
    @MainActor
    func refresh() async
}

/// Decides whether My store shows the redesigned analytics cards instead of the current ones.
struct AnalyticsCardsRedesignChecker: AnalyticsCardsRedesignCheckerProtocol {
    private let remoteFeatureFlagService: RemoteFeatureFlagServiceProtocol
    private let overrideStore: RemoteFeatureFlagOverrideStore?
    private let userDefaults: UserDefaults
    private let featureFlagService: FeatureFlagService

    init(stores: StoresManager = ServiceLocator.stores,
         overrideStore: RemoteFeatureFlagOverrideStore? = ServiceLocator.remoteFeatureFlagOverrideStore,
         userDefaults: UserDefaults = .standard,
         featureFlagService: FeatureFlagService = ServiceLocator.featureFlagService) {
        self.remoteFeatureFlagService = RemoteFeatureFlagService(stores: stores)
        self.overrideStore = overrideStore
        self.userDefaults = userDefaults
        self.featureFlagService = featureFlagService
    }

    var isEnabled: Bool {
        // These cards are built from design system components only.
        guard featureFlagService.usesStoreDesignSystem else { return false }
        return overrideStore?.overrideValue(for: .analyticsCardsRedesign) ?? savedValue
    }

    @MainActor
    func refresh() async {
        // The store answers with the override when one is set, which isn't the remote value.
        guard overrideStore?.overrideValue(for: .analyticsCardsRedesign) == nil else {
            return
        }
        // A failed fetch returns the default, so passing the saved value keeps it.
        userDefaults[.analyticsCardsRedesignEnabled] = await remoteFeatureFlagService.isEnabled(.analyticsCardsRedesign,
                                                                                               defaultValue: savedValue)
    }

    private var savedValue: Bool {
        userDefaults[.analyticsCardsRedesignEnabled] ?? false
    }
}
