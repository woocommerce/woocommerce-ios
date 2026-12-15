import Testing
import UIKit
@testable import PointOfSale

@MainActor
struct POSAutoLockWindowAttacherTests {
    private let window = UIWindow(frame: .zero)
    private let coordinator: POSAutoLockWindowAttacher.Coordinator
    private let scene = Scene()
    private let session = MockPOSAccessSession(currentStaff: POSLocalRole.admin.staff)
    private let clock = Clock()
    private let controller: POSAutoLockActivityController

    init() {
        controller = POSAutoLockActivityController(session: session, paymentStateProvider: { .idle }, timeout: 60, now: clock.now)
        coordinator = POSAutoLockWindowAttacher.Coordinator { [scene] _ in scene.activationState }
        coordinator.controller = controller
        coordinator.sync(window: window)
        controller.noteActivity()
    }

    private func tearDown() {
        coordinator.detach()
        // UIKit can still have pending safe-area layout work when the test window is released.
        window.subviews.forEach { $0.removeFromSuperview() }
        controller.stop()
    }

    @Test func test_textField_when_edits_are_less_than_a_second_apart_then_waits_a_full_interval_from_the_last_edit() {
        // Given
        defer { tearDown() }
        let field = FocusedField()
        window.addSubview(field)
        clock.advance(55)
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: field)

        // When
        clock.advance(0.5)
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: field)
        clock.advance(59.75)
        controller.handleTimerFire()

        // Then
        #expect(session.lockCallCount == 0)
        clock.advance(0.25)
        controller.handleTimerFire()
        #expect(session.lockCallCount == 1)
    }

    @Test func test_textView_when_added_after_attachment_then_restarts_the_interval() {
        // Given
        defer { tearDown() }
        let editor = FocusedEditor()
        window.addSubview(editor)
        clock.advance(55)

        // When
        NotificationCenter.default.post(name: UITextView.textDidChangeNotification, object: editor)
        clock.advance(5)
        controller.handleTimerFire()

        // Then
        #expect(session.lockCallCount == 0)
    }

    @Test func test_text_when_assigned_programmatically_then_does_not_postpone_lock() {
        // Given
        defer { tearDown() }
        let field = FocusedField()
        let editor = FocusedEditor()
        window.addSubview(field)
        window.addSubview(editor)
        clock.advance(55)

        // When
        field.text = "prefill"
        editor.text = "restored"
        clock.advance(5)
        controller.handleTimerFire()

        // Then
        #expect(session.lockCallCount == 1)
    }

    @Test func test_edit_when_scene_leaves_foreground_then_does_not_postpone_lock() {
        // Given
        defer { tearDown() }
        let field = FocusedField()
        window.addSubview(field)
        clock.advance(55)

        // When
        for state in [UIScene.ActivationState.foregroundInactive, .background, .unattached] {
            scene.activationState = state
            NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: field)
        }
        clock.advance(5)
        controller.handleTimerFire()

        // Then
        #expect(session.lockCallCount == 1)
    }

    @Test func test_edit_when_field_is_not_focused_then_does_not_postpone_lock() {
        // Given
        defer { tearDown() }
        let field = UITextField()
        window.addSubview(field)
        clock.advance(55)

        // When
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: field)
        clock.advance(5)
        controller.handleTimerFire()

        // Then
        #expect(session.lockCallCount == 1)
    }

    @Test func test_edit_when_window_is_replaced_then_the_previous_window_no_longer_counts() {
        // Given
        defer { tearDown() }
        let field = FocusedField()
        window.addSubview(field)
        let nextWindow = UIWindow(frame: .zero)
        coordinator.sync(window: nextWindow)
        clock.advance(55)

        // When
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: field)
        clock.advance(5)
        controller.handleTimerFire()

        // Then
        #expect(session.lockCallCount == 1)
    }

    @Test func test_edit_when_window_is_replaced_then_the_new_window_counts() {
        // Given
        let nextWindow = UIWindow(frame: .zero)
        let field = FocusedField()
        defer {
            field.removeFromSuperview()
            tearDown()
        }
        nextWindow.addSubview(field)
        coordinator.sync(window: nextWindow)
        clock.advance(55)

        // When
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: field)
        clock.advance(5)
        controller.handleTimerFire()

        // Then
        #expect(session.lockCallCount == 0)
    }

    @Test func test_edit_when_coordinator_is_detached_then_does_not_postpone_lock() {
        // Given
        defer { tearDown() }
        let field = FocusedField()
        window.addSubview(field)
        coordinator.detach()
        clock.advance(55)

        // When
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: field)
        clock.advance(5)
        controller.handleTimerFire()

        // Then
        #expect(session.lockCallCount == 1)
    }
}

private extension POSAutoLockWindowAttacherTests {
    @MainActor
    final class Scene {
        var activationState: UIScene.ActivationState = .foregroundActive
    }

    @MainActor
    final class Clock {
        private var date = Date(timeIntervalSinceReferenceDate: 0)

        func now() -> Date { date }

        func advance(_ seconds: TimeInterval) {
            date.addTimeInterval(seconds)
        }
    }

    final class FocusedField: UITextField {
        override var isFirstResponder: Bool { true }
    }

    final class FocusedEditor: UITextView {
        override var isFirstResponder: Bool { true }
    }
}
