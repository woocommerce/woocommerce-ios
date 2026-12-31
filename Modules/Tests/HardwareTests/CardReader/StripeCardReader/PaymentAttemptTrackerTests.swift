import Testing
@testable import Hardware

struct PaymentAttemptTrackerTests {
    @Test(arguments: [nil, "first"])
    func test_cancelActive_when_attempt_exists_then_marks_it_and_returns_its_intent(intent: String?) {
        // Given
        let sut = PaymentAttemptTracker<String, String>()
        let id = sut.begin(with: intent)

        // When
        let canceled = sut.cancelActive()

        // Then
        #expect(canceled?.id == id)
        #expect(canceled?.intent == intent)
        #expect(sut.isCanceled(id))
    }

    @Test func test_cancelActive_when_previous_payment_failed_then_does_not_cancel_its_intent() {
        // Given
        let sut = PaymentAttemptTracker<String, String>()
        _ = sut.begin(with: "failed")
        let newID = sut.begin()

        // When
        let canceled = sut.cancelActive()

        // Then
        #expect(canceled?.id == newID)
        #expect(canceled?.intent == nil)
    }

    @Test func test_cancelActive_when_earlier_attempt_times_out_then_leaves_new_attempt_running() {
        // Given
        let sut = PaymentAttemptTracker<String, String>()
        let oldID = sut.begin()
        let newID = sut.begin()

        // When
        let canceled = sut.cancelActive(matching: oldID)

        // Then
        #expect(canceled == nil)
        #expect(!sut.isCanceled(newID))
    }

    @Test func test_finish_when_cancellation_fails_then_keeps_intent_for_retry() {
        // Given
        let sut = PaymentAttemptTracker<String, String>()
        let id = sut.begin(with: "failed")
        _ = sut.cancelActive()

        // When
        sut.finish(id, keepingIntent: true)

        // Then
        #expect(!sut.isCanceled(id))
        #expect(sut.active?.intent == "failed")
    }

    @Test func test_finish_when_active_attempt_ends_then_cannot_cancel_it_again() {
        // Given
        let sut = PaymentAttemptTracker<String, String>()
        let id = sut.begin()

        // When
        sut.finish(id)

        // Then
        #expect(sut.cancelActive() == nil)
    }

    @Test func test_setIntent_when_canceled_attempt_receives_late_response_then_can_cancel_new_payment() {
        // Given
        let sut = PaymentAttemptTracker<String, String>()
        let canceledID = sut.begin()
        _ = sut.cancelActive()
        let newID = sut.begin(with: "new")
        sut.setCommand("collect", for: newID)

        // When
        sut.setIntent("late", for: canceledID)
        sut.setCommand(nil, for: canceledID)

        // Then
        #expect(sut.isCanceled(canceledID))
        #expect(!sut.isCanceled(newID))
        let canceled = sut.cancelActive()
        #expect(canceled?.intent == "new")
        #expect(canceled?.command == "collect")
    }

    @Test func test_finish_when_newer_attempt_is_active_then_keeps_the_newer_attempt() {
        // Given
        let sut = PaymentAttemptTracker<String, String>()
        let canceledID = sut.begin()
        _ = sut.cancelActive()
        let newID = sut.begin()
        sut.setIntent("new", for: newID)

        // When
        sut.finish(canceledID)

        // Then
        #expect(sut.active?.id == newID)
        #expect(sut.active?.intent == "new")
        #expect(sut.isCanceled(canceledID) == false)
    }
}
