import SwiftUI

/// The checkout buttons for the merchant's payment methods.
struct POSPaymentChoicesButtons: View {
    enum Action: Equatable {
        case payWithTapToPay
        case connectReader
        case useConnectedReader
        case pay(POSNonCardPaymentMethod, source: POSPaymentSelectionSource)
        case showOtherMethods
        case completeFreeOrder
        case openPaymentSettings
        case backToCart
    }

    @Environment(\.posMetrics) private var metrics
    let choices: POSPaymentChoices
    var showsTapToPayButton = false
    let isCompletingFreeOrder: Bool
    let isDisabled: Bool
    let onAction: (Action) -> Void

    var body: some View {
        VStack(spacing: metrics.spacing.medium) {
            switch choices {
            case .completeFreeOrder:
                button(Localization.completeOrder, .completeFreeOrder, isPrimary: true, identifier: "pos-complete-order-button")
            case .noMethodsAvailable:
                button(Localization.openPaymentSettings, .openPaymentSettings, isPrimary: true, identifier: "pos-open-payment-settings-button")
                button(Localization.backToCart, .backToCart, isPrimary: false, identifier: "pos-checkout-back-to-cart-button")
            case .methods(let options):
                if showsTapToPayButton {
                    POSTapToPayHeroPayButton(onPayTapped: { onAction(.payWithTapToPay) }, isPayDisabled: isDisabled)
                }
                if options.showsConnectReaderButton {
                    button(TotalsView.SharedLocalization.connectCardReader, .connectReader, isPrimary: true, identifier: "pos-card-reader-button")
                }
                if options.cardPrompt == .orderOnHold {
                    button(TotalsView.SharedLocalization.useCardReader, .useConnectedReader, isPrimary: true, identifier: "pos-use-card-reader-button")
                }
                if options.cardPrompt == .readerDisconnected, !options.showsConnectReaderButton {
                    Text(Localization.payWith)
                        .font(.posBodyMediumRegular())
                        .foregroundStyle(Color.posOnSurfaceVariantHighest)
                        .padding(.bottom, metrics.padding.small)
                }
                methodButtons(options)
            }
        }
        .disabled(isDisabled)
    }

    @ViewBuilder
    private func methodButtons(_ options: POSPaymentOptions) -> some View {
        // The card prompt is the main action while card payments are on.
        let hasPrimaryMethod = options.cardPrompt == nil
        ForEach(Array(options.directMethods.enumerated()), id: \.element) { index, method in
            button(title(for: method, in: options),
                   .pay(method, source: index == 0 ? .firstButton : .secondButton),
                   isPrimary: hasPrimaryMethod && index == 0,
                   identifier: method.buttonAccessibilityIdentifier)
        }
        if options.otherMethods.isNotEmpty {
            button(TotalsView.SharedLocalization.otherPaymentMethods,
                   .showOtherMethods,
                   isPrimary: false,
                   identifier: "pos-other-payment-methods-button")
        }
    }

    private func title(for method: POSNonCardPaymentMethod, in options: POSPaymentOptions) -> String {
        let isOnlyMethod = options.cardPrompt == nil && options.directMethods.count == 1 && options.otherMethods.isEmpty
        return method == .markAsPaid && isOnlyMethod ? Localization.markAsPaid : method.title
    }

    private func button(_ title: String, _ action: Action, isPrimary: Bool, identifier: String) -> some View {
        Button {
            onAction(action)
        } label: {
            Text(title)
                .font(.posBodyLargeBold)
        }
        .if(isPrimary) {
            $0.buttonStyle(POSFilledButtonStyle(size: .normal, isLoading: isCompletingFreeOrder))
        }
        .if(!isPrimary) {
            $0.buttonStyle(POSOutlinedButtonStyle(size: .normal))
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier(identifier)
    }
}

private extension POSNonCardPaymentMethod {
    var buttonAccessibilityIdentifier: String {
        switch self {
        case .cash: "pos-cash-payment-button"
        case .scanToPay: "pos-scan-to-pay-button"
        case .markAsPaid: "pos-mark-as-paid-button"
        }
    }
}

private extension POSPaymentChoicesButtons {
    enum Localization {
        static let payWith = NSLocalizedString(
            "pos.checkoutButtons.payWith",
            value: "Pay with:",
            comment: "Label above the payment method buttons on the Point of Sale checkout when no card reader is connected."
        )
        static let markAsPaid = NSLocalizedString(
            "pos.checkoutButtons.markAsPaid",
            value: "Mark as paid",
            comment: "Button on the Point of Sale checkout that marks the order as paid, when it is the only payment method."
        )
        static let completeOrder = NSLocalizedString(
            "pos.checkoutButtons.completeOrder",
            value: "Complete order",
            comment: "Button on the Point of Sale checkout that completes an order with a zero total."
        )
        static let openPaymentSettings = NSLocalizedString(
            "pos.checkoutButtons.openPaymentSettings",
            value: "Open payment settings",
            comment: "Button on the Point of Sale checkout that opens the payment settings when every payment method is turned off."
        )
        static let backToCart = NSLocalizedString(
            "pos.checkoutButtons.backToCart",
            value: "Back to cart",
            comment: "Button on the Point of Sale checkout that returns to the cart when every payment method is turned off."
        )
    }
}

#if DEBUG
#Preview("Three methods, cards off") {
    POSPaymentChoicesButtons(choices: .methods(.init(cardPrompt: nil, alternateCardRail: nil, nonCardMethods: [.cash, .scanToPay, .markAsPaid])),
                             isCompletingFreeOrder: false, isDisabled: false, onAction: { _ in })
}

#Preview("Reader required") {
    POSPaymentChoicesButtons(choices: .methods(.init(cardPrompt: .readerDisconnected, alternateCardRail: nil, nonCardMethods: [])),
                             isCompletingFreeOrder: false, isDisabled: false, onAction: { _ in })
}

#Preview("Order on hold") {
    POSPaymentChoicesButtons(choices: .methods(.init(cardPrompt: .orderOnHold, alternateCardRail: nil, nonCardMethods: [.cash, .scanToPay, .markAsPaid])),
                             isCompletingFreeOrder: false, isDisabled: false, onAction: { _ in })
}

#Preview("Tap to Pay") {
    POSPaymentChoicesButtons(choices: .methods(.init(cardPrompt: .tapToPay, alternateCardRail: .bluetoothReader, nonCardMethods: [.scanToPay, .cash])),
                             showsTapToPayButton: true, isCompletingFreeOrder: false, isDisabled: false, onAction: { _ in })
}

#Preview("No methods") {
    POSPaymentChoicesButtons(choices: .noMethodsAvailable, isCompletingFreeOrder: false, isDisabled: false, onAction: { _ in })
}
#endif
