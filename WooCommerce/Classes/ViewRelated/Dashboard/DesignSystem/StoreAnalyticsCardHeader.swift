import StoreDesignSystem
import SwiftUI
import enum Yosemite.StatsTimeRangeV4

/// The redesigned analytics cards' title with the shared date range picker under it.
struct StoreAnalyticsCardHeader: View {
    let title: String
    let timeRangeOptions: [StatsTimeRangeV4]
    @Binding var timeRange: StatsTimeRangeV4
    let settingsMenu: StoreAnalyticsSettingsMenu
    let accessibilityPrefix: String

    var body: some View {
        StoreDashboardCardHeader(title, bottomPadding: StorePadding.p3) {
            EmptyView()
        }
        StoreAnalyticsCardControls(timeRangeOptions: timeRangeOptions,
                                   timeRange: $timeRange,
                                   settingsMenu: settingsMenu,
                                   accessibilityPrefix: accessibilityPrefix)
        .padding(.horizontal, StorePadding.p5)
        .padding(.bottom, StorePadding.p5)
    }
}
