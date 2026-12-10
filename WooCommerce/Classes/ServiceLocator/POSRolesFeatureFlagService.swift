import Experiments

struct POSRolesFeatureFlagService: FeatureFlagService {
    let base: FeatureFlagService
    let remoteValueAtLaunch: Bool?
    let overrideValue: () -> Bool?
    let siteID: () -> Int64?
    let hasPINs: (Int64) -> Bool

    func isFeatureFlagEnabled(_ featureFlag: FeatureFlag) -> Bool {
        guard featureFlag == .pointOfSaleRoles else {
            return base.isFeatureFlagEnabled(featureFlag)
        }
        if let siteID = siteID(), hasPINs(siteID) {
            return true
        }
        return overrideValue() ?? remoteValueAtLaunch ?? base.isFeatureFlagEnabled(featureFlag)
    }
}
