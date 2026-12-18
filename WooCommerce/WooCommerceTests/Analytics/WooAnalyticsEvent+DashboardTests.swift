import Foundation
import Testing
import Yosemite
@testable import WooCommerce

struct WooAnalyticsEvent_DashboardTests {
    @Test(arguments: [
        (StatsTimeRangeV4.today, "days"),
        (.thisWeek, "weeks"),
        (.thisMonth, "months"),
        (.thisYear, "years"),
        (.custom(from: .now, to: .now), "custom")
    ])
    func test_dashboardMainStatsDate_when_range_is_a_current_card_option_then_keeps_its_value(timeRange: StatsTimeRangeV4,
                                                                                              expectedRange: String) {
        // When
        let event = WooAnalyticsEvent.Dashboard.dashboardMainStatsDate(timeRange: timeRange)

        // Then
        #expect(event.properties["range"] as? String == expectedRange)
    }

    @Test(arguments: [StatsTimeRangeV4.yesterday, .lastWeek, .lastMonth, .quarterToDate, .lastQuarter, .lastYear])
    func test_dashboardMainStatsDate_when_range_is_new_then_sends_no_range_value(timeRange: StatsTimeRangeV4) {
        // When
        let event = WooAnalyticsEvent.Dashboard.dashboardMainStatsDate(timeRange: timeRange)

        // Then
        // The new options have no agreed value yet, and a made-up one would be hard to clean out of the data.
        #expect(event.properties["range"] == nil)
    }
}
