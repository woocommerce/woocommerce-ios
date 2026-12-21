import Testing
@testable import PointOfSale

struct POSDialogTests {
    @Test func test_dismissal_when_a_button_dismisses_then_shows_it_as_secondary_without_close() {
        // Given
        let dismissal = POSDialog.Dismissal.button(.init(title: "Cancel", action: {}))

        // Then
        #expect(dismissal.secondaryAction?.title == "Cancel")
        #expect(dismissal.closeAction == nil)
    }

    @Test func test_dismissal_when_close_button_has_a_secondary_action_then_shows_both() {
        // Given
        let dismissal = POSDialog.Dismissal.closeButton(.init(accessibilityIdentifier: "close", action: {}),
                                                        secondaryAction: .init(title: "Email receipt", action: {}))

        // Then
        #expect(dismissal.secondaryAction?.title == "Email receipt")
        #expect(dismissal.closeAction?.accessibilityIdentifier == "close")
    }

    @Test func test_dismissal_when_only_close_button_then_has_no_secondary_action() {
        // Given
        let dismissal = POSDialog.Dismissal.closeButton(.init(accessibilityIdentifier: "close", action: {}))

        // Then
        #expect(dismissal.secondaryAction == nil)
        #expect(dismissal.closeAction?.accessibilityIdentifier == "close")
    }
}
