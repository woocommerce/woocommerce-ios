import Foundation
@testable import PointOfSale
import struct Yosemite.Order

final class MockPOSReceiptSender: POSReceiptSending {
    var sendReceiptErrorToThrow: Error?
    var sendReceiptWasCalled: Bool = false
    var sendReceiptCalledWithOrderID: Int64?
    var sendReceiptCalledWithEmail: String?
    /// Runs inside the send, before it returns, so a test can act while it is in flight.
    var onSendReceiptInFlight: (@MainActor () async -> Void)?

    enum TestError: Error {
        case sendReceiptFailed
    }

    func sendReceipt(orderID: Int64, recipientEmail: String) async throws {
        sendReceiptWasCalled = true
        sendReceiptCalledWithOrderID = orderID
        sendReceiptCalledWithEmail = recipientEmail
        await onSendReceiptInFlight?()

        if let sendReceiptErrorToThrow {
            throw sendReceiptErrorToThrow
        }
    }
}
