import Foundation
import Synchronization
@testable import Yosemite
import WooFoundation

@dynamicMemberLookup
final class MockPOSOrderService: POSOrderServiceProtocol {
    struct State {
        var simulateSyncing = false
        var orderToReturn: Order?
        var errorToReturn: Error?
        // This does not replace the previous `errorToReturn`/`orderToReturn` only to keep the changes small.
        var resultToReturn: Result<Void, Error> = .success(())
        /// Returned by the payment completion calls in place of the order they receive, when set.
        var updatedOrderToReturn: Order?

        var syncOrderWasCalled = false
        var syncOrderCallCount = 0
        var updateOrderWasCalled = false
        var spySyncOrderCurrency: CurrencyCode?
        var spyCashPaymentChangeDueAmount: String?
        var completedPaymentOrderIDs: [Int64] = []

        var onSyncOrderCalled: (@MainActor @Sendable () async -> Void)?
        var onLoadOrderCalled: (@MainActor @Sendable () async -> Void)?
        var onPromoteOrderCalled: (@MainActor @Sendable () async -> Void)?

        var loadOrderWasCalled = false
        var spyLoadOrderID: Int64?
        /// When non-nil, overrides `orderToReturn`/`errorToReturn` for `loadOrder` calls only.
        var loadOrderResultOverride: Result<Order, Error>?

        var markOrderAsCompletedManuallyWasCalled = false
        var spyMarkOrderAsCompletedManuallyOrder: Order?

        var spyCompleteFreeOrder: Order?

        var promoteOrderToPendingWasCalled = false
        var spyPromoteOrderToPendingOrder: Order?
        var promoteOrderToPendingOverride: Order?

        var addOrderNoteWasCalled = false
        var spyAddOrderNoteOrderID: Int64?
        var spyAddOrderNoteIsCustomerNote: Bool?
        var spyAddOrderNoteText: String?
        /// When non-nil, overrides `resultToReturn` for `addOrderNote` calls only.
        var addOrderNoteResult: Result<Void, Error>?

        var recordScanToPayPaymentMethodWasCalled = false
        var spyRecordScanToPayPaymentMethodOrder: Order?
        var recordScanToPayPaymentMethodResult: Result<Void, Error>?

        var parkCartCallCount = 0
        var spyParkCartItemCount: Int?
        var spyParkCartCurrency: CurrencyCode?
        var spyParkCartName: String?
        var spyParkCartParkedAt: Date?
        var spyParkCartSnapshot: POSParkedCartSnapshot?
        /// The ID of the parked cart returned when `parkCartResult` is nil.
        var parkCartOrderID: Int64 = 1
        var parkCartResult: Result<POSParkedCart, Error>?
        var onParkCartCalled: (@MainActor @Sendable () async -> Void)?

        var loadParkedCartsWasCalled = false
        var loadParkedCartsResult: Result<[POSParkedCart], Error> = .success([])

        var loadParkedCartWasCalled = false
        var spyLoadParkedCartOrderID: Int64?
        var onLoadParkedCartCalled: (@MainActor @Sendable () async -> Void)?
        var loadParkedCartResult: Result<POSParkedCart?, Error> = .success(nil)

        var deleteOrderWasCalled = false
        var spyDeleteOrderID: Int64?
        var deleteOrderResult: Result<Void, Error> = .success(())

        var trashOrderWasCalled = false
        var spyTrashOrderID: Int64?
        var trashOrderResult: Result<Void, Error> = .success(())
    }

    private let state = Mutex(State())

    subscript<T: Sendable>(dynamicMember keyPath: WritableKeyPath<State, T>) -> T {
        get { state.withLock { $0[keyPath: keyPath] } }
        set { state.withLock { $0[keyPath: keyPath] = newValue } }
    }

    func syncOrder(cart: Yosemite.POSCart,
                   currency: CurrencyCode) async throws -> Yosemite.Order {
        let onSyncOrderCalled = state.withLock {
            $0.syncOrderWasCalled = true
            $0.syncOrderCallCount += 1
            $0.spySyncOrderCurrency = currency
            return $0.onSyncOrderCalled
        }

        await onSyncOrderCalled?()

        if self.simulateSyncing {
            try await Task.sleep(nanoseconds: UInt64(1 * Double(NSEC_PER_SEC)))
        }

        if let error = self.errorToReturn {
            throw error
        }

        guard let order = self.orderToReturn else {
            throw MockPOSOrderServiceError.noOrderToReturn
        }
        return order
    }

    func loadOrder(orderID: Int64) async throws -> Order {
        let (returnedOrder, onLoadOrderCalled) = state.withLock {
            $0.loadOrderWasCalled = true
            $0.spyLoadOrderID = orderID
            return ($0.orderToReturn, $0.onLoadOrderCalled)
        }
        await onLoadOrderCalled?()

        if let override = self.loadOrderResultOverride {
            return try override.get()
        }

        if let error = self.errorToReturn {
            throw error
        }

        guard let order = returnedOrder else {
            throw MockPOSOrderServiceError.noOrderToReturn
        }
        return order
    }

