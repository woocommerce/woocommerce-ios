import Experiments

extension FeatureFlagService {
    /// Whether migrated Store Design System screens should replace their legacy implementations.
    var usesStoreDesignSystem: Bool {
        isFeatureFlagEnabled(.storeDesignSystem)
    }

    /// The redesigned analytics cards are built from design system components only.
    var usesRedesignedAnalyticsCards: Bool {
        usesStoreDesignSystem && isFeatureFlagEnabled(.analyticsCardsRedesign)
    }
}
