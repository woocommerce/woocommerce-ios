import Foundation
@testable import PointOfSale
import struct Yosemite.Order

final class MockPOSScanToPayHandler: POSScanToPayHandling {
    var completeScanToPayPaymentCalled = false
    var errorToThrow: Error?
    var recordedOrderToReturn: Order?

    func completeScanToPayPayment() async throws -> Order? {
        completeScanToPayPaymentCalled = true
        if let error = errorToThrow { throw error }
        return recordedOrderToReturn
    }

    var recordScanToPayPaymentMethodCalled = false
    var onRecordScanToPayPaymentMethodCalled: (@Sendable () -> Void)?
    /// Runs inside the title write, before it returns, so a test can act while it is in flight.
    var onRecordScanToPayPaymentMethodInFlight: (@MainActor () async -> Void)?

    func recordScanToPayPaymentMethod() async -> Order? {
        await onRecordScanToPayPaymentMethodInFlight?()
        recordScanToPayPaymentMethodCalled = true
        onRecordScanToPayPaymentMethodCalled?()
        return recordedOrderToReturn
    }
}
