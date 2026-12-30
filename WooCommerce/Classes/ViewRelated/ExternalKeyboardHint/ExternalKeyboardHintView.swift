import SwiftUI
import StoreDesignSystem

/// A keyboard button in the bottom trailing corner, above any tab bar, that explains how to show the on-screen keyboard.
struct ExternalKeyboardHintView: View {
    @Bindable var model: ExternalKeyboardHintModel
    let onButtonFrameChange: (CGRect) -> Void

    var body: some View {
        ZStack {
            // Left out of the hierarchy while hidden, so VoiceOver can't reach it.
            if model.isButtonVisible {
                button
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: StoreMotion.selectionDuration), value: model.isButtonVisible)
        .padding(StorePadding.p5)
        .padding(.bottom, model.bottomObstructionHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }
}

extension ExternalKeyboardHintView {
    /// Queued, so VoiceOver finishes reading the focused field first.
    static var voiceOverAnnouncement: NSAttributedString {
        NSAttributedString(string: Localization.hintMessage, attributes: [.accessibilitySpeechQueueAnnouncement: true])
    }
}

private extension ExternalKeyboardHintView {
    var button: some View {
        Button {
            model.buttonTapped()
        } label: {
            // StoreIcon has no keyboard glyph, so this uses the SF Symbol, sized by the text style.
            Image(systemName: "keyboard")
                .storeTextStyle(.titleLarge)
                .foregroundStyle(Color.storeOnPrimaryContainer)
                .frame(width: StoreSize.topAppBarControlSize, height: StoreSize.topAppBarControlSize)
                .background(Color.storePrimaryContainer, in: Circle())
                // The button floats over any screen, so the outline keeps it distinct from what's underneath. The neutral
                // outline colors are for card edges and dividers and are too faint against light screens.
                .overlay(Circle().strokeBorder(Color.storeOnPrimaryContainer, lineWidth: StoreStrokeWidth.regular))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Localization.buttonAccessibilityLabel)
        .accessibilityHint(Localization.buttonAccessibilityHint)
        .storeTooltip(isPresented: $model.isHintPresented,
                      preferredPlacement: .above,
                      title: Localization.hintTitle,
                      message: Localization.hintMessage)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }, action: onButtonFrameChange)
    }

    enum Localization {
        static let buttonAccessibilityLabel = NSLocalizedString(
            "externalKeyboardHint.button.accessibilityLabel",
            value: "On-screen keyboard help",
            comment: "Accessibility label for the button shown on iPhone when a barcode scanner or keyboard hides the on-screen keyboard."
        )
        static let buttonAccessibilityHint = NSLocalizedString(
            "externalKeyboardHint.button.accessibilityHint",
            value: "Explains how to show the on-screen keyboard.",
            comment: "Accessibility hint for the button shown on iPhone when a barcode scanner or keyboard hides the on-screen keyboard."
        )
        static let hintTitle = NSLocalizedString(
            "externalKeyboardHint.tooltip.title",
            value: "Keyboard hidden",
            comment: "Title of the tip shown on iPhone when a barcode scanner or keyboard hides the on-screen keyboard."
        )
        static let hintMessage = NSLocalizedString(
            "externalKeyboardHint.tooltip.message",
            value: "iOS hides the on-screen keyboard while a barcode scanner is connected. "
                + "Double-press the button on your scanner to show it.",
            comment: "Message of the tip shown on iPhone when a barcode scanner or keyboard hides the on-screen keyboard."
        )
    }
}

#Preview("Button") {
    let model = ExternalKeyboardHintModel()
    model.externalKeyboardConnectionDidChange(isConnected: true)
    model.textInputDidBeginEditing(ObjectIdentifier(model))
    return ExternalKeyboardHintView(model: model, onButtonFrameChange: { _ in })
}

#Preview("Button, dark") {
    let model = ExternalKeyboardHintModel()
    model.externalKeyboardConnectionDidChange(isConnected: true)
    model.textInputDidBeginEditing(ObjectIdentifier(model))
    return ExternalKeyboardHintView(model: model, onButtonFrameChange: { _ in })
        .preferredColorScheme(.dark)
}
