import Testing
import Foundation
import Yosemite
import YosemiteTestHelpers
import enum NetworkingCore.DotcomError
import enum NetworkingCore.NetworkError
import WooFoundation
@testable import PointOfSale
@testable import WooCommerce

/// Covers the server-calculated wire-in seams of `POSRefundSubmissionAdaptor`: review data built
/// from the server-calculated preview vs the local fallback, the preview-failure error, and routing
/// the submission through the server-computed create only when a preview was obtained.
@MainActor
@Suite(.timeLimit(.minutes(5)))
struct POSRefundSubmissionAdaptorTests {

    private let siteID: Int64 = 123
    private let orderID: Int64 = 560

    @Test(arguments: [false, true])
    func prepareRefund_when_an_older_same_order_request_finishes_then_keeps_the_newer_context(staleFails: Bool) async throws {
        // Given two snapshots of the same order and a first load that ignores cancellation
        let sut = makeSUT(previewResult: nil, serverFlowEligible: false)
        let oldOrder = order().copy(total: "11.00")
        let latestOrder = oldOrder.copy(total: "22.00", items: [oldOrder.items[0].copy(price: NSDecimalNumber(string: "20"),
                                                                                     subtotal: "20.00", total: "20.00", totalTax: "2.00")])
        var pendingLoad: CheckedContinuation<Order, Error>?
        var loads = 0
        var firstTask: Task<POSRefundPreparation, Error>?
        await withCheckedContinuation { (started: CheckedContinuation<Void, Never>) in
            sut.orderService.onLoadOrder = { _ in
                loads += 1
                if loads == 1 {
                    return try await withCheckedThrowingContinuation {
                        pendingLoad = $0
                        started.resume()
                    }
                }
                return latestOrder
            }
            firstTask = Task { try await sut.adaptor.prepareRefund(for: posOrder()) }
        }
        let oldTask = try #require(firstTask)
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        sut.adaptor.stateModel.state = .submitting

        // When the older response finishes after the current snapshot has been prepared
        if staleFails {
            pendingLoad?.resume(throwing: MockPOSOrderServiceError.missingStub)
        } else {
            pendingLoad?.resume(returning: oldOrder)
        }
        await #expect(throws: (any Error).self) { _ = try await oldTask.value }

        // Then it cannot reset the active flow or replace its refund calculation context
        guard case .submitting = sut.adaptor.stateModel.state else {
            Issue.record("A stale preparation must not reset the active refund state")
            return
        }
        let review = try await sut.adaptor.prepareReviewData(for: posOrder(), preparation: preparation,
                                                            selectedItems: preparation.selectableItems, reason: nil)
        #expect(review.formattedItemsSubtotal == "$20.00")
        #expect(review.formattedTax == "$2.00")
        #expect(review.formattedRefundTotal == "$22.00")
    }

