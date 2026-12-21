import SwiftUI

/// The width of a POS modal card in regular width, from the POS design system.
enum POSModalSize: CaseIterable {
    case small
    case medium
    case large
}

/// The height of a POS modal card in regular width: `fixed` keeps one height between steps, `hug` fits the content.
enum POSModalHeight: CaseIterable {
    case fixed
    case hug
}

struct POSModalStyle: Equatable {
    let size: POSModalSize
    let height: POSModalHeight
    let header: POSModalHeaderStyle
    let compactStyle: POSModalCompactStyle

    static let informationSheet = POSModalStyle(size: .large, height: .hug, header: .untitled, compactStyle: .bottomSheet)
}

struct POSModalCardFrame: Equatable {
    let width: CGFloat
    /// `nil` lets the card hug its content.
    let height: CGFloat?

    init(size: POSModalSize, height: POSModalHeight, sizeCategory: ContentSizeCategory, availableSize: CGSize) {
        let availableWidth = max(0, availableSize.width)
        let availableHeight = max(0, availableSize.height)
        width = min(Self.preferredWidth(for: size, sizeCategory: sizeCategory) ?? availableWidth, availableWidth)
        switch height {
        case .fixed:
            self.height = min(Self.preferredFixedHeight(for: sizeCategory) ?? availableHeight, availableHeight)
        case .hug:
            self.height = nil
        }
    }

    /// `nil` for accessibility text sizes, where the card takes all the available space.
    private static func preferredWidth(for size: POSModalSize, sizeCategory: ContentSizeCategory) -> CGFloat? {
        guard !sizeCategory.isAccessibilityCategory else {
            return nil
        }
        let baseWidth: CGFloat = switch size {
        case .small: 520
        case .medium: 660
        case .large: 896
        }
        return baseWidth * textSizeScale(for: sizeCategory)
    }

    private static func textSizeScale(for sizeCategory: ContentSizeCategory) -> CGFloat {
        switch sizeCategory {
        case .extraExtraLarge, .extraExtraExtraLarge:
            1.125
        default:
            1
        }
    }

    private static func preferredFixedHeight(for sizeCategory: ContentSizeCategory) -> CGFloat? {
        guard !sizeCategory.isAccessibilityCategory else {
            return nil
        }
        switch sizeCategory {
        case .extraSmall, .small:
            return 640
        case .extraExtraLarge, .extraExtraExtraLarge:
            return 688
        default:
            return 656
        }
    }
}

private struct POSModalCardFrameModifier: ViewModifier {
    @Environment(\.sizeCategory) private var sizeCategory
    let style: POSModalStyle?
    let availableSize: CGSize

    func body(content: Content) -> some View {
        // One modifier chain, so a switch between card and full screen keeps the content's state.
        let frame = style.map {
            POSModalCardFrame(size: $0.size, height: $0.height, sizeCategory: sizeCategory, availableSize: availableSize)
        }
        POSModalHugHeightLayout(hugsHeight: style?.height == .hug) {
            content
        }
        .frame(width: frame?.width, height: frame?.height)
    }
}

/// A scroll view takes all the height it is offered, so a Hug card offers its content only the content's ideal height,
/// capped by the available height.
struct POSModalHugHeightLayout: Layout {
    let hugsHeight: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else {
            return .zero
        }
        return subview.sizeThatFits(contentProposal(for: proposal, subview: subview))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }

    private func contentProposal(for proposal: ProposedViewSize, subview: LayoutSubview) -> ProposedViewSize {
        guard hugsHeight else {
            return proposal
        }
        let idealHeight = subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)).height
        return ProposedViewSize(width: proposal.width, height: proposal.height.map { min(idealHeight, $0) } ?? idealHeight)
    }
}

extension View {
    /// Pass `nil` when the modal is not shown as a card, so the content keeps its own layout.
    func posModalCardFrame(style: POSModalStyle?, availableSize: CGSize) -> some View {
        modifier(POSModalCardFrameModifier(style: style, availableSize: availableSize))
    }
}
