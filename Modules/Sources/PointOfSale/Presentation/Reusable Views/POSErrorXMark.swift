import SwiftUI

struct POSErrorXMark: View {
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.posMetrics) private var metrics

    private let size: POSErrorAndAlertIconSize
    private let color: Color

    init(size: POSErrorAndAlertIconSize = .fullScreen, color: Color = .posAlert) {
        self.size = size
        self.color = color
    }

    var body: some View {
        PointOfSaleAssets.error.decorativeImage
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(idealHeight: size.dimension(in: metrics), maxHeight: size.dimension(in: metrics))
            .font(.system(size: size.dimension(in: metrics)))
            .foregroundStyle(color)
            .accessibilityHidden(true)
            .renderedIf(!dynamicTypeSize.isAccessibilitySize)
    }
}

#Preview {
    HStack(spacing: POSMetrics.regular.spacing.small) {
        POSErrorXMark(size: .inline(.small))
        POSErrorXMark(size: .inline(.medium))
        POSErrorXMark(size: .dialog)
        POSErrorXMark()
    }
}
