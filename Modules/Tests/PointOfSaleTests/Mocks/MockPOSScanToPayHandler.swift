import Foundation
@testable import PointOfSale
import struct Yosemite.Order

final class MockPOSScanToPayHandler: POSScanToPayHandling {
    var recordedOrderToReturn: Order?
    var completeScanToPayOrderCalled = false
    var spyCompleteScanToPayOrder: Order?
    var onCompleteScanToPayOrderCalled: (@Sendable () -> Void)?
    /// Runs inside the order update, before it returns, so a test can act while it is in flight.
    var onCompleteScanToPayOrderInFlight: (@MainActor () async -> Void)?

    func completeScanToPayOrder(_ order: Order) async -> Order {
        await onCompleteScanToPayOrderInFlight?()
        completeScanToPayOrderCalled = true
        spyCompleteScanToPayOrder = order
        onCompleteScanToPayOrderCalled?()
        return recordedOrderToReturn ?? order
    }
}
