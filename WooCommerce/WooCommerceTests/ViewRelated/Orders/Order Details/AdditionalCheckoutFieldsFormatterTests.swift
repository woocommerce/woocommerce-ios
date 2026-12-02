import Testing
import Fakes
import Yosemite
@testable import WooCommerce

struct AdditionalCheckoutFieldsFormatterTests {
    @Test func test_lines_when_fields_are_empty_then_returns_nil() {
        // When
        let lines = AdditionalCheckoutFieldsFormatter.lines(for: [])

        // Then
        #expect(lines == nil)
    }

    @Test func test_lines_when_there_is_one_field_then_returns_label_and_value() {
        // Given
        let field = OrderAdditionalCheckoutField.fake().copy(label: "Floor", value: "Ground")

        // When
        let lines = AdditionalCheckoutFieldsFormatter.lines(for: [field])

        // Then
        #expect(lines == "Floor: Ground")
    }

    @Test func test_lines_when_there_are_many_fields_then_joins_them_by_new_lines_in_order() {
        // Given
        let fields = [
            OrderAdditionalCheckoutField.fake().copy(label: "Floor", value: "Ground"),
            OrderAdditionalCheckoutField.fake().copy(label: "Gate code", value: "1234")
        ]

        // When
        let lines = AdditionalCheckoutFieldsFormatter.lines(for: fields)

        // Then
        #expect(lines == "Floor: Ground\nGate code: 1234")
    }
}
