import SwiftUI

/// Asks for an optional name and parks the current cart, full screen like other single-field POS input.
/// Closes itself when parking succeeds.
struct POSParkCartView: View {
    /// Returns whether the cart was parked.
    private let onPark: (_ name: String?) async -> Bool
    private let onClose: () -> Void

    // Fixed when the screen opens: parking empties the cart before the screen closes,
    // and a live count would drop the subtitle and move the layout during the success animation.
    @State private var itemCountLabel: String?
    @State private var name: String
    @State private var buttonState: POSButtonState = .idle
    @State private var errorMessage: String?

    init(itemCount: Int,
         name: String = "",
         errorMessage: String? = nil,
         onPark: @escaping (_ name: String?) async -> Bool,
         onClose: @escaping () -> Void) {
        self.onPark = onPark
        self.onClose = onClose
        _itemCountLabel = State(initialValue: CartViewHelper().itemsInCartLabel(for: itemCount))
        _name = State(initialValue: name)
        _errorMessage = State(initialValue: errorMessage)
    }

    private var trimmedName: String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var body: some View {
        POSSingleFieldInputView(title: Localization.title,
                                placeholder: Localization.namePlaceholder,
                                buttonTitle: Localization.parkButton,
                                text: $name,
                                buttonState: $buttonState,
                                errorMessage: $errorMessage,
                                isButtonEnabled: true,
                                onSubmit: park,
                                onClose: onClose,
                                autocapitalization: .words,
                                submitLabel: .done,
                                textFieldAccessibilityIdentifier: "pos-park-cart-name-field",
                                submitButtonAccessibilityIdentifier: "pos-park-cart-confirm-button",
                                subtitle: itemCountLabel,
                                footnote: Localization.note)
        .posHeaderBackButtonIcon(systemName: "xmark")
    }

    private func park() {
        guard buttonState == .idle else { return }
        buttonState = .loading
        errorMessage = nil
        Task { @MainActor in
            if await onPark(trimmedName) {
                withAnimation {
                    buttonState = .success
                } completion: {
                    onClose()
                }
            } else {
                errorMessage = Localization.error
                buttonState = .idle
            }
        }
    }
}

private extension POSParkCartView {
    enum Localization {
        static let title = NSLocalizedString(
            "pos.savedCarts.saveSheet.title",
            value: "Save cart",
            comment: "Title of the Point of Sale screen where the cashier saves the current cart to resume it later."
        )
        static let namePlaceholder = NSLocalizedString(
            "pos.savedCarts.saveSheet.nameLabel",
            value: "Name (optional)",
            comment: "Placeholder in the optional name field on the Point of Sale save cart screen."
        )
        static let note = NSLocalizedString(
            "pos.savedCarts.saveSheet.note",
            value: "You can resume it from any device until tomorrow.",
            comment: "Note on the Point of Sale save cart screen explaining how long a saved cart is kept."
        )
        static let error = NSLocalizedString(
            "pos.savedCarts.saveSheet.error",
            value: "Couldn't save this cart. Check your connection and try again.",
            comment: "Inline error on the Point of Sale save cart screen when saving the cart fails."
        )
        static let parkButton = NSLocalizedString(
            "pos.savedCarts.saveSheet.saveButton",
            value: "Save cart",
            comment: "Primary button on the Point of Sale save cart screen that saves the cart."
        )
    }
}

#if DEBUG
#Preview("Idle") {
    POSParkCartView(itemCount: 3, onPark: { _ in true }, onClose: {})
}

#Preview("Error") {
    POSParkCartView(itemCount: 3,
                    name: "Sam, blue jacket",
                    errorMessage: "Couldn't park this cart. Check your connection and try again.",
                    onPark: { _ in false },
                    onClose: {})
}

#Preview("Accessibility size") {
    POSParkCartView(itemCount: 3, onPark: { _ in true }, onClose: {})
        .dynamicTypeSize(.accessibility3)
}
#endif
