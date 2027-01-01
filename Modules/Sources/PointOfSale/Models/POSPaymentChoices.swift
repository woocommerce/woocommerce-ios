import Foundation

/// The payment choices that checkout offers for one order.
enum POSPaymentChoices: Equatable {
    /// The order total is zero, so there is no payment to collect.
    case completeFreeOrder
    /// Every method is either turned off by the merchant or unsupported.
    case noMethodsAvailable
    case methods(POSPaymentOptions)

    init(isZeroTotal: Bool,
         preferences: POSPaymentMethodPreferences,
         eligibleNonCardMethods: Set<POSNonCardPaymentMethod>,
         cardState: POSCardCollectionState,
         hasReaderControlOutsideCheckout: Bool = true) {
        guard !isZeroTotal else {
            self = .completeFreeOrder
            return
        }

        let cardPrompt = preferences.isCardEnabled ? cardState.prompt : nil
        let nonCardMethods = preferences.enabledNonCardMethods.filter(eligibleNonCardMethods.contains)

        guard cardPrompt != nil || nonCardMethods.isNotEmpty else {
            self = .noMethodsAvailable
            return
        }

        self = .methods(POSPaymentOptions(cardPrompt: cardPrompt,
                                          alternateCardRail: cardPrompt == nil ? nil : cardState.alternateRail,
                                          nonCardMethods: nonCardMethods,
                                          hasReaderControlOutsideCheckout: hasReaderControlOutsideCheckout))
    }

    /// True with a disconnected reader too: collection can start once it connects.
    var allowsCardCollection: Bool {
        guard case .methods(let options) = self else {
            return false
        }
        return options.cardPrompt != nil
    }
}

struct POSPaymentOptions: Equatable {
    enum CardPrompt: Equatable {
        case tapToPay
        case readerConnected
        case readerDisconnected
        case orderOnHold
    }

    let cardPrompt: CardPrompt?
    /// The card option that is supported but not selected.
    let alternateCardRail: POSCardPaymentRail?
    /// Methods with their own checkout button. The first one is the main non-card action.
    let directMethods: [POSNonCardPaymentMethod]
    /// Methods listed in the Other payment methods sheet. When empty, checkout has no Other button.
    let otherMethods: [POSNonCardPaymentMethod]
    private let hasReaderControlOutsideCheckout: Bool

    /// - Parameter hasReaderControlOutsideCheckout: True on iPad, where the reader also connects from the area below the cart.
    init(cardPrompt: CardPrompt?,
         alternateCardRail: POSCardPaymentRail?,
         nonCardMethods: [POSNonCardPaymentMethod],
         hasReaderControlOutsideCheckout: Bool = true) {
        self.cardPrompt = cardPrompt
        self.alternateCardRail = alternateCardRail
        self.hasReaderControlOutsideCheckout = hasReaderControlOutsideCheckout
        // A sheet with a single method would only add a tap, so two methods both get a button.
        let directCount = nonCardMethods.count > Constants.maximumDirectMethods ? 1 : nonCardMethods.count
        directMethods = Array(nonCardMethods.prefix(directCount))
        otherMethods = Array(nonCardMethods.dropFirst(directCount))
    }

    var showsConnectReaderButton: Bool {
        cardPrompt == .readerDisconnected && (directMethods.isEmpty || !hasReaderControlOutsideCheckout)
    }

    /// Without the sheet, switching between Tap to Pay and the reader needs its own action.
    var showsCardSwitchAction: Bool {
        alternateCardRail != nil && otherMethods.isEmpty
    }
}

private extension POSPaymentOptions {
    enum Constants {
        static let maximumDirectMethods = 2
    }
}
