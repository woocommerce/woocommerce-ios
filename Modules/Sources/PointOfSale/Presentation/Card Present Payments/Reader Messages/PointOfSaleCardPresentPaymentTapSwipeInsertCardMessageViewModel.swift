import Foundation
import enum Hardware.CardReaderDisplayMessage
import struct Yosemite.CardReaderInput

struct PointOfSaleCardPresentPaymentTapSwipeInsertCardMessageViewModel: Equatable {
    let imageName = PointOfSaleAssets.readyForPayment.imageName
    let title = Localization.readyForPayment
    let inputMethods: CardReaderInput
    let retryPrompt: CardReaderDisplayMessage.RetryPrompt?

    init(inputMethods: CardReaderInput, retryPrompt: CardReaderDisplayMessage.RetryPrompt? = nil) {
        self.inputMethods = inputMethods
        self.retryPrompt = retryPrompt
    }

    var message: String {
        switch retryPrompt {
        case .anotherCard: Localization.retryWithAnotherCard
        case .anotherReadMethod: Self.retryMessage(for: inputMethods)
        case nil: Self.message(for: inputMethods)
        }
    }

    private static func retryMessage(for inputMethods: CardReaderInput) -> String {
        switch inputMethods {
        case [.tap, .insert]: return Localization.retryTapOrInsert
        case [.tap, .swipe]: return Localization.retryTapOrSwipe
        case [.insert, .swipe]: return Localization.retryInsertOrSwipe
        case .tap: return Localization.retryTap
        case .insert: return Localization.retryInsert
        case .swipe: return Localization.retrySwipe
        default: return Localization.retryTapInsertOrSwipe
        }
    }

    private static func message(for inputMethods: CardReaderInput) -> String {
        if inputMethods == [.swipe, .insert, .tap] {
            return Localization.tapInsertOrSwipe
        } else if inputMethods == [.tap, .insert] {
            return Localization.tapOrInsert
        } else if inputMethods.contains(.tap) {
            return Localization.tap
        } else if inputMethods.contains(.insert) {
            return Localization.insert
        } else {
            return Localization.presentCard
        }
    }
}

private extension PointOfSaleCardPresentPaymentTapSwipeInsertCardMessageViewModel {
    enum Localization {
        static let readyForPayment = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.title",
            value: "Ready for payment",
            comment: "Indicates the status of a card reader. Presented to users when payment collection starts"
        )

        static let retryWithAnotherCard = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.retryWithAnotherCard",
            value: "Retry with another card",
            comment: "Instruction shown at POS checkout when the reader requests a different card."
        )

        static let retryTapInsertOrSwipe = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.retryTapInsertOrSwipe",
            value: "Retry tapping, inserting or swiping your card",
            comment: "Instruction shown at POS checkout when the reader requests another way to read the card."
        )

        static let retryTapOrInsert = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.retryTapOrInsert",
            value: "Retry tapping or inserting your card",
            comment: "Instruction shown at POS checkout when the reader requests another way to read the card."
        )

        static let retryTapOrSwipe = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.retryTapOrSwipe",
            value: "Retry tapping or swiping your card",
            comment: "Instruction shown at POS checkout when the reader requests another way to read the card."
        )

        static let retryInsertOrSwipe = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.retryInsertOrSwipe",
            value: "Retry inserting or swiping your card",
            comment: "Instruction shown at POS checkout when the reader requests another way to read the card."
        )

        static let retryTap = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.retryTap",
            value: "Retry tapping your card",
            comment: "Instruction shown at POS checkout when the reader requests another way to read the card."
        )

        static let retryInsert = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.retryInsert",
            value: "Retry inserting your card",
            comment: "Instruction shown at POS checkout when the reader requests another way to read the card."
        )

        static let retrySwipe = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.retrySwipe",
            value: "Retry swiping your card",
            comment: "Instruction shown at POS checkout when the reader requests another way to read the card."
        )

        static let tapInsertOrSwipe = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.tapSwipeInsert",
            value: "Tap, swipe, or insert card",
            comment: "Label asking users to present a card. Presented to users when a payment is going to be collected"
        )

        static let tapOrInsert = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.tapInsert",
            value: "Tap or insert card",
            comment: "Label asking users to present a card. Presented to users when a payment is going to be collected"
        )

        static let tap = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.tap",
            value: "Tap card",
            comment: "Label asking users to present a card. Presented to users when a payment is going to be collected"
        )

        static let insert = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.insert",
            value: "Insert card",
            comment: "Label asking users to present a card. Presented to users when a payment is going to be collected"
        )

        static let presentCard = NSLocalizedString(
            "pointOfSale.cardPresent.presentCard.present",
            value: "Present card",
            comment: "Label asking users to present a card. Presented to users when a payment is going to be collected"
        )
    }
}