    func updatePOSOrder(orderID: Int64, recipientEmail: String) async throws {
        let orderWithUpdatedEmail = MockOrders().sampleOrder().copy(billingAddress: .init(firstName: "",
                                                                                 lastName: "",
                                                                                 company: nil,
                                                                                 address1: "",
                                                                                 address2: nil,
                                                                                 city: "",
                                                                                 state: "",
                                                                                 postcode: "",
                                                                                 country: "",
                                                                                 phone: nil,
                                                                                 email: recipientEmail))
        state.withLock {
            $0.updateOrderWasCalled = true
            $0.orderToReturn = orderWithUpdatedEmail
        }
    }

    func markOrderAsCompletedWithCashPayment(order: Order, changeDueAmount: String?) async throws -> Order {
        let (result, updatedOrder) = state.withLock {
            $0.spyCashPaymentChangeDueAmount = changeDueAmount
            if case .success = $0.resultToReturn { $0.completedPaymentOrderIDs.append(order.orderID) }
            return ($0.resultToReturn, $0.updatedOrderToReturn)
        }
        try result.get()
        return updatedOrder ?? order
    }

    func markOrderAsCompletedManually(order: Order) async throws -> Order {
        let (result, updatedOrder) = state.withLock {
            $0.markOrderAsCompletedManuallyWasCalled = true
            $0.spyMarkOrderAsCompletedManuallyOrder = order
            if case .success = $0.resultToReturn { $0.completedPaymentOrderIDs.append(order.orderID) }
            return ($0.resultToReturn, $0.updatedOrderToReturn)
        }
        try result.get()
        return updatedOrder ?? order
    }

    func completeFreeOrder(order: Order) async throws -> Order {
        let (result, updatedOrder) = state.withLock {
            $0.spyCompleteFreeOrder = order
            return ($0.resultToReturn, $0.updatedOrderToReturn)
        }
        try result.get()
        return updatedOrder ?? order
    }

    func promoteOrderToPending(order: Order) async throws -> Order {
        let (promoted, onPromoteOrderCalled) = state.withLock {
            $0.promoteOrderToPendingWasCalled = true
            $0.spyPromoteOrderToPendingOrder = order
            return ($0.promoteOrderToPendingOverride ?? order, $0.onPromoteOrderCalled)
        }
        await onPromoteOrderCalled?()
        try self.resultToReturn.get()
        return promoted
    }

    func addOrderNote(orderID: Int64, isCustomerNote: Bool, note: String) async throws {
        let result = state.withLock {
            $0.addOrderNoteWasCalled = true
            $0.spyAddOrderNoteOrderID = orderID
            $0.spyAddOrderNoteIsCustomerNote = isCustomerNote
            $0.spyAddOrderNoteText = note
            return $0.addOrderNoteResult ?? $0.resultToReturn
        }
        try result.get()
    }

    func recordScanToPayPaymentMethod(order: Order) async throws -> Order {
        let (result, updatedOrder) = state.withLock {
            $0.recordScanToPayPaymentMethodWasCalled = true
            $0.spyRecordScanToPayPaymentMethodOrder = order
            return ($0.recordScanToPayPaymentMethodResult ?? $0.resultToReturn, $0.updatedOrderToReturn)
        }
        try result.get()
        return updatedOrder ?? order
    }

    func parkCart(_ cart: POSCart,
                  currency: CurrencyCode,
                  name: String?,
                  parkedAt: Date,
                  snapshot: POSParkedCartSnapshot) async throws -> POSParkedCart {
        let (orderID, onParkCartCalled) = state.withLock {
            $0.parkCartCallCount += 1
            $0.spyParkCartItemCount = cart.items.count
            $0.spyParkCartCurrency = currency
            $0.spyParkCartName = name
            $0.spyParkCartParkedAt = parkedAt
            $0.spyParkCartSnapshot = snapshot
            return ($0.parkCartOrderID, $0.onParkCartCalled)
        }
        await onParkCartCalled?()
        if let result = self.parkCartResult {
            return try result.get()
        }
        return POSParkedCart(id: orderID,
                             name: name,
                             parkedAt: parkedAt,
                             total: "0",
                             currency: "USD",
                             itemNames: [],
                             itemCount: 0,
                             snapshot: .success(snapshot))
    }

    func loadParkedCarts() async throws -> [POSParkedCart] {
        let result = state.withLock {
            $0.loadParkedCartsWasCalled = true
            return $0.loadParkedCartsResult
        }
        return try result.get()
    }

    func loadParkedCart(orderID: Int64) async throws -> POSParkedCart? {
        let onLoadParkedCartCalled = state.withLock {
            $0.loadParkedCartWasCalled = true
            $0.spyLoadParkedCartOrderID = orderID
            return $0.onLoadParkedCartCalled
        }
        await onLoadParkedCartCalled?()
        return try self.loadParkedCartResult.get()
    }

    func deleteOrder(orderID: Int64) async throws {
        let result = state.withLock {
            $0.deleteOrderWasCalled = true
            $0.spyDeleteOrderID = orderID
            return $0.deleteOrderResult
        }
        try result.get()
    }

    func trashOrder(orderID: Int64) async throws {
        let result = state.withLock {
            $0.trashOrderWasCalled = true
            $0.spyTrashOrderID = orderID
            return $0.trashOrderResult
        }
        try result.get()
    }
}

enum MockPOSOrderServiceError: Error {
    case noOrderToReturn
}
