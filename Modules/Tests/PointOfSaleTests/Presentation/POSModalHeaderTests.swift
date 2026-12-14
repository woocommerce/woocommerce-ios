import Testing
@testable import PointOfSale

struct POSModalHeaderTests {
    private let closeAction = POSModalFlowAction(handler: .init(), isEnabled: true, accessibilityLabel: "Close", accessibilityIdentifier: nil)
    private let backAction = POSModalFlowAction(handler: .init(), isEnabled: true, accessibilityLabel: "Back", accessibilityIdentifier: nil)

    @Test(arguments: ["Card reader", nil])
    func test_header_when_only_close_is_offered_then_close_is_leading(title: String?) {
        // When
        let header = POSModalHeader(title: title, back: nil, close: closeAction)

        // Then
        #expect(header == .close(title: title, close: closeAction))
        #expect(header.leadingKind == .close)
        #expect(header.trailingClose == nil)
    }

    @Test func test_header_when_title_is_empty_and_only_close_is_offered_then_close_is_leading_without_title() {
        // When
        let header = POSModalHeader(title: "", back: nil, close: closeAction)

        // Then
        #expect(header == .close(title: nil, close: closeAction))
    }

    @Test func test_header_when_only_title_is_offered_then_header_has_no_buttons() {
        // When
        let header = POSModalHeader(title: "Card reader", back: nil, close: nil)

        // Then
        #expect(header == .title("Card reader"))
        #expect(header.leadingKind == nil)
    }

    @Test(arguments: ["", nil])
    func test_header_when_nothing_is_offered_then_is_none(title: String?) {
        // Then
        #expect(POSModalHeader(title: title, back: nil, close: nil) == .none)
    }

    @Test func test_header_when_back_and_close_are_offered_then_back_is_leading_and_close_is_trailing() {
        // When
        let header = POSModalHeader(title: "Card reader", back: backAction, close: closeAction)

        // Then
        #expect(header == .back(title: "Card reader", back: backAction, close: closeAction))
        #expect(header.leadingKind == .back)
        #expect(header.trailingClose == closeAction)
    }

    @Test func test_header_when_only_back_is_offered_then_back_is_leading_without_close() {
        // When
        let header = POSModalHeader(title: nil, back: backAction, close: nil)

        // Then
        #expect(header == .back(title: nil, back: backAction, close: nil))
        #expect(header.trailingClose == nil)
    }

    @Test func test_closeAction_when_modal_cannot_be_dismissed_then_is_nil_even_with_content_close() {
        // When
        let close = POSModalHeader.closeAction(content: closeAction, dismiss: nil)

        // Then
        #expect(close == nil)
    }

    @Test func test_closeAction_when_content_sets_close_then_prefers_it_over_dismissal() {
        // Given
        let dismiss = POSModalFlowAction(handler: .init(), isEnabled: true, accessibilityLabel: "Close", accessibilityIdentifier: nil)

        // When
        let close = POSModalHeader.closeAction(content: closeAction, dismiss: dismiss)

        // Then
        #expect(close == closeAction)
    }

    @Test func test_closeAction_when_content_sets_no_close_then_uses_dismissal() {
        // Given
        let dismiss = POSModalFlowAction(handler: .init(), isEnabled: true, accessibilityLabel: "Close", accessibilityIdentifier: nil)

        // When
        let close = POSModalHeader.closeAction(content: nil, dismiss: dismiss)

        // Then
        #expect(close == dismiss)
    }
}
