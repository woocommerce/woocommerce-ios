import Foundation

/// The cash the customer handed over for an order and the change they were owed, as shown to the merchant at checkout.
public struct ReceiptCashDetails: Equatable, Sendable {
    public let received: Decimal
    public let changeDue: Decimal

    public init(received: Decimal, changeDue: Decimal) {
        self.received = received
        self.changeDue = changeDue
    }
}
