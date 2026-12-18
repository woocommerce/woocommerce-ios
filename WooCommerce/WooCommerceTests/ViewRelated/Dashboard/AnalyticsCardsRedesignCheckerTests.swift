import Experiments
import Foundation
import Testing
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct AnalyticsCardsRedesignCheckerTests {
    private let userDefaults: UserDefaults
    private let stores = MockStoresManager(sessionManager: .testingInstance)
    private let overrideStore = StubOverrideStore()

    init() throws {
        let suiteName = "AnalyticsCardsRedesignCheckerTests"
        userDefaults = try #require(UserDefaults(suiteName: suiteName))
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    @Test(arguments: [
        (savedValue: true, expected: true),
        (savedValue: false, expected: false),
        (savedValue: nil, expected: false)
    ] as [(savedValue: Bool?, expected: Bool)])
    func test_isEnabled_when_no_override_then_returns_saved_value_or_off(savedValue: Bool?, expected: Bool) {
        // Given
        userDefaults[.analyticsCardsRedesignEnabled] = savedValue

        // When
        let isEnabled = makeChecker().isEnabled

        // Then
        #expect(isEnabled == expected)
    }

    @Test(arguments: [true, false])
    func test_isEnabled_when_debug_override_is_set_then_wins_over_saved_value(overrideValue: Bool) {
        // Given
        userDefaults[.analyticsCardsRedesignEnabled] = !overrideValue
        overrideStore.value = overrideValue

        // When
        let isEnabled = makeChecker().isEnabled

        // Then
        #expect(isEnabled == overrideValue)
    }

    @Test func test_isEnabled_when_design_system_flag_is_off_then_returns_false_even_if_saved_or_overridden() {
        // Given
        userDefaults[.analyticsCardsRedesignEnabled] = true
        overrideStore.value = true

        // When
        let isEnabled = makeChecker(isDesignSystemEnabled: false).isEnabled

        // Then
        // My store and the background sync must agree, and the cards need the design system.
        #expect(isEnabled == false)
    }

    @Test(arguments: [true, false])
    func test_refresh_when_fetch_succeeds_then_saves_remote_value_for_next_read(remoteValue: Bool) async {
        // Given
        userDefaults[.analyticsCardsRedesignEnabled] = !remoteValue
        stores.resolveRemoteFeatureFlag(returning: remoteValue)
        let checker = makeChecker()

        // When
        await checker.refresh()

        // Then
        #expect(makeChecker().isEnabled == remoteValue)
    }

    @Test func test_refresh_when_fetch_fails_then_keeps_saved_value() async {
        // Given
        // With no stubbed answer the mock returns the caller's default, like the store on a failed fetch.
        userDefaults[.analyticsCardsRedesignEnabled] = true
        let checker = makeChecker()

        // When
        await checker.refresh()

        // Then
        // Going offline must not switch the redesign off for merchants who already have it.
        #expect(makeChecker().isEnabled)
    }

    @Test func test_refresh_when_debug_override_is_set_then_does_not_save_it() async {
        // Given
        // The store answers with the override while one is set.
        overrideStore.value = true
        stores.resolveRemoteFeatureFlag(returning: true)
        let checker = makeChecker()

        // When
        await checker.refresh()
        overrideStore.value = nil

        // Then
        // Clearing the override goes straight back to the real value.
        #expect(makeChecker().isEnabled == false)
    }
}

private extension AnalyticsCardsRedesignCheckerTests {
    func makeChecker(isDesignSystemEnabled: Bool = true) -> AnalyticsCardsRedesignChecker {
        let featureFlagService = MockFeatureFlagService()
        featureFlagService.isFeatureFlagEnabledReturnValue[.storeDesignSystem] = isDesignSystemEnabled
        return AnalyticsCardsRedesignChecker(stores: stores,
                                             overrideStore: overrideStore,
                                             userDefaults: userDefaults,
                                             featureFlagService: featureFlagService)
    }
}

private final class StubOverrideStore: RemoteFeatureFlagOverrideStore {
    var value: Bool?
    func overrideValue(for featureFlag: RemoteFeatureFlag) -> Bool? { value }
    func setOverrideValue(_ value: Bool?, for featureFlag: RemoteFeatureFlag) {}
    func removeAllOverrides() {}
}