    @Test(arguments: [false, true])
    func refund_when_preparation_belongs_to_another_order_then_rejects_before_preview_or_submission(submit: Bool) async throws {
        // Given valid preparation for a different order
        let sut = makeSUT(previewResult: .success(preview()))
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        let otherOrder = posOrder().copy(id: orderID + 1)

        // When / Then neither review nor submission can use that order's context
        await #expect(throws: (any Error).self) {
            if submit {
                try await sut.adaptor.submitRefund(for: otherOrder,
                                                   preparation: preparation,
                                                   selectedItems: preparation.selectableItems,
                                                   reason: nil)
            } else {
                _ = try await sut.adaptor.prepareReviewData(for: otherOrder,
                                                            preparation: preparation,
                                                            selectedItems: preparation.selectableItems,
                                                            reason: nil)
            }
        }
        #expect(sut.service.createRefundLineItems == nil)
        #expect(sut.spy.dispatchedClassicCreate == false)
    }

    @Test func preloadRefund_for_another_order_when_a_preparation_is_loading_then_resets_the_loading_state() async throws {
        // Given a preparation that is still loading
        let sut = makeSUT(previewResult: nil, serverFlowEligible: false)
        let pending = try await startPendingPreparation(in: sut)
        try #require(sut.adaptor.stateModel.state.isLoading)

        // When another order is preloaded, which invalidates that preparation
        await sut.adaptor.preloadRefund(for: posOrder().copy(id: orderID + 1))

        // Then no loading state remains for the invalidated preparation
        #expect(sut.adaptor.stateModel.state.isIdle)

        // When the invalidated preparation finishes
        pending.load.resume(returning: order())
        await #expect(throws: CancellationError.self) { _ = try await pending.task.value }

        // Then the state stays idle
        #expect(sut.adaptor.stateModel.state.isIdle)
    }

    @Test func preloadRefund_for_the_loading_order_then_keeps_its_loading_state() async throws {
        // Given a preparation that is still loading
        let sut = makeSUT(previewResult: nil, serverFlowEligible: false)
        let pending = try await startPendingPreparation(in: sut)

        // When the same order is preloaded
        await sut.adaptor.preloadRefund(for: posOrder())

        // Then the preparation still owns the loading state until it finishes
        #expect(sut.adaptor.stateModel.state.isLoading)
        pending.load.resume(returning: order())
        _ = try await pending.task.value
        #expect(sut.adaptor.stateModel.state.isIdle)
    }

    @Test func submitRefund_when_a_same_order_preparation_is_loading_then_keeps_the_completed_state() async throws {
        // Given a prepared refund and a newer preparation of the same order that is still loading
        let sut = makeSUT(previewResult: nil, serverFlowEligible: false)
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        let pending = try await startPendingPreparation(in: sut)

        // When the prepared refund is submitted, which invalidates the loading preparation
        try await sut.adaptor.submitRefund(for: posOrder(),
                                           preparation: preparation,
                                           selectedItems: preparation.selectableItems,
                                           reason: nil)

        // Then the completed state is kept
        #expect(sut.adaptor.stateModel.state.isCompleted)
        pending.load.resume(returning: order())
        await #expect(throws: CancellationError.self) { _ = try await pending.task.value }
    }

    @Test func prepareRefund_when_order_was_paid_with_gift_card_then_throws_eligibility_failure() async throws {
        // Given
        let giftCard = OrderGiftCard(giftCardID: 1, code: "GIFT-CARD", amount: 10)
        let sut = makeSUT(previewResult: nil, order: order().copy(appliedGiftCards: [giftCard]))

        // When / Then
        await #expect(throws: OrderRefundEligibilityFailure.giftCardUnsupported) {
            _ = try await sut.adaptor.prepareRefund(for: posOrder())
        }
    }

    @Test func prepareReviewData_when_preview_is_server_calculated_then_shows_server_totals_and_submits_via_computed_create() async throws {
        // Given
        let sut = makeSUT(previewResult: .success(preview()))
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())

        // When
        let reviewData = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                                 preparation: preparation,
                                                                 selectedItems: preparation.selectableItems,
                                                                 reason: nil)

        // Then the review shows the server-calculated totals, not the local math
        #expect(reviewData.formattedItemsSubtotal == "$27.00")
        #expect(reviewData.formattedTax == "$2.43")
        #expect(reviewData.formattedRefundTotal == "$29.43")
        // and the flow reported in analytics matches the path actually taken
        #expect(reviewData.calculationFlow == .serverComputed)

        // When submitting
        try await sut.adaptor.submitRefund(for: posOrder(),
                                           preparation: preparation,
                                           selectedItems: preparation.selectableItems,
                                           reason: "Damaged item")

        // Then the server-computed create was dispatched instead of the classic v3 create
        #expect(sut.service.createRefundLineItems?.isEmpty == false)
        #expect(sut.service.createRefundReason == "Damaged item")
        #expect(sut.spy.dispatchedClassicCreate == false)
    }

    @Test func prepareReviewData_when_preview_falls_back_then_shows_local_totals_and_submits_via_classic_create() async throws {
        // Given a store below the minimum WooCommerce version, so the preview use case falls
        // back without probing
        let sut = makeSUT(previewResult: nil, serverFlowEligible: false)
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())

        // When
        let reviewData = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                                 preparation: preparation,
                                                                 selectedItems: preparation.selectableItems,
                                                                 reason: nil)

        // Then the review shows the locally calculated totals (unchanged classic behaviour)
        #expect(reviewData.formattedItemsSubtotal == "$10.00")
        #expect(reviewData.formattedTax == "$1.00")
        #expect(reviewData.formattedRefundTotal == "$11.00")
        // and the flow reported in analytics matches the path actually taken
        #expect(reviewData.calculationFlow == .local)

        // When submitting
        try await sut.adaptor.submitRefund(for: posOrder(),
                                           preparation: preparation,
                                           selectedItems: preparation.selectableItems,
                                           reason: nil)

        // Then the classic v3 create was dispatched and the computed create was not
        #expect(sut.spy.dispatchedClassicCreate == true)
        #expect(sut.service.createRefundLineItems == nil)
    }

    @Test func submitRefund_when_order_was_marked_as_paid_then_submits_computed_create_without_automatic_refund() async throws {
        // Given an order marked as paid manually, whose payment method matches no gateway
        let markedAsPaidOrder = order().copy(paymentMethodID: PaymentGateway.Constants.manualPaymentMethodID)
        let sut = makeSUT(previewResult: .success(preview()), order: markedAsPaidOrder)
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        _ = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: preparation.selectableItems,
                                                    reason: nil)

        // When
        try await sut.adaptor.submitRefund(for: posOrder(),
                                           preparation: preparation,
                                           selectedItems: preparation.selectableItems,
                                           reason: nil)

        // Then the refund is recorded without asking a gateway to refund the payment
        #expect(sut.service.createRefundAutomaticRefund == false)
    }

    @Test func submitRefund_when_order_was_marked_as_paid_then_submits_classic_create_without_automatic_refund() async throws {
        // Given an order marked as paid manually on a store without server-calculated refunds
        let markedAsPaidOrder = order().copy(paymentMethodID: PaymentGateway.Constants.manualPaymentMethodID)
        let sut = makeSUT(previewResult: nil, serverFlowEligible: false, order: markedAsPaidOrder)
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        _ = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: preparation.selectableItems,
                                                    reason: nil)

        // When
        try await sut.adaptor.submitRefund(for: posOrder(),
                                           preparation: preparation,
                                           selectedItems: preparation.selectableItems,
                                           reason: nil)

        // Then the refund is recorded without asking a gateway to refund the payment
        #expect(sut.spy.dispatchedClassicCreate == true)
        #expect(sut.spy.classicCreateAutomated == false)
    }

    @Test func submitRefund_after_overlapping_previews_uses_latest_server_total() async throws {
        // Given an order with two refundable units and manually-resolved previews, so responses
        // can complete out of order (the regression this pins: a superseded preview must never
        // overwrite the reviewed total that the reader will charge).
        let sut = makeSUT(previewResult: nil, manualPreviewResolution: true, orderQuantity: 2)
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        let selectionA = Array(preparation.selectableItems.prefix(1))
        let selectionB = preparation.selectableItems

        // R1: preparation for selection A, superseded (cancelled) while its request is in flight.
        let taskA = Task { @MainActor in
            try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: selectionA,
                                                    reason: nil)
        }
        while sut.service.pendingPreviewCompletions.count < 1 {
            await Task.yield()
        }
        taskA.cancel()

        // R2: preparation for selection B (what the merchant reviews).
        let taskB = Task { @MainActor in
            try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: selectionB,
                                                    reason: nil)
        }
        while sut.service.pendingPreviewCompletions.count < 2 {
            await Task.yield()
        }

        // When R2 resolves first ($22) and the cancelled R1 resolves late ($10)
        sut.service.pendingPreviewCompletions[1](.success(preview(total: 22)))
        _ = try await taskB.value
        sut.service.pendingPreviewCompletions[0](.success(preview(total: 10)))
        await #expect(throws: CancellationError.self) {
            _ = try await taskA.value
        }

        // ...and the reviewed (selection B) refund is submitted
        try await sut.adaptor.submitRefund(for: posOrder(),
                                           preparation: preparation,
                                           selectedItems: selectionB,
                                           reason: nil)

        // Then the computed create carries selection B and the charged amount is the latest server total
        #expect(sut.service.createRefundLineItems?.count == 1)
        #expect(sut.service.createRefundLineItems?.first?.quantity == 2)
        let createEventIndex = try #require(sut.analyticsProvider.receivedEvents.firstIndex(of: WooAnalyticsStat.refundCreate.rawValue))
        let amount = sut.analyticsProvider.receivedProperties[createEventIndex]["amount"] as? String
        #expect(amount == "22")
    }

    @Test func submitRefund_when_uncancelled_previews_resolve_out_of_order_uses_the_reviewed_total() async throws {
        // Given two previews in flight for different selections and neither cancelled, so both
        // write their result. Totals are stored per selection, so the order in which they land
        // cannot change what a given selection submits.
        let sut = makeSUT(previewResult: nil, manualPreviewResolution: true, orderQuantity: 2)
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        let selectionA = Array(preparation.selectableItems.prefix(1))
        let selectionB = preparation.selectableItems

        let taskA = Task { @MainActor in
            try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: selectionA,
                                                    reason: nil)
        }
        while sut.service.pendingPreviewCompletions.count < 1 {
            await Task.yield()
        }

        let taskB = Task { @MainActor in
            try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: selectionB,
                                                    reason: nil)
        }
        while sut.service.pendingPreviewCompletions.count < 2 {
            await Task.yield()
        }

        // When selection B resolves first ($22, the reviewed selection) and selection A resolves
        // afterwards ($10)
        sut.service.pendingPreviewCompletions[1](.success(preview(total: 22)))
        _ = try await taskB.value
        sut.service.pendingPreviewCompletions[0](.success(preview(total: 10)))
        _ = try await taskA.value

        try await sut.adaptor.submitRefund(for: posOrder(),
                                           preparation: preparation,
                                           selectedItems: selectionB,
                                           reason: nil)

        // Then selection B is charged its own server total, not the late arrival's
        #expect(sut.service.createRefundLineItems?.count == 1)
        #expect(sut.service.createRefundLineItems?.first?.quantity == 2)
        let createEventIndex = try #require(sut.analyticsProvider.receivedEvents.firstIndex(of: WooAnalyticsStat.refundCreate.rawValue))
        let amount = sut.analyticsProvider.receivedProperties[createEventIndex]["amount"] as? String
        #expect(amount == "22")
    }

    @Test func submitRefund_when_a_previewed_selection_falls_back_then_the_classic_create_is_used() async throws {
        // Given a selection previewed successfully, then previewed again with the server flow no
        // longer available (the clearing side of the ghost-refund invariant).
        let sut = makeSUT(previewResult: .success(preview(total: 22)))
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        _ = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: preparation.selectableItems,
                                                    reason: nil)

        // When the same selection is re-previewed and the site now reports the local fallback
        sut.availabilityCache.markUnavailable(siteID: siteID)
        _ = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: preparation.selectableItems,
                                                    reason: nil)
        try await sut.adaptor.submitRefund(for: posOrder(),
                                           preparation: preparation,
                                           selectedItems: preparation.selectableItems,
                                           reason: nil)

        // Then no computed create is sent: the stale server total was cleared for that selection.
        #expect(sut.service.createRefundLineItems == nil)
    }

    @Test func prepareReviewData_when_preview_errors_then_throws_refundPreviewFailed() async throws {
        // Given
        let sut = makeSUT(previewResult: .failure(NetworkError.timeout()))
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())

        // When / Then
        await #expect(throws: POSRefundSubmissionError.refundPreviewFailed) {
            _ = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                        preparation: preparation,
                                                        selectedItems: preparation.selectableItems,
                                                        reason: nil)
        }
    }

    @Test func prepareReviewData_when_preview_rejected_with_mapped_code_then_throws_typed_rejection() async throws {
        // Given the server rejects the selection with an actionable code
        let error = DotcomError.unknown(code: "woocommerce_rest_line_item_already_refunded", message: nil, data: nil)
        let sut = makeSUT(previewResult: .failure(error))
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())

        // When / Then the typed rejection (with its cashier-facing copy) surfaces instead of the blanket failure
        await #expect(throws: RefundAPIError.lineItemAlreadyRefunded) {
            _ = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                        preparation: preparation,
                                                        selectedItems: preparation.selectableItems,
                                                        reason: nil)
        }
    }

    @Test func submitRefund_when_computed_create_rejected_with_mapped_code_then_throws_typed_rejection() async throws {
        // Given a successful preview (so the server-computed create path is used) and a create
        // that the server rejects because the order changed in the meantime
        let sut = makeSUT(previewResult: .success(preview()))
        sut.service.createRefundError = DotcomError.unknown(code: "woocommerce_rest_refund_exceeds_remaining", message: nil, data: nil)
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        _ = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: preparation.selectableItems,
                                                    reason: nil)

        // When / Then
        await #expect(throws: RefundAPIError.refundExceedsRemaining) {
            try await sut.adaptor.submitRefund(for: posOrder(),
                                               preparation: preparation,
                                               selectedItems: preparation.selectableItems,
                                               reason: nil)
        }
    }

    @Test func submitRefund_when_the_check_failed_then_next_submission_does_not_send_the_refund_again() async throws {
        // Given
        let sut = makeSUT(previewResult: .success(preview()))
        sut.service.createRefundError = URLError(.timedOut)
        sut.spy.fetchResults = [.success([]), .failure(URLError(.timedOut)), .failure(URLError(.timedOut))]
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        _ = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: preparation.selectableItems,
                                                    reason: nil)

        // When
        for _ in 0..<2 {
            await #expect(throws: RefundOutcomeError.checkFailed) {
                try await sut.adaptor.submitRefund(for: posOrder(),
                                                   preparation: preparation,
                                                   selectedItems: preparation.selectableItems,
                                                   reason: nil)
            }
        }

        // Then
        #expect(sut.service.createRefundCallCount == 1)
    }

    @Test func prepareReviewData_when_rounded_tax_inclusive_line_sums_above_order_total_then_shows_order_total() async throws {
        // Given a tax-inclusive line whose rounded total and rounded tax sum to 10.00 on a 9.99 order
        let sut = makeSUT(previewResult: nil, serverFlowEligible: false, order: taxInclusiveRoundedUpOrder())
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())

        // When
        let reviewData = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                                 preparation: preparation,
                                                                 selectedItems: preparation.selectableItems,
                                                                 reason: nil)

        // Then the reviewed total is capped at what the order can still refund
        #expect(reviewData.formattedRefundTotal == "$9.99")
        #expect(reviewData.calculationFlow == .local)
    }

    @Test func submitRefund_when_rounded_tax_inclusive_line_sums_above_order_total_then_submits_order_total() async throws {
        // Given the same order, reviewed on the local path
        let sut = makeSUT(previewResult: nil, serverFlowEligible: false, order: taxInclusiveRoundedUpOrder())
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        _ = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: preparation.selectableItems,
                                                    reason: nil)

        // When
        try await sut.adaptor.submitRefund(for: posOrder(),
                                           preparation: preparation,
                                           selectedItems: preparation.selectableItems,
                                           reason: nil)

        // Then the amount the server would reject as "Invalid refund amount" is never sent
        #expect(sut.spy.classicCreateAmount == "9.99")
    }

    @Test func submitRefund_when_order_is_partly_refunded_then_caps_amount_at_the_remaining_total() async throws {
        // Given an $11.00 order with $10.00 already refunded, and a selection worth $11.00
        let refund = OrderRefundCondensed(refundID: 1, reason: nil, total: "-10.00")
        let sut = makeSUT(previewResult: nil,
                          serverFlowEligible: false,
                          order: order().copy(total: "11.00", refunds: [refund]))
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        _ = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                    preparation: preparation,
                                                    selectedItems: preparation.selectableItems,
                                                    reason: nil)

        // When
        try await sut.adaptor.submitRefund(for: posOrder(),
                                           preparation: preparation,
                                           selectedItems: preparation.selectableItems,
                                           reason: nil)

        // Then
        #expect(sut.spy.classicCreateAmount == "1")
    }

    @Test func test_submit_refund_when_local_fallback_caps_amount_then_line_allocations_fit_that_amount() async throws {
        // Given a supported store whose preview route was unavailable, with $1 left on an $11 order.
        let previousRefund = OrderRefundCondensed(refundID: 1, reason: nil, total: "-10.00")
        let sut = makeSUT(previewResult: nil, order: order().copy(total: "11.00", refunds: [previousRefund]))
        sut.availabilityCache.markUnavailable(siteID: siteID)
        let preparation = try await sut.adaptor.prepareRefund(for: posOrder())
        let review = try await sut.adaptor.prepareReviewData(for: posOrder(),
                                                            preparation: preparation,
                                                            selectedItems: preparation.selectableItems,
                                                            reason: nil)

        // When the reviewed local fallback is submitted.
        try await sut.adaptor.submitRefund(for: posOrder(),
                                           preparation: preparation,
                                           selectedItems: preparation.selectableItems,
                                           reason: nil)

        // Then the actual classic payload must obey the same amount limit shown to the cashier.
        #expect(review.calculationFlow == .local)
        #expect(sut.service.createRefundLineItems == nil)
        let amount = try #require(sut.spy.classicCreateAmount.flatMap { Decimal(string: $0) })
        let lines = try #require(sut.spy.classicCreateItems)
        let allocated = lines.reduce(Decimal.zero) { total, line in
            total + (Decimal(string: line.total) ?? .zero) + line.taxes.reduce(.zero) { $0 + (Decimal(string: $1.total) ?? .zero) }
        }
        #expect(amount == 1)
        #expect(allocated <= amount)
    }
}

