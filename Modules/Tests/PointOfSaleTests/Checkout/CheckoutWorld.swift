import Foundation
@testable import PointOfSale

enum CheckoutEvent: Hashable, CustomStringConvertible {
    case addProduct, removeRow, checkOut, goBackToCart, openOrders, startNewOrder, retryOrder
    case startCash, confirmCash, leaveCash
    case startScanToPay, confirmScanToPay, leaveScanToPay
    case startMarkAsPaid, confirmMarkAsPaid, leaveMarkAsPaid
    case connectReader, disconnectReader, retryCard, leaveCardError, closeConnectionAlert, lock, unlock
    case storeAccepts(MockCheckoutStore.RequestKind, Int), storeRejects(MockCheckoutStore.RequestKind, Int = 0)
    case readerConnects, readerSearchEnds, readerConnectionDrops, readerConfirmsCancellation
    case cardStep(MockCheckoutReader.Stage), bankApproves, bankDeclines, bankIsNotReached, presentedCardIsCharged
    case orderCheckFails, chargeAnswerIsLost, paymentIsNotCreated, customerCancelsOnReader

    // A rejection uses the same failure allowance whichever request the store answers first.
    var budget: CheckoutEvent {
        if case .storeRejects(let kind, _) = self { return .storeRejects(kind) }
        return self
    }

    var description: String {
        switch self {
        case .addProduct: "The merchant adds a product"
        case .removeRow: "The merchant removes the first row"
        case .checkOut: "The merchant taps Check out"
        case .goBackToCart: "The merchant goes back to the cart"
        case .openOrders: "The merchant opens Orders from the menu and returns"
        case .startNewOrder: "The merchant taps New order"
        case .retryOrder: "The merchant retries the failed order"
        case .startCash: "The merchant selects cash"
        case .confirmCash: "The merchant confirms the cash payment"
        case .leaveCash: "The merchant leaves the cash screen"
        case .startScanToPay: "The merchant selects Scan to Pay"
        case .confirmScanToPay: "The merchant confirms that the Scan to Pay payment was received"
        case .leaveScanToPay: "The merchant leaves the Scan to Pay screen"
        case .startMarkAsPaid: "The merchant selects Mark as paid"
        case .confirmMarkAsPaid: "The merchant confirms Mark as paid"
        case .leaveMarkAsPaid: "The merchant leaves the Mark as paid screen"
        case .connectReader: "The merchant taps Connect reader"
        case .disconnectReader: "The merchant disconnects the reader"
        case .retryCard: "The merchant taps Try again on the card error"
        case .leaveCardError: "The merchant restarts the card payment from its message"
        case .closeConnectionAlert: "The merchant closes the message that the reader is connected"
        case .lock: "Point of Sale locks"
        case .unlock: "The merchant unlocks Point of Sale"
        case .storeAccepts(let kind, let id): "The store accepts \(kind.rawValue) (request \(id))"
        case .storeRejects(let kind, let id): "The store rejects \(kind.rawValue) (request \(id))"
        case .readerConnects: "The reader connects"
        case .readerSearchEnds: "The reader search ends without a reader"
        case .readerConnectionDrops: "The reader loses its connection"
        case .readerConfirmsCancellation: "The reader confirms the cancellation"
        case .cardStep(.starting): "The app checks the order before the card payment"
        case .cardStep(.validating), .cardStep(.preparing): "The reader is ready for a card"
        case .cardStep(.waitingForCard): "The customer inserts a card"
        case .cardStep: "The bank starts to charge the card"
        case .bankApproves: "The bank approves the card payment"
        case .bankDeclines: "The bank declines the card payment"
        case .bankIsNotReached: "The reader has the card, but the bank cannot be reached"
        case .presentedCardIsCharged: "The bank starts to charge the card that the reader already has"
        case .orderCheckFails: "The app cannot check the order before the new try"
        case .chargeAnswerIsLost: "The bank charges the card, but the app does not get the answer"
        case .paymentIsNotCreated: "The app cannot create the card payment"
        case .customerCancelsOnReader: "The customer cancels the payment on the reader"
        }
    }
}

