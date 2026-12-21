import SwiftUI

/// Applies a shadow to an edge of the View component
/// Note that this uses the POSShadow definition, which has vertically offset shadows.
/// Shadows at the top edge of a view will be less prominent than those at the bottom or leading/trailing.
///
struct POSEdgeShadowViewModifier: ViewModifier {
    let backgroundColor: Color
    let edges: Edge.Set
    let isVisible: Bool

    func body(content: Content) -> some View {
        content
            .background(
                backgroundColor
                    .posShadow(.medium)
                    .mask(Rectangle().padding(edges, -20))
                    .opacity(isVisible ? 1 : 0)
            )
    }
}

extension View {
    /// Toggle `isVisible` instead of applying this conditionally: changing the view identity resets the state
    /// of the content, which can change its size and the condition again.
    func applyEdgeShadow(backgroundColor: Color, edges: Edge.Set, isVisible: Bool) -> some View {
        self.modifier(POSEdgeShadowViewModifier(backgroundColor: backgroundColor, edges: edges, isVisible: isVisible))
    }
}
