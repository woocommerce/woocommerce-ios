import Foundation

/// Where the cashier picked a payment method at checkout.
enum POSPaymentSelectionSource: String {
    case firstButton = "first_button"
    case secondButton = "second_button"
    case sheet
    case cardPrompt = "card_prompt"
}

/// The payment choices that checkout showed for an order, as sent to Tracks.
struct POSCheckoutImpression: Equatable {
    let orderID: Int64
    let eligibleMethods: [String]
    let enabledMethods: [String]
    let cardState: String
    let firstButton: String
    let secondButton: String
    let sheetMethods: [String]

    /// Returns nil for a zero total, because checkout then offers no payment methods.
    init?(orderID: Int64, choices: POSPaymentChoices, preferences: POSPaymentMethodPreferences) {
        let options: POSPaymentOptions?
        switch choices {
        case .completeFreeOrder:
            return nil
        case .noMethodsAvailable:
            options = nil
        case .methods(let availableOptions):
            options = availableOptions
        }

        let nonCardMethods = (options?.directMethods ?? []) + (options?.otherMethods ?? [])
        self.orderID = orderID
        self.eligibleMethods = [Constants.card] + preferences.nonCardMethodOrder.map(\.analyticsValue)
        self.enabledMethods = (options?.cardPrompt == nil ? [] : [Constants.card]) + nonCardMethods.map(\.analyticsValue)
        self.cardState = switch options?.cardPrompt {
        case .tapToPay: "tap_to_pay"
        case .readerConnected, .orderOnHold: "reader_connected"
        case .readerDisconnected: "reader_disconnected"
        case nil: "off"
        }
        self.sheetMethods = options?.otherMethods.map(\.analyticsValue) ?? []

        var buttons = options?.directMethods.map(\.analyticsValue) ?? []
        // Next to other methods, the connect button is part of the card prompt, which `cardState` reports.
        if buttons.isEmpty, options?.showsConnectReaderButton == true {
            buttons.append(Constants.connectReader)
        }
        if !sheetMethods.isEmpty {
            buttons.append(Constants.otherMethods)
        }
        self.firstButton = buttons.first ?? Constants.none
        self.secondButton = buttons.dropFirst().first ?? Constants.none
    }

    private enum Constants {
        static let card = "card"
        static let connectReader = "connect_reader"
        static let otherMethods = "other_payment_methods"
        static let none = "none"
    }
}

/// Skips an impression that matches the last one, so redraws are not reported. Choices that change and then change back are reported again.
struct POSCheckoutImpressionTracker {
    private var lastImpression: POSCheckoutImpression?

    mutating func shouldTrack(_ impression: POSCheckoutImpression) -> Bool {
        guard impression != lastImpression else { return false }
        lastImpression = impression
        return true
    }

    mutating func reset() {
        lastImpression = nil
    }
}
