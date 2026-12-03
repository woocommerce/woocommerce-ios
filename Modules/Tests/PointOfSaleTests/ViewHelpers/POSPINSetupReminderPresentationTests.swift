import Testing
@testable import PointOfSale

struct POSPINSetupReminderPresentationTests {
    @Test func test_reminder_when_blocked_then_stays_idle_and_presents_once_unblocked() {
        // Given
        var presentation = POSPINSetupReminderPresentation.idle

        // When
        _ = presentation.apply(.none)
        let isPresentedWhileBlocked = presentation.isPresented
        _ = presentation.apply(.show)

        // Then
        #expect(!isPresentedWhileBlocked)
        #expect(presentation.isPresented)
    }

    @Test func test_reminder_when_merchant_dismisses_then_does_not_show_again_in_same_visit() {
        // Given
        var presentation = POSPINSetupReminderPresentation.idle
        _ = presentation.apply(.show)

        // When
        presentation.isPresented = false
        let result = presentation.apply(.show)

        // Then
        #expect(presentation == .dismissed)
        #expect(result == .none)
    }

    @Test func test_reminder_when_its_own_modal_blocks_refresh_then_stays_presented() {
        // Given
        var presentation = POSPINSetupReminderPresentation.idle
        _ = presentation.apply(.show)

        // When
        let result = presentation.apply(.none)

        // Then
        #expect(presentation.isPresented)
        #expect(result == .none)
    }
}
