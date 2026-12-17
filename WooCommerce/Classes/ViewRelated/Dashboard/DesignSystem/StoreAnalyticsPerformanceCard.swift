import StoreDesignSystem
import SwiftUI
import struct Yosemite.DashboardCard
import enum Yosemite.StatsTimeRangeV4

struct StoreAnalyticsPerformanceCard: View {
    let timeRangeOptions: [StatsTimeRangeV4]
    @Binding var timeRange: StatsTimeRangeV4
    let settingsMenu: StoreAnalyticsSettingsMenu

    private let title = DashboardCard.CardType.performance.name

    var body: some View {
        StoreDashboardCardSurface {
            StoreAnalyticsCardHeader(title: title,
                                     timeRangeOptions: timeRangeOptions,
                                     timeRange: $timeRange,
                                     settingsMenu: settingsMenu,
                                     accessibilityPrefix: "performance")
            VStack(alignment: .leading, spacing: StoreSpacing.s3) {
                ForEach(0..<3, id: \.self) { _ in
                    Text(title)
                        .storeTextStyle(.bodyMedium)
                }
            }
            .redacted(reason: .placeholder)
            .accessibilityHidden(true)
            .padding(.horizontal, StorePadding.p5)
            .padding(.bottom, StorePadding.p7)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("analytics-card-performance")
    }
}

#Preview {
    StoreAnalyticsPerformanceCard(timeRangeOptions: [.today],
                                  timeRange: .constant(.today),
                                  settingsMenu: .init(showsOrderDateType: true,
                                                      updateMode: .scheduled,
                                                      orderDateType: .paid,
                                                      isSaving: false,
                                                      onSelectUpdateMode: { _ in },
                                                      onSelectOrderDateType: { _ in },
                                                      accessibilityPrefix: "performance"))
        .padding(StorePadding.p7)
        .background(Color.storeSurface)
}
