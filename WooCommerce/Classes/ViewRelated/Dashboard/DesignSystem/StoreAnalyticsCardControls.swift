import StoreDesignSystem
import SwiftUI
import enum Yosemite.StatsTimeRangeV4

/// The analytics cards' chip row, under the card title.
struct StoreAnalyticsCardControls: View {
    let timeRangeOptions: [StatsTimeRangeV4]
    @Binding var timeRange: StatsTimeRangeV4
    let accessibilityPrefix: String

    var body: some View {
        StoreDashboardDateRangePicker(options: timeRangeOptions,
                                      timeRange: $timeRange,
                                      accessibilityPrefix: accessibilityPrefix)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, StorePadding.p5)
        .padding(.bottom, StorePadding.p5)
    }
}
