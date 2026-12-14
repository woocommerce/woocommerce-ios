import Foundation
import Testing
import Yosemite
@testable import WooCommerce

/// Range values must be ones already in the data, so My store adds no new analytics names.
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
    func test_dashboardMainStatsDate_when_range_is_new_then_uses_the_Analytics_Hub_name(timeRange: StatsTimeRangeV4) {
        // When
        let event = WooAnalyticsEvent.Dashboard.dashboardMainStatsDate(timeRange: timeRange)

        // Then
        #expect(event.properties["range"] as? String == AnalyticsHubTimeRangeSelection.SelectionType(timeRange).tracksIdentifier)
    }
}
