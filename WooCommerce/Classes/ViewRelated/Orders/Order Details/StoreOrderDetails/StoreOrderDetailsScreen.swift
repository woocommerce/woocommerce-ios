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
                    if row.showsSeparator, row.id != section.rows.last?.id {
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
        case .title, .titleWithMenu, nil:
            // The first section sits directly under the navigation bar.
            Color.storeSurface.frame(height: section.id == 0 ? StoreSpacing.s0 : StoreSpacing.s5)
        }
    }

    @ViewBuilder private var titleHeader: some View {
        switch section.header {
        case .title(let title):
            sectionTitle(title)
                .padding(.horizontal, StorePadding.p7)
                .padding(.top, StorePadding.p5)
        case .titleWithMenu(let title, let menu):
            HStack(spacing: StoreSpacing.s5) {
                sectionTitle(title)
                StoreOrderDetailsMenuButton(actions: store.actions.menuActions(menu))
            }
            .padding(.leading, StorePadding.p7)
            .padding(.trailing, StorePadding.p4)
            .padding(.top, StorePadding.p3)
        case .caption, nil:
            EmptyView()
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .storeTextStyle(.bodyLarge.strong)
            .foregroundStyle(Color.storeOnSurface)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

private extension StoreOrderDetailsRow {
    /// The legacy table hides the separator under these rows.
    var showsSeparator: Bool {
        switch content {
        case .button, .shippingLine, .footnoteLink:
            return false
        case .navigation(let navigation):
            return navigation.showsSeparator
        default:
            return true
        }
    }
}
