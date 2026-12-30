import XCTest
import WooFoundation
@testable import WooCommerce

final class CouponAmountInputFormatterTests: XCTestCase {
    private let formatter = CouponAmountInputFormatter()

    // MARK: test cases for `isValid(input:)`

    func test_empty_input_is_not_valid() {
        let input = ""
        XCTAssertFalse(formatter.isValid(input: input))
    }

    func test_alphanumeric_input_is_not_valid() {
        let input = "06two"
        XCTAssertFalse(formatter.isValid(input: input))
    }

    func test_decimal_input_with_point_is_valid() {
        let input = "9990.52"
        XCTAssertTrue(formatter.isValid(input: input))
    }

    func test_decimal_input_with_comma_is_valid() {
        let input = "9990,52"
        XCTAssertTrue(formatter.isValid(input: input))
    }

    func test_trailing_point_input_is_valid() {
        let input = "9990."
        XCTAssertTrue(formatter.isValid(input: input))
    }

    func test_leading_point_input_is_invalid() {
        let input = "."
        XCTAssertFalse(formatter.isValid(input: input))
    }

    func test_leading_comma_input_is_invalid() {
        let input = ","
        XCTAssertFalse(formatter.isValid(input: input))
    }

    func test_big_price_input_with_thousand_separators() {
        let input = "189,293,891,203.20"
        XCTAssertTrue(formatter.isValid(input: input))
    }

    // MARK: test cases for `format(input:)`

    func test_formatting_empty_input() {
        let input = ""
        XCTAssertEqual(formatter.format(input: input), "")
    }

    func test_formatting_zero_input() {
        let input = "0"
        XCTAssertEqual(formatter.format(input: input), "0")
    }

    func test_formatting_input_with_leading_zeros() {
        let currencySettings = CurrencySettings(currencyCode: .USD,
                                                currencyPosition: .leftSpace,
                                                thousandSeparator: "",
                                                decimalSeparator: ".",
                                                numberOfDecimals: 3)
        let formatter = CouponAmountInputFormatter(currencySettings: currencySettings)

        let input = "00123.91"
        XCTAssertEqual(formatter.format(input: input), "123.91")
    }

    func test_formatting_decimal_input_with_point() {
        let currencySettings = CurrencySettings(currencyCode: .USD,
                                                currencyPosition: .leftSpace,
                                                thousandSeparator: "",
                                                decimalSeparator: ".",
                                                numberOfDecimals: 3)
        let formatter = CouponAmountInputFormatter(currencySettings: currencySettings)

        let input = "0.314"
        XCTAssertEqual(formatter.format(input: input), "0.314")
    }

    func test_formatting_decimal_input_with_comma() {
        let currencySettings = CurrencySettings(currencyCode: .USD,
                                                currencyPosition: .leftSpace,
                                                thousandSeparator: "",
                                                decimalSeparator: ".",
                                                numberOfDecimals: 3)
        let formatter = CouponAmountInputFormatter(currencySettings: currencySettings)

        let input = "0,314"
        XCTAssertEqual(formatter.format(input: input), "0.314")
    }

    func test_formatting_integer_input() {
        let input = "314200"
        XCTAssertEqual(formatter.format(input: input), "314200")
    }

    func test_formatting_big_price_input() {
        let currencySettings = CurrencySettings(currencyCode: .USD,
                                                currencyPosition: .leftSpace,
                                                thousandSeparator: "",
                                                decimalSeparator: ".",
                                                numberOfDecimals: 3)
        let formatter = CouponAmountInputFormatter(currencySettings: currencySettings)

        let input = "189293891203.20"
        XCTAssertEqual(formatter.format(input: input), "189293891203.20")
    }

