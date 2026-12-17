import StoreDesignSystem
import SwiftUI
import protocol WooFoundation.Analytics
import struct WooFoundation.ProductImageThumbnail
import enum Yosemite.StatsTimeRangeV4
import struct Yosemite.DashboardCard
import struct Yosemite.TopEarnerStatsItem

struct StoreAnalyticsTopPerformersCard: View {
    @ObservedObject private var viewModel: TopPerformersDashboardViewModel
    private let timeRangeOptions: [StatsTimeRangeV4]
    @Binding private var timeRange: StatsTimeRangeV4
    private let settingsMenu: StoreAnalyticsSettingsMenu
    private let onViewAllAnalytics: (Int64, TimeZone, StatsTimeRangeV4) -> Void
    private let analytics: Analytics

    init(viewModel: TopPerformersDashboardViewModel,
         timeRangeOptions: [StatsTimeRangeV4],
         timeRange: Binding<StatsTimeRangeV4>,
         settingsMenu: StoreAnalyticsSettingsMenu,
         onViewAllAnalytics: @escaping (Int64, TimeZone, StatsTimeRangeV4) -> Void,
         analytics: Analytics = ServiceLocator.analytics) {
        self.viewModel = viewModel
        self.timeRangeOptions = timeRangeOptions
        self._timeRange = timeRange
        self.settingsMenu = settingsMenu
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
                                           accessibilityPrefix: "top-performers")
                .padding(.horizontal, StorePadding.p7)
                .padding(.bottom, StorePadding.p3)
                if viewModel.syncingError != nil {
                    StoreDashboardCardErrorView(retry: retry)
                } else {
                    StoreAnalyticsTopPerformersList(viewModel: viewModel.periodViewModel)
                    footer
                }
            }
        }
        .sheet(item: $viewModel.selectedItem) { item in
            ViewControllerContainer(productDetailView(for: item))
        }
        .onAppear(perform: viewModel.onViewAppear)
    }
}

private extension StoreAnalyticsTopPerformersCard {
    var header: some View {
        StoreDashboardCardHeader(DashboardCard.CardType.topPerformers.name,
                                 showsError: !viewModel.analyticsEnabled || viewModel.syncingError != nil) {
            StoreDashboardCardOverflowMenu(isDisabled: viewModel.syncingData) {
                Button(Localization.hideCard, action: viewModel.dismissTopPerformers)
            }
        }
        // The header pads 16; the analytics cards sit at 24.
        .padding(.horizontal, StorePadding.p3)
    }

    var footer: some View {
        StoreDashboardCardFooterAction(Localization.viewAll, isDisabled: viewModel.syncingData) {
            viewModel.trackInteraction()
            onViewAllAnalytics(viewModel.siteID, viewModel.siteTimezone, viewModel.timeRange)
        }
        .padding(.top, StorePadding.p3)
        .padding(.bottom, StorePadding.p2)
        // The footer pads 20; the link lines up with the rows at 24.
        .padding(.horizontal, StorePadding.p2)
        .redacted(reason: viewModel.periodViewModel.redacted.actionButton ? .placeholder : [])
        .shimmering(active: viewModel.periodViewModel.redacted.actionButton)
    }

    func retry() {
        analytics.track(event: .DynamicDashboard.cardRetryTapped(type: .topPerformers))
        Task { await viewModel.reloadDataIfNeeded(forceRefresh: true) }
    }

    func productDetailView(for item: TopEarnerStatsItem) -> UIViewController {
        let loaderViewController = ProductLoaderViewController(model: .init(topEarnerStatsItem: item),
                                                               siteID: viewModel.siteID,
                                                               forceReadOnly: false)
        return WooNavigationController(rootViewController: loaderViewController)
    }

    typealias Localization = TopPerformersDashboardView.Localization
}

