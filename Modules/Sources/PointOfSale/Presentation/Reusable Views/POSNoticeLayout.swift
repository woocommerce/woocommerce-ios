import SwiftUI

/// Places a notice's icon, text and optional dismiss button from the width it is offered.
/// In a row, the icon is centered beside the text and the dismiss button sits at the top trailing corner.
/// Narrower than `stackedBelowWidth`, the icon and dismiss button share a top row and the text uses the full width below,
/// because between them a title wraps one or two words per line.
/// Deciding during layout, not from a measured width, avoids a second layout pass and keeps the subviews' identity.
struct POSNoticeLayout: Layout {
    let stackedBelowWidth: CGFloat
    /// Horizontal space on each side of the icon in a row.
    let iconInset: CGFloat
    /// Space between the icon, text and dismiss button in a row.
    let rowSpacing: CGFloat
    /// The least space above and below the icon, and below the dismiss button, in a row.
    let rowColumnMinimumSpace: CGFloat
    /// Space between the top row and the text when stacked.
    let stackSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frames(width: proposal.width, subviews: subviews)?.size ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let frames = frames(width: bounds.width, subviews: subviews) else { return }
        let placed = [frames.icon, frames.text, frames.dismiss]
        for (subview, frame) in zip(subviews, placed) {
            guard let frame else { continue }
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading,
                          proposal: ProposedViewSize(frame.size))
        }
    }

    /// Subviews in order: icon, text, then the dismiss button when there is one.
    private func frames(width: CGFloat?, subviews: Subviews) -> Frames? {
        guard subviews.count >= 2 else { return nil }
        let text = subviews[1]
        return Self.frames(width: width,
                           iconSize: subviews[0].sizeThatFits(.unspecified),
                           dismissSize: subviews.count > 2 ? subviews[2].sizeThatFits(.unspecified) : nil,
                           textSize: { text.sizeThatFits(ProposedViewSize(width: $0, height: nil)) },
                           stackedBelowWidth: stackedBelowWidth,
                           iconInset: iconInset,
                           rowSpacing: rowSpacing,
                           rowColumnMinimumSpace: rowColumnMinimumSpace,
                           stackSpacing: stackSpacing)
    }
}

extension POSNoticeLayout {
    struct Frames: Equatable {
        let size: CGSize
        let icon: CGRect
        let text: CGRect
        let dismiss: CGRect?
        let isStacked: Bool
    }

    /// The frames for a given `width`; `nil` asks for the ideal size, which is always a row.
    /// `textSize` returns the text's size for a proposed width.
    static func frames(width: CGFloat?,
                       iconSize: CGSize,
                       dismissSize: CGSize?,
                       textSize: (CGFloat?) -> CGSize,
                       stackedBelowWidth: CGFloat,
                       iconInset: CGFloat,
                       rowSpacing: CGFloat,
                       rowColumnMinimumSpace: CGFloat,
                       stackSpacing: CGFloat) -> Frames {
        if let width, width < stackedBelowWidth {
            let topHeight = max(iconSize.height, dismissSize?.height ?? 0)
            let text = textSize(width)
            let dismiss = dismissSize.map {
                CGRect(origin: CGPoint(x: width - $0.width, y: (topHeight - $0.height) / 2), size: $0)
            }
            return Frames(size: CGSize(width: width, height: topHeight + stackSpacing + text.height),
                          icon: CGRect(origin: CGPoint(x: 0, y: (topHeight - iconSize.height) / 2), size: iconSize),
                          text: CGRect(x: 0, y: topHeight + stackSpacing, width: width, height: text.height),
                          dismiss: dismiss,
                          isStacked: true)
        }

        let iconColumnWidth = iconSize.width + iconInset * 2
        let dismissColumnWidth = dismissSize.map { $0.width + rowSpacing } ?? 0
        let textWidth = width.map { max(0, $0 - iconColumnWidth - rowSpacing - dismissColumnWidth) }
        let text = textSize(textWidth)
        let placedTextWidth = textWidth ?? text.width
        let height = max(text.height,
                         iconSize.height + rowColumnMinimumSpace * 2,
                         dismissSize.map { $0.height + rowColumnMinimumSpace } ?? 0)
        let totalWidth = width ?? (iconColumnWidth + rowSpacing + placedTextWidth + dismissColumnWidth)
        let dismiss = dismissSize.map { CGRect(origin: CGPoint(x: totalWidth - $0.width, y: 0), size: $0) }
        return Frames(size: CGSize(width: totalWidth, height: height),
                      icon: CGRect(origin: CGPoint(x: iconInset, y: (height - iconSize.height) / 2), size: iconSize),
                      text: CGRect(x: iconColumnWidth + rowSpacing, y: (height - text.height) / 2,
                                   width: placedTextWidth, height: text.height),
                      dismiss: dismiss,
                      isStacked: false)
    }
}
