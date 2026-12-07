import SwiftUI

struct POSErrorExclamationMark: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.posLayoutScale) private var layoutScale

    private let size: POSErrorAndAlertIconSize
    init(size: POSErrorAndAlertIconSize = .medium) {
        self.size = size
    }

    var body: some View {
        PointOfSaleAssets.exclamationMark.decorativeImage
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(idealHeight: size.dimension(for: layoutScale), maxHeight: size.dimension(for: layoutScale))
            .layoutPriority(-1)
            .accessibilityHidden(true)
            .renderedIf(!dynamicTypeSize.isAccessibilitySize)
    }
}

#Preview {
    HStack {
        POSErrorExclamationMark(size: .small)
        POSErrorExclamationMark(size: .medium)
        POSErrorExclamationMark(size: .large)
    }
}
