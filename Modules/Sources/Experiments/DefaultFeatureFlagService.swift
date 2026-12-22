import enum WooFoundationCore.BuildConfiguration

public struct DefaultFeatureFlagService: FeatureFlagService {
    private let buildConfig: BuildConfiguration

    public init() {
        self.init(buildConfig: .current)
    }

    init(buildConfig: BuildConfiguration) {
        self.buildConfig = buildConfig
    }

    public func isFeatureFlagEnabled(_ featureFlag: FeatureFlag) -> Bool {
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
        case .pointOfSaleAdaptiveCheckout:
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
        default:
            return true
        }
    }
}
