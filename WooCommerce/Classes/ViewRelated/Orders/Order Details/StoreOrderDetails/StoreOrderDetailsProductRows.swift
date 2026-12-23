import Kingfisher
import StoreDesignSystem
import SwiftUI

struct StoreOrderDetailsProductRow: View {
    let viewModel: ProductDetailsCellViewModel
    let onSelect: () -> Void
    let onViewAddOns: () -> Void

    @ScaledMetric(relativeTo: .body) private var imageSize = StoreSize.iconContainerSize
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s0) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: StoreSpacing.s3) {
                    StoreOrderDetailsLineItem(name: viewModel.name, total: viewModel.total, subtitle: viewModel.subtitle, sku: viewModel.sku) {
                        thumbnail
                    }
                    addOns
                }
                .padding(.top, StorePadding.p4)
                .padding(.bottom, viewModel.hasAddOns ? StorePadding.p0 : StorePadding.p4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("single-product-cell")
            if viewModel.hasAddOns {
                viewAddOnsButton
            }
        }
        // A child item of a bundle or composite product is indented by one thumbnail.
        .padding(.leading, viewModel.isChildProduct ? imageSize : StorePadding.p0)
        .padding(.horizontal, StorePadding.p7)
    }

    /// A link under the item text, as in the legacy cell. `StoreCell` would read as a separate row.
    private var viewAddOnsButton: some View {
        Button(action: onViewAddOns) {
            HStack(spacing: StoreSpacing.s1) {
                Text(ProductDetailsTableViewCell.Localization.viewAddOns)
                    .storeTextStyle(.bodyMedium)
                    .foregroundStyle(Color.storeOnSurface)
                StoreIcon.AngleRight.regular.image(size: .small)
                    .foregroundStyle(Color.storeOnSurfaceVariant)
                    .flipsForRightToLeftLayoutDirection(true)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: StoreSize.minimumTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, imageSize + StoreSpacing.s5)
    }

    @ViewBuilder private var addOns: some View {
        if viewModel.addOns.addOns.isNotEmpty {
            VStack(alignment: .leading, spacing: StoreSpacing.s2) {
                ForEach(viewModel.addOns.addOns, id: \.key) { addOn in
                    Text(addOnText(addOn))
                }
            }
            .storeTextStyle(.bodySmall)
            .foregroundStyle(Color.storeOnSurfaceVariant)
            .multilineTextAlignment(.leading)
            .padding(.leading, imageSize + StoreSpacing.s5)
        }
    }

    private func addOnText(_ addOn: ProductDetailsCellViewModel.AddOnViewModel) -> AttributedString {
        var value = AttributedString(addOn.value)
        value.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString("\(addOn.key): ") + value
    }

    private var thumbnail: some View {
        KFImage
            .resource(DefaultImageService.imageResource(from: viewModel.imageURL?.absoluteString))
            .placeholder {
                Image(uiImage: .productPlaceholderImage.withRenderingMode(.alwaysTemplate))
                    .foregroundStyle(Color.storeOnSurfaceVariant)
            }
            .setProcessor(DownsamplingImageProcessor(size: CGSize(width: imageSize * displayScale, height: imageSize * displayScale)))
            .onFailure { error in
                DefaultImageService.logLoadFailure(originalURL: viewModel.imageURL, error: error)
            }
            .resizable()
            .scaledToFill()
            .storeOrderDetailsThumbnailFrame(size: imageSize)
    }
}

struct StoreOrderDetailsCustomAmountRow: View {
    let viewModel: OrderDetailsCustomAmountCellViewModel

    @ScaledMetric(relativeTo: .body) private var imageSize = StoreSize.iconContainerSize

    var body: some View {
        StoreOrderDetailsLineItem(name: viewModel.name,
                                  total: viewModel.total,
                                  subtitle: ProductDetailsTableViewCell.Localization.customAmount,
                                  sku: nil) {
            StoreIcon.Tag.regular.image(size: .largeIncreased)
                .foregroundStyle(Color.storeOnSurfaceVariant)
                .storeOrderDetailsThumbnailFrame(size: imageSize)
        }
        .padding(.horizontal, StorePadding.p7)
        .padding(.vertical, StorePadding.p4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("custom-amount-cell")
    }
}

/// Thumbnail, name and total over the quantity and SKU lines. The design system has no line item component.
private struct StoreOrderDetailsLineItem<Thumbnail: View>: View {
    let name: String
    let total: String
    let subtitle: String
    let sku: String?
    @ViewBuilder let thumbnail: Thumbnail

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .top, spacing: StoreSpacing.s5) {
            thumbnail
            VStack(alignment: .leading, spacing: StoreSpacing.s2) {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        Text(name)
                        Text(total)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: StoreSpacing.s5) {
                            Text(name)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(total)
                                .fixedSize()
                        }
                    }
                }
                .storeTextStyle(.bodyLarge)
                .foregroundStyle(Color.storeOnSurface)
                Group {
                    Text(subtitle)
                    if let sku {
                        Text(sku)
                    }
                }
                .storeTextStyle(.bodySmall)
                .foregroundStyle(Color.storeOnSurfaceVariant)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private extension View {
    func storeOrderDetailsThumbnailFrame(size: CGFloat) -> some View {
        frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: StoreRadius.medium))
            .overlay {
                RoundedRectangle(cornerRadius: StoreRadius.medium)
                    .strokeBorder(Color.storeOutlineVariant, lineWidth: StoreStrokeWidth.thin)
            }
            .accessibilityHidden(true)
    }
}
