import StoreDesignSystem
import SwiftUI

struct StoreOrderDetailsScreen: View {
    let store: StoreOrderDetailsRendererStore

    var body: some View {
        ScrollView {
            LazyVStack(spacing: StoreSpacing.s0) {
                ForEach(store.sections) { section in
                    StoreOrderDetailsSectionView(section: section, store: store)
                }
            }
            .padding(.bottom, StorePadding.p7)
        }
        .accessibilityIdentifier("order-details-table-view")
        .background(Color.storeSurface)
        .refreshable {
            await store.actions.onRefresh()
        }
    }
}

private struct StoreOrderDetailsSectionView: View {
    let section: StoreOrderDetailsSection
    let store: StoreOrderDetailsRendererStore

    var body: some View {
        VStack(spacing: StoreSpacing.s0) {
            captionHeader
            VStack(spacing: StoreSpacing.s0) {
                StoreDivider()
                titleHeader
                ForEach(section.rows) { row in
                    StoreOrderDetailsRowView(row: row, store: store)
                    if row.id != section.rows.last?.id {
                        StoreDivider(variant: .inset)
                    }
                }
                StoreDivider()
            }
            .background(Color.storeSurfaceBright)
        }
    }

    @ViewBuilder private var captionHeader: some View {
        switch section.header {
        case .caption(let title):
            Text(title.uppercased())
                .storeTextStyle(.bodySmall)
                .foregroundStyle(Color.storeOnSurfaceVariant)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, StorePadding.p7)
                .padding(.top, StorePadding.p5)
                .padding(.bottom, StorePadding.p3)
        case .title, nil:
            // The first section sits directly under the navigation bar.
            Color.storeSurface.frame(height: section.id == 0 ? StoreSpacing.s0 : StoreSpacing.s5)
        }
    }

    @ViewBuilder private var titleHeader: some View {
        if case .title(let title) = section.header {
            Text(title)
                .storeTextStyle(.bodyLarge.strong)
                .foregroundStyle(Color.storeOnSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, StorePadding.p7)
                .padding(.top, StorePadding.p5)
        }
    }
}
