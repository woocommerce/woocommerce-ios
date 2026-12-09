# External Keyboard Hint Implementation Plan (WOOMOB-4972)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

> Working document for the WOOMOB-4972 branch. Revert this commit before opening the PR.

**Goal:** On iPhone, when an external keyboard such as a barcode scanner hides the on-screen keyboard, show a keyboard button that explains how to get the keyboard back.

**Architecture:** A pure `TypingRhythmDetector` and an `@Observable` `ExternalKeyboardHintModel` decide when the button shows. An `ExternalKeyboardHintEventObserver` feeds the model from UIKit and GameController notifications. A pass-through, never-key `ExternalKeyboardHintWindow` hosts the SwiftUI `ExternalKeyboardHintView` above every screen, POS included. `SceneDelegate` sets it up on iPhone only. See `docs/superpowers/specs/2026-12-09-external-keyboard-hint-design.md`.

**Tech Stack:** Swift 5 mode (app target, `SWIFT_STRICT_CONCURRENCY = minimal`), SwiftUI, UIKit, GameController, Observation, StoreDesignSystem, Swift Testing.

---

## Conventions for every task

- Work in `/Users/admin/Developer/woocommerce-ios-worktrees/woomob-4972`, branch `WOOMOB-4972-scanner-keyboard-hint`. Never commit to `release/26.2` directly.
- New files go under `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/` and `WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/`. Both are file-system-synchronized groups, so the Xcode project needs no edits.
- Tests use Swift Testing, snake_case names, and `// Given` / `// When` / `// Then` blocks.
- Commit messages: capitalized verb, no trailing period, **no `Co-Authored-By`**, no mention of AI tools.
- Test command template (iPhone 16 isn't installed here; use iPhone 17):

```bash
xcodebuild -workspace WooCommerce.xcworkspace -scheme WooCommerce \
  -derivedDataPath "$PWD/DerivedData" \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  test -only-testing:"WooCommerceTests/<SuiteName>" 2>&1 | tail -40
```

The first build in a fresh worktree takes a long time. Later runs reuse `DerivedData/`.

## File map

| File | Task |
|---|---|
| Create `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/TypingRhythmDetector.swift` | 1 |
| Create `WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/TypingRhythmDetectorTests.swift` | 1 |
| Create `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintModel.swift` | 2, 3 |
| Create `WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintModelTests.swift` | 2, 3 |
| Modify `Modules/Sources/WooFoundationCore/Analytics/WooAnalyticsStat.swift` | 3 |
| Create `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintEventObserver.swift` | 4 |
| Create `WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintEventObserverTests.swift` | 4 |
| Create `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintView.swift` | 5 |
| Create `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintWindow.swift` | 6 |
| Modify `WooCommerce/Classes/SceneDelegate.swift` | 7 |
| Modify `RELEASE-NOTES.txt` | 8 |

Commits: one per task, so each builds and passes its own tests.

---

### Task 1: Tell hand typing from scanner bursts

**Files:**
- Create: `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/TypingRhythmDetector.swift`
- Test: `WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/TypingRhythmDetectorTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Foundation
import Testing
@testable import WooCommerce

struct TypingRhythmDetectorTests {
    @Test func recordEdit_when_three_edits_are_typing_speed_apart_then_detects_hand_typing() {
        // Given
        var detector = TypingRhythmDetector()

        // When
        let results = [0, 0.2, 0.4].map { detector.recordEdit(at: $0) }

        // Then
        #expect(results == [false, false, true])
    }

    @Test func recordEdit_when_edits_arrive_in_a_scanner_burst_then_does_not_detect_hand_typing() {
        // Given
        var detector = TypingRhythmDetector()
        let burst = (0..<13).map { TimeInterval($0) * 0.01 }

        // When
        let results = burst.map { detector.recordEdit(at: $0) }

        // Then
        #expect(results.allSatisfy { !$0 })
    }

    @Test func recordEdit_when_a_scan_follows_a_pause_then_does_not_detect_hand_typing() {
        // Given
        var detector = TypingRhythmDetector()
        let edits: [TimeInterval] = [0, 0.3, 0.31, 0.32, 0.33, 0.34]

        // When
        let results = edits.map { detector.recordEdit(at: $0) }

        // Then
        #expect(results.allSatisfy { !$0 })
    }

    @Test func recordEdit_when_edits_are_faster_than_typing_then_does_not_detect_hand_typing() {
        // Given
        var detector = TypingRhythmDetector()

        // When
        let results = [0, 0.04, 0.08].map { detector.recordEdit(at: $0) }

        // Then
        #expect(results == [false, false, false])
    }

    @Test func recordEdit_when_a_long_pause_breaks_the_run_then_counts_again_from_the_pause() {
        // Given
        var detector = TypingRhythmDetector()

        // When
        let results = [0, 0.2, 2.0, 2.2, 2.4].map { detector.recordEdit(at: $0) }

        // Then
        #expect(results == [false, false, false, false, true])
    }

    @Test func recordEdit_when_edits_are_exactly_the_maximum_interval_apart_then_detects_hand_typing() {
        // Given
        var detector = TypingRhythmDetector()

        // When
        let results = [0, 1.5, 3.0].map { detector.recordEdit(at: $0) }

        // Then
        #expect(results == [false, false, true])
    }

    @Test func reset_when_a_run_was_in_progress_then_starts_a_new_run() {
        // Given
        var detector = TypingRhythmDetector()
        _ = detector.recordEdit(at: 0)
        _ = detector.recordEdit(at: 0.2)

        // When
        detector.reset()
        let result = detector.recordEdit(at: 0.4)

        // Then
        #expect(result == false)
    }
}
```

- [ ] **Step 2: Run the tests to check they fail**

Run the template with `-only-testing:"WooCommerceTests/TypingRhythmDetectorTests"`.
Expected: build failure, `cannot find 'TypingRhythmDetector' in scope`.

- [ ] **Step 3: Write the implementation**

```swift
import Foundation

/// Tells hand typing on a hardware keyboard apart from a barcode scanner, which types a whole code in one burst.
struct TypingRhythmDetector {
    /// Scanners send characters well under this apart, and people rarely type faster.
    static let minimumHandTypingInterval: TimeInterval = 0.05
    static let maximumHandTypingInterval: TimeInterval = 1.5
    /// A run, rather than one slow gap, so the pause before a scan's first character doesn't count as typing.
    static let handTypedEditsInARow = 3

    private var lastEditTime: TimeInterval?
    private var editsInRun = 0

    /// Returns `true` once the edits include a run of hand typing.
    mutating func recordEdit(at time: TimeInterval) -> Bool {
        defer { lastEditTime = time }
        guard let lastEditTime else {
            editsInRun = 1
            return false
        }
        let interval = time - lastEditTime
        let handTypingIntervals = Self.minimumHandTypingInterval...Self.maximumHandTypingInterval
        editsInRun = handTypingIntervals.contains(interval) ? editsInRun + 1 : 1
        return editsInRun >= Self.handTypedEditsInARow
    }

    mutating func reset() {
        lastEditTime = nil
        editsInRun = 0
    }
}
```

- [ ] **Step 4: Run the tests to check they pass**

Same command. Expected: `Test run with 7 tests passed`.

- [ ] **Step 5: Commit**

```bash
git add WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/TypingRhythmDetector.swift \
  WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/TypingRhythmDetectorTests.swift
git commit -m "Tell hand typing apart from barcode scanner input"
```

---

### Task 2: Decide when the keyboard button shows

**Files:**
- Create: `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintModel.swift`
- Test: `WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintModelTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
import Foundation
import Testing
@testable import WooCommerce

@MainActor
struct ExternalKeyboardHintModelTests {
    private let textField = NSObject()
    private let otherTextField = NSObject()

    @Test func isButtonVisible_when_keyboard_connected_and_text_input_focused_then_is_true() {
        // Given
        let model = ExternalKeyboardHintModel()
        model.externalKeyboardConnectionDidChange(isConnected: true)

        // When
        model.textInputDidBeginEditing(ObjectIdentifier(textField))

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func isButtonVisible_when_no_text_input_focused_then_is_false() {
        // Given
        let model = ExternalKeyboardHintModel()

        // When
        model.externalKeyboardConnectionDidChange(isConnected: true)

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func isButtonVisible_when_no_keyboard_connected_then_is_false() {
        // Given
        let model = ExternalKeyboardHintModel()

        // When
        model.textInputDidBeginEditing(ObjectIdentifier(textField))

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func isButtonVisible_when_software_keyboard_shows_and_hides_then_follows_it() {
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

    @Test func isButtonVisible_when_editing_ends_then_is_false() {
        // Given
        let model = makeVisibleModel()

        // When
        model.textInputDidEndEditing(ObjectIdentifier(textField))

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func isButtonVisible_when_previous_field_ends_after_next_field_begins_then_stays_true() {
        // Given
        let model = makeVisibleModel()

        // When
        model.textInputDidBeginEditing(ObjectIdentifier(otherTextField))
        model.textInputDidEndEditing(ObjectIdentifier(textField))

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func isButtonVisible_when_hand_typing_detected_then_is_false() {
        // Given
        let model = makeVisibleModel()

        // When
        [0, 0.2, 0.4].forEach { model.textDidChange(at: $0) }

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func isButtonVisible_when_scanner_burst_typed_then_stays_true() {
        // Given
        let model = makeVisibleModel()

        // When
        (0..<13).forEach { model.textDidChange(at: TimeInterval($0) * 0.01) }

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func isButtonVisible_when_hand_typing_detected_then_stays_false_in_the_next_field() {
        // Given
        let model = makeVisibleModel()
        [0, 0.2, 0.4].forEach { model.textDidChange(at: $0) }

        // When
        model.textInputDidEndEditing(ObjectIdentifier(textField))
        model.textInputDidBeginEditing(ObjectIdentifier(otherTextField))

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func isButtonVisible_when_keyboard_reconnects_after_hand_typing_then_is_true() {
        // Given
        let model = makeVisibleModel()
        [0, 0.2, 0.4].forEach { model.textDidChange(at: $0) }

        // When
        model.externalKeyboardConnectionDidChange(isConnected: false)
        model.externalKeyboardConnectionDidChange(isConnected: true)

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func isButtonVisible_when_typing_on_the_software_keyboard_then_does_not_count_as_hand_typing() {
        // Given
        let model = makeVisibleModel()
        model.softwareKeyboardVisibilityDidChange(isVisible: true)
        [0, 0.2, 0.4].forEach { model.textDidChange(at: $0) }

        // When
        model.softwareKeyboardVisibilityDidChange(isVisible: false)

        // Then
        #expect(model.isButtonVisible)
    }
}

private extension ExternalKeyboardHintModelTests {
    func makeVisibleModel() -> ExternalKeyboardHintModel {
        let model = ExternalKeyboardHintModel()
        model.externalKeyboardConnectionDidChange(isConnected: true)
        model.textInputDidBeginEditing(ObjectIdentifier(textField))
        return model
    }
}
```

- [ ] **Step 2: Run the tests to check they fail**

Template with `-only-testing:"WooCommerceTests/ExternalKeyboardHintModelTests"`.
Expected: build failure, `cannot find 'ExternalKeyboardHintModel' in scope`.

- [ ] **Step 3: Write the implementation**

```swift
import Foundation
import Observation

/// Decides when to offer the keyboard hint on iPhone. iOS can't tell a barcode scanner from a keyboard, so it hides
/// the on-screen keyboard while a scanner is connected, and iPhone has no system control to bring it back.
@MainActor
@Observable
final class ExternalKeyboardHintModel {
    private(set) var isButtonVisible = false

    @ObservationIgnored private var isExternalKeyboardConnected = false
    @ObservationIgnored private var focusedTextInput: ObjectIdentifier?
    @ObservationIgnored private var isSoftwareKeyboardVisible = false
    @ObservationIgnored private var hasDetectedHandTyping = false
    @ObservationIgnored private var typingRhythmDetector = TypingRhythmDetector()

    func externalKeyboardConnectionDidChange(isConnected: Bool) {
        if !isConnected {
            hasDetectedHandTyping = false
            typingRhythmDetector.reset()
        }
        isExternalKeyboardConnected = isConnected
        updateButtonVisibility()
    }

    func textInputDidBeginEditing(_ textInput: ObjectIdentifier) {
        focusedTextInput = textInput
        updateButtonVisibility()
    }

    func textInputDidEndEditing(_ textInput: ObjectIdentifier) {
        // Moving between fields can report the new field's start before the old field's end.
        guard focusedTextInput == textInput else { return }
        focusedTextInput = nil
        updateButtonVisibility()
    }

    func textDidChange(at time: TimeInterval) {
        guard isExternalKeyboardConnected, !isSoftwareKeyboardVisible, !hasDetectedHandTyping else { return }
        hasDetectedHandTyping = typingRhythmDetector.recordEdit(at: time)
        updateButtonVisibility()
    }

    func softwareKeyboardVisibilityDidChange(isVisible: Bool) {
        isSoftwareKeyboardVisible = isVisible
        updateButtonVisibility()
    }
}

private extension ExternalKeyboardHintModel {
    func updateButtonVisibility() {
        isButtonVisible = isExternalKeyboardConnected
            && focusedTextInput != nil
            && !isSoftwareKeyboardVisible
            && !hasDetectedHandTyping
    }
}
```

- [ ] **Step 4: Run the tests to check they pass**

Same command. Expected: `Test run with 11 tests passed`.

- [ ] **Step 5: Commit**

```bash
git add WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintModel.swift \
  WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintModelTests.swift
git commit -m "Decide when to offer the external keyboard hint"
```

---

### Task 3: Open and close the hint, and track it

**Files:**
- Modify: `Modules/Sources/WooFoundationCore/Analytics/WooAnalyticsStat.swift` (after `case hardwareBarcodeScannerTestScanFailed = ...`, around line 572)
- Modify: `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintModel.swift`
- Test: `WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintModelTests.swift`

- [ ] **Step 1: Write the failing tests**

`WooAnalyticsStat`, `WooAnalytics` and `MockAnalyticsProvider` are visible through `@testable import WooCommerce`, so no new imports are needed. Change every `ExternalKeyboardHintModel()` in the file to `ExternalKeyboardHintModel(analytics: WooAnalytics(analyticsProvider: MockAnalyticsProvider()))`, including in `makeVisibleModel()`, then change `makeVisibleModel()` to take the analytics provider:

```swift
private extension ExternalKeyboardHintModelTests {
    func makeVisibleModel(analyticsProvider: MockAnalyticsProvider = MockAnalyticsProvider()) -> ExternalKeyboardHintModel {
        let model = ExternalKeyboardHintModel(analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        model.externalKeyboardConnectionDidChange(isConnected: true)
        model.textInputDidBeginEditing(ObjectIdentifier(textField))
        return model
    }
}
```

Then add these tests to the suite:

```swift
    @Test func buttonTapped_when_hint_closed_then_opens_hint_and_tracks_it() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let model = makeVisibleModel(analyticsProvider: analyticsProvider)

        // When
        model.buttonTapped()

        // Then
        #expect(model.isHintPresented)
        #expect(analyticsProvider.receivedEvents == [WooAnalyticsStat.externalKeyboardHintShown.rawValue])
    }

    @Test func buttonTapped_when_hint_open_then_closes_hint_without_tracking() {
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

    @Test func isHintPresented_when_button_hides_then_is_false() {
        // Given
        let model = makeVisibleModel()
        model.buttonTapped()

        // When
        model.softwareKeyboardVisibilityDidChange(isVisible: true)

        // Then
        #expect(!model.isHintPresented)
    }
```

- [ ] **Step 2: Run the tests to check they fail**

Template with `-only-testing:"WooCommerceTests/ExternalKeyboardHintModelTests"`.
Expected: build failure, e.g. `extra argument 'analytics' in call` and `type 'WooAnalyticsStat' has no member 'externalKeyboardHintShown'`.

- [ ] **Step 3: Add the analytics event**

In `WooAnalyticsStat.swift`, directly after `case hardwareBarcodeScannerTestScanFailed = "hardware_barcode_scanner_test_scan_failed"`:

```swift
    case externalKeyboardHintShown = "external_keyboard_hint_shown"
```

- [ ] **Step 4: Add hint state and analytics to the model**

In `ExternalKeyboardHintModel.swift`, add `import protocol WooFoundation.Analytics` below `import Observation`. Replace the stored properties at the top of the class with:

```swift
    private(set) var isButtonVisible = false
    /// Bound to the tooltip, which sets it to `false` when tapped.
    var isHintPresented = false

    @ObservationIgnored private let analytics: Analytics
    @ObservationIgnored private var isExternalKeyboardConnected = false
    @ObservationIgnored private var focusedTextInput: ObjectIdentifier?
    @ObservationIgnored private var isSoftwareKeyboardVisible = false
    @ObservationIgnored private var hasDetectedHandTyping = false
    @ObservationIgnored private var typingRhythmDetector = TypingRhythmDetector()

    init(analytics: Analytics = ServiceLocator.analytics) {
        self.analytics = analytics
    }
```

Add this method after `softwareKeyboardVisibilityDidChange(isVisible:)`:

```swift
    func buttonTapped() {
        if !isHintPresented {
            analytics.track(.externalKeyboardHintShown)
        }
        isHintPresented.toggle()
    }
```

Replace `updateButtonVisibility()` with:

```swift
    func updateButtonVisibility() {
        isButtonVisible = isExternalKeyboardConnected
            && focusedTextInput != nil
            && !isSoftwareKeyboardVisible
            && !hasDetectedHandTyping
        if !isButtonVisible {
            isHintPresented = false
        }
    }
```

- [ ] **Step 5: Run the tests to check they pass**

Same command. Expected: `Test run with 14 tests passed`.

- [ ] **Step 6: Commit**

```bash
git add Modules/Sources/WooFoundationCore/Analytics/WooAnalyticsStat.swift \
  WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintModel.swift \
  WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintModelTests.swift
git commit -m "Open the external keyboard hint from its button and track it"
```

---

### Task 4: Feed the model from system notifications

**Files:**
- Create: `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintEventObserver.swift`
- Test: `WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintEventObserverTests.swift`

- [ ] **Step 1: Write the failing tests**

```swift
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

    @Test func start_when_keyboard_connected_and_text_field_begins_editing_then_shows_button() {
        // Given
        let (model, observer) = makeObserver()

        // When
        observer.start()
        notificationCenter.post(name: UITextField.textDidBeginEditingNotification, object: textField)

        // Then
        #expect(model.isButtonVisible)
    }

    @Test func start_when_no_keyboard_connected_then_does_not_show_button() {
        // Given
        keyboard.isConnected = false
        let (model, observer) = makeObserver()

        // When
        observer.start()
        notificationCenter.post(name: UITextField.textDidBeginEditingNotification, object: textField)

        // Then
        #expect(!model.isButtonVisible)
    }

    @Test func text_view_editing_when_it_begins_and_ends_then_shows_and_hides_button() {
        // Given
        let textView = UITextView()
        let (model, observer) = makeObserver()
        observer.start()

        // When
        notificationCenter.post(name: UITextView.textDidBeginEditingNotification, object: textView)
        let isVisibleWhileEditing = model.isButtonVisible
        notificationCenter.post(name: UITextView.textDidEndEditingNotification, object: textView)

        // Then
        #expect(isVisibleWhileEditing)
        #expect(!model.isButtonVisible)
    }

    @Test func keyboard_frame_when_software_keyboard_covers_the_screen_bottom_then_hides_button() {
        // Given
        let (model, observer) = makeStartedEditingObserver()
        let softwareKeyboardFrame = CGRect(x: 0, y: 852 - 336, width: 393, height: 336)

        // When
        postKeyboardFrame(softwareKeyboardFrame)

        // Then
        #expect(!model.isButtonVisible)
        _ = observer
    }

    @Test func keyboard_frame_when_keyboard_is_off_screen_then_shows_button() {
        // Given
        let (model, observer) = makeStartedEditingObserver()
        postKeyboardFrame(CGRect(x: 0, y: 852 - 336, width: 393, height: 336))

        // When
        postKeyboardFrame(CGRect(x: 0, y: 852, width: 393, height: 336))

        // Then
        #expect(model.isButtonVisible)
        _ = observer
    }

    @Test func keyboard_frame_when_only_a_short_bar_is_on_screen_then_shows_button() {
        // Given
        let (model, observer) = makeStartedEditingObserver()

        // When
        postKeyboardFrame(CGRect(x: 0, y: 852 - 55, width: 393, height: 55))

        // Then
        #expect(model.isButtonVisible)
        _ = observer
    }

    @Test func keyboard_will_hide_when_software_keyboard_was_visible_then_shows_button() {
        // Given
        let (model, observer) = makeStartedEditingObserver()
        postKeyboardFrame(CGRect(x: 0, y: 852 - 336, width: 393, height: 336))

        // When
        notificationCenter.post(name: UIResponder.keyboardWillHideNotification, object: nil)

        // Then
        #expect(model.isButtonVisible)
        _ = observer
    }

    @Test func keyboard_disconnect_when_last_keyboard_goes_then_hides_button() {
        // Given
        let (model, observer) = makeStartedEditingObserver()

        // When
        keyboard.isConnected = false
        notificationCenter.post(name: .GCKeyboardDidDisconnect, object: nil)

        // Then
        #expect(!model.isButtonVisible)
        _ = observer
    }

    @Test func keyboard_connect_when_text_field_is_being_edited_then_shows_button() {
        // Given
        keyboard.isConnected = false
        let (model, observer) = makeStartedEditingObserver()

        // When
        keyboard.isConnected = true
        notificationCenter.post(name: .GCKeyboardDidConnect, object: nil)

        // Then
        #expect(model.isButtonVisible)
        _ = observer
    }

    @Test func text_changes_when_typed_at_hand_typing_speed_then_hides_button() {
        // Given
        let (model, observer) = makeStartedEditingObserver()

        // When
        for time in [0, 0.2, 0.4] {
            clock.time = time
            notificationCenter.post(name: UITextField.textDidChangeNotification, object: textField)
        }

        // Then
        #expect(!model.isButtonVisible)
        _ = observer
    }

    @Test func stop_when_called_then_ignores_later_notifications() {
        // Given
        let (model, observer) = makeObserver()
        observer.start()

        // When
        observer.stop()
        notificationCenter.post(name: UITextField.textDidBeginEditingNotification, object: textField)

        // Then
        #expect(!model.isButtonVisible)
    }
}

private extension ExternalKeyboardHintEventObserverTests {
    func makeObserver() -> (ExternalKeyboardHintModel, ExternalKeyboardHintEventObserver) {
        let model = ExternalKeyboardHintModel(analytics: WooAnalytics(analyticsProvider: MockAnalyticsProvider()))
        let observer = ExternalKeyboardHintEventObserver(model: model,
                                                         notificationCenter: notificationCenter,
                                                         isExternalKeyboardConnected: { [keyboard] in keyboard.isConnected },
                                                         now: { [clock] in clock.time },
                                                         screenBounds: { [screenBounds] in screenBounds })
        return (model, observer)
    }

    func makeStartedEditingObserver() -> (ExternalKeyboardHintModel, ExternalKeyboardHintEventObserver) {
        let (model, observer) = makeObserver()
        observer.start()
        notificationCenter.post(name: UITextField.textDidBeginEditingNotification, object: textField)
        return (model, observer)
    }

    func postKeyboardFrame(_ frame: CGRect) {
        notificationCenter.post(name: UIResponder.keyboardWillChangeFrameNotification,
                                object: nil,
                                userInfo: [UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame)])
    }
}

private final class KeyboardConnectionStub {
    var isConnected = true
}

private final class ClockStub {
    var time: TimeInterval = 0
}
```

The `_ = observer` lines keep the observer alive until the assertions run, because it observes with `[weak self]`.

- [ ] **Step 2: Run the tests to check they fail**

Template with `-only-testing:"WooCommerceTests/ExternalKeyboardHintEventObserverTests"`.
Expected: build failure, `cannot find 'ExternalKeyboardHintEventObserver' in scope`.

- [ ] **Step 3: Write the implementation**

```swift
import GameController
import UIKit

/// Feeds the keyboard hint model from system notifications, which cover every text field in the app, POS included,
/// without changing any screen.
@MainActor
final class ExternalKeyboardHintEventObserver {
    private let model: ExternalKeyboardHintModel
    private let notificationCenter: NotificationCenter
    private let isExternalKeyboardConnected: () -> Bool
    private let now: () -> TimeInterval
    private let screenBounds: () -> CGRect
    private var observations: [NSObjectProtocol] = []

    init(model: ExternalKeyboardHintModel,
         notificationCenter: NotificationCenter = .default,
         isExternalKeyboardConnected: @escaping () -> Bool = { GCKeyboard.coalesced != nil },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         screenBounds: @escaping () -> CGRect) {
        self.model = model
        self.notificationCenter = notificationCenter
        self.isExternalKeyboardConnected = isExternalKeyboardConnected
        self.now = now
        self.screenBounds = screenBounds
    }

    func start() {
        guard observations.isEmpty else { return }
        model.externalKeyboardConnectionDidChange(isConnected: isExternalKeyboardConnected())
        observeKeyboardConnection()
        observeTextInputs()
        observeSoftwareKeyboard()
    }

    func stop() {
        observations.forEach { notificationCenter.removeObserver($0) }
        observations = []
    }
}

private extension ExternalKeyboardHintEventObserver {
    func observeKeyboardConnection() {
        observe(.GCKeyboardDidConnect) { observer, _ in
            observer.model.externalKeyboardConnectionDidChange(isConnected: true)
        }
        // iOS coalesces all keyboards into one, so check whether any are still connected.
        observe(.GCKeyboardDidDisconnect) { observer, _ in
            observer.model.externalKeyboardConnectionDidChange(isConnected: observer.isExternalKeyboardConnected())
        }
    }

    func observeTextInputs() {
        for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
            observe(name) { observer, notification in
                guard let textInput = notification.object else { return }
                observer.model.textInputDidBeginEditing(ObjectIdentifier(textInput as AnyObject))
            }
        }
        for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
            observe(name) { observer, notification in
                guard let textInput = notification.object else { return }
                observer.model.textInputDidEndEditing(ObjectIdentifier(textInput as AnyObject))
            }
        }
        for name in [UITextField.textDidChangeNotification, UITextView.textDidChangeNotification] {
            observe(name) { observer, _ in
                observer.model.textDidChange(at: observer.now())
            }
        }
    }

    func observeSoftwareKeyboard() {
        // With a hardware keyboard, iOS still reports a keyboard frame, but it's off screen or only a short bar.
        observe(UIResponder.keyboardWillChangeFrameNotification) { observer, notification in
            guard let frame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else {
                return
            }
            let visibleHeight = frame.intersection(observer.screenBounds()).height
            observer.model.softwareKeyboardVisibilityDidChange(isVisible: visibleHeight >= Constants.minimumSoftwareKeyboardHeight)
        }
        observe(UIResponder.keyboardWillHideNotification) { observer, _ in
            observer.model.softwareKeyboardVisibilityDidChange(isVisible: false)
        }
    }

    func observe(_ name: Notification.Name,
                 handler: @escaping @MainActor (ExternalKeyboardHintEventObserver, Notification) -> Void) {
        // UIKit and GameController post these on the main thread, and the main queue runs the block synchronously there.
        let observation = notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self else { return }
                handler(self, notification)
            }
        }
        observations.append(observation)
    }

    enum Constants {
        /// The shortest iPhone keyboard is over 200 pt tall, while the bars iOS can show with a hardware keyboard are far shorter.
        static let minimumSoftwareKeyboardHeight: CGFloat = 150
    }
}
```

- [ ] **Step 4: Run the tests to check they pass**

Same command. Expected: `Test run with 11 tests passed`.

If the tests fail because the observer blocks run asynchronously (the model is unchanged straight after `post`), change `queue: .main` to `queue: nil` in `observe(_:handler:)`. With `nil` the block runs synchronously on the posting thread, which is main for these notifications. Re-run the tests.

- [ ] **Step 5: Commit**

```bash
git add WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintEventObserver.swift \
  WooCommerce/WooCommerceTests/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintEventObserverTests.swift
git commit -m "Track text input and keyboard state for the external keyboard hint"
```

---

### Task 5: The keyboard button and hint

**Files:**
- Create: `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintView.swift`

No unit tests: this is layout. Task 9 renders it with `/snapshot`.

- [ ] **Step 1: Write the view**

```swift
import SwiftUI
import StoreDesignSystem

/// A keyboard button in the bottom trailing corner that explains how to show the on-screen keyboard.
struct ExternalKeyboardHintView: View {
    @Bindable var model: ExternalKeyboardHintModel
    let onButtonFrameChange: (CGRect) -> Void

    var body: some View {
        Button {
            model.buttonTapped()
        } label: {
            // StoreIcon has no keyboard glyph, so this uses the SF Symbol inside the design system's container.
            StoreIconContainer(Image(systemName: "keyboard"), size: .largeIncreased, tone: .purple)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Localization.buttonAccessibilityLabel)
        .accessibilityHint(Localization.buttonAccessibilityHint)
        .storeTooltip(isPresented: $model.isHintPresented,
                      preferredPlacement: .above,
                      title: Localization.hintTitle,
                      message: Localization.hintMessage)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }, action: onButtonFrameChange)
        .opacity(model.isButtonVisible ? 1 : 0)
        .animation(.easeInOut(duration: StoreMotion.selectionDuration), value: model.isButtonVisible)
        .allowsHitTesting(model.isButtonVisible)
        .accessibilityHidden(!model.isButtonVisible)
        .padding(StorePadding.p5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }
}

private extension ExternalKeyboardHintView {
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
                + "Double-tap the button on your scanner to show it.",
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
```

The `+` concatenation inside `value:` is a compile-time literal. If the `nslocalizedstring` SwiftLint rule rejects it, put the whole message on one line (under 163 characters with indentation).

- [ ] **Step 2: Build**

```bash
xcodebuild -workspace WooCommerce.xcworkspace -scheme WooCommerce \
  -derivedDataPath "$PWD/DerivedData" \
  -destination 'platform=iOS Simulator,name=iPhone 17' build 2>&1 | tail -20
```

Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 3: Lint**

```bash
pushd BuildTools && export SDKROOT=$(xcrun --sdk macosx --show-sdk-path) && \
  swift package plugin --allow-writing-to-directory .. \
  --allow-writing-to-package-directory swiftlint --working-directory .. --quiet && popd
```

Expected: no violations in `ExternalKeyboardHint/`.

- [ ] **Step 4: Commit**

```bash
git add WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintView.swift
git commit -m "Add the external keyboard hint button"
```

---

### Task 6: A window that shows the button above every screen

**Files:**
- Create: `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintWindow.swift`

No unit tests: window hit testing and key status need a real scene. Task 10 covers it on a device.

- [ ] **Step 1: Write the window**

```swift
import SwiftUI
import UIKit

/// Shows the keyboard hint above every screen, POS included, and only takes touches on the visible button.
final class ExternalKeyboardHintWindow: UIWindow {
    private let model: ExternalKeyboardHintModel
    /// Reported by SwiftUI, because the hosting view, not the button, is what UIKit hit tests.
    private var buttonFrame: CGRect = .zero

    init(windowScene: UIWindowScene, model: ExternalKeyboardHintModel) {
        self.model = model
        super.init(windowScene: windowScene)
        windowLevel = .normal + 1
        backgroundColor = .clear
        let rootView = ExternalKeyboardHintView(model: model, onButtonFrameChange: { [weak self] frame in
            self?.buttonFrame = frame
        })
        let hostingController = UIHostingController(rootView: rootView)
        hostingController.view.backgroundColor = .clear
        rootViewController = hostingController
        isHidden = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Becoming key would take focus from the text field the hint is about.
    override var canBecomeKey: Bool {
        false
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard model.isButtonVisible, buttonFrame.contains(point) else {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}
```

- [ ] **Step 2: Build**

Same build command as Task 5. Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 3: Commit**

```bash
git add WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/ExternalKeyboardHintWindow.swift
git commit -m "Add a pass-through window for the external keyboard hint"
```

---

### Task 7: Turn the hint on for iPhone

**Files:**
- Modify: `WooCommerce/Classes/SceneDelegate.swift`

- [ ] **Step 1: Add properties**

Below `var universalLinkRouter: UniversalLinkRouter?`:

```swift
    private var externalKeyboardHintObserver: ExternalKeyboardHintEventObserver?
    private var externalKeyboardHintWindow: ExternalKeyboardHintWindow?
```

- [ ] **Step 2: Call the setup**

In `scene(_:willConnectTo:options:)`, after `setupUniversalLinkRouter()`:

```swift
        setupExternalKeyboardHint(windowScene: windowScene)
```

- [ ] **Step 3: Add the setup method**

Next to `setupNoticePresenter()` in the same private section:

```swift
    private func setupExternalKeyboardHint(windowScene: UIWindowScene) {
        // iPad has system controls to show the on-screen keyboard with a keyboard connected; iPhone doesn't.
        // The simulator counts the Mac keyboard as connected, so the button would get in the way of UI tests and screenshots.
        let isAutomatedRun = CommandLine.arguments.contains("-ui_testing") || ProcessConfiguration.shouldUseScreenshotsNetworkLayer
        guard UIDevice.current.userInterfaceIdiom == .phone, !isAutomatedRun else { return }

        let model = ExternalKeyboardHintModel()
        let observer = ExternalKeyboardHintEventObserver(model: model, screenBounds: { [weak windowScene] in
            windowScene?.screen.bounds ?? .zero
        })
        observer.start()
        externalKeyboardHintObserver = observer
        externalKeyboardHintWindow = ExternalKeyboardHintWindow(windowScene: windowScene, model: model)
    }
```

- [ ] **Step 4: Tear down when the scene goes away**

If `SceneDelegate` has no `sceneDidDisconnect(_:)`, add it after `sceneWillResignActive(_:)`. If it has one, add the body lines to it.

```swift
    func sceneDidDisconnect(_ scene: UIScene) {
        externalKeyboardHintObserver?.stop()
        externalKeyboardHintObserver = nil
        externalKeyboardHintWindow = nil
    }
```

- [ ] **Step 5: Build and run all the hint tests**

```bash
xcodebuild -workspace WooCommerce.xcworkspace -scheme WooCommerce \
  -derivedDataPath "$PWD/DerivedData" \
  -destination 'platform=iOS Simulator,name=iPhone 17' test \
  -only-testing:"WooCommerceTests/TypingRhythmDetectorTests" \
  -only-testing:"WooCommerceTests/ExternalKeyboardHintModelTests" \
  -only-testing:"WooCommerceTests/ExternalKeyboardHintEventObserverTests" 2>&1 | tail -20
```

Expected: `Test run with 32 tests passed`.

- [ ] **Step 6: Commit**

```bash
git add WooCommerce/Classes/SceneDelegate.swift
git commit -m "Show the external keyboard hint on iPhone"
```

---

### Task 8: Release note

**Files:**
- Modify: `RELEASE-NOTES.txt` (top of the `26.2` section)

- [ ] **Step 1: Add the entry**

Add this as the first line under `26.2` / `-----`. Fill in the PR URL once the PR exists (Task 11):

```
- [*] On iPhone, when a barcode scanner hides the on-screen keyboard, a keyboard button now explains how to show it again. [https://github.com/woocommerce/woocommerce-ios/pull/<PR_NUMBER>]
```

- [ ] **Step 2: Commit**

```bash
git add RELEASE-NOTES.txt
git commit -m "Add release note for the external keyboard hint"
```

---

### Task 9: Render the button and hint (not committed)

- [ ] **Step 1:** Run `/snapshot` for `ExternalKeyboardHintView` with the button visible and `isHintPresented = true`, in light and dark mode and at an accessibility text size. Keep captures under `.agent-artifacts/`.
- [ ] **Step 2:** Check that the button contrasts with both a light and a dark screen behind it and that the tooltip text isn't cut off. If not, change the tone in `ExternalKeyboardHintView` and amend Task 5's commit with a fixup commit (`git commit --fixup <sha>`).
- [ ] **Step 3:** Remove any temporary snapshot test. Commit nothing from this task.

The tooltip draws in its own window, so a view snapshot may not include it. If it doesn't, check the tooltip on the simulator in Task 10 instead.

---

### Task 10: Verify on a device with a scanner

These need a physical iPhone and scanner. Record the results in the PR description.

- [ ] Connect the recommended scanner. Focus the Products search field: the button fades in at the bottom right.
- [ ] Tap the button: the tooltip opens above it, and the search field keeps focus (its cursor still blinks).
- [ ] Tap the tooltip to close it: the search field still keeps focus. The tooltip's window comes from StoreDesignSystem and, unlike ours, doesn't refuse key status. If focus is lost, close the hint only from the button and file a StoreDesignSystem follow-up.
- [ ] Scan a barcode: the code goes into the field and the button stays.
- [ ] Double-tap the scanner's button: the on-screen keyboard appears and the button fades out.
- [ ] In POS, focus the cash amount field: the button shows, and it doesn't cover the checkout controls.
- [ ] In order creation, the button doesn't cover the Create button.
- [ ] With the button visible, the status bar style and rotation are unchanged.
- [ ] Connect a real Bluetooth keyboard and type a few letters: the button fades out and stays hidden in the next field.
- [ ] Disconnect everything: the button never shows.
- [ ] VoiceOver reads "On-screen keyboard help" on the button.
- [ ] Repeat the first four checks with the Netum and Tera scanners (pending, per the ticket).

---

### Task 11: Prepare the PR

- [ ] **Step 1:** Run SwiftLint (command in Task 5, Step 3). Fix any violations in a commit.
- [ ] **Step 2:** Revert the docs commit so the PR carries no design docs:

```bash
git revert --no-edit $(git log --format=%h --grep="Add external keyboard hint design and plan" -1)
```

- [ ] **Step 3:** Push the branch and open the PR against `release/26.2` with the `/pr` skill. Put the design summary and the Task 10 results in the description. Then update the release note URL from Task 8 in a follow-up commit.
