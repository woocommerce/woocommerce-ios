import enum WooFoundationCore.BuildConfiguration

public struct DefaultFeatureFlagService: FeatureFlagService, Sendable {
    public init() {}

    public func isFeatureFlagEnabled(_ featureFlag: FeatureFlag) -> Bool {
        let buildConfig = BuildConfiguration.current

        switch featureFlag {
        case .updateOrderOptimistically:
            return buildConfig == .localDeveloper || buildConfig == .alpha
        case .pointOfSale:
            return buildConfig == .localDeveloper || buildConfig == .alpha
        case .backgroundProductImageUpload:
            return buildConfig == .localDeveloper || buildConfig == .alpha
        case .pointOfSaleRoles:
            return true
        case .pointOfSaleCustomAmounts:
            return true
        case .pointOfSaleScanToPay:
            return buildConfig == .localDeveloper
        case .pointOfSaleMarkOrderAsPaid:
            return buildConfig == .localDeveloper
        case .pointOfSaleParkedCarts:
            return true
        case .selfDrivenPushToken:
            return true
        case .clientSideDashboardBanner:
            return buildConfig == .localDeveloper || buildConfig == .alpha
        case .loggedOutFFPanel:
            return !buildConfig.isProduction
        case .storeDesignSystem:
            return true
        case .starReceiptPrinterSupport:
            return true
        case .productImageEditor:
            return buildConfig == .localDeveloper || buildConfig == .alpha
        case .null:
            return true
        case .pointOfSaleOnboardingGuide:
            return true
        case .analyticsCardsRedesign:
            return false
        }
    }
}
