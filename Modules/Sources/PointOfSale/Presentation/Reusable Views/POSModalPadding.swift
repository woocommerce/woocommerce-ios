import SwiftUI

extension View {
    /// `posModal` sets the card size. Full-screen flows can fill their current container instead.
    func posModalPadding(fillsAvailableSpace: Bool = false) -> some View {
        self.modifier(POSModalPadding(fillsAvailableSpace: fillsAvailableSpace))
    }
}

struct POSModalPadding: ViewModifier {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.isPOSModalFullScreenFlow) private var isFullScreenFlow
    @Environment(\.posModalHasHeader) private var hasHeader
    @Environment(\.posModalHeaderOverlaysContent) private var headerOverlaysContent

    let fillsAvailableSpace: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if fillsAvailableSpace {
            content
                .padding(metrics.padding.xxLarge)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isFullScreenFlow {
            // The flow header brings its own top spacing.
            content
                .padding(.horizontal, metrics.padding.xxLarge)
                .posFooterBottomPadding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            content
                .padding([.horizontal, .bottom], metrics.padding.xxLarge)
                .padding(.top, topPadding)
        }
    }

    private var topPadding: CGFloat {
        hasHeader && !headerOverlaysContent ? metrics.padding.none : metrics.padding.xxLarge
    }
}
