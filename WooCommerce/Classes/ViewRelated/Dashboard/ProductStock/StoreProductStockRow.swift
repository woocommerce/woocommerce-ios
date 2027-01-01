import StoreDesignSystem
import SwiftUI
import struct WooFoundation.ProductImageThumbnail

struct StoreProductStockRow: View {
    @ScaledMetric(relativeTo: .body) private var imageSize = StoreSize.iconContainerSize

    let data: ProductStockRow.RowData
    let showDivider: Bool
    let tapHandler: () -> Void

    var body: some View {
        Button(action: tapHandler) {
            VStack(spacing: StoreSpacing.s0) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: StoreSpacing.s5) {
                        thumbnail
                        details
                        Spacer(minLength: StoreSpacing.s0)
                        stockCount
                    }

                    HStack(alignment: .center, spacing: StoreSpacing.s5) {
                        VStack(alignment: .leading, spacing: StoreSpacing.s3) {
                            thumbnail
                            details
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        stockCount
                    }
                }
                .foregroundStyle(.storeOnSurface)
                .padding(StorePadding.p5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)

                if showDivider {
                    StoreDivider(variant: .inset)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var thumbnail: some View {
        ProductImageThumbnail(productImageURL: data.imageURL,
                              productImageSize: imageSize,
                              scale: 1,
                              productImageCornerRadius: StoreRadius.small,
                              foregroundColor: .storeOnSurfaceVariant,
                              downsamplesImageData: true) {
            Image(uiImage: .productPlaceholderImage.withRenderingMode(.alwaysTemplate))
                .foregroundStyle(.storeOnSurfaceVariant)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s2) {
            Text(data.name)
                .storeTextStyle(.titleMedium)
            if data.subtitle.isNotEmpty {
                Text(data.subtitle)
                    .storeTextStyle(.bodyMedium)
            }
        }
        .multilineTextAlignment(.leading)
    }

    private var stockCount: some View {
        Text(data.accessoryText)
            .storeTextStyle(.titleMedium)
            .foregroundStyle(data.accessoryIsError ? .storeOnErrorContainer : .storeOnSurface)
            .padding(.horizontal, StorePadding.p2)
            .background(data.accessoryIsError ? Color.storeErrorContainer : .clear)
            .clipShape(.rect(cornerRadius: StoreRadius.medium))
    }
}
