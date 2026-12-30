import Testing
import Fakes
import Yosemite
@testable import WooCommerce

struct AdditionalCheckoutFieldsFormatterTests {
    @Test(arguments: [
        ("no fields", [], nil),
        ("one field", [OrderAdditionalCheckoutField.fake().copy(label: "Floor", value: "Ground")], "Floor: Ground"),
        ("many fields joined by new lines in order", [
            OrderAdditionalCheckoutField.fake().copy(label: "Floor", value: "Ground"),
            OrderAdditionalCheckoutField.fake().copy(label: "Gate code", value: "1234")
        ], "Floor: Ground\nGate code: 1234")
    ] as [(String, [OrderAdditionalCheckoutField], String?)])
    func test_lines_when_fields_are_passed_then_returns_label_value_lines_or_nil(label: String,
                                                                                 fields: [OrderAdditionalCheckoutField],
                                                                                 expected: String?) {
        // When
        let lines = AdditionalCheckoutFieldsFormatter.lines(for: fields)

        // Then
        #expect(lines == expected)
    }
}
