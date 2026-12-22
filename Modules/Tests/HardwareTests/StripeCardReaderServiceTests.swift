import Combine
import Foundation
import Testing
@testable import Hardware

@Suite(.timeLimit(.minutes(5)))
@MainActor
struct StripeCardReaderServiceTests {
    @Test(arguments: [false, true])
    func test_waitForInsertedCardToBeRemoved_when_card_is_removed_then_finishes_only_if_still_out_on_next_turn(reinsertBeforeDelivery: Bool) async {
        // Given
        let service = StripeCardReaderService()
        service.handleReaderEvent(.cardInserted)
        var events = [CardReaderEvent]()
        let subscription = service.readerEvents.sink { events.append($0) }
        var completions = 0
        let wait = service.waitForInsertedCardToBeRemoved().sink { completions += 1 }
        await nextMainQueueTurn()
        #expect(completions == 0)
        #expect(events == [.make(displayMessage: .removeCard)])

        // When
        service.handleReaderEvent(.cardRemoved)
        if reinsertBeforeDelivery {
            service.handleReaderEvent(.cardInserted)
            await nextMainQueueTurn()
            #expect(events.last == .cardInserted)
            #expect(completions == 0)
            service.handleReaderEvent(.cardRemoved)
        }
        #expect(completions == 0)
        await nextMainQueueTurn()

        // Then
        withExtendedLifetime((subscription, wait)) {
            #expect(events.last == .cardRemoved)
            #expect(completions == 1)
        }
    }

    @Test func test_waitForInsertedCardToBeRemoved_when_no_card_is_inserted_then_finishes_immediately() {
        // Given
        let service = StripeCardReaderService()
        let subscription = service.readerEvents.sink { _ in Issue.record("Unexpected reader prompt with no card inserted") }
        var completed = false

        // When
        _ = service.waitForInsertedCardToBeRemoved().sink { completed = true }

        // Then
        subscription.cancel()
        #expect(completed)
    }

    @Test func test_waitForInsertedCardToBeRemoved_when_wait_is_cancelled_then_only_the_next_wait_finishes() async {
        // Given
        let service = StripeCardReaderService()
        service.handleReaderEvent(.cardInserted)
        var completions = [Int]()
        let first = service.waitForInsertedCardToBeRemoved().sink { completions.append(1) }
        first.cancel()
        let second = service.waitForInsertedCardToBeRemoved().sink { completions.append(2) }

        // When
        service.handleReaderEvent(.cardRemoved)
        service.handleReaderEvent(.cardRemoved)
        await nextMainQueueTurn()

        // Then
        withExtendedLifetime(second) {
            #expect(completions == [2])
        }
    }

    @Test func test_capturedPaymentIntent_when_stripeId_is_present_then_returns_mapped_intent() throws {
        // Given
        let mockIntent = MockStripePaymentIntent.mock()

        // When
        let paymentIntent = try StripeCardReaderService.capturedPaymentIntent(from: mockIntent)

        // Then
        #expect(paymentIntent.id == mockIntent.stripeId)
    }

    @Test func test_capturedPaymentIntent_when_stripeId_is_nil_then_throws_paymentCapture_with_paymentIntentIdMissing() {
        // Given
        let mockIntent = MockStripePaymentIntent.mock(stripeId: nil)

        // When
        let error = #expect(throws: CardReaderServiceError.self) {
            try StripeCardReaderService.capturedPaymentIntent(from: mockIntent)
        }

        // Then
        guard case .paymentCapture(underlyingError: .paymentIntentIdMissing) = error else {
            Issue.record("Expected paymentCapture(.paymentIntentIdMissing), got \(String(describing: error))")
            return
        }
    }

    private func nextMainQueueTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
