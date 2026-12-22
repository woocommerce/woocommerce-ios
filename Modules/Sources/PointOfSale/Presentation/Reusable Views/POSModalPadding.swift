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
                .posModalCardPadding()
        }
    }
}

extension View {
    func posModalCardPadding() -> some View {
        modifier(POSModalCardPadding())
    }
}

private struct POSModalCardPadding: ViewModifier {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posModalHasHeader) private var hasHeader
    @Environment(\.posModalHeaderOverlaysContent) private var headerOverlaysContent
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    func body(content: Content) -> some View {
        let length = metrics.modalCardPadding(isCompactWidth: horizontalSizeClass == .compact)
        content
            .padding([.horizontal, .bottom], length)
            .padding(.top, hasHeader && !headerOverlaysContent ? metrics.padding.none : length)
    }
}
