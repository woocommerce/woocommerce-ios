import Testing
@testable import PointOfSale

struct POSModalHeaderTests {
    private let closeAction = POSModalFlowAction(handler: .init(), isEnabled: true, accessibilityLabel: "Close", accessibilityIdentifier: nil)
    private let backAction = POSModalFlowAction(handler: .init(), isEnabled: true, accessibilityLabel: "Back", accessibilityIdentifier: nil)

    private let title = POSModalHeaderTitle.shown(POSModalTitle(text: "Card reader", accessibilityIdentifier: nil))

    @Test func test_header_when_only_close_is_offered_then_close_is_trailing_and_leading_is_empty() {
        // When
        let header = POSModalHeader(title: title, back: nil, close: closeAction)

        // Then
        #expect(header == .close(title: title, close: closeAction))
        #expect(header.leadingBack == nil)
        #expect(header.trailingClose == closeAction)
    }

    @Test func test_header_when_only_title_is_offered_then_header_has_no_buttons() {
        // When
        let header = POSModalHeader(title: title, back: nil, close: nil)

        // Then
        #expect(header == .title(title))
        #expect(header.leadingBack == nil)
        #expect(header.trailingClose == nil)
    }

    @Test func test_header_when_back_and_close_are_offered_then_back_is_leading_and_close_is_trailing() {
        // When
        let header = POSModalHeader(title: title, back: backAction, close: closeAction)

        // Then
        #expect(header == .back(title: title, back: backAction, close: closeAction))
        #expect(header.leadingBack == backAction)
        #expect(header.trailingClose == closeAction)
    }

    @Test func test_header_when_only_back_is_offered_then_back_is_leading_without_close() {
        // When
        let header = POSModalHeader(title: title, back: backAction, close: nil)

        // Then
        #expect(header == .back(title: title, back: backAction, close: nil))
        #expect(header.leadingBack == backAction)
        #expect(header.trailingClose == nil)
    }

    @Test(arguments: [nil, "pos-reader-connection-failed-title"])
    func test_header_when_step_title_is_set_then_keeps_its_accessibility_identifier(identifier: String?) {
        // Given
        let stepTitle = POSModalTitle(text: "Connecting failed", accessibilityIdentifier: identifier)

        // When
        let header = POSModalHeader(title: .shown(stepTitle), back: nil, close: closeAction)

        // Then
        #expect(header.title == .shown(stepTitle))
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

    @Test func test_headerTitle_when_content_sets_no_title_then_shows_modal_title() {
        // When
        let headerTitle = POSModalHeaderTitle(header: .shown(title: "Card reader"), contentTitle: nil)

        // Then
        #expect(headerTitle == .shown(POSModalTitle(text: "Card reader", accessibilityIdentifier: nil)))
    }

    @Test func test_headerTitle_when_content_is_a_step_then_shows_step_title() {
        // Given
        let stepTitle = POSModalTitle(text: "Scan to pair", accessibilityIdentifier: "pos-step-title")

        // When
        let headerTitle = POSModalHeaderTitle(header: .shown(title: "Barcode scanner"), contentTitle: .step(stepTitle))

        // Then
        #expect(headerTitle == .shown(stepTitle))
    }

    @Test func test_headerTitle_when_content_is_status_then_hides_title() {
        // When
        let headerTitle = POSModalHeaderTitle(header: .shown(title: "Card reader"), contentTitle: .status)

        // Then
        #expect(headerTitle == .hidden)
    }

    @Test func test_headerTitle_when_header_is_untitled_and_content_sets_no_title_then_hides_title() {
        // When
        let headerTitle = POSModalHeaderTitle(header: .untitled, contentTitle: nil)

        // Then
        #expect(headerTitle == .hidden)
    }

    @Test func test_merged_when_status_and_step_titles_meet_then_status_wins_in_either_order() {
        // Given
        let step = POSModalContentTitle.step(POSModalTitle(text: "Connecting", accessibilityIdentifier: nil))

        // When
        let stepFirst = POSModalContentTitle.merged(step, .status)
        let statusFirst = POSModalContentTitle.merged(.status, step)

        // Then
        #expect(stepFirst == .status)
        #expect(statusFirst == .status)
    }

    @Test func test_merged_when_two_step_titles_meet_then_keeps_first() {
        // Given
        let first = POSModalContentTitle.step(POSModalTitle(text: "First", accessibilityIdentifier: nil))
        let second = POSModalContentTitle.step(POSModalTitle(text: "Second", accessibilityIdentifier: nil))

        // When
        let merged = POSModalContentTitle.merged(first, second)

        // Then
        #expect(merged == first)
    }

    @Test func test_merged_when_first_is_empty_then_takes_second() {
        // Given
        let step = POSModalContentTitle.step(POSModalTitle(text: "Step", accessibilityIdentifier: nil))

        // When
        let merged = POSModalContentTitle.merged(nil, step)

        // Then
        #expect(merged == step)
    }
}