/// The real cart, order and payment models with a fake store and a fake card reader.
/// The merchant can do only what the views allow, see `merchantEvents`.
@MainActor
final class CheckoutWorld {
    struct Scenario {
        var isReaderConnected = true
        /// How often an event can happen. An event that is not here has no limit.
        var limits: [CheckoutEvent: Int]
        var failures: Set<CheckoutEvent>
        /// How many things can go wrong in one order of events.
        var failureLimit = Int.max
    }

    private final class PaymentScreen {
        var isLoading = false
    }

    private static let product = MockPointOfSaleItemService.makeInitialItems()[0]
    private let scenario: Scenario
    private let store = MockCheckoutStore()
    private let reader: MockCheckoutReader
    private let analytics = MockPOSAnalytics()
    private let orderController: PointOfSaleOrderController
    private let model: PointOfSaleAggregateModel
    private let lockState: LockState

    private var counts: [CheckoutEvent: Int] = [:]
    private var screen = PaymentScreen()
    private var confirmationError: Error?
    /// The first payment and the first order of the sale on screen. A sale starts with an empty cart.
    private var salePaymentIndex = 0
    private var saleFirstOrderID: Int64 = 1
    /// What the merchant did since each kind of work started. It tells work for the current screen from late work.
    private var eventsSinceStart: [String: Set<CheckoutEvent>] = [:]

    init(scenario: Scenario) {
        self.scenario = scenario
        let reader = MockCheckoutReader(store: store, isConnected: scenario.isReaderConnected)
        let lockState = LockState()
        self.reader = reader
        self.lockState = lockState
        orderController = PointOfSaleOrderController(orderService: store,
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
            orderController: orderController,
            settingsController: MockPOSSettingsController(),
            analytics: analytics,
            collectOrderPaymentAnalyticsTracker: MockPOSCollectOrderPaymentAnalyticsTracker(),
            searchHistoryService: MockPOSSearchHistoryService(),
            popularPurchasableItemsController: MockPointOfSaleItemsController(),
            barcodeScanService: MockPointOfSaleBarcodeScanService(),
            receiptSender: MockPOSReceiptSender(),
            soundPlayer: MockPointOfSaleSoundPlayer(),
            siteID: 123,
            isPOSLocked: { lockState.isLocked })
    }

    // MARK: Events

    var possibleEvents: [CheckoutEvent] {
        let canFail = scenario.failureLimit == .max || counts.reduce(0) { $0 + (scenario.failures.contains($1.key) ? $1.value : 0) } < scenario.failureLimit
        return ((lockState.isLocked ? [.unlock] : merchantEvents) + storeEvents + readerEvents).filter {
            let key = $0.budget
            return counts[key, default: 0] < scenario.limits[key] ?? .max && (canFail || !scenario.failures.contains(key)) && !leadsToKnownDefect($0)
        }
    }

    /// Event orders that break a rule in the app today. They are left out so that the test finds new defects. Remove a case together with its fix.
    private func leadsToKnownDefect(_ event: CheckoutEvent) -> Bool {
        switch event {
        case .connectReader:
            // The end of a reader search removes the success screen of a card payment.
            // A payment that still checks its order goes on with the new reader, also when the merchant took cash.
            return payment.card == .cardPaymentSuccessful || reader.attempt?.stage == .validating
        case .readerConfirmsCancellation, .readerConnectionDrops:
            // Leaving another payment method waits for cancellation. A late reply restarts
            // payment in the cart, or starts it twice if the merchant checked out again.
            guard let sinceCancel = eventsSinceStart["cancel"],
                  !sinceCancel.isDisjoint(with: [.leaveCash, .leaveScanToPay, .leaveMarkAsPaid]) else { return false }
            return isBuilding || (reader.hasMultipleCancellationWaiters && sinceCancel.contains(.checkOut))
        case .customerCancelsOnReader:
            // The cart stays locked until the merchant tries the card payment again.
            return reader.attempt?.stage == .cardInserted
        case .openOrders where screen.isLoading:
            // The merchant can check out again while the store still works on the cash payment.
            return true
        case .goBackToCart, .openOrders:
            // A new try charges the card that the reader already has, or finds that the order is paid. The screen shows only that the reader prepares.
            return mayHaveChargedCard && payment.card != .processingPayment && payment.card != .cardInserted
        case .lock:
            // A second lock does not cancel the payment while the reader still cancels for the first lock.
            return reader.isCancelling && counts[.lock, default: 0] > 0
        default:
            return false
        }
    }

