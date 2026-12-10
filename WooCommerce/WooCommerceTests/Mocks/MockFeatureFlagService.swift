@testable import WooCommerce
import Experiments
import protocol PointOfSale.POSFeatureFlagProviding

final class MockFeatureFlagService: FeatureFlagService, POSFeatureFlagProviding {
    var isUpdateOrderOptimisticallyOn: Bool
    var isPointOfSaleEnabled: Bool
    var backgroundProductImageUpload: Bool
    var isFeatureFlagEnabledReturnValue: [FeatureFlag: Bool] = [:]
    var selfDrivenPushToken: Bool
    var onRead: ((FeatureFlag) -> Void)?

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
        onRead?(featureFlag)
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
        case .ciabBookings:
            return false
        case .ciabBookingReschedule:
            return false
        case .selfDrivenPushToken:
            return selfDrivenPushToken
        default:
            return false
        }
    }
}
