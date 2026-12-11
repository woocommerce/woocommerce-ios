import SwiftUI

/// Asks for an optional name and parks the current cart, full screen like other single-field POS input.
/// Closes itself when parking succeeds.
struct POSParkCartView: View {
    private let itemCount: Int
    /// Returns whether the cart was parked.
    private let onPark: (_ name: String?) async -> Bool
    private let onClose: () -> Void
    private let viewHelper = CartViewHelper()

    @State private var name: String
    @State private var buttonState: POSButtonState = .idle
    @State private var errorMessage: String?

    init(itemCount: Int,
         name: String = "",
         errorMessage: String? = nil,
         onPark: @escaping (_ name: String?) async -> Bool,
         onClose: @escaping () -> Void) {
        self.itemCount = itemCount
        self.onPark = onPark
        self.onClose = onClose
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
                                subtitle: viewHelper.itemsInCartLabel(for: itemCount),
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
            "pos.parkedCarts.parkSheet.title",
            value: "Park cart",
            comment: "Title of the Point of Sale screen where the cashier parks the current cart to resume it later."
        )
        static let namePlaceholder = NSLocalizedString(
            "pos.parkedCarts.parkSheet.nameLabel",
            value: "Name (optional)",
            comment: "Placeholder in the optional name field on the Point of Sale park cart screen."
        )
        static let note = NSLocalizedString(
            "pos.parkedCarts.parkSheet.note",
            value: "You can resume it from any device until tomorrow.",
            comment: "Note on the Point of Sale park cart screen explaining how long a parked cart is kept."
        )
        static let error = NSLocalizedString(
            "pos.parkedCarts.parkSheet.error",
            value: "Couldn't park this cart. Check your connection and try again.",
            comment: "Inline error on the Point of Sale park cart screen when parking the cart fails."
        )
        static let parkButton = NSLocalizedString(
            "pos.parkedCarts.parkSheet.parkButton",
            value: "Park cart",
            comment: "Primary button on the Point of Sale park cart screen that parks the cart."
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
