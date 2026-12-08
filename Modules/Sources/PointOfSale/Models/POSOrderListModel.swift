import Combine
import Foundation
import Observation
import CocoaLumberjackSwift
import struct Yosemite.POSOrder
import enum Yosemite.CardReaderServiceError

@MainActor
@Observable final class POSOrderListModel {
    let ordersController: POSSearchingOrderListControllerProtocol
    let receiptSender: POSReceiptSending
    let refundSubmissionModel: POSRefundSubmissionModel
    private let orderSelectionHandler: POSOrderSelectionHandling
    private let refundController: POSRefundControllerProtocol
    private struct RefundAttempt {
        let order: POSOrder
        let isCardPresent: Bool
        var wasInterrupted = false
        var isSubmitting = true
    }

    private var activeRefund: RefundAttempt?
    private var orderToRestoreAfterLock: POSOrder?
    private var unconfirmedRefundOrderIDs: Set<Int64> = []
    @ObservationIgnored private let cardPresentRefundFinished: PassthroughSubject<Void, Never>
    let cardPresentRefundCompletions: AnyPublisher<Void, Never>

    var isCardPresentRefundInProgress: Bool {
        guard activeRefund?.isCardPresent == true, activeRefund?.isSubmitting == true else { return false }
        switch refundSubmissionModel.state {
        case .idle, .submittingCardPresent, .preparingReader, .waitingForCard, .processingReader, .displayingReaderMessage,
                .cardPresentEvent(.preparingForPayment), .cardPresentEvent(.tapSwipeOrInsertCard), .cardPresentEvent(.cardInserted),
                .cardPresentEvent(.processing), .cardPresentEvent(.displayReaderMessage):
            return true
        default:
            return false
        }
    }

    var isAwaitingCardPresentRefundErrorDismissal: Bool {
        guard activeRefund?.isCardPresent == true else { return false }
        switch refundSubmissionModel.state {
        case .retryableError, .nonRetryableError,
                .cardPresentEvent(.paymentError), .cardPresentEvent(.paymentCaptureError), .cardPresentEvent(.paymentIntentCreationError),
                .cardPresentEvent(.scanningFailed), .cardPresentEvent(.connectingFailedNonRetryable):
            return true
        default:
            return false
        }
    }

    init(ordersController: POSSearchingOrderListControllerProtocol & POSOrderSelectionHandling,
         refundController: POSRefundControllerProtocol,
         receiptSender: POSReceiptSending,
         refundSubmissionModel: POSRefundSubmissionModel) {
        self.ordersController = ordersController
        self.orderSelectionHandler = ordersController
        self.refundController = refundController
        self.receiptSender = receiptSender
        self.refundSubmissionModel = refundSubmissionModel
        let cardPresentRefundFinished = PassthroughSubject<Void, Never>()
        self.cardPresentRefundFinished = cardPresentRefundFinished
        self.cardPresentRefundCompletions = cardPresentRefundFinished.eraseToAnyPublisher()
    }

    func sendReceipt(order: POSOrder, email: String) async throws {
        try await receiptSender.sendReceipt(orderID: order.id, recipientEmail: email)
        try await ordersController.updateOrder(orderID: order.id)
    }

    func selectOrder(_ order: POSOrder?) {
        orderSelectionHandler.selectOrder(order)
        refundController.reset()
    }

    // MARK: - Refund Flow

    var refundSelectableItems: [POSRefundSelectableItem] {
        refundController.selectableItems
    }

    var hasLoadedRefundableItems: Bool {
        refundController.hasLoadedSelectableItems
    }

    var hasModifiedRefundSelection: Bool {
        refundController.hasModifiedSelection
    }

    var refundReviewPreparationState: POSRefundReviewPreparationState {
        refundController.reviewPreparationState
    }

    var requiresCardPresentRefund: Bool {
        refundController.requiresCardPresentRefund
    }

    func preloadRefund() async {
        guard let order = ordersController.selectedOrder else {
            return
        }
        await refundController.preloadRefund(for: order)
    }

