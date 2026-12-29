import Testing
import Foundation

@testable import PointOfSale
import struct Yosemite.Order
import struct Yosemite.OrderItem
import struct Yosemite.OrderFeeLine
import enum Yosemite.OrderFeeTaxStatus
import struct Yosemite.OrderCouponLine
import struct Yosemite.POSCustomAmount
import struct Yosemite.SystemPlugin
import enum Yosemite.OrderAction
import class Yosemite.POSOrderService
import protocol Yosemite.PluginsServiceProtocol
import class WooFoundation.CurrencySettings
import protocol WooFoundation.Analytics
import enum Networking.DotcomError
import enum Networking.NetworkError
import struct Yosemite.POSItemIdentifier
import enum WooFoundationCore.WooAnalyticsStat

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct PointOfSaleOrderControllerTests {
    let mockOrderService = MockPOSOrderService()
    let mockReceiptSender = MockPOSReceiptSender()

    @Test(arguments: [false, true])
    func test_order_response_when_order_replaced_then_preserves_current_order(promote: Bool) async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let original = Order.fake().copy(orderID: 1)
        let replacement = Order.fake().copy(orderID: 2)
        mockOrderService.orderToReturn = original
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})
        let replaceOrder: @MainActor @Sendable () async -> Void = {
            sut.clearOrder()
            mockOrderService.orderToReturn = replacement
            await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})
        }
        mockOrderService.onLoadOrderCalled = replaceOrder
        mockOrderService.onPromoteOrderCalled = replaceOrder

        // When
        await #expect(throws: CancellationError.self) {
            if promote {
                _ = try await sut.promoteCurrentOrderToPending()
            } else {
                _ = try await sut.reloadCurrentOrder()
            }
        }

        // Then
        guard case let .loaded(_, order, _) = sut.orderState else {
            Issue.record("Expected the replacement order to remain loaded")
            return
        }
        #expect(order.orderID == replacement.orderID)
        mockOrderService.onLoadOrderCalled = nil
        #expect(try await sut.reloadCurrentOrder().orderID == replacement.orderID)
    }

    @Test(arguments: [false, true])
    func test_order_response_when_replacement_sync_is_pending_then_rejects_response(promote: Bool) async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        mockOrderService.orderToReturn = Order.fake().copy(orderID: 1)
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})
        let originalGeneration = try #require(sut.orderState.generation)
        var responseContinuation: CheckedContinuation<Void, Never>?
        var responseTask: Task<Order, Error>?
        await withCheckedContinuation { started in
            let delayResponse: @MainActor @Sendable () async -> Void = {
                await withCheckedContinuation { continuation in
                    responseContinuation = continuation
                    started.resume()
                }
            }
            mockOrderService.onLoadOrderCalled = delayResponse
            mockOrderService.onPromoteOrderCalled = delayResponse
            responseTask = Task {
                if promote {
                    return try await sut.promoteCurrentOrderToPending()
                }
                return try await sut.reloadCurrentOrder()
            }
        }
        let pendingResponse = try #require(responseTask)
        let replacement = Order.fake().copy(orderID: 2)
        mockOrderService.orderToReturn = replacement
        mockOrderService.onSyncOrderCalled = {
            // The original order ID is still cached until this sync finishes.
            #expect(sut.orderState.isSyncing)
            #expect(sut.orderState.order?.orderID == 1)
            #expect(sut.orderState.generation != originalGeneration)
            responseContinuation?.resume()
            await #expect(throws: CancellationError.self) {
                try await pendingResponse.value
            }
        }

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem(), makeItem()]), retryHandler: {})

        // Then
        guard case let .loaded(_, order, _) = sut.orderState else {
            Issue.record("Expected the replacement order to be loaded")
            return
        }
        #expect(order.orderID == replacement.orderID)
    }

    @Test(arguments: [false, true])
    func test_order_response_when_current_then_updates_loaded_state_preserving_generation(promote: Bool) async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let original = Order.fake().copy(orderID: 1)
        mockOrderService.orderToReturn = original
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})
        let generation = try #require(sut.orderState.generation)
        let updated = original.copy(status: .pending, paymentURL: URL(string: "https://example.com/pay/1"))
        mockOrderService.orderToReturn = updated
        mockOrderService.promoteOrderToPendingOverride = updated

        // When
        let response = if promote {
            try await sut.promoteCurrentOrderToPending()
        } else {
            try await sut.reloadCurrentOrder()
        }

        // Then
        #expect(response == updated)
        #expect(sut.orderState.order == updated)
        #expect(sut.orderState.generation == generation)
        let provider = POSCartPaymentOrderProvider(orderController: sut)
        #expect(try await provider.provideOrder().order == updated)
    }

    @Test func syncOrder_without_items_doesnt_call_orderService() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        // When
        await sut.syncOrder(for: Cart(), retryHandler: {})

        // Then
        #expect(mockOrderService.syncOrderWasCalled == false)
    }

    @Test func syncOrder_with_cart_matching_order_doesnt_call_orderService() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let orderItem = OrderItem.fake().copy(quantity: 1)
        let fakeOrder = Order.fake().copy(items: [orderItem])
        let cartItem = makeItem(orderItemsToMatch: [orderItem])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [cartItem]), retryHandler: {})

        mockOrderService.syncOrderWasCalled = false

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [cartItem]), retryHandler: {})

        // Then
        #expect(mockOrderService.syncOrderWasCalled == false)
    }

    @Test func syncOrder_when_cart_changes_while_syncing_then_loads_order_for_latest_cart() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let staleOrder = Order.fake().copy(orderID: 1)
        let latestOrder = Order.fake().copy(orderID: 2)
        var latestSyncResult: Result<SyncOrderState, Error>?
        mockOrderService.onSyncOrderCalled = { [weak sut, mockOrderService] in
            mockOrderService.onSyncOrderCalled = nil
            mockOrderService.orderToReturn = latestOrder
            latestSyncResult = await sut?.syncOrder(for: Cart(purchasableItems: [makeItem(quantity: 2)]), retryHandler: {})
            mockOrderService.orderToReturn = staleOrder
        }

        // When
        let staleSyncResult = await sut.syncOrder(for: Cart(purchasableItems: [makeItem(quantity: 1)]), retryHandler: {})

        // Then
        #expect(mockOrderService.syncOrderCallCount == 2)
        #expect(throws: CancellationError.self) { try staleSyncResult.get() }
        #expect(try latestSyncResult?.get() == .newOrder)
        #expect(sut.orderState.order?.orderID == latestOrder.orderID)
    }

    @Test func syncOrder_when_cart_returns_to_synced_order_while_syncing_then_restores_synced_order() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let orderItem = OrderItem.fake().copy(quantity: 1)
        let syncedOrder = Order.fake().copy(orderID: 1, items: [orderItem])
        let syncedCart = Cart(purchasableItems: [makeItem(orderItemsToMatch: [orderItem])])
        mockOrderService.orderToReturn = syncedOrder
        await sut.syncOrder(for: syncedCart, retryHandler: {})

        var restoredSyncResult: Result<SyncOrderState, Error>?
        mockOrderService.onSyncOrderCalled = { [weak sut, mockOrderService] in
            mockOrderService.onSyncOrderCalled = nil
            restoredSyncResult = await sut?.syncOrder(for: syncedCart, retryHandler: {})
            mockOrderService.orderToReturn = Order.fake().copy(orderID: 2)
        }

        // When
        let editedSyncResult = await sut.syncOrder(for: Cart(purchasableItems: [makeItem(quantity: 3)]), retryHandler: {})

        // Then
        #expect(mockOrderService.syncOrderCallCount == 2)
        #expect(throws: CancellationError.self) { try editedSyncResult.get() }
        #expect(try restoredSyncResult?.get() == .orderNotChanged)
        #expect(sut.orderState.order?.orderID == syncedOrder.orderID)
    }

    @Test func syncOrder_when_same_cart_is_synced_while_syncing_then_joins_order_creation() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let createdOrder = Order.fake().copy(orderID: 1)
        let cart = Cart(purchasableItems: [makeItem(quantity: 1)])
        mockOrderService.orderToReturn = createdOrder
        var repeatedSync: Task<Result<SyncOrderState, Error>, Never>?
        mockOrderService.onSyncOrderCalled = { [mockOrderService] in
            mockOrderService.onSyncOrderCalled = nil
            repeatedSync = Task { await sut.syncOrder(for: cart, retryHandler: {}) }
            await Task.yield()
        }

        // When
        let firstSyncResult = await sut.syncOrder(for: cart, retryHandler: {})
        let repeatedSyncResult = await repeatedSync?.value

        // Then
        #expect(mockOrderService.syncOrderCallCount == 1)
        #expect(try firstSyncResult.get() == .newOrder)
        #expect(try repeatedSyncResult?.get() == .newOrder)
        #expect(sut.orderState.order?.orderID == createdOrder.orderID)
    }

    @Test func syncOrder_when_same_cart_is_synced_after_order_is_cleared_while_syncing_then_creates_new_order() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let newOrder = Order.fake().copy(orderID: 2)
        let cart = Cart(purchasableItems: [makeItem(quantity: 1)])
        mockOrderService.orderToReturn = Order.fake().copy(orderID: 1)
        var syncAfterClear: Task<Result<SyncOrderState, Error>, Never>?
        mockOrderService.onSyncOrderCalled = { [weak sut, mockOrderService] in
            guard mockOrderService.syncOrderCallCount == 1 else {
                mockOrderService.orderToReturn = newOrder
                return
            }
            sut?.clearOrder()
            syncAfterClear = Task { await sut?.syncOrder(for: cart, retryHandler: {}) ?? .failure(SyncOrderStateError.syncFailure) }
            await Task.yield()
        }

        // When
        let clearedSyncResult = await sut.syncOrder(for: cart, retryHandler: {})
        let syncAfterClearResult = await syncAfterClear?.value

        // Then
        #expect(mockOrderService.syncOrderCallCount == 2)
        #expect(throws: CancellationError.self) { try clearedSyncResult.get() }
        #expect(try syncAfterClearResult?.get() == .newOrder)
        #expect(sut.orderState.order?.orderID == newOrder.orderID)
    }

    @Test func syncOrder_when_order_is_cleared_while_syncing_then_ignores_result_and_tracks_created_order() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: analytics)
        mockOrderService.orderToReturn = Order.fake().copy(orderID: 1)
        mockOrderService.onSyncOrderCalled = { [weak sut] in
            sut?.clearOrder()
        }

        // When
        let result = await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // Then
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(sut.orderState == .idle)
        #expect(analytics.events.map(\.eventName) == [WooAnalyticsStat.orderCreationSuccess.rawValue])
    }

    @Test func syncOrder_when_order_is_cleared_while_failing_sync_then_ignores_result_and_tracks_failure() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: analytics)
        mockOrderService.orderToReturn = nil
        mockOrderService.onSyncOrderCalled = { [weak sut] in
            sut?.clearOrder()
        }

        // When
        let result = await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // Then
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(sut.orderState == .idle)
        #expect(analytics.events.map(\.eventName) == [WooAnalyticsStat.orderCreationFailed.rawValue])
    }

    @Test func syncOrder_when_joined_cart_has_new_rows_then_marks_current_rows_as_discounted() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let discountedOrderItem = OrderItem.fake().copy(itemID: 1, quantity: 1, subtotal: "10.00", total: "8.00")
        mockOrderService.orderToReturn = Order.fake().copy(currency: "USD", items: [discountedOrderItem])
        let readdedRow = makeItem(orderItemsToMatch: [discountedOrderItem])
        var joinedSync: Task<Result<SyncOrderState, Error>, Never>?
        mockOrderService.onSyncOrderCalled = { [mockOrderService] in
            mockOrderService.onSyncOrderCalled = nil
            joinedSync = Task { await sut.syncOrder(for: Cart(purchasableItems: [readdedRow]), retryHandler: {}) }
            await Task.yield()
        }

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem(orderItemsToMatch: [discountedOrderItem])]), retryHandler: {})
        let joinedSyncResult = await joinedSync?.value

        // Then
        #expect(mockOrderService.syncOrderCallCount == 1)
        #expect(try joinedSyncResult?.get() == .newOrder)
        guard case .loaded(let totals, _, _) = sut.orderState else {
            Issue.record("Expected loaded order state, got \(sut.orderState)")
            return
        }
        #expect(totals.discountedCartItemIDs == [readdedRow.id])
    }

    @Test func syncOrder_when_cart_rows_are_replaced_after_sync_then_marks_current_rows_as_discounted() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let discountedOrderItem = OrderItem.fake().copy(itemID: 1, quantity: 1, subtotal: "10.00", total: "8.00")
        mockOrderService.orderToReturn = Order.fake().copy(currency: "USD", items: [discountedOrderItem])
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem(orderItemsToMatch: [discountedOrderItem])]), retryHandler: {})
        let readdedRow = makeItem(orderItemsToMatch: [discountedOrderItem])

        // When
        let result = await sut.syncOrder(for: Cart(purchasableItems: [readdedRow]), retryHandler: {})

        // Then
        #expect(try result.get() == .orderNotChanged)
        #expect(mockOrderService.syncOrderCallCount == 1)
        guard case .loaded(let totals, _, _) = sut.orderState else {
            Issue.record("Expected loaded order state, got \(sut.orderState)")
            return
        }
        #expect(totals.discountedCartItemIDs == [readdedRow.id])
    }

    @Test func syncOrder_with_no_previous_order_calls_orderService() async throws {
        // Given
        let currencySettings = CurrencySettings(currencyCode: .AUD,
                                                currencyPosition: .left,
                                                thousandSeparator: "",
                                                decimalSeparator: ".",
                                                numberOfDecimals: 2)
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(currencySettings: currencySettings),
                                             analytics: MockPOSAnalytics())

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // Then
        #expect(mockOrderService.spySyncOrderCurrency == .AUD)
    }

    @Test func syncOrder_with_changes_from_previous_order_calls_orderService() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let cartItem = makeItem(quantity: 1)
        let orderItem = OrderItem.fake().copy(quantity: 1)
        let fakeOrder = Order.fake().copy(items: [orderItem])
        mockOrderService.orderToReturn = fakeOrder

        let futureOrderItem = OrderItem.fake().copy(quantity: 5)

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [cartItem,
                                                         makeItem(quantity: 5, orderItemsToMatch: [futureOrderItem])]),
                            retryHandler: {})

        // Then
        #expect(mockOrderService.syncOrderWasCalled)
    }

    @Test func syncOrder_with_no_previous_order_sets_orderState_syncing_then_loaded() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let fakeOrder = Order.fake()
        mockOrderService.orderToReturn = fakeOrder
        #expect(sut.orderState == .idle)
        mockOrderService.onSyncOrderCalled = { [weak sut] in
            #expect(sut?.orderState == .syncing())
        }

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // Then
        #expect(mockOrderService.syncOrderCallCount == 1)
        #expect(sut.orderState == .loaded(.init(cartTotal: "$0.00", orderTotal: "", taxTotal: "", orderTotalDecimal: 0.0), fakeOrder))
    }

    @Test func syncOrder_with_order_sync_failure_sets_orderState_syncing_then_error() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        mockOrderService.orderToReturn = nil

        #expect(sut.orderState == .idle)
        mockOrderService.onSyncOrderCalled = { [weak sut] in
            #expect(sut?.orderState == .syncing())
        }

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // Then
        #expect(mockOrderService.syncOrderCallCount == 1)
        #expect(sut.orderState == .error(.other(MockPOSOrderServiceError.noOrderToReturn.localizedDescription), {}))
    }

    @Test func syncOrder_when_order_does_not_match_cart_then_sets_orderDoesNotMatchCart_error() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        mockOrderService.errorToReturn = POSOrderService.POSOrderServiceError.orderDoesNotMatchCart

        #expect(sut.orderState == .idle)
        mockOrderService.onSyncOrderCalled = { [weak sut] in
            #expect(sut?.orderState == .syncing())
        }

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // Then
        #expect(mockOrderService.syncOrderCallCount == 1)
        #expect(sut.orderState == .error(.orderDoesNotMatchCart, {}))
    }

    @Test func sendReceipt_when_there_is_no_order_then_throws_noOrder_error() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let email = "test@example.com"

        // When
        do {
            try await sut.sendReceipt(recipientEmail: email)
        } catch {
            // Then
            #expect(error as? PointOfSaleOrderController.PointOfSaleOrderControllerError == .noOrder)
            #expect(!mockReceiptSender.sendReceiptWasCalled)
        }
    }

    @Test func sendReceipt_with_order_delegates_to_receiptSender() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let order = Order.fake()
        let recipientEmail = "test@fake.com"
        mockOrderService.orderToReturn = order

        // We need an existing order before we can send a receipt:
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: { })

        // When
        try await sut.sendReceipt(recipientEmail: recipientEmail)

        // Then
        #expect(mockReceiptSender.sendReceiptWasCalled)
        #expect(mockReceiptSender.sendReceiptCalledWithOrderID == order.orderID)
        #expect(mockReceiptSender.sendReceiptCalledWithEmail == recipientEmail)
    }

    @Test func collectCashPayment_when_no_order_then_fails_with_noOrder_error() async throws {
        do {
            // Given/When
            let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                                 receiptSender: mockReceiptSender,
                                                 currencySettingsProvider: MockCurrencySettingsProvider(),
                                                 analytics: MockPOSAnalytics())
            try await sut.collectCashPayment(changeDueAmount: nil)
        } catch let error as PointOfSaleOrderController.PointOfSaleOrderControllerError {
            // Then
            #expect(error == .noOrder)
        }
    }

    @Test func collectCashPayment_passes_changeDueAmount_to_order_service() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        let orderItem = OrderItem.fake()
        let fakeOrder = Order.fake().copy(items: [orderItem])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        mockOrderService.resultToReturn = .success(())

        // When
        try await sut.collectCashPayment(changeDueAmount: "$6.0")

        // Then
        #expect(mockOrderService.spyCashPaymentChangeDueAmount == "$6.0")
    }

    @Test func collectCashPayment_returns_the_paid_order_from_order_service() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let fakeOrder = Order.fake().copy(orderID: 42, items: [OrderItem.fake()])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})
        mockOrderService.updatedOrderToReturn = fakeOrder.copy(paymentMethodTitle: "Pay in Person")

        // When
        let paidOrder = try await sut.collectCashPayment(changeDueAmount: nil)

        // Then
        #expect(paidOrder.orderID == 42)
        #expect(paidOrder.paymentMethodTitle == "Pay in Person")
    }

    @Test(arguments: ["0.00", "10.00"])
    func test_completeFreeOrder_when_order_is_synced_then_completes_only_zero_total(total: String) async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        mockOrderService.orderToReturn = Order.fake().copy(orderID: 42, total: total, items: [OrderItem.fake()])
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // When
        let completedOrder = try? await sut.completeFreeOrder()

        // Then
        #expect(completedOrder?.orderID == (total == "0.00" ? 42 : nil))
        #expect(mockOrderService.spyCompleteFreeOrder?.orderID == completedOrder?.orderID)
    }

    @Test(arguments: [("5.00", "0.00"), ("0.00", "10.00")])
    func test_syncOrder_when_local_sum_differs_from_order_total_then_uses_order_total(orderTotal: String, itemTotal: String) async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let item = OrderItem.fake().copy(subtotal: itemTotal, total: itemTotal)
        mockOrderService.orderToReturn = Order.fake().copy(orderID: 42, total: orderTotal, items: [item])

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // Then
        guard case .loaded(let totals, _, _) = sut.orderState else {
            Issue.record("Expected the order to be loaded")
            return
        }
        #expect(totals.orderTotalDecimal == Decimal(string: orderTotal))
    }

    @Test func markOrderAsPaidManually_returns_the_paid_order_from_order_service() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let fakeOrder = Order.fake().copy(orderID: 42, items: [OrderItem.fake()])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})
        mockOrderService.updatedOrderToReturn = fakeOrder.copy(paymentMethodTitle: "Other")

        // When
        let paidOrder = try await sut.markOrderAsPaidManually(note: "Bank transfer")

        // Then
        #expect(paidOrder.paymentMethodTitle == "Other")
    }

    @Test func markOrderAsPaidManually_when_no_order_then_fails_with_noOrder_error() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        // When / Then
        await #expect(performing: {
            try await sut.markOrderAsPaidManually(note: nil)
        }, throws: { error in
            (error as? PointOfSaleOrderController.PointOfSaleOrderControllerError) == .noOrder
        })

        // The order service was never called because the guard short-circuited.
        #expect(mockOrderService.markOrderAsCompletedManuallyWasCalled == false)
    }

    @Test func markOrderAsPaidManually_with_synced_order_calls_orderService() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        let orderItem = OrderItem.fake()
        let fakeOrder = Order.fake().copy(orderID: 42, items: [orderItem])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        mockOrderService.resultToReturn = .success(())

        // When
        try await sut.markOrderAsPaidManually(note: nil)

        // Then
        #expect(mockOrderService.markOrderAsCompletedManuallyWasCalled == true)
        #expect(mockOrderService.spyMarkOrderAsCompletedManuallyOrder?.orderID == 42)
    }

    @Test func markOrderAsPaidManually_with_non_empty_note_calls_addOrderNote_with_trimmed_note() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        let orderItem = OrderItem.fake()
        let fakeOrder = Order.fake().copy(orderID: 99, items: [orderItem])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        mockOrderService.resultToReturn = .success(())

        // When
        try await sut.markOrderAsPaidManually(note: "  Payment received in cash  ")

        // Then
        #expect(mockOrderService.addOrderNoteWasCalled == true)
        #expect(mockOrderService.spyAddOrderNoteOrderID == 99)
        #expect(mockOrderService.spyAddOrderNoteText == "Payment received in cash")
        #expect(mockOrderService.spyAddOrderNoteIsCustomerNote == false)
    }

    @Test func markOrderAsPaidManually_with_whitespace_only_note_does_not_call_addOrderNote() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        let orderItem = OrderItem.fake()
        let fakeOrder = Order.fake().copy(items: [orderItem])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        mockOrderService.resultToReturn = .success(())

        // When
        try await sut.markOrderAsPaidManually(note: "   ")

        // Then
        #expect(mockOrderService.markOrderAsCompletedManuallyWasCalled == true)
        #expect(mockOrderService.addOrderNoteWasCalled == false)
    }

    @Test func markOrderAsPaidManually_when_addOrderNote_fails_still_completes_order() async throws {
        // Given
        struct NoteAttachmentError: Error {}
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        let orderItem = OrderItem.fake()
        let fakeOrder = Order.fake().copy(items: [orderItem])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // markOrderAsCompletedManually succeeds via resultToReturn; addOrderNote fails via its own override.
        mockOrderService.resultToReturn = .success(())
        mockOrderService.addOrderNoteResult = .failure(NoteAttachmentError())

        // When — must NOT throw even though addOrderNote fails
        try await sut.markOrderAsPaidManually(note: "Cash payment")

        // Then — order was marked complete and note attachment was attempted but its error was swallowed
        #expect(mockOrderService.markOrderAsCompletedManuallyWasCalled == true)
        #expect(mockOrderService.addOrderNoteWasCalled == true)
    }

    @Test func markOrderAsPaidManually_when_orderService_throws_then_rethrows() async throws {
        // Given
        struct OrderServiceError: Error {}
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        let orderItem = OrderItem.fake()
        let fakeOrder = Order.fake().copy(items: [orderItem])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        mockOrderService.resultToReturn = .failure(OrderServiceError())

        // When / Then: the error propagates so the model can roll back state.
        // Failure analytics is fired by `POSPaymentModel.confirmMarkAsPaidPayment()`, not here,
        // so the controller has no analytics responsibility on this path.
        await #expect(performing: {
            try await sut.markOrderAsPaidManually(note: nil)
        }, throws: { error in
            error is OrderServiceError
        })
    }

    @Test func confirmScanToPayPayment_with_synced_order_adds_note_and_records_payment_method() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        let orderItem = OrderItem.fake()
        let fakeOrder = Order.fake().copy(orderID: 123, items: [orderItem])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        mockOrderService.resultToReturn = .success(())

        // When
        try await sut.confirmScanToPayPayment()

        // Then
        #expect(mockOrderService.addOrderNoteWasCalled == true)
        #expect(mockOrderService.spyAddOrderNoteOrderID == 123)
        #expect(mockOrderService.spyAddOrderNoteIsCustomerNote == false)
        #expect(mockOrderService.spyAddOrderNoteText == "Paid via Scan to Pay")
        #expect(mockOrderService.recordScanToPayPaymentMethodWasCalled == true)
        #expect(mockOrderService.spyRecordScanToPayPaymentMethodOrder?.orderID == 123)
    }

    @Test func confirmScanToPayPayment_when_payment_method_update_fails_still_succeeds() async throws {
        // Given
        struct PaymentMethodUpdateError: Error {}
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        let orderItem = OrderItem.fake()
        let fakeOrder = Order.fake().copy(orderID: 124, items: [orderItem])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        mockOrderService.resultToReturn = .success(())
        mockOrderService.recordScanToPayPaymentMethodResult = .failure(PaymentMethodUpdateError())

        // When
        try await sut.confirmScanToPayPayment()

        // Then
        #expect(mockOrderService.addOrderNoteWasCalled == true)
        #expect(mockOrderService.recordScanToPayPaymentMethodWasCalled == true)
    }

    @Test func confirmScanToPayPayment_when_the_note_fails_still_records_the_payment_method_and_does_not_throw() async throws {
        // Given
        struct AddOrderNoteError: Error {}
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        mockOrderService.orderToReturn = Order.fake().copy(orderID: 128, items: [OrderItem.fake()])
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        mockOrderService.resultToReturn = .success(())
        mockOrderService.addOrderNoteResult = .failure(AddOrderNoteError())

        // When
        try await sut.confirmScanToPayPayment()

        // Then: the note failure is swallowed, and the payment method title still reaches the service.
        #expect(mockOrderService.addOrderNoteWasCalled == true)
        #expect(mockOrderService.recordScanToPayPaymentMethodWasCalled == true)
        #expect(mockOrderService.spyRecordScanToPayPaymentMethodOrder?.orderID == 128)
    }

    @Test func confirmScanToPayPayment_when_title_is_recorded_then_returns_order_with_recorded_title() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let fakeOrder = Order.fake().copy(orderID: 42, paymentMethodTitle: "", items: [OrderItem.fake()])
        mockOrderService.orderToReturn = fakeOrder
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})
        mockOrderService.updatedOrderToReturn = fakeOrder.copy(paymentMethodTitle: "Scan to Pay")

        // When
        let recordedOrder = try await sut.confirmScanToPayPayment()

        // Then
        #expect(recordedOrder?.paymentMethodTitle == "Scan to Pay")
    }

    @Test func confirmScanToPayPayment_when_a_poll_loaded_a_gateway_title_then_returns_order_with_that_title() async throws {
        // Given: a pending poll refreshed the order after the customer picked a gateway.
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        mockOrderService.orderToReturn = Order.fake().copy(orderID: 125, paymentMethodTitle: "", items: [OrderItem.fake()])
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})
        mockOrderService.orderToReturn = Order.fake().copy(orderID: 125,
                                                           paymentMethodTitle: "Credit card (WooPayments)",
                                                           items: [OrderItem.fake()])
        _ = try await sut.reloadCurrentOrder()

        // When
        let order = try await sut.confirmScanToPayPayment()

        // Then
        #expect(mockOrderService.recordScanToPayPaymentMethodWasCalled == false)
        #expect(order?.paymentMethodTitle == "Credit card (WooPayments)")
    }

    @Test func recordScanToPayPaymentMethod_when_gateway_already_set_a_title_then_returns_order_with_that_title() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        mockOrderService.orderToReturn = Order.fake().copy(orderID: 125,
                                                           paymentMethodTitle: "Credit card (WooPayments)",
                                                           items: [OrderItem.fake()])
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // When
        let order = await sut.recordScanToPayPaymentMethod()

        // Then
        #expect(order?.paymentMethodTitle == "Credit card (WooPayments)")
    }

    @Test func recordScanToPayPaymentMethod_when_gateway_already_set_a_title_then_does_not_overwrite_it() async throws {
        // Given: polling reloaded the order after the gateway settled the payment, so the order
        // already carries the gateway's own payment method title.
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        mockOrderService.orderToReturn = Order.fake().copy(orderID: 125, items: [OrderItem.fake()])
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        mockOrderService.orderToReturn = Order.fake().copy(orderID: 125,
                                                           paymentMethodTitle: "Credit card (WooPayments)",
                                                           items: [OrderItem.fake()])
        _ = try await sut.reloadCurrentOrder()

        // When
        await sut.recordScanToPayPaymentMethod()

        // Then
        #expect(mockOrderService.recordScanToPayPaymentMethodWasCalled == false)
    }

    @Test func recordScanToPayPaymentMethod_when_title_is_the_generic_other_placeholder_then_records_it() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        mockOrderService.orderToReturn = Order.fake().copy(orderID: 126,
                                                           paymentMethodTitle: "Other",
                                                           items: [OrderItem.fake()])
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})
        mockOrderService.resultToReturn = .success(())

        // When
        await sut.recordScanToPayPaymentMethod()

        // Then
        #expect(mockOrderService.recordScanToPayPaymentMethodWasCalled == true)
        #expect(mockOrderService.spyRecordScanToPayPaymentMethodOrder?.orderID == 126)
    }

    @Test func recordScanToPayPaymentMethod_when_title_is_empty_then_records_it() async throws {
        // Given: the manual confirmation path, where no gateway has claimed the order yet.
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        mockOrderService.orderToReturn = Order.fake().copy(orderID: 127,
                                                           paymentMethodTitle: "",
                                                           items: [OrderItem.fake()])
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})
        mockOrderService.resultToReturn = .success(())

        // When
        await sut.recordScanToPayPaymentMethod()

        // Then
        #expect(mockOrderService.recordScanToPayPaymentMethodWasCalled == true)
        #expect(mockOrderService.spyRecordScanToPayPaymentMethodOrder?.orderID == 127)
    }

    @Test func syncOrder_when_successful_returns_newOrder_result() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let fakeOrderItem = OrderItem.fake().copy(quantity: 1)
        let fakeOrder = Order.fake()
        let fakeCartItem = makeItem(orderItemsToMatch: [fakeOrderItem])
        mockOrderService.orderToReturn = fakeOrder

        // When
        let result = await sut.syncOrder(for: Cart(purchasableItems: [fakeCartItem]), retryHandler: { })

        // Then
        if case .success(let state) = result {
            #expect(state == .newOrder)
        } else {
            #expect(Bool(false), "Expected success result with new order")
        }
    }

    @Test func syncOrder_when_updating_existing_order_returns_newOrder_result() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let fakeOrder = Order.fake()
        mockOrderService.orderToReturn = fakeOrder

        // When
        // 1. Initial order
        _ = await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // 2. Sync existing order
        let result = await sut.syncOrder(for: Cart(purchasableItems: [makeItem(), makeItem()]), retryHandler: {})

        // Then
        if case .success(let state) = result {
            #expect(state == .newOrder)
        } else {
            #expect(Bool(false), "Expected success result with new order")
        }
    }

    @Test func syncOrder_when_cart_matching_order_then_returns_orderNotChanged_result() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let orderItem = OrderItem.fake().copy(quantity: 1)
        let fakeOrder = Order.fake().copy(items: [orderItem])
        let cartItem = makeItem(orderItemsToMatch: [orderItem])
        mockOrderService.orderToReturn = fakeOrder

        // When
        // 1. Initial order
        _ = await sut.syncOrder(for: Cart(purchasableItems: [cartItem]), retryHandler: {})

        // 2. Syncing existing order with same cart should not update order
        let result = await sut.syncOrder(for: Cart(purchasableItems: [cartItem]), retryHandler: {})

        // Then
        if case .success(let state) = result {
            #expect(state == .orderNotChanged)
        } else {
            #expect(Bool(false), "Expected success result with no changes to existing order")
        }
    }

    @Test func syncOrder_when_orderService_fails_then_returns_syncOrderState_failure() async throws {
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let cartItem = makeItem(quantity: 1)

        // When
        mockOrderService.orderToReturn = nil
        let result = await sut.syncOrder(for: Cart(purchasableItems: [cartItem]), retryHandler: {})

        // Then
        if case .failure(let error) = result {
            #expect(error as? SyncOrderStateError == .syncFailure)
        } else {
            #expect(Bool(false), "Expected sync failure but got \(result)")
        }
    }

    @Test func syncOrder_with_cart_matching_order_and_coupons_doesnt_call_orderService() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let orderItem = OrderItem.fake().copy(quantity: 1)
        let couponCode = "SAVE10"
        let coupon = OrderCouponLine.fake().copy(code: couponCode)
        let fakeOrder = Order.fake().copy(items: [orderItem], coupons: [coupon])
        let cartItem = makeItem(orderItemsToMatch: [orderItem])
        mockOrderService.orderToReturn = fakeOrder

        // Initial sync to set up the order
        await sut.syncOrder(
            for: Cart(
                purchasableItems: [cartItem],
                coupons: [.init(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: couponCode, summary: "")]
            ),
            retryHandler: {}
        )

        mockOrderService.syncOrderWasCalled = false

        // When - sync with same items and coupons
        await sut.syncOrder(
            for: Cart(
                purchasableItems: [cartItem],
                coupons: [.init(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: couponCode, summary: "")]
            ),
            retryHandler: {}
        )

        // Then
        #expect(mockOrderService.syncOrderWasCalled == false)
    }

    @Test func syncOrder_maps_coupon_line_discounts_into_hasDiscount() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let discountingCoupon = OrderCouponLine.fake().copy(code: "SAVE10", discount: "5.00")
        let zeroDiscountCoupon = OrderCouponLine.fake().copy(code: "ZERO", discount: "0.00")
        mockOrderService.orderToReturn = Order.fake().copy(currency: "USD", coupons: [discountingCoupon, zeroDiscountCoupon])

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

        // Then
        guard case .loaded(let totals, _, _) = sut.orderState else {
            Issue.record("Expected loaded order state, got \(sut.orderState)")
            return
        }
        #expect(totals.couponsTotals.map(\.hasDiscount) == [true, false])
    }

    @Test @MainActor func syncOrder_marks_cart_items_with_discounted_order_lines_in_totals() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let discountedOrderItem = OrderItem.fake().copy(itemID: 1, quantity: 1, subtotal: "10.00", total: "8.00")
        let fullPriceOrderItem = OrderItem.fake().copy(itemID: 2, quantity: 1, subtotal: "5.00", total: "5.00")
        mockOrderService.orderToReturn = Order.fake().copy(currency: "USD", items: [discountedOrderItem, fullPriceOrderItem])
        let discountedCartItem = makeItem(orderItemsToMatch: [discountedOrderItem])
        let fullPriceCartItem = makeItem(orderItemsToMatch: [fullPriceOrderItem])

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [discountedCartItem, fullPriceCartItem]), retryHandler: {})

        // Then
        guard case .loaded(let totals, _, _) = sut.orderState else {
            Issue.record("Expected loaded order state, got \(sut.orderState)")
            return
        }
        #expect(totals.discountedCartItemIDs == [discountedCartItem.id])
    }

    @Test @MainActor func syncOrder_marks_all_cart_rows_of_a_discounted_grouped_order_line() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let discountedOrderItem = OrderItem.fake().copy(itemID: 1, quantity: 2, subtotal: "20.00", total: "16.00")
        mockOrderService.orderToReturn = Order.fake().copy(currency: "USD", items: [discountedOrderItem])
        let firstCartRow = makeItem(orderItemsToMatch: [discountedOrderItem])
        let secondCartRow = makeItem(orderItemsToMatch: [discountedOrderItem])

        // When
        await sut.syncOrder(for: Cart(purchasableItems: [firstCartRow, secondCartRow]), retryHandler: {})

        // Then
        guard case .loaded(let totals, _, _) = sut.orderState else {
            Issue.record("Expected loaded order state, got \(sut.orderState)")
            return
        }
        #expect(totals.discountedCartItemIDs == [firstCartRow.id, secondCartRow.id])
    }

    @Test @MainActor func syncOrder_does_not_mark_cart_items_for_rounding_deltas_or_unparseable_totals() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let roundingDeltaOrderItem = OrderItem.fake().copy(itemID: 1, quantity: 1, subtotal: "10.00", total: "9.999")
        let unparseableOrderItem = OrderItem.fake().copy(itemID: 2, quantity: 1, subtotal: "", total: "5.00")
        mockOrderService.orderToReturn = Order.fake().copy(currency: "USD", items: [roundingDeltaOrderItem, unparseableOrderItem])
        let cart = Cart(purchasableItems: [makeItem(orderItemsToMatch: [roundingDeltaOrderItem]),
                                           makeItem(orderItemsToMatch: [unparseableOrderItem])])

        // When
        await sut.syncOrder(for: cart, retryHandler: {})

        // Then
        guard case .loaded(let totals, _, _) = sut.orderState else {
            Issue.record("Expected loaded order state, got \(sut.orderState)")
            return
        }
        #expect(totals.discountedCartItemIDs.isEmpty)
    }

    @Test func syncOrder_with_matching_items_but_different_coupons_calls_orderService() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let orderItem = OrderItem.fake().copy(quantity: 1)
        let initialCouponCode = "SAVE10"
        let initialCoupon = OrderCouponLine.fake().copy(code: initialCouponCode)
        let fakeOrder = Order.fake().copy(items: [orderItem], coupons: [initialCoupon])
        let cartItem = makeItem(orderItemsToMatch: [orderItem])
        mockOrderService.orderToReturn = fakeOrder

        // Initial sync
        await sut.syncOrder(
            for: Cart(
                purchasableItems: [cartItem],
                coupons: [.init(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: initialCouponCode, summary: "")]
            ),
            retryHandler: {}
        )

        mockOrderService.syncOrderWasCalled = false

        // When - sync with same items but different coupon
        await sut.syncOrder(
            for: Cart(
                purchasableItems: [cartItem],
                coupons: [.init(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 2), code: "DIFFERENT20", summary: "")]
            ),
            retryHandler: {}
        )

        // Then
        #expect(mockOrderService.syncOrderWasCalled == true)
    }

    @Test func syncOrder_with_matching_items_but_removed_coupon_calls_orderService() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let orderItem = OrderItem.fake().copy(quantity: 1)
        let couponCode = "SAVE10"
        let coupon = OrderCouponLine.fake().copy(code: couponCode)
        let fakeOrder = Order.fake().copy(items: [orderItem], coupons: [coupon])
        let cartItem = makeItem(orderItemsToMatch: [orderItem])
        mockOrderService.orderToReturn = fakeOrder

        // Initial sync with coupon
        await sut.syncOrder(
            for: Cart(
                purchasableItems: [cartItem],
                coupons: [.init(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: couponCode, summary: "")]
            ),
            retryHandler: {}
        )

        mockOrderService.syncOrderWasCalled = false

        // When - sync with same items but no coupons
        await sut.syncOrder(for: Cart(purchasableItems: [cartItem], coupons: []), retryHandler: {})

        // Then
        #expect(mockOrderService.syncOrderWasCalled == true)
    }

    @Test func syncOrder_when_orderService_fails_with_couponsError_then_sets_invalidCoupon_error() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let errorMessage = "Invalid coupon code"
        mockOrderService.errorToReturn = DotcomError.unknown(code: "woocommerce_rest_invalid_coupon", message: errorMessage, data: nil)

        #expect(sut.orderState == .idle)
        mockOrderService.onSyncOrderCalled = { [weak sut] in
            #expect(sut?.orderState == .syncing())
        }

        // When
        await sut.syncOrder(
            for: Cart(
                purchasableItems: [makeItem()],
                coupons: [.init(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "INVALID", summary: "")]
            ),
            retryHandler: {}
        )

        // Then
        #expect(mockOrderService.syncOrderCallCount == 1)
        #expect(sut.orderState == .error(.invalidCoupon(errorMessage), {}))
    }

    @Test func syncOrder_when_orderService_fails_with_networkError_containing_couponsError_then_sets_invalidCoupon_error() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let errorMessage = "Coupon INVALID does not exist"
        let errorJSON = """
        {
            "code": "woocommerce_rest_invalid_coupon",
            "message": "\(errorMessage)"
        }
        """
        let errorData = errorJSON.data(using: .utf8)!
        mockOrderService.errorToReturn = NetworkError.unacceptableStatusCode(statusCode: 400, response: errorData)

        #expect(sut.orderState == .idle)
        mockOrderService.onSyncOrderCalled = { [weak sut] in
            #expect(sut?.orderState == .syncing())
        }

        // When
        await sut.syncOrder(
            for: Cart(
                purchasableItems: [makeItem()],
                coupons: [.init(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "INVALID", summary: "")]
            ),
            retryHandler: {}
        )

        // Then
        #expect(mockOrderService.syncOrderCallCount == 1)
        #expect(sut.orderState == .error(.invalidCoupon(errorMessage), {}))
    }

    @Test func syncOrder_when_fails_sets_order_to_nil() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())

        // First create a successful order
        let orderItem = OrderItem.fake().copy(quantity: 1)
        let fakeOrder = Order.fake().copy(items: [orderItem])
        let cartItem = makeItem(orderItemsToMatch: [orderItem])
        mockOrderService.orderToReturn = fakeOrder

        // Initial sync succeeds
        let initialResult = await sut.syncOrder(for: Cart(purchasableItems: [cartItem]), retryHandler: {})
        switch initialResult {
        case .success(.newOrder):
            break
        default:
            #expect(Bool(false), "Expected success with new order, got \(initialResult)")
        }

        // Then simulate a failure
        mockOrderService.errorToReturn = SyncOrderStateError.syncFailure
        let failureResult = await sut.syncOrder(for: Cart(purchasableItems: [cartItem, cartItem]), retryHandler: {})
        switch failureResult {
        case .failure(SyncOrderStateError.syncFailure):
            break
        default:
            #expect(Bool(false), "Expected sync failure, got \(failureResult)")
        }

        // When - try syncing with the same cart again
        mockOrderService.errorToReturn = nil
        mockOrderService.orderToReturn = fakeOrder // Restore mock to return success
        let subsequentResult = await sut.syncOrder(for: Cart(purchasableItems: [cartItem]), retryHandler: {})

        // Then - should be treated as new order since previous order was cleared
        switch subsequentResult {
        case .success(.newOrder):
            break
        default:
            #expect(Bool(false), "Expected new order after failure cleared previous order, got \(subsequentResult)")
        }
    }

    // MARK: - Custom amount taxable intent

    @Test func syncOrder_when_custom_amount_taxable_flag_toggled_then_calls_orderService() async throws {
        // Given - an order whose fee matches the custom amount's name + amount, so
        // `matches(order:)` alone would short-circuit the re-sync.
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let customAmountID = UUID()
        let fee = OrderFeeLine.fake().copy(name: "Tip", total: "5.00")
        let fakeOrder = Order.fake().copy(fees: [fee])
        mockOrderService.orderToReturn = fakeOrder

        // Initial sync with a taxable custom amount.
        await sut.syncOrder(
            for: Cart(customAmounts: [POSCustomAmount(id: customAmountID, name: "Tip", amount: "5.00", isTaxable: true)]),
            retryHandler: {}
        )
        mockOrderService.syncOrderWasCalled = false

        // When - same id, name, and amount, but "Charge taxes" toggled off.
        await sut.syncOrder(
            for: Cart(customAmounts: [POSCustomAmount(id: customAmountID, name: "Tip", amount: "5.00", isTaxable: false)]),
            retryHandler: {}
        )

        // Then - the taxable-intent change forces a re-sync despite name + amount being unchanged.
        #expect(mockOrderService.syncOrderWasCalled == true)
    }

    @Test func syncOrder_when_custom_amount_unchanged_then_doesnt_call_orderService() async throws {
        // Given
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let customAmountID = UUID()
        let fee = OrderFeeLine.fake().copy(name: "Tip", total: "5.00")
        let fakeOrder = Order.fake().copy(fees: [fee])
        mockOrderService.orderToReturn = fakeOrder

        await sut.syncOrder(
            for: Cart(customAmounts: [POSCustomAmount(id: customAmountID, name: "Tip", amount: "5.00", isTaxable: true)]),
            retryHandler: {}
        )
        mockOrderService.syncOrderWasCalled = false

        // When - identical custom amount (same id, name, amount, taxable flag).
        await sut.syncOrder(
            for: Cart(customAmounts: [POSCustomAmount(id: customAmountID, name: "Tip", amount: "5.00", isTaxable: true)]),
            retryHandler: {}
        )

        // Then
        #expect(mockOrderService.syncOrderWasCalled == false)
    }

    @Test func syncOrder_when_server_tax_status_differs_from_unchanged_cart_intent_then_doesnt_resync() async throws {
        // Given - the cart intends a taxable amount but the server returns a non-taxable fee
        // (e.g. a tax-exempt customer or a store-level tax-class override).
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let customAmountID = UUID()
        let fee = OrderFeeLine.fake().copy(name: "Tip", taxStatus: OrderFeeTaxStatus.none, total: "5.00")
        let fakeOrder = Order.fake().copy(fees: [fee])
        mockOrderService.orderToReturn = fakeOrder

        await sut.syncOrder(
            for: Cart(customAmounts: [POSCustomAmount(id: customAmountID, name: "Tip", amount: "5.00", isTaxable: true)]),
            retryHandler: {}
        )
        mockOrderService.syncOrderWasCalled = false

        // When - the cart's intent is unchanged; only the server's returned tax status differs.
        await sut.syncOrder(
            for: Cart(customAmounts: [POSCustomAmount(id: customAmountID, name: "Tip", amount: "5.00", isTaxable: true)]),
            retryHandler: {}
        )

        // Then - comparing against cart intent (not the server's decision) avoids a resync loop.
        #expect(mockOrderService.syncOrderWasCalled == false)
    }

    @Test func syncOrder_when_custom_amount_removed_then_calls_orderService() async throws {
        // Given - an order synced with a single custom amount.
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let customAmountID = UUID()
        let fee = OrderFeeLine.fake().copy(name: "Tip", total: "5.00")
        let fakeOrder = Order.fake().copy(fees: [fee])
        mockOrderService.orderToReturn = fakeOrder

        await sut.syncOrder(
            for: Cart(customAmounts: [POSCustomAmount(id: customAmountID, name: "Tip", amount: "5.00", isTaxable: true)]),
            retryHandler: {}
        )
        mockOrderService.syncOrderWasCalled = false

        // When - the custom amount is removed entirely.
        await sut.syncOrder(for: Cart(customAmounts: []), retryHandler: {})

        // Then - the cart no longer matches the order's fee, so a re-sync is required.
        #expect(mockOrderService.syncOrderWasCalled == true)
    }

    @Test func syncOrder_after_clearOrder_with_same_custom_amount_then_calls_orderService() async throws {
        // Given - an order synced with a custom amount, then cleared (e.g. order completed).
        let sut = PointOfSaleOrderController(orderService: mockOrderService,
                                             receiptSender: mockReceiptSender,
                                             currencySettingsProvider: MockCurrencySettingsProvider(),
                                             analytics: MockPOSAnalytics())
        let customAmountID = UUID()
        let fee = OrderFeeLine.fake().copy(name: "Tip", total: "5.00")
        let fakeOrder = Order.fake().copy(fees: [fee])
        mockOrderService.orderToReturn = fakeOrder

        await sut.syncOrder(
            for: Cart(customAmounts: [POSCustomAmount(id: customAmountID, name: "Tip", amount: "5.00", isTaxable: true)]),
            retryHandler: {}
        )
        sut.clearOrder()
        mockOrderService.syncOrderWasCalled = false

        // When - a fresh cart with the same custom amount is synced after clearing.
        await sut.syncOrder(
            for: Cart(customAmounts: [POSCustomAmount(id: customAmountID, name: "Tip", amount: "5.00", isTaxable: true)]),
            retryHandler: {}
        )

        // Then - clearOrder reset the snapshot, so this is treated as a brand new order.
        #expect(mockOrderService.syncOrderWasCalled == true)
    }

    @MainActor
    struct AnalyticsTests {
        private let analytics = MockPOSAnalytics()
        private let orderService = MockPOSOrderService()
        private let receiptSender = MockReceiptService()
        private let mockReceiptSender = MockPOSReceiptSender()

        @Test func syncOrder_when_create_order_then_tracks_order_creation_success_event() async throws {
            // Given
            let sut = PointOfSaleOrderController(orderService: orderService,
                                                 receiptSender: mockReceiptSender,
                                                 currencySettingsProvider: MockCurrencySettingsProvider(),
                                                 analytics: analytics)
            let fakeOrderItem = OrderItem.fake().copy(quantity: 1)
            let fakeOrder = Order.fake()
            let fakeCartItem = makeItem(orderItemsToMatch: [fakeOrderItem])
            orderService.orderToReturn = fakeOrder

            // When
            await sut.syncOrder(for: Cart(purchasableItems: [fakeCartItem]), retryHandler: { })

            // Then
            #expect(analytics.events.contains(where: { $0.eventName == "order_creation_success" }))
        }

        @Test func syncOrder_when_create_order_fails_with_order_service_error_then_tracks_order_creation_failure_event() async throws {
            // Given
            let sut = PointOfSaleOrderController(orderService: orderService,
                                                 receiptSender: mockReceiptSender,
                                                 currencySettingsProvider: MockCurrencySettingsProvider(),
                                                 analytics: analytics)
            orderService.orderToReturn = nil

            // When
            await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

            // Then
            #expect(analytics.events.contains(where: { $0.eventName == "order_creation_failed" }))
        }

        @MainActor
        @Test func collectCashPayment_when_failure_tracks_correct_event() async throws {
            // Given
            let sut = PointOfSaleOrderController(orderService: orderService,
                                                 receiptSender: mockReceiptSender,
                                                 currencySettingsProvider: MockCurrencySettingsProvider(),
                                                 analytics: analytics)

            // In order to test the order controller failure we need to succeed first in creating a successful order:
            let orderItem = OrderItem.fake()
            let fakeOrder = Order.fake().copy(items: [orderItem])
            orderService.orderToReturn = fakeOrder
            await sut.syncOrder(for: Cart(purchasableItems: [makeItem()]), retryHandler: {})

            orderService.resultToReturn = .failure(NSError(domain: "test", code: 0, userInfo: nil))

            // When
            await #expect(performing: {
                try await sut.collectCashPayment(changeDueAmount: nil)
            }, throws: { _ in
                return true
            })

            // Then
            #expect(analytics.events.contains(where: { $0.eventName == "cash_payment_failed" }))
        }
    }
}

private func makeItem(name: String = "",
                      formattedPrice: String = "",
                      quantity: Int = 1,
                      orderItemsToMatch: [OrderItem] = []) -> Cart.PurchasableItem {
    return .init(id: UUID(),
                 item: MockPOSOrderableItem(name: name,
                                            formattedPrice: formattedPrice,
                                            orderItemsToMatch: orderItemsToMatch),
                 title: name,
                 subtitle: nil,
                 quantity: quantity)
}

// MARK: - Mock Currency Settings Provider

final class MockCurrencySettingsProvider: POSCurrencySettingsProviding {
    let currencySettings: CurrencySettings

    init(currencySettings: CurrencySettings = CurrencySettings(currencyCode: .USD,
                                                                 currencyPosition: .left,
                                                                 thousandSeparator: ",",
                                                                 decimalSeparator: ".",
                                                                 numberOfDecimals: 2)) {
        self.currencySettings = currencySettings
    }
}