    func test_formatting_big_price_input_with_thousand_separators() {
        let currencySettings = CurrencySettings(currencyCode: .USD,
                                                currencyPosition: .leftSpace,
                                                thousandSeparator: "",
                                                decimalSeparator: ".",
                                                numberOfDecimals: 3)
        let formatter = CouponAmountInputFormatter(currencySettings: currencySettings)

        let input = "189,293,891,203.20"
        XCTAssertEqual(formatter.format(input: input), "189293891203.20")
    }

    func test_formatting_trims_decimals_to_the_store_number_of_decimals() {
        let formatter = CouponAmountInputFormatter(currencySettings: makeCurrencySettings(numberOfDecimals: 2))

        XCTAssertEqual(formatter.format(input: "1.2345"), "1.23")
        XCTAssertEqual(formatter.format(input: "1.23"), "1.23")
        XCTAssertEqual(formatter.format(input: "1.2"), "1.2")
        XCTAssertEqual(formatter.format(input: "1."), "1.")
    }

    func test_formatting_trims_decimals_with_comma_as_store_decimal_separator() {
        let formatter = CouponAmountInputFormatter(currencySettings: makeCurrencySettings(decimalSeparator: ",", numberOfDecimals: 2))

        XCTAssertEqual(formatter.format(input: "1.2345"), "1,23")
        XCTAssertEqual(formatter.format(input: "1,2345"), "1,23")
    }

    func test_typing_decimals_does_not_change_the_integer_part_when_store_has_no_decimals() {
        let formatter = CouponAmountInputFormatter(currencySettings: makeCurrencySettings(numberOfDecimals: 0))

        // Formats the text after each typed character, like the text field does.
        let result = "10.5".reduce(into: "") { text, character in
            text = formatter.format(input: text + String(character))
        }

        XCTAssertEqual(result, "10.")
        XCTAssertEqual(formatter.value(from: result), NSNumber(value: 10))
    }

    func test_formatting_keeps_saved_amount_until_it_is_edited() {
        let formatter = CouponAmountInputFormatter(currencySettings: makeCurrencySettings(numberOfDecimals: 0), savedAmount: "10.50")

        XCTAssertEqual(formatter.format(input: "10.50"), "10.50")
        XCTAssertEqual(formatter.format(input: "10.5"), "10.")
        XCTAssertEqual(formatter.format(input: "20.50"), "20.")
    }

    func test_formatting_keeps_saved_amount_with_comma_as_store_decimal_separator() {
        let formatter = CouponAmountInputFormatter(currencySettings: makeCurrencySettings(decimalSeparator: ",", numberOfDecimals: 0),
                                                   savedAmount: "10.50")

        XCTAssertEqual(formatter.format(input: "10.50"), "10,50")
        XCTAssertEqual(formatter.format(input: "10,50"), "10,50")
    }

    func test_formatting_keeps_all_decimals_when_decimals_are_not_limited() {
        let formatter = CouponAmountInputFormatter(currencySettings: makeCurrencySettings(numberOfDecimals: 0), limitsDecimals: false)

        XCTAssertEqual(formatter.format(input: "12.345"), "12.345")
    }

    func test_value_is_correct() {
        // When
        let pointValue = "0.00"

        // Then
        XCTAssertEqual(formatter.value(from: pointValue), NSNumber(value: 0))

        // When
        let commaValue = "0,00"

        // Then
        XCTAssertEqual(formatter.value(from: commaValue), NSNumber(value: 0))

        // When
        let noSeparatorValue = "000"

        // Then
        XCTAssertEqual(formatter.value(from: noSeparatorValue), NSNumber(value: 0))

        // When
        let emptyValue = ""

        // Then
        XCTAssertEqual(formatter.value(from: emptyValue), NSNumber(value: 0))
    }

    private func makeCurrencySettings(decimalSeparator: String = ".", numberOfDecimals: Int) -> CurrencySettings {
        CurrencySettings(currencyCode: .USD,
                         currencyPosition: .leftSpace,
                         thousandSeparator: "",
                         decimalSeparator: decimalSeparator,
                         numberOfDecimals: numberOfDecimals)
    }
}