private struct StoreAnalyticsTopPerformersList: View {
    @ObservedObject var viewModel: TopPerformersPeriodViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s0) {
            HStack(spacing: StoreSpacing.s3) {
                Text(TopPerformersPeriodView.Localization.productsTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(Localization.itemsSold)
            }
            .storeTextStyle(.bodyMedium)
            .foregroundStyle(.storeOnSurfaceVariantLowest)
            .padding(.horizontal, StorePadding.p7)
            // Figma's 24 ends at the trimmed glyph box; 12 to the line box keeps the rows where Figma has them.
            .padding(.top, StorePadding.p4)
            .redacted(reason: viewModel.redacted.rows ? .placeholder : [])
            .shimmering(active: viewModel.redacted.rows)

            if viewModel.rows.isNotEmpty {
                VStack(spacing: StoreSpacing.s0) {
                    ForEach(viewModel.rows.indexed(), id: \.0) { _, row in
                        StoreAnalyticsTopPerformersRow(data: row)
                        StoreDivider(variant: .inset)
                    }
                }
                .redacted(reason: viewModel.redacted.rows ? .placeholder : [])
                .shimmering(active: viewModel.redacted.rows)
            } else {
                StoreTopPerformersEmptyView()
            }
        }
    }

    enum Localization {
        static let itemsSold = NSLocalizedString(
            "storeAnalyticsTopPerformersCard.itemsSold",
            value: "Items sold",
            comment: "Column title for the number of items sold per product on the Top Performers card in My store."
        )
    }
}

private struct StoreAnalyticsTopPerformersRow: View {
    let data: TopPerformersRow.Data

    @ScaledMetric(relativeTo: .body) private var imageSize = StoreSize.iconContainerSize

    var body: some View {
        Button(action: { data.tapHandler?() }) {
            AdaptiveStack(horizontalAlignment: .leading, verticalAlignment: .top, spacing: StoreSpacing.s5) {
                ProductImageThumbnail(productImageURL: data.imageURL,
                                      productImageSize: imageSize,
                                      scale: 1,
                                      productImageCornerRadius: StoreRadius.medium,
                                      foregroundColor: .storeOnSurfaceVariant,
                                      downsamplesImageData: true) {
                    Image(uiImage: data.placeHolder.withRenderingMode(.alwaysTemplate))
                        .foregroundStyle(.storeOnSurfaceVariant)
                }
                .renderedIf(data.showImage)

                HStack(alignment: .top, spacing: StoreSpacing.s5) {
                    // Figma's 12 is between trimmed glyph boxes; 4 between line boxes renders it and keeps 92pt.
                    VStack(alignment: .leading, spacing: StoreSpacing.s2) {
                        Text(data.name)
                            .storeTextStyle(.bodyLarge.emphasized)
                            .foregroundStyle(.storeOnSurface)
                            .lineLimit(2)
                        Text(data.details)
                            .storeTextStyle(.bodyMedium)
                            .foregroundStyle(.storeOnSurfaceVariant)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(data.value)
                        .storeTextStyle(.bodyLarge.emphasized)
                        .foregroundStyle(.storeOnSurface)
                }
                .multilineTextAlignment(.leading)
            }
            .padding(StorePadding.p7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(data.tapHandler == nil)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Loaded") {
    StoreAnalyticsTopPerformersCard(
        viewModel: {
            let viewModel = TopPerformersDashboardViewModel(siteID: 123, usageTracksEventEmitter: .init(), itemLimit: 3)
            viewModel.periodViewModel.update(state: .loaded(rows: [
                .init(productID: 1, productName: "Enamel Mug", quantity: 8, total: 80, currency: "USD", imageUrl: nil),
                .init(productID: 2, productName: "Moka Pot", quantity: 5, total: 80, currency: "USD", imageUrl: nil),
                .init(productID: 3, productName: "Hario V60 Dripper", quantity: 4, total: 80, currency: "USD", imageUrl: nil)
            ]))
            return viewModel
        }(),
        timeRangeOptions: [.today, .thisWeek, .thisMonth],
        timeRange: .constant(.today),
        settingsMenu: .init(showsOrderDateType: false,
                            updateMode: .scheduled,
                            orderDateType: nil,
                            isSaving: false,
                            onSelectUpdateMode: { _ in },
                            onSelectOrderDateType: { _ in },
                            accessibilityPrefix: "top-performers"),
        onViewAllAnalytics: { _, _, _ in }
    )
    .padding(StorePadding.p5)
    .background(Color.storeSurfaceDim)
}

#Preview("Loading") {
    StoreAnalyticsTopPerformersCard(
        viewModel: .init(siteID: 123, usageTracksEventEmitter: .init(), itemLimit: 3),
        timeRangeOptions: [.today, .thisWeek, .thisMonth],
        timeRange: .constant(.today),
        settingsMenu: .init(showsOrderDateType: false,
                            updateMode: .scheduled,
                            orderDateType: nil,
                            isSaving: false,
                            onSelectUpdateMode: { _ in },
                            onSelectOrderDateType: { _ in },
                            accessibilityPrefix: "top-performers"),
        onViewAllAnalytics: { _, _, _ in }
    )
    .padding(StorePadding.p5)
    .background(Color.storeSurfaceDim)
}
