import Experiments
import Testing
@testable import WooCommerce

struct FeatureFlagServiceWooTests {
    @Test(arguments: [true, false])
    func test_usesStoreDesignSystem_when_feature_flag_is_set_then_follows_it(isEnabled: Bool) {
        // Given
        let featureFlagService = MockFeatureFlagService()
        featureFlagService.isFeatureFlagEnabledReturnValue[.storeDesignSystem] = isEnabled

        // When, Then
        #expect(featureFlagService.usesStoreDesignSystem == isEnabled)
    }

    @Test(arguments: [
        (isDesignSystemOn: true, isRedesignOn: true, expected: true),
        (isDesignSystemOn: true, isRedesignOn: false, expected: false),
        (isDesignSystemOn: false, isRedesignOn: true, expected: false)
    ])
    func test_usesRedesignedAnalyticsCards_when_flags_vary_then_returns_true_only_if_both_are_on_because_the_cards_need_the_design_system(
        isDesignSystemOn: Bool,
        isRedesignOn: Bool,
        expected: Bool
    ) {
        // Given
        let featureFlagService = MockFeatureFlagService()
        featureFlagService.isFeatureFlagEnabledReturnValue = [.storeDesignSystem: isDesignSystemOn, .analyticsCardsRedesign: isRedesignOn]

        // When
        let usesRedesignedAnalyticsCards = featureFlagService.usesRedesignedAnalyticsCards

        // Then
        #expect(usesRedesignedAnalyticsCards == expected)
    }
}
