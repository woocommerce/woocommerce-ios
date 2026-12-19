import SwiftUI

/// A saved cart's product images, tiled in a 2×2 grid inside one square.
/// Tiles fill in order; cells beyond the images given show as empty boxes.
struct POSParkedCartImageGrid: View {
    @Environment(\.posMetrics) private var metrics

    /// Up to four tiles. nil shows the product placeholder.
    let imageSources: [String?]
    let size: CGFloat

    private var tileSize: CGFloat {
        max(0, (size - metrics.spacing.xSmall * 3) / 2)
    }

    var body: some View {
        let tiles = Array(imageSources.prefix(Constants.columns * Constants.columns))
        VStack(spacing: metrics.spacing.xSmall) {
            ForEach(0..<Constants.columns, id: \.self) { row in
                HStack(spacing: metrics.spacing.xSmall) {
                    ForEach(0..<Constants.columns, id: \.self) { column in
                        let index = row * Constants.columns + column
                        if index < tiles.count {
                            tile(tiles[index])
                        } else {
                            emptyTile
                        }
                    }
                }
            }
        }
        .padding(metrics.spacing.xSmall)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func tile(_ imageSource: String?) -> some View {
        Group {
            if let imageSource {
                POSItemImageView(imageSource: imageSource, imageSize: tileSize, scale: 1)
            } else {
                Color.posSurfaceDim
                    .overlay {
                        Image(systemName: "archivebox")
                            .font(.posBodyMediumRegular())
                            .foregroundStyle(Color.posOnSurfaceVariantLowest)
                    }
            }
        }
        .frame(width: tileSize, height: tileSize)
        .clipShape(RoundedRectangle(cornerRadius: POSCornerRadiusStyle.small.value))
    }

    private var emptyTile: some View {
        Color.posSurfaceDim
            .frame(width: tileSize, height: tileSize)
            .clipShape(RoundedRectangle(cornerRadius: POSCornerRadiusStyle.small.value))
    }

    private enum Constants {
        static let columns = 2
    }
}

#if DEBUG
#Preview("Image grid") {
    HStack(spacing: POSMetrics.regular.spacing.medium) {
        POSParkedCartImageGrid(imageSources: [nil], size: 96)
        POSParkedCartImageGrid(imageSources: [nil, nil], size: 96)
        POSParkedCartImageGrid(imageSources: [nil, nil, nil], size: 96)
        POSParkedCartImageGrid(imageSources: [nil, nil, nil, nil], size: 96)
    }
    .posPadding(\.medium)
}
#endif
