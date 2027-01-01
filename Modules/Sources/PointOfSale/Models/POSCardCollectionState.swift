import Foundation

/// What the store and device support for card payments, separate from the merchant's card switch.
struct POSCardCollectionState: Equatable {
    let supportedRails: Set<POSCardPaymentRail>
    let selectedRail: POSCardPaymentRail
    let isReaderConnected: Bool
    var isOrderOnHold = false

    var prompt: POSPaymentOptions.CardPrompt? {
        switch activeRail {
        case .tapToPay:
            return .tapToPay
        case .bluetoothReader:
            guard isReaderConnected else { return .readerDisconnected }
            return isOrderOnHold ? .orderOnHold : .readerConnected
        case nil:
            return nil
        }
    }

    var alternateRail: POSCardPaymentRail? {
        supportedRails.first { $0 != activeRail }
    }

    /// Falls back to the supported rail when the selected one is not available.
    private var activeRail: POSCardPaymentRail? {
        supportedRails.contains(selectedRail) ? selectedRail : supportedRails.first
    }
}
