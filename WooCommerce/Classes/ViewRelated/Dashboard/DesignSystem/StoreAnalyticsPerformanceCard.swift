import StoreDesignSystem
import SwiftUI
import protocol WooFoundation.Analytics
import struct Yosemite.DashboardCard
import enum Yosemite.DashboardRevenueStatsType
import enum Yosemite.StatsTimeRangeV4

struct StoreAnalyticsPerformanceCard: View {
    @ObservedObject private var viewModel: StorePerformanceViewModel
    private let timeRangeOptions: [StatsTimeRangeV4]
    @Binding private var timeRange: StatsTimeRangeV4
    private let settingsMenu: StoreAnalyticsSettingsMenu
    private let onCustomRangeRedactedViewTap: () -> Void
    private let onViewAllAnalytics: (Int64, TimeZone, StatsTimeRangeV4) -> Void
    private let analytics: Analytics

    init(viewModel: StorePerformanceViewModel,
         timeRangeOptions: [StatsTimeRangeV4],
         timeRange: Binding<StatsTimeRangeV4>,
         settingsMenu: StoreAnalyticsSettingsMenu,
         onCustomRangeRedactedViewTap: @escaping () -> Void,
         onViewAllAnalytics: @escaping (Int64, TimeZone, StatsTimeRangeV4) -> Void,
         analytics: Analytics = ServiceLocator.analytics) {
        self.viewModel = viewModel
        self.timeRangeOptions = timeRangeOptions
        self._timeRange = timeRange
        self.settingsMenu = settingsMenu
        self.onCustomRangeRedactedViewTap = onCustomRangeRedactedViewTap
        self.onViewAllAnalytics = onViewAllAnalytics
        self.analytics = analytics
    }

    var body: some View {
        StoreDashboardCardSurface {
            header
            if !viewModel.analyticsEnabled {
                StoreDashboardUnavailableAnalyticsView(title: Localization.unavailableAnalytics)
            } else {
                StoreAnalyticsCardControls(timeRangeOptions: timeRangeOptions,
                                           timeRange: $timeRange,
                                           settingsMenu: settingsMenu,
                                           accessibilityPrefix: "performance")
                .padding(.horizontal, StorePadding.p7)
                .padding(.bottom, StorePadding.p7)
                if viewModel.loadingError != nil {
                    StoreDashboardCardErrorView(retry: retry)
                } else {
                    content
                    footer
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("analytics-card-performance")
        .onAppear(perform: viewModel.onViewAppear)
    }
}

private extension StoreAnalyticsPerformanceCard {
    var header: some View {
        StoreDashboardCardHeader(DashboardCard.CardType.performance.name,
                                 showsError: !viewModel.analyticsEnabled || viewModel.loadingError != nil) {
            StoreDashboardCardOverflowMenu(isDisabled: viewModel.syncingData) {
                Button(Localization.hideCard, action: viewModel.hideStorePerformance)
            }
        }
        // The header pads 16; the analytics cards sit at 24.
        .padding(.horizontal, StorePadding.p3)
    }

    var content: some View {
        VStack(spacing: StoreSpacing.s0) {
            StoreSegmentedControl(
                selection: Binding(get: { viewModel.revenueType }, set: { viewModel.didSelectRevenueType($0) }),
                options: DashboardRevenueStatsType.allCases,
                title: revenueTypeTitle
            )
            .accessibilityIdentifier("performance-revenue-type-picker")
            .disabled(viewModel.syncingData)

            Text(viewModel.revenueStatsText)
                .storeTextStyle(.headlineLarge.strong)
                .foregroundStyle(.storeOnSurface)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("revenue-value")
                .padding(.vertical, StorePadding.p7)

            AdaptiveStack(verticalAlignment: .bottom, spacing: StoreSpacing.s5) { stats }
                .padding(.bottom, StorePadding.p8)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, StorePadding.p7)
        .redacted(reason: viewModel.showRedactedState ? .placeholder : [])
        .shimmering(active: viewModel.showRedactedState)
    }

    @ViewBuilder var stats: some View {
        stat(Localization.orders) { statValue(viewModel.orderStatsText) }
        visitStat(Localization.visitors, value: viewModel.visitorStatsText, showsReason: true)
        visitStat(Localization.conversion, value: viewModel.conversionStatsText, showsReason: false)
    }

    @ViewBuilder func visitStat(_ title: String, value: String, showsReason: Bool) -> some View {
        let placeholder = StorePerformanceRedactedStat(iconMode: showsReason ? viewModel.siteVisitStatMode : nil)
        switch viewModel.siteVisitStatMode {
        case .default:
            stat(title) { statValue(value) }
        case .redactedDueToCustomRange where viewModel.unavailableVisitStatsDueToCustomRange:
            Button {
                viewModel.trackInteraction()
                onCustomRangeRedactedViewTap()
            } label: {
                stat(title) { placeholder }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.syncingData)
        case .redactedDueToCustomRange, .redactedDueToJetpack, .hidden:
            stat(title) { placeholder }
        }
    }

    func stat(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(spacing: StoreSpacing.s3) {
            value()
            Text(title)
                .storeTextStyle(.bodySmall)
                .foregroundStyle(.storeOnSurfaceVariant)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    func statValue(_ value: String) -> some View {
        Text(value)
            .storeTextStyle(.bodyLarge.emphasized)
            .foregroundStyle(.storeOnSurface)
    }

    @ViewBuilder var footer: some View {
        StoreDivider(variant: .inset)
        StoreDashboardCardFooterAction(Localization.viewAll, isDisabled: viewModel.syncingData, textStyle: .bodyLarge) {
            viewModel.trackInteraction()
            onViewAllAnalytics(viewModel.siteID, viewModel.siteTimezone, viewModel.timeRange)
        }
        .padding(.top, StorePadding.p3)
        .padding(.bottom, StorePadding.p2)
        // The footer pads 20; the link lines up with the card's content at 24.
        .padding(.horizontal, StorePadding.p2)
        .redacted(reason: viewModel.syncingData ? .placeholder : [])
        .shimmering(active: viewModel.syncingData)
    }

    func retry() {
        analytics.track(event: .DynamicDashboard.cardRetryTapped(type: .performance))
        Task { await viewModel.reloadDataIfNeeded(forceRefresh: true) }
    }

    func revenueTypeTitle(_ type: DashboardRevenueStatsType) -> String {
        switch type {
        case .total: Localization.revenueTypeTotal
        case .gross: Localization.revenueTypeGross
        case .net: Localization.revenueTypeNet
        }
    }

    typealias Localization = StorePerformanceView.Localization
}

#if DEBUG
#Preview {
    StoreAnalyticsPerformanceCard(viewModel: .init(siteID: 123, usageTracksEventEmitter: .init(), sharedTimeRange: .lastMonth),
                                  timeRangeOptions: [.today, .lastMonth],
                                  timeRange: .constant(.lastMonth),
                                  settingsMenu: .preview(showsOrderDateType: true),
                                  onCustomRangeRedactedViewTap: {},
                                  onViewAllAnalytics: { _, _, _ in })
        .padding(StorePadding.p5)
        .background(Color.storeSurfaceDim)
}
#endif
