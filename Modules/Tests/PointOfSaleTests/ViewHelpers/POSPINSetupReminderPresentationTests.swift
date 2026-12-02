import Testing
@testable import PointOfSale

struct POSPINSetupReminderPresentationTests {
    @Test(arguments: [(true, true, false), (true, false, false), (false, true, false), (false, false, true)])
    func test_retry_when_deferred_then_waits_until_both_presentations_close(isCoverPresented: Bool, isModalPresented: Bool, expected: Bool) {
        // Given
        var presentation = POSPINSetupReminderPresentation.idle
        _ = presentation.apply(.deferred)

        // When
        let shouldRetry = presentation.shouldRetry(isCoverPresented: isCoverPresented, isModalPresented: isModalPresented)

        // Then
        #expect(!presentation.isPresented)
        #expect(shouldRetry == expected)
    }

    @Test func test_reminder_when_deferred_and_unblocked_then_presents() {
        // Given
        var presentation = POSPINSetupReminderPresentation.idle
        _ = presentation.apply(.deferred)

        // When
        let shouldRetry = presentation.shouldRetry(isCoverPresented: false, isModalPresented: false)
        if shouldRetry { _ = presentation.apply(.show) }

        // Then
        #expect(shouldRetry)
        #expect(presentation.isPresented)
    }

    @Test func test_reminder_when_merchant_dismisses_then_does_not_retry_in_same_visit() {
        // Given
        var presentation = POSPINSetupReminderPresentation.idle
        _ = presentation.apply(.show)

        // When
        presentation.isPresented = false
        let result = presentation.apply(.show)

        // Then
        #expect(presentation == .dismissed)
        #expect(result == .none)
        #expect(!presentation.shouldRetry(isCoverPresented: false, isModalPresented: false))
    }

    @Test func test_reminder_when_its_own_modal_is_open_then_does_not_defer_or_close() {
        // Given
        var presentation = POSPINSetupReminderPresentation.idle
        _ = presentation.apply(.show)

        // When
        let result = presentation.apply(.deferred)

        // Then
        #expect(presentation.isPresented)
        #expect(result == .none)
        #expect(!presentation.shouldRetry(isCoverPresented: false, isModalPresented: false))
    }

    @Test func test_retry_when_idle_without_a_deferred_request_then_does_nothing() {
        // Given
        let presentation = POSPINSetupReminderPresentation.idle

        // When
        let shouldRetry = presentation.shouldRetry(isCoverPresented: false, isModalPresented: false)

        // Then
        #expect(!shouldRetry)
    }
}
