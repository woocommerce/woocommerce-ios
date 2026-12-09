# External keyboard hint on iPhone (WOOMOB-4972)

> Working document for the WOOMOB-4972 branch. Revert this commit before opening the PR.

## Problem

In 26.2 (beta), a Bluetooth barcode scanner connects to iOS as a hardware keyboard. On iPhone, iOS then
stops showing the on-screen keyboard, and iOS 26 has no system control on iPhone to bring it back.
Merchants who connect a scanner can't type into any text field, including POS's cash and custom amount fields.
Double-tapping the scanner's trigger brings the on-screen keyboard back, but nobody knows that.

## Behaviour

Show a small keyboard button at the bottom trailing corner of the screen when **all** of these hold:

1. The device is an iPhone. iPad has system controls for this.
2. An external keyboard is connected (`GCKeyboard.coalesced != nil`). A scanner counts as a keyboard.
3. A `UITextField` or `UITextView` is being edited. SwiftUI text fields are backed by these, so this
   covers the main app and POS.
4. The on-screen keyboard isn't visible: the keyboard's end frame covers less than 150 pt of the screen.
5. No hand typing has been seen since the external keyboard connected.

Tapping the button shows a `storeTooltip` above it, explaining that double-tapping the scanner's button
shows the on-screen keyboard. Tapping the button again, or tapping the tooltip, closes it. When the button
hides, the tooltip closes. The button fades in and out.

### Telling hand typing from a scanner

The scanner observer already owns the single shared `GCKeyboard` key handler, so we can't listen to key
presses. Instead we time the `textDidChange` notifications of the focused field:

- A scanner types a code in one burst, typically under 30 ms between characters.
- People leave roughly 80–300 ms between keys.

Three edits in a row, each 50 ms to 1.5 s apart, count as hand typing. Requiring a run means the pause
before a scan's first character doesn't count. Once hand typing is seen, the button stays hidden until the
external keyboard disconnects, so a real keyboard user doesn't see it flicker back on every field.
Edits made while the on-screen keyboard is visible are ignored.

Known limits:
- A scanner set to a slow typing speed could look like hand typing. The 50 ms cutoff is one constant.
- A real keyboard user sees the button until their third keystroke.

## Architecture

All new code lives in `WooCommerce/Classes/ViewRelated/ExternalKeyboardHint/`.

| Unit | Responsibility |
|---|---|
| `TypingRhythmDetector` | Pure value type: decides from edit timestamps whether hand typing happened. |
| `ExternalKeyboardHintModel` | `@Observable` model: combines the conditions into `isButtonVisible` and owns `isHintPresented`. Tracks the analytics event. |
| `ExternalKeyboardHintEventObserver` | Feeds the model from UIKit and GameController notifications, with an injectable `NotificationCenter`, clock, connection check and screen bounds. |
| `ExternalKeyboardHintView` | The button and tooltip, built from StoreDesignSystem. |
| `ExternalKeyboardHintWindow` | Pass-through `UIWindow` at `.normal + 1` that never becomes key, so the button never takes focus from the text field. Only touches on the visible button are handled. |

`SceneDelegate` sets this up once per scene, on iPhone only, and not during UI tests or screenshot runs,
because the simulator counts the Mac keyboard as a hardware keyboard.

Analytics: `external_keyboard_hint_shown` when the tooltip opens.

## Testing

- Swift Testing for `TypingRhythmDetector`, `ExternalKeyboardHintModel` and `ExternalKeyboardHintEventObserver`.
- Snapshot the button and tooltip with `/snapshot` (not committed).
- On a device with a scanner (can't be simulated reliably):
  - The button doesn't cover anything important, e.g. POS checkout or order creation's Create button.
  - Tapping the button leaves focus in the text field.
  - The status bar style and rotation are unchanged while the overlay window is up.
  - Double-tapping the scanner shows the on-screen keyboard and the button fades out.
  - Typing on a real Bluetooth keyboard hides the button after a few keys.
  - The Netum and Tera scanners behave the same (pending, per the ticket).
