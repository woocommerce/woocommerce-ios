import Foundation
@testable import PointOfSale
import struct Yosemite.Order

final class MockPOSCashPaymentHandler: POSCashPaymentHandling {
    var completeCashPaymentCalled = false
    var completeCashPaymentReceivedOrder: Order?
    var completeCashPaymentReceivedChangeDue: String?
    var errorToThrow: Error?
    var paidOrderToReturn: Order?

    func completeCashPayment(for order: Order, changeDueAmount: String?) async throws -> Order {
        completeCashPaymentCalled = true
        completeCashPaymentReceivedOrder = order
        completeCashPaymentReceivedChangeDue = changeDueAmount
        if let error = errorToThrow { throw error }
        return paidOrderToReturn ?? order
    }
}
