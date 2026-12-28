import Combine
import Foundation
@testable import PointOfSale
@testable import Yosemite
import enum WooFoundation.CurrencyCode

/// A store that answers a request only when the test tells it to.
@MainActor
final class MockCheckoutStore: POSOrderServiceProtocol {
    enum RequestKind: String {
        case createOrder = "the new order"
        case completeCash = "the cash payment"
        case completeManually = "Mark as paid"
        case makePayable = "the Scan to Pay code"
        case updateScanToPay = "the Scan to Pay title"
    }

    struct Request {
        let kind: RequestKind
        fileprivate let continuation: CheckedContinuation<Bool, Never>
    }

    private(set) var requests: [Request] = []
    private(set) var orders: [Int64: [Int64: Decimal]] = [:]
    private(set) var answeredCreations = 0
    var payments: [Int64] = []

    func answer(_ kind: RequestKind, succeeds: Bool) {
        guard let index = requests.firstIndex(where: { $0.kind == kind }) else { return }
        requests.remove(at: index).continuation.resume(returning: succeeds)
    }

    func close() {
        let waiting = requests
        requests = []
        waiting.forEach { $0.continuation.resume(returning: false) }
    }

    private func waitForAnswer(to kind: RequestKind) async throws {
        let succeeds = await withCheckedContinuation { continuation in
            requests.append(Request(kind: kind, continuation: continuation))
        }
        if !succeeds {
            throw CheckoutError.failedByTest
        }
    }

    func syncOrder(cart: POSCart, currency: CurrencyCode) async throws -> Order {
        defer { answeredCreations += 1 }
        try await waitForAnswer(to: .createOrder)
        let orderID = Int64(orders.count + 1)
        orders[orderID] = Dictionary(cart.items.map { ($0.item.id.itemID, $0.quantity) }, uniquingKeysWith: +)
        // The store gives a discount on each line.
        let items = cart.items.map {
            OrderItem.fake().copy(itemID: $0.item.id.itemID, productID: $0.item.id.itemID, quantity: $0.quantity, subtotal: "10.00", total: "9.00")
        }
        return Order.fake().copy(orderID: orderID, status: .autoDraft, currency: "USD", total: "\(9 * items.count).00", items: items)
    }

    func markOrderAsCompletedWithCashPayment(order: Order, changeDueAmount: String?) async throws -> Order {
        try await waitForAnswer(to: .completeCash)
        payments.append(order.orderID)
        return order.copy(status: .completed)
    }

    func markOrderAsCompletedManually(order: Order) async throws -> Order {
        try await waitForAnswer(to: .completeManually)
        payments.append(order.orderID)
        return order.copy(status: .completed)
    }

    func promoteOrderToPending(order: Order) async throws -> Order {
        guard order.status == .autoDraft else { return order }
        try await waitForAnswer(to: .makePayable)
        return order.copy(status: .pending, paymentURL: URL(string: "https://example.com/pay"))
    }

    func recordScanToPayPaymentMethod(order: Order) async throws -> Order {
        try await waitForAnswer(to: .updateScanToPay)
        return order
    }

    func addOrderNote(orderID: Int64, isCustomerNote: Bool, note: String) async throws {}
    func updatePOSOrder(orderID: Int64, recipientEmail: String) async throws {}
    func deleteOrder(orderID: Int64) async throws {}
    func trashOrder(orderID: Int64) async throws {}
    func loadParkedCarts() async throws -> [POSParkedCart] { [] }
    func loadParkedCart(orderID: Int64) async throws -> POSParkedCart? { nil }

    func loadOrder(orderID: Int64) async throws -> Order {
        throw CheckoutError.notNeeded
    }

    func parkCart(_ cart: POSCart, currency: CurrencyCode, name: String?, parkedAt: Date, snapshot: POSParkedCartSnapshot) async throws -> POSParkedCart {
        throw CheckoutError.notNeeded
    }
}

enum CheckoutError: Error {
    case failedByTest
    case notNeeded
    case noActivePayment
}

/// A Bluetooth card reader that takes the next step only when the test tells it to. It cancels like the real service:
/// - `cancelPayment() async` fails before the reader has the payment and after the bank has it. The payment then goes on.
/// - `cancelPayment()` and a new `collectPayment` end the old payment, unless the bank already has it.
@MainActor
final class MockCheckoutReader: CardPresentPaymentFacade {
    enum Stage {
        case starting, validating, preparing, waitingForCard, cardInserted, charging, failed
    }

    struct Attempt {
        let id: Int
        let order: Order
        let skipFetch: Bool
        var stage: Stage = .starting
        /// The reader still has the card of a failed attempt, so another try does not ask for a card.
        var hasPresentedCard = false
        fileprivate var continuation: CheckedContinuation<CardPresentPaymentResult, Error>?
    }

