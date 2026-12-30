import SwiftUI

/// What checkout asks the cashier to do when no card prompt fills the payment area.
struct POSCheckoutMessage: Equatable {
    let illustration: PointOfSaleAssets
    let title: String
    let message: String?

    /// Returns nil when a card prompt has its own content.
    init?(choices: POSPaymentChoices) {
        switch choices {
        case .completeFreeOrder:
            illustration = .checkCircle
            title = Localization.freeOrderTitle
            message = Localization.freeOrderMessage
        case .noMethodsAvailable:
            illustration = .noPaymentMethods
            title = Localization.noMethodsTitle
            message = Localization.noMethodsMessage
        case .methods(let options) where options.cardPrompt == .orderOnHold:
            illustration = .exclamationMark
            title = PointOfSaleScanToPayView.Localization.statusOnHoldTitle
            message = PointOfSaleScanToPayView.Localization.statusOnHoldMessage
        case .methods(let options):
            guard options.cardPrompt == nil, let firstMethod = options.directMethods.first else { return nil }
            illustration = .cashRegister
            if options.directMethods.count > 1 || options.otherMethods.isNotEmpty {
                title = Localization.chooseMethodTitle
                message = Localization.chooseMethodMessage
            } else if firstMethod == .markAsPaid {
                title = firstMethod.title
                message = Localization.markAsPaidMessage
            } else {
                title = Localization.collectPaymentTitle
                message = nil
            }
        }
    }
}

struct POSCheckoutMessageView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AccessibilityFocusState private var isTitleFocused: Bool
    let message: POSCheckoutMessage
    var showsFreeOrderError = false

    var body: some View {
        VStack(spacing: metrics.spacing.large) {
            message.illustration.decorativeImage
                .resizable()
                .scaledToFit()
                .frame(width: Constants.imageSize, height: Constants.imageSize)
                .renderedIf(!dynamicTypeSize.isAccessibilitySize)

            VStack(spacing: metrics.spacing.xSmall) {
                Text(message.title)
                    .font(.posHeadingBold)
                    .foregroundStyle(Color.posOnSurface)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isTitleFocused)
                    .accessibilityIdentifier("pos-checkout-message-title")

                if let text = message.message {
                    Text(text)
                        .font(.posBodyMediumRegular())
                        .foregroundStyle(Color.posOnSurface)
                }

                if showsFreeOrderError {
                    Text(POSCheckoutMessage.Localization.freeOrderError)
                        .font(.posBodyMediumRegular())
                        .foregroundStyle(Color.posError)
                }
            }
        }
        .padding(.horizontal, metrics.padding.xxLarge)
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .onAppear { isTitleFocused = true }
    }

    private enum Constants {
        static let imageSize: CGFloat = 88
    }
}

extension POSCheckoutMessage {
    enum Localization {
        static let chooseMethodTitle = NSLocalizedString(
            "pos.checkoutMessage.chooseMethod.title",
            value: "Choose a payment method",
            comment: "Title on the Point of Sale checkout when card payments are off and several payment methods are available."
        )
        static let chooseMethodMessage = NSLocalizedString(
            "pos.checkoutMessage.chooseMethod.message",
            value: "Select how the customer would like to pay.",
            comment: "Message on the Point of Sale checkout when card payments are off and several payment methods are available."
        )
        static let collectPaymentTitle = NSLocalizedString(
            "pos.checkoutMessage.collectPayment.title",
            value: "Collect payment",
            comment: "Title on the Point of Sale checkout when cash or Scan to Pay is the only payment method."
        )
        static let markAsPaidMessage = NSLocalizedString(
            "pos.checkoutMessage.markAsPaid.message",
            value: "Confirm payment to complete the order.",
            comment: "Message on the Point of Sale checkout when marking the order as paid is the only payment method."
        )
        static let noMethodsTitle = NSLocalizedString(
            "pos.checkoutMessage.noMethods.title",
            value: "No payment methods available",
            comment: "Title on the Point of Sale checkout when every payment method is turned off."
        )
        static let noMethodsMessage = NSLocalizedString(
            "pos.checkoutMessage.noMethods.message",
            value: "Enable a payment method in Settings to complete this sale.",
            comment: "Message on the Point of Sale checkout when every payment method is turned off."
        )
        static let freeOrderTitle = NSLocalizedString(
            "pos.checkoutMessage.freeOrder.title",
            value: "No payment needed",
            comment: "Title on the Point of Sale checkout when the order total is zero."
        )
        static let freeOrderMessage = NSLocalizedString(
            "pos.checkoutMessage.freeOrder.message",
            value: "Complete the order to finish this sale.",
            comment: "Message on the Point of Sale checkout when the order total is zero."
        )
        static let freeOrderError = NSLocalizedString(
            "pos.checkoutMessage.freeOrder.error",
            value: "The order couldn't be completed. Please try again.",
            comment: "Error on the Point of Sale checkout when an order with a zero total can't be completed."
        )
        /// Shown under "Reader not connected".
        static let chooseDifferentMethod = NSLocalizedString(
            "pos.checkoutMessage.readerDisconnected.chooseDifferentMethod",
            value: "Choose a different payment method.",
            comment: "Message on the Point of Sale checkout when no card reader is connected and other payment methods are available."
        )
        static let connectReaderOrChooseMethod = NSLocalizedString(
            "pos.checkoutMessage.readerDisconnected.connectOrChooseMethod",
            value: "Connect a reader or choose another method.",
            comment: "Message on the Point of Sale checkout on iPhone when no card reader is connected and other payment methods are available."
        )
        static let connectReader = NSLocalizedString(
            "pos.checkoutMessage.readerDisconnected.cardOnly",
            value: "Connect a reader to accept payments.",
            comment: "Message on the Point of Sale checkout when no card reader is connected and there are no other payment methods."
        )
    }
}

#if DEBUG
#Preview("Choose a method") {
    let options = POSPaymentOptions(cardPrompt: nil, alternateCardRail: nil, nonCardMethods: [.cash, .scanToPay, .markAsPaid])
    if let message = POSCheckoutMessage(choices: .methods(options)) {
        POSCheckoutMessageView(message: message)
    }
}

#Preview("Order on hold") {
    let options = POSPaymentOptions(cardPrompt: .orderOnHold, alternateCardRail: nil, nonCardMethods: [.cash, .scanToPay, .markAsPaid])
    if let message = POSCheckoutMessage(choices: .methods(options)) {
        POSCheckoutMessageView(message: message)
    }
}

#Preview("No methods") {
    if let message = POSCheckoutMessage(choices: .noMethodsAvailable) {
        POSCheckoutMessageView(message: message)
    }
}

#Preview("Free order error") {
    if let message = POSCheckoutMessage(choices: .completeFreeOrder) {
        POSCheckoutMessageView(message: message, showsFreeOrderError: true)
    }
}
#endif
