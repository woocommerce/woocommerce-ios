import Testing
import Yosemite
@testable import WooCommerce

struct TopPerformersCardDataSyncUseCaseTests {
    private let remoteConfig = MockRemoteConfig(values: ["analytics_top_performers_count": .int(7)])

    @Test func test_itemLimit_when_analytics_redesign_is_on_then_uses_the_remote_config_count() {
        // When
        let limit = TopPerformersCardDataSyncUseCase.itemLimit(isAnalyticsRedesignEnabled: true, remoteConfig: remoteConfig)

        // Then
        #expect(limit == 7)
    }

    @Test func test_itemLimit_when_the_remote_config_count_is_negative_then_returns_zero_so_the_card_cannot_crash() {
        // Given
        let remoteConfig = MockRemoteConfig(values: ["analytics_top_performers_count": .int(-1)])

        // When
        let limit = TopPerformersCardDataSyncUseCase.itemLimit(isAnalyticsRedesignEnabled: true, remoteConfig: remoteConfig)

        // Then
        #expect(limit == 0)
    }

    @Test func test_itemLimit_when_analytics_redesign_is_off_then_keeps_todays_limit_whatever_the_remote_config_count() {
        // When
        let limit = TopPerformersCardDataSyncUseCase.itemLimit(isAnalyticsRedesignEnabled: false, remoteConfig: remoteConfig)

        // Then
        #expect(limit == TopPerformersCardDataSyncUseCase.topEarnerStatsLimit)
    }
}
