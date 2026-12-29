import Foundation
import Testing
@testable import WooCommerce

@MainActor
struct ExternalKeyboardHintModelTests {
    private let textField = NSObject()
    private let otherTextField = NSObject()

    @Test func test_isButtonVisible_when_keyboard_connected_and_text_input_focused_then_is_true() {
        // Given
        let model = makeModel()
        model.externalKeyboardConnectionDidChange(isConnected: true)

        // When
        model.textInputDidBeginEditing(ObjectIdentifier(textField))

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_isButtonVisible_when_no_text_input_focused_then_is_false() {
        // Given
        let model = makeModel()

        // When
        model.externalKeyboardConnectionDidChange(isConnected: true)

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_isButtonVisible_when_no_keyboard_connected_then_is_false() {
        // Given
        let model = makeModel()

        // When
        model.textInputDidBeginEditing(ObjectIdentifier(textField))

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_isButtonVisible_when_software_keyboard_shows_and_hides_then_follows_it() {
        // Given
        let model = makeVisibleModel()

        // When
        model.softwareKeyboardVisibilityDidChange(isVisible: true)
        let isVisibleWithSoftwareKeyboard = model.isButtonVisible
        model.softwareKeyboardVisibilityDidChange(isVisible: false)

        // Then
        #expect(!isVisibleWithSoftwareKeyboard)
        #expect(model.isButtonVisible)
    }

    @Test func test_isButtonVisible_when_editing_ends_then_is_false() {
        // Given
        let model = makeVisibleModel()

        // When
        model.textInputDidEndEditing(ObjectIdentifier(textField))

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_isButtonVisible_when_previous_field_ends_after_next_field_begins_then_stays_true() {
        // Given
        let model = makeVisibleModel()

        // When
        model.textInputDidBeginEditing(ObjectIdentifier(otherTextField))
        model.textInputDidEndEditing(ObjectIdentifier(textField))

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_isButtonVisible_when_hand_typing_detected_then_is_false() {
        // Given
        let model = makeVisibleModel()

        // When
        [0, 0.2, 0.4].forEach { model.textDidChange(at: $0) }

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_isButtonVisible_when_scanner_burst_typed_then_stays_true() {
        // Given
        let model = makeVisibleModel()

        // When
        (0..<13).forEach { model.textDidChange(at: TimeInterval($0) * 0.01) }

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_isButtonVisible_when_hand_typing_detected_then_stays_false_in_the_next_field() {
        // Given
        let model = makeVisibleModel()
        [0, 0.2, 0.4].forEach { model.textDidChange(at: $0) }

        // When
        model.textInputDidEndEditing(ObjectIdentifier(textField))
        model.textInputDidBeginEditing(ObjectIdentifier(otherTextField))

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_isButtonVisible_when_keyboard_reconnects_after_hand_typing_then_is_true() {
        // Given
        let model = makeVisibleModel()
        [0, 0.2, 0.4].forEach { model.textDidChange(at: $0) }

        // When
        model.externalKeyboardConnectionDidChange(isConnected: false)
        model.externalKeyboardConnectionDidChange(isConnected: true)

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_isButtonVisible_when_scanner_burst_follows_hand_typing_then_is_true_again() {
        // Given
        let model = makeVisibleModel()
        [0, 0.2, 0.4].forEach { model.textDidChange(at: $0) }

        // When
        [1.0, 1.01, 1.02, 1.03].forEach { model.textDidChange(at: $0) }

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_isButtonVisible_when_typing_on_the_software_keyboard_then_does_not_count_as_hand_typing() {
        // Given
        let model = makeVisibleModel()
        model.softwareKeyboardVisibilityDidChange(isVisible: true)
        [0, 0.2, 0.4].forEach { model.textDidChange(at: $0) }

        // When
        model.softwareKeyboardVisibilityDidChange(isVisible: false)

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_bottomObstructionHeight_when_text_input_begins_editing_then_matches_the_reported_height() {
        // Given
        let model = makeModel()
        model.externalKeyboardConnectionDidChange(isConnected: true)

        // When
        model.textInputDidBeginEditing(ObjectIdentifier(textField), bottomObstructionHeight: 49)

        // Then
        #expect(model.bottomObstructionHeight == 49)
    }

    @Test func test_buttonTapped_when_hint_closed_then_opens_hint_and_tracks_it() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let model = makeVisibleModel(analyticsProvider: analyticsProvider)

        // When
        model.buttonTapped()

        // Then
        #expect(model.isHintPresented)
        #expect(analyticsProvider.receivedEvents == [WooAnalyticsStat.externalKeyboardHintShown.rawValue])
    }

    @Test func test_buttonTapped_when_hint_open_then_closes_hint_without_tracking() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let model = makeVisibleModel(analyticsProvider: analyticsProvider)
        model.buttonTapped()

        // When
        model.buttonTapped()

        // Then
        #expect(!model.isHintPresented)
        #expect(analyticsProvider.receivedEvents == [WooAnalyticsStat.externalKeyboardHintShown.rawValue])
    }

    @Test func test_isHintPresented_when_button_hides_then_is_false() {
        // Given
        let model = makeVisibleModel()
        model.buttonTapped()

        // When
        model.softwareKeyboardVisibilityDidChange(isVisible: true)

        // Then
        #expect(!model.isHintPresented)
    }

    @Test func test_announceHint_when_voiceover_is_running_and_button_appears_then_announces_once() {
        // Given
        var announcementCount = 0
        let model = makeModel(isVoiceOverRunning: true) { announcementCount += 1 }
        model.externalKeyboardConnectionDidChange(isConnected: true)

        // When
        model.textInputDidBeginEditing(ObjectIdentifier(textField))
        model.softwareKeyboardVisibilityDidChange(isVisible: true)
        model.softwareKeyboardVisibilityDidChange(isVisible: false)

        // Then
        #expect(announcementCount == 1)
    }

    @Test func test_announceHint_when_voiceover_is_not_running_then_does_not_announce() {
        // Given
        var announcementCount = 0
        let model = makeModel(isVoiceOverRunning: false) { announcementCount += 1 }
        model.externalKeyboardConnectionDidChange(isConnected: true)

        // When
        model.textInputDidBeginEditing(ObjectIdentifier(textField))

        // Then
        #expect(model.isButtonVisible)
        #expect(announcementCount == 0)
    }

    @Test func test_announceHint_when_another_field_gets_focus_then_announces_again() {
        // Given
        var announcementCount = 0
        let model = makeModel(isVoiceOverRunning: true) { announcementCount += 1 }
        model.externalKeyboardConnectionDidChange(isConnected: true)
        model.textInputDidBeginEditing(ObjectIdentifier(textField))

        // When
        model.textInputDidBeginEditing(ObjectIdentifier(otherTextField))

        // Then
        #expect(announcementCount == 2)
    }

    @Test func test_announceHint_when_the_same_field_gets_focus_again_after_ending_then_announces_again() {
        // Given
        var announcementCount = 0
        let model = makeModel(isVoiceOverRunning: true) { announcementCount += 1 }
        model.externalKeyboardConnectionDidChange(isConnected: true)
        model.textInputDidBeginEditing(ObjectIdentifier(textField))

        // When
        model.textInputDidEndEditing(ObjectIdentifier(textField))
        model.textInputDidBeginEditing(ObjectIdentifier(textField))

        // Then
        #expect(announcementCount == 2)
    }
}

private extension ExternalKeyboardHintModelTests {
    func makeModel(isVoiceOverRunning: Bool, announceHint: @escaping () -> Void) -> ExternalKeyboardHintModel {
        ExternalKeyboardHintModel(analytics: WooAnalytics(analyticsProvider: MockAnalyticsProvider()),
                                  isVoiceOverRunning: { isVoiceOverRunning },
                                  announceHint: announceHint)
    }

    func makeModel(analyticsProvider: MockAnalyticsProvider = MockAnalyticsProvider()) -> ExternalKeyboardHintModel {
        ExternalKeyboardHintModel(analytics: WooAnalytics(analyticsProvider: analyticsProvider))
    }

    func makeVisibleModel(analyticsProvider: MockAnalyticsProvider = MockAnalyticsProvider()) -> ExternalKeyboardHintModel {
        let model = makeModel(analyticsProvider: analyticsProvider)
        model.externalKeyboardConnectionDidChange(isConnected: true)
        model.textInputDidBeginEditing(ObjectIdentifier(textField))
        return model
    }
}
