@testable import WooCommerce
import Experiments
import protocol PointOfSale.POSFeatureFlagProviding

final class MockFeatureFlagService: FeatureFlagService, POSFeatureFlagProviding {
    var isUpdateOrderOptimisticallyOn: Bool
    var isPointOfSaleEnabled: Bool
    var backgroundProductImageUpload: Bool
    var isFeatureFlagEnabledReturnValue: [FeatureFlag: Bool] = [:]
    var selfDrivenPushToken: Bool

    init(isUpdateOrderOptimisticallyOn: Bool = false,
         isPointOfSaleEnabled: Bool = false,
         backgroundProductImageUpload: Bool = false,
         selfDrivenPushToken: Bool = false) {
        self.isUpdateOrderOptimisticallyOn = isUpdateOrderOptimisticallyOn
        self.isPointOfSaleEnabled = isPointOfSaleEnabled
        self.backgroundProductImageUpload = backgroundProductImageUpload
        self.selfDrivenPushToken = selfDrivenPushToken
    }

    func isFeatureFlagEnabled(_ featureFlag: FeatureFlag) -> Bool {
        // Checks if we a custom return value is set for a specific flag.
        if let customValue = isFeatureFlagEnabledReturnValue[featureFlag] {
            return customValue
        }

        // Otherwise uses the default implementation.
        switch featureFlag {
        case .updateOrderOptimistically:
            return isUpdateOrderOptimisticallyOn
        case .pointOfSale:
            return isPointOfSaleEnabled
        case .backgroundProductImageUpload:
            return backgroundProductImageUpload
        case .selfDrivenPushToken:
            return selfDrivenPushToken
        default:
            return false
        }
    }
}

extension MockFeatureFlagService {
    static func redesignedAnalyticsCards(isEnabled: Bool) -> MockFeatureFlagService {
        let service = MockFeatureFlagService()
        service.isFeatureFlagEnabledReturnValue = [.storeDesignSystem: true, .analyticsCardsRedesign: isEnabled]
        return service
    }
}
