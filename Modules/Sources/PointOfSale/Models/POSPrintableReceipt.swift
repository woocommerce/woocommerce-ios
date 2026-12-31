import struct Yosemite.CardPresentTransactionDetails
import struct Yosemite.Order
import struct Yosemite.ReceiptCashDetails

/// What a receipt needs, captured when the merchant asks for it, so that starting a new order can't change or lose it.
struct POSPrintableReceipt {
    let order: Order
    let cardDetails: CardPresentTransactionDetails?
    let cashDetails: ReceiptCashDetails?
    /// Finishes a Scan to Pay payment by recording its title. Printing waits for it so the receipt shows that title.
    let scanToPayTitleWrite: Task<Order?, Never>?
}