private extension POSRefundSubmissionAdaptorTests {

    final class RefundActionSpy {
        var dispatchedClassicCreate = false
        var fetchResults: [Result<[Refund], Error>] = []
        var classicCreateAmount: String?
        var classicCreateAutomated: Bool?
        var classicCreateItems: [OrderItemRefund]?
    }

    /// `RefundServiceProtocol` mock pinned to the main actor so the manual-resolution list and the
    /// tests' poll-yield loops stay on one actor (no race between append and count checks).
    @MainActor
    final class MockManualRefundService: RefundServiceProtocol {
        enum MockError: Error {
            case notStubbed
        }

        var previewResult: Result<RefundPreview, Error>?
        var manualPreviewResolution = false
        var createRefundError: Error?
        /// Captured `previewRefund` continuations when the test uses manual resolution.
        private(set) var pendingPreviewCompletions: [(Result<RefundPreview, Error>) -> Void] = []
        private(set) var createRefundLineItems: [ComputedRefundLineItem]?
        private(set) var createRefundReason: String?
        private(set) var createRefundCallCount = 0
        private(set) var createRefundAutomaticRefund: Bool?

        func previewRefund(siteID: Int64,
                           orderID: Int64,
                           lineItems: [RefundPreviewLineItem]) async throws -> RefundPreview {
            if manualPreviewResolution {
                return try await withCheckedThrowingContinuation { continuation in
                    pendingPreviewCompletions.append { result in
                        continuation.resume(with: result)
                    }
                }
            }
            guard let previewResult else {
                throw MockError.notStubbed
            }
            return try previewResult.get()
        }

