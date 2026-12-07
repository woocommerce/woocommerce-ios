import SwiftUI

struct POSErrorXMark: View {
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.posLayoutScale) private var layoutScale

    private let size: POSErrorAndAlertIconSize
    private let color: Color

    init(size: POSErrorAndAlertIconSize = .large, color: Color = .posAlert) {
        self.size = size
        self.color = color
    }

    var body: some View {
        PointOfSaleAssets.error.decorativeImage
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(maxHeight: size.dimension(for: layoutScale))
            .font(.system(size: size.dimension(for: layoutScale)))
            .foregroundStyle(color)
            .accessibilityHidden(true)
            .renderedIf(!dynamicTypeSize.isAccessibilitySize)
    }
}

#Preview {
    HStack {
        POSErrorXMark(size: .small)
        POSErrorXMark(size: .medium)
        POSErrorXMark(size: .large)
    }
}