    var successfulPayment: PointOfSalePaymentMethod? { payment.isSuccess ? payment.activePaymentMethod : nil }

    private var payment: PointOfSalePaymentState { model.paymentState }
    private var isBuilding: Bool { model.orderStage == .building }

    private var mayHaveChargedCard: Bool {
        reader.attempt?.hasPresentedCard == true || reader.unconfirmedOrderID != nil
    }

    private var showsLostAnswer: Bool {
        if case .paymentCaptureError = model.paymentModel.cardPresentPaymentInlineMessage {
            return true
        }
        return false
    }

    /// The menu and the reader button are hidden on these screens.
    private var hidesFloatingControl: Bool {
        payment.scanToPay.isShowingQRCode || payment.markAsPaid == .confirming || payment.markAsPaid == .processing
    }

    private var checkoutButtons: TotalsViewHelper.BottomControlState {
        guard !isBuilding, !payment.isSuccess, !model.orderState.isError else { return .hidden }
        return TotalsViewHelper().bottomControlState(orderState: model.orderState,
                                                     paymentState: payment,
                                                     cardReaderConnectionStatus: model.cardReaderConnectionStatus,
                                                     tapToPayAvailabilityState: nil,
                                                     hasOtherPaymentMethodsAvailable: true,
                                                     isTapToPayHeroVisible: false,
                                                     isBluetoothReaderSelected: false)
    }

    private var merchantEvents: [CheckoutEvent] {
        var events: [CheckoutEvent] = []
        if isBuilding {
            events.append(.addProduct)
            if model.cart.purchasableItems.isNotEmpty {
                events.append(.removeRow)
            }
            if CartViewHelper().shouldShowCheckout(orderStage: model.orderStage, cart: model.cart) {
                events.append(.checkOut)
            }
        } else if !CartViewHelper().shouldPreventCartEditing(paymentState: payment) {
            events.append(.goBackToCart)
        }
        if payment.card != .processingPayment, !hidesFloatingControl {
            events.append(.openOrders)
        }
        if payment.isSuccess || showsLostAnswer, !isBuilding {
            events.append(.startNewOrder)
        }
        if model.orderState.isError, !isBuilding {
            events.append(.retryOrder)
        }
        if checkoutButtons != .hidden, !model.paymentModel.isCardPaymentStartPending {
            events += [.startCash, .startScanToPay, .startMarkAsPaid]
        }
        if !screen.isLoading, !isBuilding {
            if payment.cash == .collectingCash {
                events += [.confirmCash, .leaveCash]
            }
            if payment.scanToPay.isShowingQRCode {
                events.append(.leaveScanToPay)
                if !model.paymentModel.isPreparingScanToPay {
                    events.append(.confirmScanToPay)
                }
            }
            if payment.markAsPaid == .confirming {
                events += [.confirmMarkAsPaid, .leaveMarkAsPaid]
            }
        }
        if !hidesFloatingControl, !payment.disablesCardReaderConnectionControl {
            switch model.cardReaderConnectionStatus {
            case .disconnected where !reader.isSearching:
                events.append(.connectReader)
            case .connected:
                events.append(.disconnectReader)
            default:
                break
            }
        }
        if !isBuilding {
            switch model.paymentModel.cardPresentPaymentInlineMessage {
            case .paymentError where reader.attempt?.stage == .failed:
                events += [.retryCard, .leaveCardError]
            case .validatingOrderError where reader.attempt?.stage == .failed:
                events.append(.retryCard)
            case .paymentCaptureError, .paymentIntentCreationError, .cancelledOnReader:
                events.append(.leaveCardError)
            default:
                break
            }
        }
        if case .connectionSuccess = model.cardPresentPaymentAlertViewModel {
            events.append(.closeConnectionAlert)
        }
        events.append(.lock)
        return events
    }

