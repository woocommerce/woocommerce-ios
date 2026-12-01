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

    func recordScanToPayPaymentMethod() async -> Order? {
        recordScanToPayPaymentMethodCalled = true
        onRecordScanToPayPaymentMethodCalled?()
        return recordedOrderToReturn
    }
}
