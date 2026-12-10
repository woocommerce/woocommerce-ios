import GameController
import Testing
import UIKit
@testable import WooCommerce

@MainActor
struct ExternalKeyboardHintEventObserverTests {
    private let notificationCenter = NotificationCenter()
    private let keyboard = KeyboardConnectionStub()
    private let clock = ClockStub()
    private let textField = UITextField()
    private let screenBounds = CGRect(x: 0, y: 0, width: 393, height: 852)
    private let model = ExternalKeyboardHintModel(analytics: WooAnalytics(analyticsProvider: MockAnalyticsProvider()))
    private let observer: ExternalKeyboardHintEventObserver

    init() {
        observer = ExternalKeyboardHintEventObserver(model: model,
                                                     notificationCenter: notificationCenter,
                                                     isExternalKeyboardConnected: { [keyboard] in keyboard.isConnected },
                                                     now: { [clock] in clock.time },
                                                     screenBounds: { [screenBounds] in screenBounds })
    }

    @Test func test_start_when_keyboard_connected_and_text_field_begins_editing_then_shows_button() {
        // When
        observer.start()
        notificationCenter.post(name: UITextField.textDidBeginEditingNotification, object: textField)

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_start_when_no_keyboard_connected_then_does_not_show_button() {
        // Given
        keyboard.isConnected = false

        // When
        observer.start()
        notificationCenter.post(name: UITextField.textDidBeginEditingNotification, object: textField)

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_text_view_editing_when_it_begins_and_ends_then_shows_and_hides_button() {
        // Given
        let textView = UITextView()
        observer.start()

        // When
        notificationCenter.post(name: UITextView.textDidBeginEditingNotification, object: textView)
        let isVisibleWhileEditing = model.isButtonVisible
        notificationCenter.post(name: UITextView.textDidEndEditingNotification, object: textView)

        // Then
        #expect(isVisibleWhileEditing)
        #expect(!model.isButtonVisible)
    }

    @Test func test_keyboard_frame_when_software_keyboard_covers_the_screen_bottom_then_hides_button() {
        // Given
        startEditing()
        let softwareKeyboardFrame = CGRect(x: 0, y: 852 - 336, width: 393, height: 336)

        // When
        postKeyboardFrame(softwareKeyboardFrame)

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_keyboard_frame_when_keyboard_is_off_screen_then_shows_button() {
        // Given
        startEditing()
        postKeyboardFrame(CGRect(x: 0, y: 852 - 336, width: 393, height: 336))

        // When
        postKeyboardFrame(CGRect(x: 0, y: 852, width: 393, height: 336))

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_keyboard_frame_when_only_a_short_bar_is_on_screen_then_shows_button() {
        // Given
        startEditing()

        // When
        postKeyboardFrame(CGRect(x: 0, y: 852 - 55, width: 393, height: 55))

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_keyboard_frame_when_it_has_zero_size_then_hides_button() {
        // Given
        startEditing()

        // When
        postKeyboardFrame(.zero)

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_keyboard_frame_when_narrower_than_the_screen_then_hides_button() {
        // Given
        startEditing()

        // When
        postKeyboardFrame(CGRect(x: 0, y: 852 - 55, width: 200, height: 55))

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_keyboard_frame_when_short_but_away_from_the_screen_bottom_then_hides_button() {
        // Given
        startEditing()

        // When
        postKeyboardFrame(CGRect(x: 0, y: 400, width: 393, height: 55))

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_keyboard_frame_when_a_landscape_keyboard_is_docked_then_hides_button() {
        // Given
        let landscapeObserver = makeObserver(screenBounds: CGRect(x: 0, y: 0, width: 852, height: 393))
        startEditing(with: landscapeObserver)

        // When
        postKeyboardFrame(CGRect(x: 0, y: 393 - 162, width: 852, height: 162))

        // Then
        #expect(!model.isButtonVisible)
        withExtendedLifetime(landscapeObserver) {}
    }

    @Test func test_keyboard_frame_when_in_the_previous_orientation_coordinates_then_hides_button() {
        // Given
        let landscapeObserver = makeObserver(screenBounds: CGRect(x: 0, y: 0, width: 852, height: 393))
        startEditing(with: landscapeObserver)

        // When
        postKeyboardFrame(CGRect(x: 0, y: 852, width: 393, height: 336))

        // Then
        #expect(!model.isButtonVisible)
        withExtendedLifetime(landscapeObserver) {}
    }

    @Test func test_keyboard_will_hide_when_its_frame_is_off_screen_then_shows_button() {
        // Given
        startEditing()
        postKeyboardFrame(CGRect(x: 0, y: 852 - 336, width: 393, height: 336))

        // When
        postKeyboardWillHide(frame: CGRect(x: 0, y: 852, width: 393, height: 336))

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_keyboard_will_hide_when_its_frame_has_zero_size_then_hides_button() {
        // Given
        startEditing()

        // When
        postKeyboardWillHide(frame: .zero)

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_keyboard_will_hide_when_software_keyboard_was_visible_then_shows_button() {
        // Given
        startEditing()
        postKeyboardFrame(CGRect(x: 0, y: 852 - 336, width: 393, height: 336))

        // When
        notificationCenter.post(name: UIResponder.keyboardWillHideNotification, object: nil)

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_keyboard_disconnect_when_last_keyboard_goes_then_hides_button() {
        // Given
        startEditing()

        // When
        keyboard.isConnected = false
        notificationCenter.post(name: .GCKeyboardDidDisconnect, object: nil)

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_keyboard_connect_when_text_field_is_being_edited_then_shows_button() {
        // Given
        keyboard.isConnected = false
        startEditing()

        // When
        keyboard.isConnected = true
        notificationCenter.post(name: .GCKeyboardDidConnect, object: nil)

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func test_text_changes_when_typed_at_hand_typing_speed_then_hides_button() {
        // Given
        startEditing()

        // When
        for time in [0, 0.2, 0.4] {
            clock.time = time
            notificationCenter.post(name: UITextField.textDidChangeNotification, object: textField)
        }

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func test_text_field_begins_editing_when_its_screen_has_a_bottom_bar_then_passes_the_bar_height_to_the_model() {
        // Given
        let tabBarObserver = ExternalKeyboardHintEventObserver(model: model,
                                                               notificationCenter: notificationCenter,
                                                               isExternalKeyboardConnected: { true },
                                                               screenBounds: { [screenBounds] in screenBounds },
                                                               bottomObstructionHeight: { _ in 49 })
        tabBarObserver.start()

        // When
        notificationCenter.post(name: UITextField.textDidBeginEditingNotification, object: textField)

        // Then
        #expect(model.bottomObstructionHeight == 49)
        withExtendedLifetime(tabBarObserver) {}
    }

    @Test func test_deinit_when_observer_is_released_without_stop_then_removes_its_observations() {
        // Given
        let spyNotificationCenter = RemovalCountingNotificationCenter()
        var releasedObserver: ExternalKeyboardHintEventObserver? = ExternalKeyboardHintEventObserver(model: model,
                                                                                                    notificationCenter: spyNotificationCenter,
                                                                                                    isExternalKeyboardConnected: { true },
                                                                                                    screenBounds: { [screenBounds] in screenBounds })
        releasedObserver?.start()

        // When
        releasedObserver = nil

        // Then
        #expect(releasedObserver == nil)
        #expect(spyNotificationCenter.removedObserverCount > 0)
    }

    @Test func test_stop_when_called_then_ignores_later_notifications() {
        // Given
        observer.start()

        // When
        observer.stop()
        notificationCenter.post(name: UITextField.textDidBeginEditingNotification, object: textField)

        // Then
        #expect(!model.isButtonVisible)
    }
}

private extension ExternalKeyboardHintEventObserverTests {
    func makeObserver(screenBounds: CGRect) -> ExternalKeyboardHintEventObserver {
        ExternalKeyboardHintEventObserver(model: model,
                                          notificationCenter: notificationCenter,
                                          isExternalKeyboardConnected: { [keyboard] in keyboard.isConnected },
                                          now: { [clock] in clock.time },
                                          screenBounds: { screenBounds })
    }

    func startEditing() {
        startEditing(with: observer)
    }

    func startEditing(with observer: ExternalKeyboardHintEventObserver) {
        observer.start()
        notificationCenter.post(name: UITextField.textDidBeginEditingNotification, object: textField)
    }

    func postKeyboardFrame(_ frame: CGRect) {
        notificationCenter.post(name: UIResponder.keyboardWillChangeFrameNotification,
                                object: nil,
                                userInfo: [UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame)])
    }

    func postKeyboardWillHide(frame: CGRect) {
        notificationCenter.post(name: UIResponder.keyboardWillHideNotification,
                                object: nil,
                                userInfo: [UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame)])
    }
}

@MainActor
struct ExternalKeyboardHintVisibleTabBarHeightTests {
    /// Retained for the whole test so the tab bar stays in a window while it's measured.
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    private let tabBarController = UITabBarController()
    private let screen = UIViewController()
    private let textField = UITextField()

    init() {
        screen.view.addSubview(textField)
        tabBarController.viewControllers = [screen]
        window.rootViewController = tabBarController
        window.isHidden = false
        window.layoutIfNeeded()
    }

    @Test func test_visibleTabBarHeight_when_the_tab_bar_is_on_show_then_is_the_part_above_the_safe_area() {
        // Given
        let tabBarFrame = tabBarController.tabBar.convert(tabBarController.tabBar.bounds, to: window)
        let expectedHeight = window.bounds.maxY - window.safeAreaInsets.bottom - tabBarFrame.minY

        // When
        let height = ExternalKeyboardHintEventObserver.visibleTabBarHeight(for: textField)

        // Then
        #expect(height > 0)
        #expect(height == expectedHeight)
    }

    @Test func test_visibleTabBarHeight_when_the_tab_bar_is_hidden_then_is_zero() {
        // Given
        tabBarController.isTabBarHidden = true
        window.layoutIfNeeded()

        // When
        let height = ExternalKeyboardHintEventObserver.visibleTabBarHeight(for: textField)

        // Then
        #expect(height == 0)
    }

    @Test func test_visibleTabBarHeight_when_the_field_is_not_in_a_tab_bar_controller_then_is_zero() {
        // Given
        let otherWindow = UIWindow(frame: window.frame)
        let otherScreen = UIViewController()
        let otherTextField = UITextField()
        otherScreen.view.addSubview(otherTextField)
        otherWindow.rootViewController = otherScreen
        otherWindow.isHidden = false

        // When
        let height = ExternalKeyboardHintEventObserver.visibleTabBarHeight(for: otherTextField)

        // Then
        #expect(height == 0)
        otherWindow.isHidden = true
    }

    @Test func test_visibleTabBarHeight_when_the_field_is_not_in_a_window_then_is_zero() {
        // When
        let height = ExternalKeyboardHintEventObserver.visibleTabBarHeight(for: UITextField())

        // Then
        #expect(height == 0)
    }
}

private final class KeyboardConnectionStub {
    var isConnected = true
}

private final class ClockStub {
    var time: TimeInterval = 0
}

private final class RemovalCountingNotificationCenter: NotificationCenter, @unchecked Sendable {
    private(set) var removedObserverCount = 0

    override func removeObserver(_ observer: Any) {
        removedObserverCount += 1
        super.removeObserver(observer)
    }
}
