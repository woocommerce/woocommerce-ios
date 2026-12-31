import Foundation
import Testing
@testable import PointOfSale
import struct Yosemite.Order
import struct Yosemite.OrderItem

@MainActor
final class CheckoutScenarioTestRunner {
    let store = MockPOSOrderService()
    let reader = MockCardPresentPaymentService()
    private let analytics = MockPOSAnalytics()
    let model: PointOfSaleAggregateModel
    let orders: PointOfSaleOrderController
    let product = MockPointOfSaleItemService.makeInitialItems()[0]
    let lock = Lock()
    private var collection: CheckedContinuation<CardPresentPaymentResult, Never>?

    final class Lock {
        var isLocked = false
    }

    init(connected: Bool = true) {
        orders = PointOfSaleOrderController(orderService: store,
                                            receiptSender: MockPOSReceiptSender(),
                                            currencySettingsProvider: MockCurrencySettingsProvider(),
                                            analytics: analytics)
        model = PointOfSaleAggregateModel(
            entryPointController: POSEntryPointController(eligibilityChecker: MockPOSEligibilityChecker()),
            itemsController: MockPointOfSaleItemsController(),
            purchasableItemsSearchController: MockPointOfSalePurchasableItemsSearchController(),
            couponsController: MockPointOfSaleCouponsController(),
            couponsSearchController: MockPointOfSaleCouponsController(),
            cardPresentPaymentService: reader,
            orderController: orders,
            settingsController: MockPOSSettingsController(),
            analytics: analytics,
            collectOrderPaymentAnalyticsTracker: MockPOSCollectOrderPaymentAnalyticsTracker(),
            searchHistoryService: MockPOSSearchHistoryService(),
            popularPurchasableItemsController: MockPointOfSaleItemsController(),
            barcodeScanService: MockPointOfSaleBarcodeScanService(),
            receiptSender: MockPOSReceiptSender(),
            soundPlayer: MockPointOfSaleSoundPlayer(),
            siteID: 123,
            isPOSLocked: { [lock] in lock.isLocked })

        model.addToCart(product)
        store.orderToReturn = order()
        store.promoteOrderToPendingOverride = order().copy(status: .pending, paymentURL: URL(string: "https://example.com/pay"))
        if connected {
            reader.connectedReader = .init(name: "Reader", batteryLevel: 1)
        }
        reader.collectPaymentOverride = { [weak self] in
            guard let self else { return .cancellation }
            #expect(collection == nil, "Only one card payment can run at a time")
            #expect(reader.connectedReader != nil)
            #expect(model.orderStage == .finalizing)
            #expect(reader.spyCollectPaymentOrders.last?.orderID == orders.orderState.order?.orderID)
            return await withCheckedContinuation { continuation in
                self.finishCollection()
                self.collection = continuation
            }
        }
        reader.onCancelPaymentTask = { [weak self] in self?.finishCollection() }
        reader.onCancelPaymentCalled = { @MainActor [weak self] in self?.finishCollection() }
    }

    func order(id: Int64 = 1, quantity: Decimal = 1) -> Order {
        let item = OrderItem.fake().copy(itemID: 1, productID: 1, quantity: quantity, subtotal: "\(quantity * 2).00", total: "\(quantity).00")
        return Order.fake().copy(orderID: id, status: .autoDraft, currency: "USD", total: "\(quantity).00", items: [item])
    }

    var trackedOrders: Int {
        analytics.events.filter { ["order_creation_success", "order_creation_failed"].contains($0.eventName) }.count
    }

    var isCollecting: Bool { collection != nil }

    func checkOut() async throws {
        Task { await model.checkOut() }
        try await waitForCheckout { self.isCollecting }
        reader.paymentEvent = .show(eventDetails: .preparingForPayment(cancelPayment: {}))
        reader.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: [.insert], cancelPayment: {}))
        try #require(model.paymentState.card == .acceptingCard)
    }

    func approveCard() throws {
        try #require(isCollecting)
        try #require(!model.paymentState.isSuccess)
        reader.paymentEvent = .show(eventDetails: .cardInserted(cancelPayment: {}))
        reader.paymentEvent = .show(eventDetails: .processing)
        reader.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))
        finishCollection(.success(CardPresentPaymentTransaction()))
        #expect(model.paymentState.card == .cardPaymentSuccessful)
    }

    func finishCollection(_ result: CardPresentPaymentResult = .cancellation) {
        collection?.resume(returning: result)
        collection = nil
    }

    func close() {
        reader.onCancelPaymentCalled = nil
        model.pointOfSaleClosed()
        finishCollection()
    }
}

/// Hold one service reply until the test has performed the competing action.
@MainActor
final class CheckoutReply {
    private var continuation: CheckedContinuation<Void, Never>?
    var isPending: Bool { continuation != nil }

    func hold() async {
        await withCheckedContinuation { continuation = $0 }
    }

    func send() {
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
func waitForCheckout(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while !condition(), ContinuousClock.now < deadline {
        await Task.yield()
    }
    try #require(condition(), "Checkout did not reach the expected step", sourceLocation: sourceLocation)
}
