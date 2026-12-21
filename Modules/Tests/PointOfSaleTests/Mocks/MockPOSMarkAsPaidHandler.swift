import Foundation
@testable import PointOfSale
import struct Yosemite.Order

final class MockPOSMarkAsPaidHandler: POSMarkAsPaidHandling {
    var markOrderAsPaidCalled = false
    var markOrderAsPaidReceivedOrder: Order?
    var markOrderAsPaidReceivedNote: String?
    var errorToThrow: Error?
    var paidOrderToReturn: Order?

    func markOrderAsPaid(for order: Order, note: String?) async throws -> Order {
        markOrderAsPaidCalled = true
        markOrderAsPaidReceivedOrder = order
        markOrderAsPaidReceivedNote = note
        if let error = errorToThrow { throw error }
        return paidOrderToReturn ?? order
    }
}
