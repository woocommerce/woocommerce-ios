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
        (.custom(from: .now, to: .now), "custom"),
        // The new options reuse the names the Analytics Hub already sends.
        (.yesterday, "Yesterday"),
        (.lastWeek, "Last Week"),
        (.lastMonth, "Last Month"),
        (.quarterToDate, "Quarter to Date"),
        (.lastQuarter, "Last Quarter"),
        (.lastYear, "Last Year")
    ])
    func test_dashboardMainStatsDate_when_range_is_selected_then_sends_an_existing_range_value(timeRange: StatsTimeRangeV4,
                                                                                               expectedRange: String) {
        // When
        let event = WooAnalyticsEvent.Dashboard.dashboardMainStatsDate(timeRange: timeRange)

        // Then
        #expect(event.properties["range"] as? String == expectedRange)
    }
}
