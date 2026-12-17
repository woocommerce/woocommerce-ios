import StoreDesignSystem
import SwiftUI
import enum Yosemite.StatsTimeRangeV4

/// The redesigned analytics cards' title with the shared date range picker under it.
struct StoreAnalyticsCardHeader: View {
    let title: String
    let timeRangeOptions: [StatsTimeRangeV4]
    @Binding var timeRange: StatsTimeRangeV4
    let accessibilityPrefix: String

    var body: some View {
        StoreDashboardCardHeader(title, bottomPadding: StorePadding.p3) {
            EmptyView()
        }
        StoreDashboardDateRangePicker(options: timeRangeOptions,
                                      timeRange: $timeRange,
                                      accessibilityPrefix: accessibilityPrefix)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, StorePadding.p5)
        .padding(.bottom, StorePadding.p5)
    }
}
