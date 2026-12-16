import StoreDesignSystem
import SwiftUI
import struct Yosemite.DashboardCard

/// Placeholder for a redesigned analytics card until its content is built.
struct StoreAnalyticsSkeletonCard: View {
    private let title: String
    private let accessibilityID: String

    init(cardType: DashboardCard.CardType) {
        title = cardType.name
        accessibilityID = "analytics-skeleton-card-\(cardType.rawValue)"
    }

    var body: some View {
        StoreDashboardCardSurface {
            StoreDashboardCardHeader(title) {
                EmptyView()
            }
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

#Preview("Analytics skeleton cards") {
    VStack(spacing: StoreSpacing.s7) {
        StoreAnalyticsSkeletonCard(cardType: .performance)
        StoreAnalyticsSkeletonCard(cardType: .topPerformers)
    }
    .padding(StorePadding.p7)
    .background(Color.storeSurface)
}
