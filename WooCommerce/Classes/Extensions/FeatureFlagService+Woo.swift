import Experiments

extension FeatureFlagService {
    /// Whether migrated Store Design System screens should replace their legacy implementations.
    var usesStoreDesignSystem: Bool {
        isFeatureFlagEnabled(.storeDesignSystem)
    }

    /// Whether Order Details renders through the Store Design System screen instead of the legacy table.
    var usesStoreDesignSystemOrderDetails: Bool {
        isFeatureFlagEnabled(.storeDesignSystemOrderDetails)
    }
}
