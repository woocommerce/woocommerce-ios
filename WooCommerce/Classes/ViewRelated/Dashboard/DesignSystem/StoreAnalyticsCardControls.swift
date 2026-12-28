import StoreDesignSystem
import SwiftUI
import enum Yosemite.StatsTimeRangeV4

/// The analytics cards' chip row, under the card title. Each card applies its own padding.
struct StoreAnalyticsCardControls: View {
    let timeRangeOptions: [StatsTimeRangeV4]
    @Binding var timeRange: StatsTimeRangeV4
    let settingsMenu: StoreAnalyticsSettingsMenu
    let accessibilityPrefix: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: StoreSpacing.s4) {
                chips
            }
            VStack(alignment: .leading, spacing: StoreSpacing.s4) {
                chips
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var chips: some View {
        StoreDashboardDateRangePicker(options: timeRangeOptions,
                                      timeRange: $timeRange,
                                      accessibilityPrefix: accessibilityPrefix)
        settingsMenu
    }
}