        func createRefund(siteID: Int64,
                          orderID: Int64,
                      reason: String,
                          automaticRefund: Bool,
                          restockItems: Bool,
                          amountOverride: String?,
                          lineItems: [ComputedRefundLineItem]) async throws -> Refund {
            createRefundCallCount += 1
            createRefundLineItems = lineItems
            createRefundReason = reason
            createRefundAutomaticRefund = automaticRefund
            if let createRefundError {
                throw createRefundError
            }
            return .fake()
        }
    }

    struct SUT {
        let adaptor: POSRefundSubmissionAdaptor
        let orderService: MockPOSOrderService
        let service: MockManualRefundService
        let spy: RefundActionSpy
        let analyticsProvider: MockAnalyticsProvider
        /// Exposed so a test can change eligibility between two previews of the same selection.
        let availabilityCache: ServerRefundAvailabilityCache
    }

    /// Builds the adaptor with a mocked order service, refund service, stores manager, and a fresh
    /// availability cache. `previewResult` stubs the `RefundService.previewRefund` outcome; pass
    /// `nil` when the preview is not expected to run (e.g. an ineligible store).
    ///
    /// `serverFlowEligible: false` puts the store below the minimum WooCommerce version, which is
    /// how the local flow is now reached.
    func makeSUT(previewResult: Result<RefundPreview, Error>?,
                     serverFlowEligible: Bool = true,
                     manualPreviewResolution: Bool = false,
                     orderQuantity: Decimal = 1,
                     order suppliedOrder: Order? = nil) -> SUT {
        let session = SessionManager.testingInstance
        session.cachedWooCommerceVersion = serverFlowEligible ? "11.1.0" : "11.0.9"
        let stores = MockStoresManager(sessionManager: session)
        let spy = RefundActionSpy()
        let service = MockManualRefundService()
        service.previewResult = previewResult
        service.manualPreviewResolution = manualPreviewResolution

        stores.whenReceivingAction(ofType: RefundAction.self) { action in
            switch action {
            case .createRefund(_, _, let refund, let onCompletion):
                spy.dispatchedClassicCreate = true
                spy.classicCreateAmount = refund.amount
                spy.classicCreateAutomated = refund.createAutomated
                spy.classicCreateItems = refund.items
                onCompletion(refund, nil)
            case .fetchRefunds(_, _, let onCompletion):
                onCompletion(spy.fetchResults.isEmpty ? .success([]) : spy.fetchResults.removeFirst())
            case .retrieveRefund(_, _, _, let onCompletion):
                onCompletion(.fake(), nil)
            default:
                break
            }
        }
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            switch action {
            case .selectedPaymentGatewayAccount(let onCompletion):
                onCompletion(nil)
            case .loadAccounts(_, _, let onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }

        let availabilityCache = ServerRefundAvailabilityCache()
        let previewUseCase = ServerRefundPreviewUseCase(refundService: service,
                                                        flowResolver: RefundFlowResolver(stores: stores,
                                                                                         availabilityCache: availabilityCache,
                                                                                         minimumWooVersion: "11.1.0"),
                                                        availabilityCache: availabilityCache,
                                                        analytics: WooAnalytics(analyticsProvider: MockAnalyticsProvider()),
                                                        serverFlowUnavailableEvent: .PointOfSale.refundServerFlowUnavailable())

        let orderService = MockPOSOrderService()
        orderService.orderToReturn = suppliedOrder ?? order(quantity: orderQuantity)

        let analyticsProvider = MockAnalyticsProvider()
        let adaptor = POSRefundSubmissionAdaptor(orderService: orderService,
                                                 refundService: service,
                                                 stores: stores,
                                                 storageManager: MockStorageManager(),
                                                 currencySettings: usdCurrencySettings(),
                                                 analytics: WooAnalytics(analyticsProvider: analyticsProvider),
                                                 serverRefundPreviewUseCase: previewUseCase)
        return SUT(adaptor: adaptor,
                   orderService: orderService,
                   service: service,
                   spy: spy,
                   analyticsProvider: analyticsProvider,
                   availabilityCache: availabilityCache)
    }

    func usdCurrencySettings() -> CurrencySettings {
        CurrencySettings(currencyCode: .USD,
                         currencyPosition: .left,
                         thousandSeparator: ",",
                         decimalSeparator: ".",
                         numberOfDecimals: 2)
    }

    /// Refundable product line(s) at $10.00 + $1.00 tax per unit, no charge, no previous refunds.
    func order(quantity: Decimal = 1) -> Order {
        Order.fake().copy(siteID: siteID,
                          orderID: orderID,
                          currency: "USD",
                          items: [OrderItem.fake().copy(itemID: 10,
                                                        quantity: quantity,
                                                        price: NSDecimalNumber(string: "10"),
                                                        subtotal: "10.00",
                                                        total: "10.00",
                                                        totalTax: "1.00")],
                          refunds: [])
    }

    /// A tax-inclusive line whose money strings the API already rounded up: 8.325 -> "8.33" and
    /// 1.665 -> "1.67". Summing them gives 10.00, a penny above the 9.99 order total.
    func taxInclusiveRoundedUpOrder() -> Order {
        Order.fake().copy(siteID: siteID,
                          orderID: orderID,
                          currency: "USD",
                          total: "9.99",
                          items: [OrderItem.fake().copy(itemID: 10,
                                                        quantity: 1,
                                                        price: NSDecimalNumber(string: "8.325"),
                                                        subtotal: "8.33",
                                                        subtotalTax: "1.67",
                                                        taxes: [OrderItemTax(taxID: 1, subtotal: "1.67", total: "1.67")],
                                                        total: "8.33",
                                                        totalTax: "1.67")],
                          refunds: [])
    }

    func posOrder() -> POSOrder {
        POSOrder(id: orderID,
                 number: "\(orderID)",
                 dateCreated: Date(),
                 status: .completed,
                 formattedTotal: "$11.00",
                 formattedSubtotal: "$10.00",
                 paymentMethodID: "woocommerce_payments",
                 paymentMethodTitle: "Card",
                 formattedDiscountTotal: nil,
                 formattedTotalTax: "$1.00",
                 formattedPaymentTotal: "$11.00")
    }

    func preview(total: Decimal = 29.43) -> RefundPreview {
        RefundPreview(subtotal: 27, tax: 2.43, total: total, maxRefundable: 59, breakdown: .fake())
    }

    /// Starts a preparation whose order load waits for the test to resume it. Later loads return
    /// the stubbed order with the requested ID.
    func startPendingPreparation(in sut: SUT) async throws -> (task: Task<POSRefundPreparation, Error>,
                                                               load: CheckedContinuation<Order, Error>) {
        let stubbedOrder = try #require(sut.orderService.orderToReturn)
        var pendingLoad: CheckedContinuation<Order, Error>?
        var task: Task<POSRefundPreparation, Error>?
        await withCheckedContinuation { (started: CheckedContinuation<Void, Never>) in
            sut.orderService.onLoadOrder = { orderID in
                guard pendingLoad == nil else {
                    return stubbedOrder.copy(orderID: orderID)
                }
                return try await withCheckedThrowingContinuation {
                    pendingLoad = $0
                    started.resume()
                }
            }
            task = Task { try await sut.adaptor.prepareRefund(for: posOrder()) }
        }
        return (try #require(task), try #require(pendingLoad))
    }
}

private extension POSRefundSubmissionState {
    var isIdle: Bool {
        if case .idle = self { true } else { false }
    }

    var isLoading: Bool {
        if case .loading = self { true } else { false }
    }

    var isCompleted: Bool {
        if case .completed = self { true } else { false }
    }
}
