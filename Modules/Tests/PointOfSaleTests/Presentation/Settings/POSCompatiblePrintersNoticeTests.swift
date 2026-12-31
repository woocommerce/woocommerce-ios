import Foundation
import Testing
@testable import PointOfSale

@MainActor
struct POSCompatiblePrintersNoticeTests {
    @Test func test_message_when_formatted_then_emphasizes_only_the_brand_and_platform_names() {
        // Given, When
        let message = POSCompatiblePrintersNotice.message

        // Then
        let emphasized = message.runs
            .filter { $0.inlinePresentationIntent == .stronglyEmphasized }
            .map { String(message[$0.range].characters) }
        #expect(emphasized == ["Star Micronics", "StarXpand™"])
    }
}
