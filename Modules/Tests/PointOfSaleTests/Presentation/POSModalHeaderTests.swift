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

    @Test func test_reservesButtonSlots_when_header_has_only_a_title_then_is_false() {
        // When
        let header = POSModalHeader(title: title, back: nil, close: nil)

        // Then
        #expect(header.reservesButtonSlots == false)
    }

    @Test(arguments: [(true, true), (true, false), (false, true)])
    func test_reservesButtonSlots_when_header_has_back_or_close_then_is_true(hasBack: Bool, hasClose: Bool) {
        // When
        let header = POSModalHeader(title: title, back: hasBack ? backAction : nil, close: hasClose ? closeAction : nil)

        // Then
        #expect(header.reservesButtonSlots)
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
        let close = POSModalHeader.closeAction(content: closeAction, dismiss: nil, hasDismissButton: false)

        // Then
        #expect(close == nil)
    }

    @Test func test_closeAction_when_content_sets_close_then_prefers_it_over_dismissal() {
        // Given
        let dismiss = POSModalFlowAction(handler: .init(), isEnabled: true, accessibilityLabel: "Close", accessibilityIdentifier: nil)

        // When
        let close = POSModalHeader.closeAction(content: closeAction, dismiss: dismiss, hasDismissButton: false)

        // Then
        #expect(close == closeAction)
    }

    @Test func test_closeAction_when_content_has_a_dismiss_button_then_is_nil() {
        // Given
        let dismiss = POSModalFlowAction(handler: .init(), isEnabled: true, accessibilityLabel: "Close", accessibilityIdentifier: nil)

        // When
        let close = POSModalHeader.closeAction(content: closeAction, dismiss: dismiss, hasDismissButton: true)

        // Then
        #expect(close == nil)
    }

    @Test func test_closeAction_when_content_sets_no_close_then_uses_dismissal() {
        // Given
        let dismiss = POSModalFlowAction(handler: .init(), isEnabled: true, accessibilityLabel: "Close", accessibilityIdentifier: nil)

        // When
        let close = POSModalHeader.closeAction(content: nil, dismiss: dismiss, hasDismissButton: false)

        // Then
        #expect(close == dismiss)
    }

    @Test func test_headerTitle_when_content_sets_no_title_then_shows_modal_title() {
        // When
        let headerTitle = POSModalHeaderTitle(header: .shown(title: "Card reader"), stepTitle: nil)

        // Then
        #expect(headerTitle == .shown(POSModalTitle(text: "Card reader", accessibilityIdentifier: nil)))
    }

    @Test func test_headerTitle_when_content_is_a_step_then_shows_step_title() {
        // Given
        let stepTitle = POSModalTitle(text: "Scan to pair", accessibilityIdentifier: "pos-step-title")

        // When
        let headerTitle = POSModalHeaderTitle(header: .shown(title: "Barcode scanner"), stepTitle: stepTitle)

        // Then
        #expect(headerTitle == .shown(stepTitle))
    }

    @Test func test_headerTitle_when_header_is_untitled_and_content_sets_no_title_then_hides_title() {
        // When
        let headerTitle = POSModalHeaderTitle(header: .untitled, stepTitle: nil)

        // Then
        #expect(headerTitle == .hidden)
    }

    @Test func test_headerTitle_when_header_is_untitled_and_content_is_a_step_then_shows_step_title() {
        // Given
        let stepTitle = POSModalTitle(text: "Choose a Cashier PIN", accessibilityIdentifier: nil)

        // When
        let headerTitle = POSModalHeaderTitle(header: .untitled, stepTitle: stepTitle)

        // Then
        #expect(headerTitle == .shown(stepTitle))
    }

    @Test func test_headerTitle_when_header_is_none_and_content_sets_no_title_then_hides_title() {
        // When
        let headerTitle = POSModalHeaderTitle(header: .none, stepTitle: nil)

        // Then
        #expect(headerTitle == .hidden)
    }

    @Test func test_overlaysContent_when_regular_without_title_and_back_then_returns_true() {
        // When
        let overlays = POSModalHeader.overlaysContent(isCompact: false, title: .hidden, hasBack: false)

        // Then
        #expect(overlays)
    }

    @Test func test_overlaysContent_when_regular_with_title_then_returns_false() {
        // When
        let overlays = POSModalHeader.overlaysContent(isCompact: false, title: title, hasBack: false)

        // Then
        #expect(!overlays)
    }

    @Test func test_overlaysContent_when_regular_with_back_then_returns_false() {
        // When
        let overlays = POSModalHeader.overlaysContent(isCompact: false, title: .hidden, hasBack: true)

        // Then
        #expect(!overlays)
    }

    @Test func test_overlaysContent_when_compact_then_returns_false() {
        // When
        let overlays = POSModalHeader.overlaysContent(isCompact: true, title: .hidden, hasBack: false)

        // Then
        #expect(!overlays)
    }
}
