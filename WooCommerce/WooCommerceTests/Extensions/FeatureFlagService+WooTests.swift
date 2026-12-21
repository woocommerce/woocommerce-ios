import Experiments
import Testing
@testable import WooCommerce

struct FeatureFlagServiceWooTests {
    @Test func test_uses_store_design_system_when_feature_flag_is_enabled() {
        // Given
        let featureFlagService = MockFeatureFlagService()
        featureFlagService.isFeatureFlagEnabledReturnValue[.storeDesignSystem] = true

        // When, Then
        #expect(featureFlagService.usesStoreDesignSystem)
    }

    @Test func test_does_not_use_store_design_system_when_feature_flag_is_disabled() {
        // Given
        let featureFlagService = MockFeatureFlagService()
        featureFlagService.isFeatureFlagEnabledReturnValue[.storeDesignSystem] = false

        // When, Then
        #expect(featureFlagService.usesStoreDesignSystem == false)
    }

    @Test(arguments: [
        (isDesignSystemOn: true, isRedesignOn: true, expected: true),
        (isDesignSystemOn: true, isRedesignOn: false, expected: false),
        (isDesignSystemOn: false, isRedesignOn: true, expected: false)
    ])
    func test_usesRedesignedAnalyticsCards_when_either_flag_is_off_then_returns_false_because_the_cards_need_the_design_system(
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
