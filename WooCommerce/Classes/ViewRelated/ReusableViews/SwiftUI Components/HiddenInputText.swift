import SwiftUI
import UIKit
import WooFoundation

/// The visible text of an input that types into a `FocusableHiddenInputTextField`, with the system cursor where the next character will appear.
///
struct HiddenInputText: View {
    let beforeCursor: String
    let afterCursor: String
    let numericTextSeparators: Set<Character>
    let isFocused: Bool

    @Environment(\.layoutDirection) private var layoutDirection
    @State private var appActivationCount = 0

    var body: some View {
        (text(beforeCursor).customAttribute(BeforeCursor()) + text(afterCursor))
            .minimumScaleFactor(0.1)
            .lineLimit(1)
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { proxy in
                    if isFocused, let text = layouts.first, let line = text.layout.first {
                        let origin = proxy[text.origin]
                        let lineRect = line.typographicBounds.rect
                        let leadingEdge = layoutDirection == .leftToRight ? lineRect.minX : lineRect.maxX

                        TextCursor(text: beforeCursor)
                            // iOS stops the blinking while the app is in the background and restarts it only for text fields,
                            // so a new cursor replaces this one when the app becomes active again.
                            .id(appActivationCount)
                            .frame(width: Layout.cursorWidth, height: lineRect.height)
                            .position(x: origin.x + (endOfTextBeforeCursor(in: line) ?? leadingEdge),
                                      y: origin.y + lineRect.midY)
                    }
                }
                // `Text.Layout` measures from the left in both directions, but `position` is mirrored in right-to-left layouts.
                .environment(\.layoutDirection, .leftToRight)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                appActivationCount += 1
            }
    }
}

private extension HiddenInputText {
    struct BeforeCursor: TextAttribute {}

    enum Layout {
        static let cursorWidth: CGFloat = 2
    }

    func text(_ string: String) -> Text {
        Text(BidirectionalText.isolateLeftToRightNumericRuns(in: string, separators: numericTextSeparators))
    }

    func endOfTextBeforeCursor(in line: Text.Layout.Line) -> CGFloat? {
        line.filter { $0[BeforeCursor.self] != nil }
            .flatMap { $0 }
            // The marks that isolate the number have no width, and in right-to-left text they are placed away from its last digit.
            .filter { $0.typographicBounds.width > 0 }
            .max { $0.characterIndices.lexicographicallyPrecedes($1.characterIndices) }?
            .typographicBounds.rect.maxX
    }
}

private struct TextCursor: UIViewRepresentable {
    /// Typing changes this text, which keeps the cursor from blinking until the user pauses.
    let text: String

    func makeUIView(context: Context) -> UIStandardTextCursorView {
        let cursorView = UIStandardTextCursorView()
        cursorView.tintColor = .accent
        cursorView.isBlinking = true
        return cursorView
    }

    func updateUIView(_ cursorView: UIStandardTextCursorView, context: Context) {
        cursorView.resetBlinkAnimation()
    }
}
