import StoreDesignSystem
import SwiftUI
import struct WooFoundation.ProductImageThumbnail

struct StoreTopPerformersRow: View {

    let data: TopPerformersRow.Data
    let showsDivider: Bool

    @ScaledMetric(relativeTo: .body) private var imageSize = StoreSize.iconContainerSize

    var body: some View {
        Button(action: { data.tapHandler?() }) {
            AdaptiveStack(horizontalAlignment: .leading, verticalAlignment: .top) {
                ProductImageThumbnail(productImageURL: data.imageURL,
                                      productImageSize: imageSize,
                                      scale: 1,
                                      productImageCornerRadius: StoreRadius.small,
                                      foregroundColor: .storeOnSurfaceVariant,
                                      downsamplesImageData: true) {
                    Image(uiImage: data.placeHolder.withRenderingMode(.alwaysTemplate))
                        .foregroundStyle(.storeOnSurfaceVariant)
                }
                .renderedIf(data.showImage)

                VStack(spacing: StoreSpacing.s0) {
                    HStack(alignment: .top, spacing: StoreSpacing.s3) {
                        VStack(alignment: .leading, spacing: StoreSpacing.s2) {
                            Text(data.name)
                                .storeTextStyle(.titleMedium)
                                .lineLimit(2)
                            Text(data.details)
                                .storeTextStyle(.bodyMedium)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text(data.value)
                            .storeTextStyle(.titleMedium)
                    }
                    .foregroundStyle(.storeOnSurface)
                    .multilineTextAlignment(.leading)

                    if showsDivider {
                        StoreDivider()
                            .padding(.top, StorePadding.p3)
                    }
                }
            }
            .padding(.horizontal, StorePadding.p5)
            .padding(.top, StorePadding.p3)
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(data.tapHandler == nil)
        .accessibilityElement(children: .combine)
    }
}
