import Foundation
import Observation
import protocol WooFoundation.Analytics

/// Decides when to offer the keyboard hint on iPhone. iOS can't tell a barcode scanner from a keyboard, so it hides
/// the on-screen keyboard while a scanner is connected, and iPhone has no system control to bring it back.
@MainActor
@Observable
final class ExternalKeyboardHintModel {
    private(set) var isButtonVisible = false
    /// Bound to the tooltip, which sets it to `false` when tapped.
    var isHintPresented = false
    /// How far the focused screen's own bottom bars, such as the tab bar, reach above the bottom safe area.
    private(set) var bottomObstructionHeight: CGFloat = 0

    @ObservationIgnored private let analytics: Analytics
    @ObservationIgnored private let isVoiceOverRunning: () -> Bool
    @ObservationIgnored private let announceHint: () -> Void
    @ObservationIgnored private var announcedTextInput: ObjectIdentifier?
    @ObservationIgnored private var isExternalKeyboardConnected = false
    @ObservationIgnored private var focusedTextInput: ObjectIdentifier?
    @ObservationIgnored private var isSoftwareKeyboardVisible = false
    @ObservationIgnored private var hasDetectedHandTyping = false
    @ObservationIgnored private var typingRhythmDetector = TypingRhythmDetector()

    init(analytics: Analytics = ServiceLocator.analytics,
         isVoiceOverRunning: @escaping () -> Bool = { false },
         announceHint: @escaping () -> Void = {}) {
        self.analytics = analytics
        self.isVoiceOverRunning = isVoiceOverRunning
        self.announceHint = announceHint
    }

    func externalKeyboardConnectionDidChange(isConnected: Bool) {
        if !isConnected {
            hasDetectedHandTyping = false
            typingRhythmDetector.reset()
        }
        isExternalKeyboardConnected = isConnected
        updateButtonVisibility()
    }

    func textInputDidBeginEditing(_ textInput: ObjectIdentifier, bottomObstructionHeight: CGFloat = 0) {
        focusedTextInput = textInput
        self.bottomObstructionHeight = bottomObstructionHeight
        updateButtonVisibility()
    }

    func textInputDidEndEditing(_ textInput: ObjectIdentifier) {
        // Moving between fields can report the new field's start before the old field's end.
        guard focusedTextInput == textInput else { return }
        focusedTextInput = nil
        announcedTextInput = nil
        updateButtonVisibility()
    }

    func textDidChange(at time: TimeInterval) {
        guard isExternalKeyboardConnected, !isSoftwareKeyboardVisible else { return }
        switch typingRhythmDetector.recordEdit(at: time) {
        case .handTyping:
            hasDetectedHandTyping = true
        case .scanning:
            // Someone who typed on a keyboard earlier is scanning again, so the scanner may be what's hiding the keyboard.
            hasDetectedHandTyping = false
        case nil:
            return
        }
        updateButtonVisibility()
    }

    func softwareKeyboardVisibilityDidChange(isVisible: Bool) {
        isSoftwareKeyboardVisible = isVisible
        updateButtonVisibility()
    }

    func buttonTapped() {
        if !isHintPresented {
            analytics.track(.externalKeyboardHintShown)
        }
        isHintPresented.toggle()
    }
}

private extension ExternalKeyboardHintModel {
    func updateButtonVisibility() {
        isButtonVisible = isExternalKeyboardConnected
            && focusedTextInput != nil
            && !isSoftwareKeyboardVisible
            && !hasDetectedHandTyping
        if !isButtonVisible {
            isHintPresented = false
        }
        // VoiceOver can't reach the button or its tooltip, so its users hear the hint instead, once each time a field gets focus.
        if isButtonVisible, let focusedTextInput, announcedTextInput != focusedTextInput, isVoiceOverRunning() {
            announcedTextInput = focusedTextInput
            announceHint()
        }
    }
}
