import StoreDesignSystem
import SwiftUI
import struct Yosemite.DashboardCard
import enum Yosemite.StatsTimeRangeV4

/// The redesigned Performance or Top performers card, with the shared date range picker.
struct StoreAnalyticsCard: View {
    private let title: String
    private let accessibilityID: String
    private let accessibilityPrefix: String
    private let timeRangeOptions: [StatsTimeRangeV4]
    @Binding private var timeRange: StatsTimeRangeV4

    init(cardType: DashboardCard.CardType, timeRangeOptions: [StatsTimeRangeV4], timeRange: Binding<StatsTimeRangeV4>) {
        title = cardType.name
        accessibilityID = "analytics-card-\(cardType.rawValue)"
        // Matches the prefixes of today's cards, so UI tests find the same IDs.
        accessibilityPrefix = cardType == .topPerformers ? "top-performers" : cardType.rawValue
        self.timeRangeOptions = timeRangeOptions
        _timeRange = timeRange
    }

    var body: some View {
        StoreDashboardCardSurface {
            StoreDashboardCardHeader(title, bottomPadding: StorePadding.p3) {
                EmptyView()
            }
            StoreDashboardDateRangePicker(options: timeRangeOptions,
                                          timeRange: $timeRange,
                                          accessibilityPrefix: accessibilityPrefix)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, StorePadding.p5)
            .padding(.bottom, StorePadding.p5)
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
        .accessibilityIdentifier(accessibilityID)
    }
}

#Preview("Analytics cards") {
    VStack(spacing: StoreSpacing.s7) {
        StoreAnalyticsCard(cardType: .performance, timeRangeOptions: [.today], timeRange: .constant(.today))
        StoreAnalyticsCard(cardType: .topPerformers, timeRangeOptions: [.lastQuarter], timeRange: .constant(.lastQuarter))
    }
    .padding(StorePadding.p7)
    .background(Color.storeSurface)
}
