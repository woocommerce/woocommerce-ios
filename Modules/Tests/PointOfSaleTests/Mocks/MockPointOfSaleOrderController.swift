import Foundation
import Combine

@testable import PointOfSale
import struct Yosemite.Order

final class MockPointOfSaleOrderController: PointOfSaleOrderControllerProtocol {
    func collectCashPayment(changeDueAmount: String?) async throws -> Order {
        orderState.order ?? .fake()
    }

    var orderState: PointOfSaleInternalOrderState = .idle
    var orderStateToReturn: PointOfSaleInternalOrderState?
    var syncOrderWasCalled: Bool = false
    var spyCartProducts: [Cart.PurchasableItem]?
    var spyRetryHandler: (() async -> Void)?
    var syncOrderResultToReturn: Result<SyncOrderState, Error> = .success(.newOrder)
    var onSyncOrderCalled: (() async -> Void)?

    @discardableResult
    func syncOrder(for cart: Cart,
                   retryHandler: @escaping () async -> Void) async -> Result<SyncOrderState, Error> {
        syncOrderWasCalled = true
        spyCartProducts = cart.purchasableItems
        spyRetryHandler = retryHandler
        await onSyncOrderCalled?()

        guard let orderStateToReturn else {
            orderState = .syncing()
            return syncOrderResultToReturn
        }

        orderState = orderStateToReturn
        return syncOrderResultToReturn
    }

    var clearOrderWasCalled: Bool = false
    func clearOrder() {
        clearOrderWasCalled = true
    }

    var sendReceiptErrorToThrow: Error?
    var sendReceiptWasCalled: Bool = false
    func sendReceipt(recipientEmail: String) async throws {
        sendReceiptWasCalled = true
        if let sendReceiptErrorToThrow {
            throw sendReceiptErrorToThrow
        }
    }

    var markOrderAsPaidManuallyWasCalled = false
    var markOrderAsPaidManuallyReceivedNote: String?
    var markOrderAsPaidManuallyErrorToThrow: Error?
    func markOrderAsPaidManually(note: String?) async throws -> Order {
        markOrderAsPaidManuallyWasCalled = true
        markOrderAsPaidManuallyReceivedNote = note
        if let markOrderAsPaidManuallyErrorToThrow {
            throw markOrderAsPaidManuallyErrorToThrow
        }
        return orderState.order ?? .fake()
    }

    func completeFreeOrder() async throws -> Order { orderState.order ?? .fake() }

    var confirmScanToPayPaymentWasCalled = false
    var confirmScanToPayPaymentErrorToThrow: Error?
    func confirmScanToPayPayment() async throws -> Order? {
        confirmScanToPayPaymentWasCalled = true
        if let confirmScanToPayPaymentErrorToThrow {
            throw confirmScanToPayPaymentErrorToThrow
        }
        return nil
    }

    var recordScanToPayPaymentMethodWasCalled = false
    func recordScanToPayPaymentMethod() async -> Order? {
        recordScanToPayPaymentMethodWasCalled = true
        return nil
    }

    var reloadCurrentOrderWasCalled = false
    var reloadCurrentOrderResult: Result<Order, Error> = .success(.fake())
    func reloadCurrentOrder() async throws -> Order {
        reloadCurrentOrderWasCalled = true
        switch reloadCurrentOrderResult {
        case .success(let order):
            return order
        case .failure(let error):
            throw error
        }
    }

    var promoteCurrentOrderToPendingWasCalled = false
    var promoteCurrentOrderToPendingResult: Result<Order, Error> = .success(.fake())
    func promoteCurrentOrderToPending() async throws -> Order {
        promoteCurrentOrderToPendingWasCalled = true
        switch promoteCurrentOrderToPendingResult {
        case .success(let order):
            return order
        case .failure(let error):
            throw error
        }
    }
}