    private static let reader = CardPresentPaymentCardReader(name: "Reader", batteryLevel: 1)
    private let events = PassthroughSubject<CardPresentPaymentEvent, Never>()
    private let status: CurrentValueSubject<CardPresentPaymentReaderConnectionStatus, Never>
    private var abandoned: [CheckedContinuation<CardPresentPaymentResult, Error>] = []
    private var connection: CheckedContinuation<CardPresentPaymentReaderConnectionResult, Never>?
    private var cancellation: (attemptID: Int, continuations: [CheckedContinuation<Void, Never>])?
    private var attemptCount = 0
    private var isClosed = false

    private(set) var attempt: Attempt?
    /// The bank charged the card for this order, but the app did not get the answer.
    var unconfirmedOrderID: Int64?
    private(set) var collectedWithoutReader = false
    private(set) var overlappingPayments = false
    private let store: MockCheckoutStore

    init(store: MockCheckoutStore, isConnected: Bool) {
        self.store = store
        status = .init(isConnected ? .connected(Self.reader) : .disconnected)
    }

    var isConnected: Bool { status.value.isConnected }
    var isSearching: Bool { connection != nil }
    var hasMultipleCancellationWaiters: Bool { (cancellation?.continuations.count ?? 0) > 1 }
    var isCancelling: Bool { cancellation != nil }
    var hasUnconfirmedCharge: Bool { unconfirmedOrderID != nil && unconfirmedOrderID == attempt?.order.orderID }
    var isAttemptCancelling: Bool { attempt != nil && cancellation?.attemptID == attempt?.id }

    // MARK: Steps that the test decides

    func advance() {
        switch attempt?.stage {
        case .starting:
            let skipsFetch = attempt?.skipFetch == true
            attempt?.stage = skipsFetch ? .preparing : .validating
            events.send(.show(eventDetails: .validatingOrder(cancelPayment: {})))
            if skipsFetch {
                events.send(.show(eventDetails: .preparingForPayment(cancelPayment: {})))
            }
        case .validating where hasUnconfirmedCharge:
            // The check finds that the order is already paid.
            endAttempt()
            unconfirmedOrderID = nil
            events.send(.show(eventDetails: .paymentSuccess(done: {})))
        case .validating where !isConnected, .preparing where !isConnected:
            decline()
        case .validating where attempt?.hasPresentedCard == true:
            attempt?.stage = .charging
            events.send(.show(eventDetails: .preparingForPayment(cancelPayment: {})))
        case .validating, .preparing:
            if attempt?.stage == .validating {
                events.send(.show(eventDetails: .preparingForPayment(cancelPayment: {})))
            }
            attempt?.stage = .waitingForCard
            events.send(.show(eventDetails: .tapSwipeOrInsertCard(inputMethods: [.tap, .insert], cancelPayment: {})))
        case .waitingForCard:
            attempt?.stage = .cardInserted
            events.send(.show(eventDetails: .cardInserted(cancelPayment: {})))
        case .cardInserted:
            attempt?.stage = .charging
            events.send(.show(eventDetails: .processing))
        case .charging, .failed, nil:
            break
        }
    }

    func approve() {
        guard let approved = attempt else { return }
        attempt = nil
        store.payments.append(approved.order.orderID)
        events.send(.show(eventDetails: .paymentSuccess(done: {})))
        approved.continuation?.resume(returning: .success(CardPresentPaymentTransaction()))
    }

    func decline(keepsPresentedCard: Bool = false) {
        attempt?.hasPresentedCard = keepsPresentedCard
        fail(with: CheckoutError.failedByTest)
    }

    func loseAnswer() {
        guard let charged = attempt?.order else { return }
        store.payments.append(charged.orderID)
        unconfirmedOrderID = charged.orderID
        attempt?.stage = .failed
        events.send(.show(eventDetails: .paymentCaptureError(cancelPayment: {})))
    }

    func failToCreatePayment() {
        attempt?.stage = .failed
        events.send(.show(eventDetails: .paymentIntentCreationError(error: CheckoutError.failedByTest, cancelPayment: {})))
    }

    func cancelOnReader() {
        endAttempt()
        events.send(.show(eventDetails: .cancelledOnReader))
    }

    func failOrderCheck() {
        fail(with: CollectOrderPaymentUseCaseError.couldNotRefreshOrder(CheckoutError.failedByTest))
    }

    private func fail(with error: Error) {
        attempt?.stage = .failed
        events.send(.show(eventDetails: .paymentError(error: error,
                                                      retryApproach: .tryAgain(retryAction: { [weak self] in self?.retry() }),
                                                      cancelPayment: {})))
    }

    func retry() {
        guard attempt?.stage == .failed else { return }
        attempt?.stage = .validating
        events.send(.show(eventDetails: .validatingOrder(cancelPayment: {})))
    }