    private var storeEvents: [CheckoutEvent] {
        store.requests.flatMap { [.storeAccepts($0.kind, $0.id), .storeRejects($0.kind, $0.id)] }
    }

    private var readerEvents: [CheckoutEvent] {
        var events: [CheckoutEvent] = []
        if reader.isSearching {
            events += [.readerConnects, .readerSearchEnds]
        }
        // After this, a payment that has not reached the reader yet searches for one. The fake reader cannot do that.
        if reader.isConnected, reader.attempt?.stage != .starting {
            events.append(.readerConnectionDrops)
        }
        if reader.isCancelling {
            events.append(.readerConfirmsCancellation)
        }
        if !reader.isAttemptCancelling, let stage = reader.attempt?.stage {
            switch stage {
            case .starting:
                events.append(.cardStep(stage))
            case .validating where reader.attempt?.hasPresentedCard == true || reader.hasUnconfirmedCharge:
                events += [reader.hasUnconfirmedCharge ? .cardStep(stage) : .presentedCardIsCharged, .orderCheckFails]
            case .validating, .preparing:
                events += [.cardStep(stage), .paymentIsNotCreated]
            case .waitingForCard, .cardInserted:
                if reader.isConnected {
                    events += [.cardStep(stage), .customerCancelsOnReader]
                }
            case .charging:
                events += [.bankApproves, .bankDeclines, .bankIsNotReached, .chargeAnswerIsLost]
            case .failed:
                break
            }
        }
        return events
    }

    func perform(_ event: CheckoutEvent, settle: () -> Void) {
        if scenario.limits[event.budget] != nil {
            counts[event.budget, default: 0] += 1
        }
        for work in eventsSinceStart.keys {
            eventsSinceStart[work]?.insert(event)
        }
        start(event)
        settle()

        let work = store.requests.map { "request \($0.id)" } + (reader.isSearching ? ["search"] : []) + (reader.isCancelling ? ["cancel"] : [])
            + (reader.attempt == nil ? [] : ["card"])
        eventsSinceStart = Dictionary(work.map { ($0, eventsSinceStart[$0] ?? []) }, uniquingKeysWith: { first, _ in first })
        if isBuilding, model.cart.isEmpty {
            salePaymentIndex = store.payments.count
            saleFirstOrderID = Int64(store.orders.count + 1)
            reader.unconfirmedOrderID = nil
        }
    }

