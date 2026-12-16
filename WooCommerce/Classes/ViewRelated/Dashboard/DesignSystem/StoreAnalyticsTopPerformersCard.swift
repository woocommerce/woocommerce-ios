import StoreDesignSystem
import SwiftUI
import struct Yosemite.DashboardCard
import enum Yosemite.StatsTimeRangeV4

struct StoreAnalyticsTopPerformersCard: View {
    let timeRangeOptions: [StatsTimeRangeV4]
    @Binding var timeRange: StatsTimeRangeV4

    private let title = DashboardCard.CardType.topPerformers.name

    var body: some View {
        StoreDashboardCardSurface {
            StoreAnalyticsCardHeader(title: title,
                                     timeRangeOptions: timeRangeOptions,
                                     timeRange: $timeRange,
                                     accessibilityPrefix: "top-performers")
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
        .accessibilityIdentifier("analytics-card-topPerformers")
    }
}

#Preview {
    StoreAnalyticsTopPerformersCard(timeRangeOptions: [.lastQuarter], timeRange: .constant(.lastQuarter))
        .padding(StorePadding.p7)
        .background(Color.storeSurface)
}
