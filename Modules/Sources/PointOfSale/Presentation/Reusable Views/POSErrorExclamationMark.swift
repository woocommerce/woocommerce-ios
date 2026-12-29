import SwiftUI

struct POSErrorExclamationMark: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.posMetrics) private var metrics

    private let size: POSErrorAndAlertIconSize
    init(size: POSErrorAndAlertIconSize = .fullScreen) {
        self.size = size
    }

    var body: some View {
        PointOfSaleAssets.exclamationMark.decorativeImage
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(idealHeight: size.dimension(in: metrics), maxHeight: size.dimension(in: metrics))
            .layoutPriority(-1)
            .accessibilityHidden(true)
            .renderedIf(!dynamicTypeSize.isAccessibilitySize)
    }
}

#Preview {
    HStack(spacing: POSMetrics.regular.spacing.small) {
        POSErrorExclamationMark(size: .inline(.small))
        POSErrorExclamationMark(size: .inline(.medium))
        POSErrorExclamationMark(size: .dialog)
        POSErrorExclamationMark()
    }
}