    private func start(_ event: CheckoutEvent) {
        switch event {
        case .addProduct:
            model.addToCart(Self.product)
        case .removeRow:
            model.remove(cartItem: model.cart.purchasableItems[0])
        case .checkOut:
            Task { await model.checkOut() }
        case .goBackToCart:
            model.addMoreToCart()
        case .openOrders:
            model.leaveCheckout()
        case .startNewOrder:
            model.paymentModel.configuration.successAction.action()
        case .retryOrder:
            if case .error(_, let retry) = model.orderState {
                retry()
            }
        case .startCash:
            screen = PaymentScreen()
            model.startCashPayment()
        case .confirmCash:
            confirm { try await $0.collectCashPayment(changeDueAmount: nil) }
        case .leaveCash:
            Task { await model.cancelCashPayment() }
        case .startScanToPay:
            screen = PaymentScreen()
            Task { await model.startScanToPayPayment() }
        case .confirmScanToPay:
            if let order = orderController.orderState.order {
                store.payments.append(order.orderID)
            }
            confirm { try await $0.completeScanToPayPayment() }
        case .leaveScanToPay:
            Task { await model.cancelScanToPayPayment() }
        case .startMarkAsPaid:
            screen = PaymentScreen()
            model.startMarkAsPaidPayment()
        case .confirmMarkAsPaid:
            confirm { try await $0.confirmMarkAsPaidPayment() }
        case .leaveMarkAsPaid:
            Task { await model.cancelMarkAsPaidPayment() }
        case .connectReader:
            model.connectCardReader()
        case .disconnectReader:
            model.disconnectCardReader()
        case .retryCard:
            reader.retry()
        case .leaveCardError:
            model.cancelThenCollectPayment()
        case .closeConnectionAlert:
            reader.closeConnectionAlert()
        case .lock:
            lockState.isLocked = true
            model.paymentModel.cancelCardPaymentForLock()
        case .unlock:
            lockState.isLocked = false
            Task { await model.paymentModel.restartCardPaymentAfterUnlock() }
        case .storeAccepts(_, let id):
            store.answer(id, succeeds: true)
        case .storeRejects(_, let id):
            store.answer(id, succeeds: false)
        case .readerConnects:
            reader.finishSearch(isConnected: true)
        case .readerSearchEnds:
            reader.finishSearch(isConnected: false)
        case .readerConnectionDrops:
            reader.loseConnection()
        case .readerConfirmsCancellation:
            reader.finishCancellation()
        case .cardStep, .presentedCardIsCharged:
            reader.advance()
        case .bankApproves:
            reader.approve()
        case .bankDeclines:
            reader.decline()
        case .bankIsNotReached:
            reader.decline(keepsPresentedCard: true)
        case .orderCheckFails:
            reader.failOrderCheck()
        case .chargeAnswerIsLost:
            reader.loseAnswer()
        case .paymentIsNotCreated:
            reader.failToCreatePayment()
        case .customerCancelsOnReader:
            reader.cancelOnReader()
        }
    }

    private func confirm(_ pay: @escaping @MainActor (PointOfSaleAggregateModel) async throws -> Void) {
        let screen = screen
        screen.isLoading = true
        Task {
            do {
                try await pay(model)
            } catch is MockCheckoutStore.Rejection {
                // The store rejected the payment. The merchant can retry.
            } catch {
                confirmationError = error
            }
            screen.isLoading = false
        }
    }

    func close() {
        model.pointOfSaleClosed()
        store.close()
        reader.close()
    }

    // MARK: Rules

    static let rulesAboutOutput: Set = [isTracked, showsDiscounts]
    private static let isTracked = "Each order request is tracked"
    private static let showsDiscounts = "Each discounted row shows its discount"

    private var cartContents: [Int64: Decimal] {
        model.cart.purchasableItems.reduce(into: [:]) { contents, row in
            if case .loaded(let item) = row.state {
                contents[item.id.itemID, default: 0] += Decimal(row.quantity)
            }
        }
    }

