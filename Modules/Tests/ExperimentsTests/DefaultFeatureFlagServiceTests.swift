import Testing
@testable import Experiments

struct DefaultFeatureFlagServiceTests {
    @Test func test_adaptiveCheckout_when_localDeveloper_then_enabled() {
        // Given
        let service = DefaultFeatureFlagService(buildConfig: .localDeveloper)

        // When
        let enabled = service.isFeatureFlagEnabled(.pointOfSaleAdaptiveCheckout)

        // Then
        #expect(enabled)
    }

    @Test func test_adaptiveCheckout_when_alphaOrAppStore_then_disabled() {
        // Given
        let alpha = DefaultFeatureFlagService(buildConfig: .alpha)
        let appStore = DefaultFeatureFlagService(buildConfig: .appStore)

        // When
        let enabledInAlpha = alpha.isFeatureFlagEnabled(.pointOfSaleAdaptiveCheckout)
        let enabledInAppStore = appStore.isFeatureFlagEnabled(.pointOfSaleAdaptiveCheckout)

        // Then
        #expect(!enabledInAlpha)
        #expect(!enabledInAppStore)
    }
}
