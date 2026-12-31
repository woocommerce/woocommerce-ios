import Foundation
@testable import WooCommerce

final class MockWooSubscriptionProductsEligibilityChecker: WooSubscriptionProductsEligibilityCheckerProtocol {
    private let isEligible: Bool
    private let canCreateSimpleSubscription: Bool
    private let canCreateVariableSubscription: Bool

    /// The creation flags default to `isEligible`, which is how a store without the creation settings behaves.
    init(isEligible: Bool,
         canCreateSimpleSubscription: Bool? = nil,
         canCreateVariableSubscription: Bool? = nil) {
        self.isEligible = isEligible
        self.canCreateSimpleSubscription = canCreateSimpleSubscription ?? isEligible
        self.canCreateVariableSubscription = canCreateVariableSubscription ?? isEligible
    }

    func isSiteEligible() -> Bool {
        isEligible
    }

    func canCreateSimpleSubscriptionProducts() -> Bool {
        canCreateSimpleSubscription
    }

    func canCreateVariableSubscriptionProducts() -> Bool {
        canCreateVariableSubscription
    }
}