    func startRefundFlow() async -> StartRefundFlowResult {
        guard let order = ordersController.selectedOrder, canStartRefund(for: order.id) else {
            return .failed
        }
        return await refundController.startRefundFlow(for: order)
    }

    func refreshRefundableItems() async -> StartRefundFlowResult {
        await refundController.refreshRefundableItems()
    }

    func toggleRefundItemSelection(at index: Int) {
        refundController.toggleItemSelection(at: index)
    }

    func toggleAllRefundItemsSelection() {
        refundController.toggleAllItemsSelection()
    }

    func clearRefundSelection() {
        refundController.clearSelection()
    }

    func prepareRefundReview() async -> POSRefundReviewPreparationResult {
        await refundController.prepareReview()
    }

    func processRefund(reason: String?, isAccessScopeCurrent: () -> Bool = { true }) async throws {
        guard activeRefund == nil else { throw POSRefundProcessingError.refundAlreadyInProgress }
        guard let order = ordersController.selectedOrder else { throw POSRefundProcessingError.missingSelectedOrder }
        guard !requiresRefundReview(for: order.id) else { throw POSRefundSubmissionError.outcomeUnconfirmed }
        activeRefund = RefundAttempt(order: order, isCardPresent: refundController.requiresCardPresentRefund)
        // The access scope expires before SwiftUI delivers the lock change.
        func recordExpiredAccessScope() {
            if activeRefund?.wasInterrupted == false, !isAccessScopeCurrent() {
                _ = interruptRefundForLock()
            }
        }
        defer {
            recordExpiredAccessScope()
            activeRefund = nil
        }
        let submission: Result<POSRefundSubmissionResult, Error>
        do {
            submission = .success(try await refundController.processRefund(reason: reason))
        } catch {
            submission = .failure(error)
        }
        recordExpiredAccessScope()
        activeRefund?.isSubmitting = false
        if activeRefund?.isCardPresent == true {
            cardPresentRefundFinished.send()
        }
        switch submission {
        case .success(let result):
            await refreshRefundedOrder(orderID: result.refundedOrderID)
        case .failure(let error):
            if let attempt = activeRefund, attempt.wasInterrupted {
                if attempt.isCardPresent, Self.requiresReview(error) {
                    unconfirmedRefundOrderIDs.insert(attempt.order.id)
                }
                await refreshRefundedOrder(orderID: attempt.order.id)
            }
            throw error
        }
    }

    func interruptRefundForLock() -> Bool {
        guard var attempt = activeRefund else { return false }
        orderToRestoreAfterLock = attempt.order
        guard !attempt.wasInterrupted else { return false }
        attempt.wasInterrupted = true
        activeRefund = attempt
        return attempt.isCardPresent
    }

    func takeRefundOrderAfterUnlock() -> POSOrder? {
        defer { orderToRestoreAfterLock = nil }
        return orderToRestoreAfterLock
    }

    func canStartRefund(for orderID: Int64) -> Bool {
        activeRefund == nil && !requiresRefundReview(for: orderID)
    }

    func requiresRefundReview(for orderID: Int64) -> Bool {
        unconfirmedRefundOrderIDs.contains(orderID)
    }

    func restoreRefundOrder(_ order: POSOrder) async {
        selectOrder(ordersController.ordersViewState.orders.first { $0.id == order.id } ?? order)
        if activeRefund?.order.id != order.id {
            await refreshRefundedOrder(orderID: order.id)
        }
    }

    private func refreshRefundedOrder(orderID: Int64) async {
        do {
            try await ordersController.updateOrder(orderID: orderID)
        } catch {
            DDLogError("⛔️ Failed to refresh order \(orderID) after refund: \(error)")
        }
        await ordersController.loadOrderRefunds()
    }

    private static func requiresReview(_ error: Error) -> Bool {
        if error as? POSRefundSubmissionError == .canceledByUser { return false }
        if case .refundPayment(.commandCancelled, _) = error as? CardReaderServiceError { return false }
        if case .refundPayment(.featureNotAvailableWithConnectedReader, _) = error as? CardReaderServiceError { return false }
        return true
    }
}