    func brokenRules() -> [String] {
        var broken: [String] = []
        let order = orderController.orderState.order
        let salePayments = store.payments.dropFirst(salePaymentIndex)
        let hasWork = store.requests.isNotEmpty || reader.isCancelling || reader.isSearching

        if let confirmationError {
            broken.append("Unexpected payment confirmation error: \(confirmationError)")
        }
        if salePayments.count > 1 {
            broken.append("A sale is paid at most once")
        }
        if payment.isSuccess, !salePayments.contains(where: { $0 == order?.orderID }) {
            broken.append("The success screen shows only for an order that was paid")
        }
        if !salePayments.isEmpty, reader.unconfirmedOrderID == nil, !hasWork, !payment.isSuccess || isBuilding {
            broken.append("A received payment shows the success screen")
        }
        if let paid = salePayments.last, store.orders[paid] != cartContents {
            broken.append("The customer pays only for the current cart")
        }
        if let attempt = reader.attempt, attempt.stage != .failed {
            if store.orders[attempt.order.orderID] != cartContents {
                broken.append("The reader asks for a card only for the current cart")
            }
            if isBuilding, attempt.stage != .starting, !reader.isAttemptCancelling {
                broken.append("The reader does not ask for a card while the merchant builds the cart")
            }
            if lockState.isLocked, attempt.stage == .waitingForCard, !reader.isAttemptCancelling {
                broken.append("The reader does not ask for a card while Point of Sale is locked")
            }
        }
        if mayHaveChargedCard, merchantEvents.contains(.goBackToCart), !leadsToKnownDefect(.goBackToCart) {
            broken.append("Back to cart is locked while the bank may still have charged a card")
        }
        if !isBuilding, !lockState.isLocked, !hasWork, reader.attempt == nil, salePayments.isEmpty, !model.orderState.isError,
           payment.cash == .idle, payment.scanToPay == .idle, payment.markAsPaid == .idle, !merchantEvents.contains(.goBackToCart) {
            broken.append("Back to cart is open when no payment runs")
        }
        if isBuilding, model.paymentModel.isPaymentSessionActive {
            broken.append("A late reply does not start a payment after the merchant returns to the cart")
        }
        if reader.overlappingPayments {
            broken.append("Only one card payment runs at a time")
        }
        if reader.collectedWithoutReader {
            broken.append("A card payment starts only on a connected reader")
        }
        let saleOrders = store.orders.filter { $0.key >= saleFirstOrderID }.sorted { $0.key < $1.key }.map(\.value)
        if zip(saleOrders, saleOrders.dropFirst()).contains(where: ==) {
            broken.append("A checkout of an unchanged cart uses the order that it has")
        }
        let trackedCreations = analytics.events.filter { ["order_creation_success", "order_creation_failed"].contains($0.eventName) }.count
        if trackedCreations != store.answeredCreations {
            broken.append(Self.isTracked)
        }
        if !isBuilding, case .loaded(let totals) = model.orderState {
            if let order, store.orders[order.orderID] != cartContents {
                broken.append("The totals belong to the current cart")
            }
            if totals.discountedCartItemIDs != Set(model.cart.purchasableItems.map(\.id)) {
                broken.append(Self.showsDiscounts)
            }
        }
        if !isBuilding, !lockState.isLocked, !hasWork, reader.attempt == nil, waysToFinish.isDisjoint(with: merchantEvents) {
            broken.append("The merchant can always finish the sale")
        }
        return broken
    }

    private var waysToFinish: Set<CheckoutEvent> {
        [.startNewOrder, .retryOrder, .startCash, .confirmCash, .confirmScanToPay, .confirmMarkAsPaid, .retryCard, .leaveCardError]
    }

    // MARK: Fingerprint

    // Keep the remaining event budget and the work that can still answer late.
    // UUIDs and timestamps change each time we replay the same path.
    struct State: Hashable {
        let counts: [CheckoutEvent: Int]
        let pending: [String: Set<CheckoutEvent>]
        let cart: [Int64: Decimal]
        let requests: [MockCheckoutStore.RequestKind]
        let payments: [Int64]
        let orders: [Int64: [Int64: Decimal]]
        let model: String
        let reader: String
    }

    var state: State {
        let order = orderController.orderState.order
        let status = model.paymentModel
        let attempt = reader.attempt
        return State(counts: counts,
                     pending: eventsSinceStart, cart: cartContents, requests: store.requests.map(\.kind), payments: store.payments,
                     orders: store.orders,
                     model: """
                     \(isBuilding) \(payment) \(model.orderState.isSyncing) \(model.orderState.isError)
                     \(order?.orderID ?? 0) \(String(describing: order?.status)) \(salePaymentIndex) \(saleFirstOrderID)
                     \(status.isActive) \(status.isPaymentSessionActive) \(status.isCardPaymentStartPending) \(status.isPreparingScanToPay)
                     \(screen.isLoading) \(lockState.isLocked) \(showsLostAnswer) \(model.cardPresentPaymentAlertViewModel != nil)
                     """,
                     reader: """
                     \(reader.isConnected) \(reader.isSearching) \(reader.isCancelling) \(reader.isAttemptCancelling) \(reader.hasMultipleCancellationWaiters)
                     \(String(describing: attempt?.stage)) \(attempt?.order.orderID ?? 0) \(attempt?.skipFetch == true) \(mayHaveChargedCard)
                     """)
    }
}

@MainActor
private final class LockState {
    var isLocked = false
}