    func finishSearch(isConnected: Bool) {
        let connection = connection
        self.connection = nil
        if isConnected {
            status.send(.connected(Self.reader))
            events.send(.show(eventDetails: .connectionSuccess(done: { [weak self] in self?.closeConnectionAlert() })))
            connection?.resume(returning: .connected(Self.reader))
        } else {
            status.send(.disconnected)
            events.send(.idle)
            connection?.resume(returning: .canceled)
        }
    }

    func closeConnectionAlert() {
        events.send(.idle)
    }

    func finishCancellation() {
        if let attempt, attempt.id == cancellation?.attemptID {
            endAttempt()
            events.send(.idle)
        }
        cancellation?.continuations.forEach { $0.resume() }
        cancellation = nil
    }

    func loseConnection() {
        status.send(.disconnected)
        if cancellation != nil {
            finishCancellation()
        } else if attempt?.stage == .waitingForCard || attempt?.stage == .cardInserted {
            decline()
        }
    }

    func close() {
        isClosed = true
        endAttempt()
        abandoned.forEach { $0.resume(returning: .cancellation) }
        abandoned = []
        connection?.resume(returning: .canceled)
        connection = nil
        cancellation?.continuations.forEach { $0.resume() }
        cancellation = nil
    }

    /// The real service does not return from `collectPayment` after most cancellations.
    private func endAttempt() {
        if let continuation = attempt?.continuation {
            abandoned.append(continuation)
        }
        attempt = nil
    }

    // MARK: CardPresentPaymentFacade

    var paymentEventPublisher: AnyPublisher<CardPresentPaymentEvent, Never> {
        events.receiveOnMainThread()
    }

    var readerConnectionStatusPublisher: AnyPublisher<CardPresentPaymentReaderConnectionStatus, Never> {
        status.receiveOnMainThread()
    }

    var cardReaderUpdateStatePublisher: AnyPublisher<CardReaderSoftwareUpdateState, Never> {
        Just(.none).eraseToAnyPublisher()
    }

    func connectReader(using connectionMethod: CardReaderConnectionMethod) async throws -> CardPresentPaymentReaderConnectionResult {
        guard !isConnected else { return .connected(Self.reader) }
        guard !isClosed else { return .canceled }
        connection?.resume(returning: .canceled)
        return await withCheckedContinuation { connection = $0 }
    }

    func disconnectReader() async {
        status.send(.disconnecting)
        try? await cancelPayment()
        if attempt?.stage != .charging, attempt?.stage != .failed {
            endAttempt()
        }
        status.send(.disconnected)
    }

    func collectPayment(for order: CardPaymentOrder,
                        using connectionMethod: CardReaderConnectionMethod,
                        channel: PaymentChannel) async throws -> CardPresentPaymentResult {
        if let attempt, attempt.stage != .failed {
            overlappingPayments = true
        }
        abandonAttempt()
        endAttempt()
        guard !isClosed else { return .cancellation }
        guard isConnected else {
            collectedWithoutReader = true
            throw CheckoutError.failedByTest
        }
        return try await withCheckedThrowingContinuation {
            attemptCount += 1
            attempt = Attempt(id: attemptCount, order: order.order, skipFetch: order.canSkipFetch(), continuation: $0)
        }
    }

    func cancelPayment() {
        abandonAttempt()
    }

    private func abandonAttempt() {
        guard let stage = attempt?.stage, stage != .charging else { return }
        endAttempt()
        if stage != .starting {
            events.send(.idle)
        }
    }

    func cancelPayment() async throws {
        guard cancellation == nil else {
            // The reader still works on an earlier cancellation. Both end together.
            await withCheckedContinuation { cancellation?.continuations.append($0) }
            return
        }
        guard let attempt, !isClosed else { throw CheckoutError.noActivePayment }
        switch attempt.stage {
        case .waitingForCard, .cardInserted:
            await withCheckedContinuation { cancellation = (attempt.id, [$0]) }
        case .failed:
            // The error screen stays, and its button can still try the payment again.
            break
        case .preparing:
            // Hardware cancels an attempt immediately while it creates the intent.
            endAttempt()
            events.send(.idle)
        case .starting, .validating, .charging:
            throw CheckoutError.noActivePayment
        }
    }

    func cancelReconnection() async {}
    func updateCardReaderSoftware() async throws {}
}

private extension Publisher where Failure == Never {
    /// Like `receive(on: DispatchQueue.main)` in the real service. The explorer must know the tasks that the subscribers start.
    func receiveOnMainThread() -> AnyPublisher<Output, Never> {
        flatMap { value in
            Future { promise in
                MainThreadWork.add { promise(.success(value)) }
            }
        }.eraseToAnyPublisher()
    }
}
