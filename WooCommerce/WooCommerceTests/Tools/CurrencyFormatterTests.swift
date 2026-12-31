import XCTest
@testable import WooCommerce
@testable import Networking
import Yosemite
import WooFoundation

/// Currency Formatter Tests - Decimals
///
class CurrencyFormatterTests: XCTestCase {
    private let sampleLocale = Locale(identifier: "en")

    /// Decoded once per class: `SiteSetting` is an immutable value, while each test still gets its own `CurrencySettings`.
    private static let sampleSiteSettings = setUpSampleSiteSettings()

    private lazy var sampleCurrencySettings = CurrencySettings(siteSettings: Self.sampleSiteSettings)

    /// Sample Site Settings
    ///
    private static func setUpSampleSiteSettings() -> [SiteSetting] {
        let settings = mapLoadGeneralSiteSettingsResponse()
        var siteSettings: [SiteSetting] = []

        siteSettings.append(settings[14])
        siteSettings.append(settings[15])
        siteSettings.append(settings[16])
        siteSettings.append(settings[17])
        siteSettings.append(settings[18])

        return siteSettings
    }

    /// Verifies that the string value returns an accurate decimal value
    ///
    func testStringReturnsDecimal() {
        let stringValue = "9.99"
        let expectedResult = NSDecimalNumber(string: stringValue)

        let converted = CurrencyFormatter(currencySettings: sampleCurrencySettings).convertToDecimal(stringValue)

        // check the formatted decimal exists
        guard let actualResult = converted else {
            XCTFail()
            return
        }

        // check the decimal type
        XCTAssertTrue(actualResult.isKind(of: NSDecimalNumber.self))

        // check the decimal value
        XCTAssertEqual(expectedResult, actualResult)
    }

    /// Verifies that the Arabic string value returns an accurate decimal value
    ///
    func test_arabic_numerals_return_decimal() {
        // Given
        let stringValue = "٤٥,٤١"
        let expectedResult = NSDecimalNumber(string: "45.41")

        // When
        let converted = CurrencyFormatter(currencySettings: sampleCurrencySettings).convertToDecimal(stringValue)

        // Then
        // check the formatted decimal exists
        guard let actualResult = converted else {
            XCTFail()
            return
        }

        // check the decimal type
        XCTAssertTrue(actualResult.isKind(of: NSDecimalNumber.self))

        // check the decimal value
        assertEqual(expectedResult, actualResult)
    }

    func test_convertToDecimal_when_string_has_persian_digits_then_returns_their_decimal_value() {
        // Given
        let formatter = CurrencyFormatter(currencySettings: sampleCurrencySettings)

        // When
        let wholeNumber = formatter.convertToDecimal("۱۰")
        let fractionalNumber = formatter.convertToDecimal("۴۵,۴۱")

        // Then
        XCTAssertEqual(wholeNumber, NSDecimalNumber(string: "10"))
        XCTAssertEqual(fractionalNumber, NSDecimalNumber(string: "45.41"))
    }

    /// This is where a float-to-decimal unit test would go.
    /// It's not here because we don't allow using floats for currency.
    /// Be Responsible. Friends don't let friends use `float` or `double` for currency.


    /// Verifies that the formatted decimal value is NOT rounded
    ///
    func testStringValueIsNotRoundedDecimal() {
        let stringValue = "9.9999"
        let expectedResult = NSDecimalNumber(string: stringValue)

        let actualResult = CurrencyFormatter(currencySettings: sampleCurrencySettings).convertToDecimal(stringValue)
        XCTAssertEqual(expectedResult, actualResult)
    }

    /// Verifies that the decimal separator is localized
    ///
    func testDecimalSeparatorIsLocalized() {
        let separator = ","
        let stringValue = "1.17"
        let expectedResult = "1,17"
        let converted = CurrencyFormatter(currencySettings: sampleCurrencySettings).convertToDecimal(stringValue)

        guard let convertedDecimal = converted else {
            XCTFail()
            return
        }

        let actualResult = CurrencyFormatter(currencySettings: sampleCurrencySettings).localize(convertedDecimal, decimalSeparator: separator)

        XCTAssertEqual(expectedResult, actualResult)
    }

    /// Verifies that bad data doesn't get converted into a decimal
    ///
    func testBadDataInStringDoesNotConvertToDecimal() {
        let badInput = "~HUKh*(&Y3HkJ8"
        let actualResult = CurrencyFormatter(currencySettings: sampleCurrencySettings).convertToDecimal(badInput)

        XCTAssertNil(actualResult)
    }

    func test_formatAmount_when_zero_input_then_zero_result() {
        let zeroInput = Decimal.zero
        let result = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatAmount(zeroInput)

        XCTAssertEqual(result, "$0.00")
    }

    func test_formatAmount_when_non_numeric_input_then_zero_result() {
        let nonNumericInput = "-"
        let result = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatAmount(nonNumericInput)

        XCTAssertEqual(result, "$0.00")
    }

    /// Verifies that negative numbers are successfully converted into a decimal
    ///
    func testNegativeNumbersSuccessfullyConvertToDecimal() {
        let negativeNumber = "-81346.45"
        let expectedResult = NSDecimalNumber(string: negativeNumber)
        let actualResult = CurrencyFormatter(currencySettings: sampleCurrencySettings).convertToDecimal(negativeNumber)

        XCTAssertEqual(expectedResult, actualResult)
    }


    // MARK: - Thousand Separator Unit Tests


    /// Verifies that the thousand separator is localized to a comma
    ///
    func testThousandSeparatorIsLocalizedToComma() {
        let comma = ","
        let stringValue = "1204.67"
        let expectedResult = "1,204.67"

        let convertedDecimal = CurrencyFormatter(currencySettings: sampleCurrencySettings).convertToDecimal(stringValue)

        guard let decimal = convertedDecimal else {
            XCTFail()
            return
        }

        let formattedString = CurrencyFormatter(currencySettings: sampleCurrencySettings).localize(decimal, groupingSeparator: comma)
        guard let actualResult = formattedString else {
            XCTFail()
            return
        }

        XCTAssertEqual(expectedResult, actualResult)
    }

    /// Verifies that the result string is accurate when a blank string is entered for the thousand separator
    ///
    func testThousandSeparatorIsLocalizedToBlankString() {
        let decimalSeparator = "."
        let thousandSeparator = ""
        let stringValue = "1204.67"
        let expectedResult = "1204.67"

        let convertedDecimal = CurrencyFormatter(currencySettings: sampleCurrencySettings).convertToDecimal(stringValue)
        guard let decimal = convertedDecimal else {
            XCTFail()
            return
        }

        let localizedAmount = CurrencyFormatter(currencySettings: sampleCurrencySettings).localize(decimal,
                                                                                                   decimalSeparator: decimalSeparator,
                                                                                                   groupingSeparator: thousandSeparator)

        guard let actualResult = localizedAmount else {
            XCTFail()
            return
        }

        XCTAssertEqual(expectedResult, actualResult)
    }

    /// Verifies that the decimal separator is properly applied after thousands separator
    ///
    func testCommaDecimalSeparatorAfterCommaThousandSeparatorWasApplied() {
        let separator = ","
        let stringValue = "45958320.97"
        let expectedResult = "45,958,320,97"

        let converted = CurrencyFormatter(currencySettings: sampleCurrencySettings).convertToDecimal(stringValue)
        guard let convertedDecimal = converted else {
            XCTFail()
            return
        }

        let position = 2
        let localizedAmount = CurrencyFormatter(currencySettings: sampleCurrencySettings).localize(convertedDecimal,
                                                                                                   decimalSeparator: separator,
                                                                                                   fractionDigits: position,
                                                                                                   groupingSeparator: separator)
        guard let actualResult = localizedAmount else {
            XCTFail()
            return
        }

        XCTAssertEqual(expectedResult, actualResult)
    }

    /// Verifies decimal places are correct after localize methods have been applied
    ///
    func testDecimalPlacesAfterLocalizeThousandAndLocalizeDecimalFormattingWasApplied() {
        let position = 3
        let separator = ","
        let stringValue = "45958320.97"
        let expectedResult = "45,958,320,970"

        let converted = CurrencyFormatter(currencySettings: sampleCurrencySettings).convertToDecimal(stringValue)
        guard let convertedDecimal = converted else {
            XCTFail()
            return
        }

        let formattedAmount = CurrencyFormatter(currencySettings: sampleCurrencySettings).localize(convertedDecimal,
                                                                                                   decimalSeparator: separator,
                                                                                                   fractionDigits: position,
                                                                                                   groupingSeparator: separator)

        guard let actualResult = formattedAmount else {
            XCTFail()
            return
        }

        XCTAssertEqual(expectedResult, actualResult)
    }


    // MARK: - Currency Formatting Unit Tests


    /// Verifies that user's full currency preferences are applied using a string as the raw value
    ///
    func testCompleteCurrencyFormattingRespectsUserRulesUsingStringValue() {
        let decimalSeparator = ","
        let thousandSeparator = "."
        let decimalPosition = 3
        let currencyPosition = CurrencySettings.CurrencyPosition.rightSpace
        let currencyCode = CurrencyCode.GBP
        let stringAmount = "-7867818684.64"
        let expectedResult = "-7.867.818.684,640 £"

        let locale = sampleLocale
        let decimal = CurrencyFormatter(currencySettings: sampleCurrencySettings).convertToDecimal(stringAmount, locale: locale)
        guard let decimalAmount = decimal else {
            XCTFail("Error: invalid string amount. Cannot convert to decimal.")
            return
        }

        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .localize(decimalAmount,
                      decimalSeparator: decimalSeparator,
                      fractionDigits: decimalPosition,
                      groupingSeparator: thousandSeparator)

        guard let localizedAmount = amount else {
            XCTFail()
            return
        }

        let symbol = sampleCurrencySettings.symbol(from: currencyCode)
        let isNegative = decimalAmount.isNegative()
        let actualResult = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .formatCurrency(using: localizedAmount,
                            currencyPosition: currencyPosition,
                            currencySymbol: symbol,
                            isNegative: isNegative,
                            locale: locale)

        XCTAssertEqual(expectedResult, actualResult)
    }

    /// Verifies that user's full currency preferences are applied using a NSDecimalNumber as the raw value
    ///
    func testCompleteCurrencyFormattingRespectsUserRulesUsingDecimalValue() {
        let decimalSeparator = ","
        let thousandSeparator = "."
        let decimalPosition = 3
        let currencyPosition = CurrencySettings.CurrencyPosition.rightSpace
        let currencyCode = CurrencyCode.GBP
        let decimalAmount = NSDecimalNumber(floatLiteral: -7867818684.64)
        let expectedResult = "-7.867.818.684,640 £"

        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .localize(decimalAmount,
                      decimalSeparator: decimalSeparator,
                      fractionDigits: decimalPosition,
                      groupingSeparator: thousandSeparator)

        guard let localizedAmount = amount else {
            XCTFail()
            return
        }

        let symbol = sampleCurrencySettings.symbol(from: currencyCode)
        let isNegative = decimalAmount.isNegative()
        let locale = sampleLocale
        let actualResult = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .formatCurrency(using: localizedAmount,
                            currencyPosition: currencyPosition,
                            currencySymbol: symbol,
                            isNegative: isNegative,
                            locale: locale)

        XCTAssertEqual(expectedResult, actualResult)
    }

    /// This use case is for the y-axis values in the dashboard charts.
    func testFormattingANegativeValueInHumanReadableString() {
        let currencyPosition = CurrencySettings.CurrencyPosition.rightSpace
        let currencyCode = CurrencyCode.GBP
        let value = Double(-7867818684.64)
        let stringAmount = value.humanReadableString()
        let expectedResult = "-7.9b £"

        let symbol = sampleCurrencySettings.symbol(from: currencyCode)
        let isNegative = true
        let actualResult = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .formatCurrency(using: stringAmount,
                            currencyPosition: currencyPosition,
                            currencySymbol: symbol,
                            isNegative: isNegative,
                            locale: sampleLocale)

        XCTAssertEqual(expectedResult, actualResult)
    }

    func test_formatCurrency_when_locale_is_ltr_and_currency_symbol_is_rtl_then_keeps_negative_amount_ltr() {
        // Given
        let currencyPosition = CurrencySettings.CurrencyPosition.right
        let currencyCode = CurrencyCode.QAR
        let amount = "1,234.56"
        let symbol = sampleCurrencySettings.symbol(from: currencyCode)
        let rightToLeftMark = "\u{200F}"
        let leftToRightIsolate = "\u{2066}"
        let popDirectionalIsolate = "\u{2069}"

        // When
        let actualResult = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .formatCurrency(using: amount,
                            currencyPosition: currencyPosition,
                            currencySymbol: symbol,
                            isNegative: true,
                            locale: Locale(identifier: "en_GB"))

        // Then
        XCTAssertEqual("\(rightToLeftMark)\(leftToRightIsolate)-1,234.56\(popDirectionalIsolate)\(symbol)", actualResult)
    }

    func test_formatCurrency_when_locale_is_rtl_and_currency_symbol_is_ltr_then_keeps_negative_amount_ltr() {
        // Given
        let currencyPosition = CurrencySettings.CurrencyPosition.right
        let currencyCode = CurrencyCode.USD
        let amount = "1,234.56"
        let symbol = sampleCurrencySettings.symbol(from: currencyCode)
        let leftToRightMark = "\u{200E}"

        // When
        let actualResult = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .formatCurrency(using: amount,
                            currencyPosition: currencyPosition,
                            currencySymbol: symbol,
                            isNegative: true,
                            locale: Locale(identifier: "ar"))

        // Then
        XCTAssertEqual("\(leftToRightMark)-1,234.56\(symbol)", actualResult)
    }

    func test_formatAmount_when_locale_is_arabic_then_keeps_store_currency_position() {
        // Given
        let settings = CurrencySettings(currencyCode: .QAR,
                                        currencyPosition: .rightSpace,
                                        thousandSeparator: ",",
                                        decimalSeparator: ".",
                                        numberOfDecimals: 2)
        let formatter = CurrencyFormatter(currencySettings: settings)
        let rightToLeftMark = "\u{200F}"
        let leftToRightIsolate = "\u{2066}"
        let popDirectionalIsolate = "\u{2069}"

        // When
        let actualResult = formatter.formatAmount(NSDecimalNumber(string: "1234.56"),
                                                  locale: Locale(identifier: "ar"),
                                                  isNegative: true)

        // Then
        XCTAssertEqual("\(rightToLeftMark)\(leftToRightIsolate)-1,234.56\(popDirectionalIsolate) \(settings.currencySymbol)", actualResult)
    }

    func test_formatAmount_when_currency_symbol_is_rtl_and_thousand_separator_is_space_then_groups_digits_with_no_break_space() {
        // Given
        let settings = CurrencySettings(currencyCode: .DZD,
                                        currencyPosition: .leftSpace,
                                        thousandSeparator: " ",
                                        decimalSeparator: ",",
                                        numberOfDecimals: 2)
        let formatter = CurrencyFormatter(currencySettings: settings)
        let noBreakSpace = "\u{00a0}"

        // When
        let actualResult = formatter.formatAmount(NSDecimalNumber(string: "1234567.89"), locale: Locale(identifier: "en_DZ"))

        // Then
        let expectedAmount = ["1", "234", "567,89"].joined(separator: noBreakSpace)
        XCTAssertEqual("\(settings.currencySymbol)\(noBreakSpace)\(expectedAmount)", actualResult)
    }

    func test_formatAmount_when_currency_symbol_is_ltr_and_thousand_separator_is_space_then_groups_digits_with_no_break_space() {
        // Given
        let settings = CurrencySettings(currencyCode: .EUR,
                                        currencyPosition: .rightSpace,
                                        thousandSeparator: " ",
                                        decimalSeparator: ",",
                                        numberOfDecimals: 2)
        let formatter = CurrencyFormatter(currencySettings: settings)
        let noBreakSpace = "\u{00a0}"

        // When
        let actualResult = formatter.formatAmount(NSDecimalNumber(string: "9000"), locale: Locale(identifier: "ar"))

        // Then
        XCTAssertEqual("9\(noBreakSpace)000,00\(noBreakSpace)\(settings.currencySymbol)", actualResult)
    }

    func test_formatAmount_when_amount_is_negative_and_thousand_separator_is_space_then_groups_digits_with_no_break_space() {
        // Given
        let settings = CurrencySettings(currencyCode: .DZD,
                                        currencyPosition: .leftSpace,
                                        thousandSeparator: " ",
                                        decimalSeparator: ",",
                                        numberOfDecimals: 2)
        let formatter = CurrencyFormatter(currencySettings: settings)
        let rightToLeftMark = "\u{200F}"
        let leftToRightIsolate = "\u{2066}"
        let popDirectionalIsolate = "\u{2069}"
        let noBreakSpace = "\u{00a0}"

        // When
        let actualResult = formatter.formatAmount(NSDecimalNumber(string: "-9000"), locale: Locale(identifier: "en_DZ"))

        // Then
        let expectedAmount = "\(leftToRightIsolate)-9\(noBreakSpace)000,00\(popDirectionalIsolate)"
        XCTAssertEqual("\(rightToLeftMark)\(settings.currencySymbol)\(noBreakSpace)\(expectedAmount)", actualResult)
    }

    /// Guards against isolating positive amounts again: formatted amounts are parsed back by price fields,
    /// and a directional isolate makes them an invalid number.
    func test_formatCurrency_when_currency_symbol_is_rtl_then_positive_amount_is_not_wrapped_in_directional_isolates() {
        // Given
        let symbol = sampleCurrencySettings.symbol(from: .QAR)

        // When
        let actualResult = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .formatCurrency(using: "1,234.56",
                            currencyPosition: .right,
                            currencySymbol: symbol,
                            isNegative: false,
                            locale: Locale(identifier: "en_GB"))

        // Then
        XCTAssertEqual("1,234.56\(symbol)", actualResult)
    }

    // MARK: - Human readable formatter tests


    func testFormatHumanReadableWithRoundingWorksUsingSmallDecimalValue() {
        // Create a "standard" set of currency settings for the human readable formatter tests
        let formatter = CurrencyFormatter(currencySettings: sampleCurrencySettings)

        let inputValue = "97.64"
        let expectedResult = "$97"
        let locale = sampleLocale
        let amount = formatter.formatHumanReadableAmount(inputValue, with: "USD", locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWorksUsingSmallDecimalValue() {
        let inputValue = "97.64"
        let expectedResult = "$97.64"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .formatHumanReadableAmount(inputValue,
                                       roundSmallNumbers: false,
                                       locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWithRoundingWorksUsingSmallDecimalValueAndSpecificCountryCode() {
        let inputValue = "97.64"
        let expectedResult = "£97"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatHumanReadableAmount(inputValue, with: "GBP", locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWorksUsingSmallDecimalValueAndSpecificCountryCode() {
        let inputValue = "97.64"
        let expectedResult = "£97.64"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .formatHumanReadableAmount(inputValue,
                                       with: "GBP",
                                       roundSmallNumbers: false,
                                       locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWorksUsingLowerCaseCountryCode() {
        let inputValue = "105.01"
        let expectedResult = "£105.01"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .formatHumanReadableAmount(inputValue,
                                       with: "gbp",
                                       roundSmallNumbers: false,
                                       locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWithRoundingWorksUsingSmallNegativeDecimalValue() {
        let inputValue = "-76.64"
        let expectedResult = "-$76"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatHumanReadableAmount(inputValue, locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWorksUsingSmallNegativeDecimalValue() {
        let inputValue = "-7.64"
        let expectedResult = "-$7.64"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatHumanReadableAmount(inputValue, roundSmallNumbers: false, locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWithRoundingWorksUsingSmallNegativeDecimalValueAndSpecificCountryCode() {
        let inputValue = "-7.64"
        let expectedResult = "-£7"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatHumanReadableAmount(inputValue, with: "GBP", locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWorksUsingSmallNegativeDecimalValueAndSpecificCountryCode() {
        let inputValue = "-7.64"
        let expectedResult = "-£7.64"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings)
            .formatHumanReadableAmount(inputValue,
                                       with: "GBP",
                                       roundSmallNumbers: false,
                                       locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWorksUsingLargeDecimalValue() {
        let inputValue = "7867818684.64"
        let expectedResult = "$7.9b"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatHumanReadableAmount(inputValue, locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWorksUsingLargeNegativeDecimalValue() {
        let inputValue = "-7867818684.64"
        let expectedResult = "-$7.9b"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatHumanReadableAmount(inputValue, with: "USD", locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWorksUsingLargeDecimalValueAndSpecificCountryCode() {
        let inputValue = "7867818684.64"
        let expectedResult = "£7.9b"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatHumanReadableAmount(inputValue, with: "GBP", locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWorksWithNSDecimalNumberInput() {
        let inputValue: NSDecimalNumber = 7867818684.64
        let expectedResult = "£7.9b"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatHumanReadableAmount(inputValue, with: "GBP", locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWorksWithDecimalNumberInput() {
        let inputValue: Decimal = -7867818684.64
        let expectedResult = "-£7.9b"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatHumanReadableAmount(inputValue, with: "GBP", locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatHumanReadableWorksUsingLargeNegativeDecimalValueAndSpecificCountryCode() {
        let inputValue = "-7867818684.64"
        let expectedResult = "-£7.9b"
        let locale = sampleLocale
        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatHumanReadableAmount(inputValue, with: "GBP", locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    // MARK: - Format Amount tests

    func testFormatAmountUsingDecimalValueWithPointSeparator() {
        let inputValue = "13.21"
        let expectedResult = "$13" + sampleCurrencySettings.decimalSeparator + "21"
        let locale = sampleLocale

        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatAmount(inputValue, with: "USD", locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    func testFormatAmountUsingDecimalValueWithCommaSeparator() {
        let inputValue = "13,21"
        let expectedResult = "$13" + sampleCurrencySettings.decimalSeparator + "21"
        let locale = sampleLocale

        let amount = CurrencyFormatter(currencySettings: sampleCurrencySettings).formatAmount(inputValue, with: "USD", locale: locale)
        XCTAssertEqual(amount, expectedResult)
    }

    // MARK: - Currency code annotation for non-default currencies

    func test_formatAmount_annotating_when_currency_matches_store_default_then_does_not_append_code() {
        // Given
        let usdStore = CurrencySettings() // defaults to USD
        let formatter = CurrencyFormatter(currencySettings: usdStore)

        // When
        let formatted = formatter.formatAmount("10.00", with: "USD", annotatingNonDefaultCurrencyCode: true, locale: sampleLocale)

        // Then
        XCTAssertEqual(formatted, "$10.00")
    }

    func test_formatAmount_annotating_when_currency_differs_from_store_default_then_appends_code() {
        // Given
        let usdStore = CurrencySettings() // defaults to USD
        let formatter = CurrencyFormatter(currencySettings: usdStore)

        // When
        let formatted = formatter.formatAmount("10.00", with: "CAD", annotatingNonDefaultCurrencyCode: true, locale: sampleLocale)

        // Then — same "$" symbol, disambiguated with the ISO code
        XCTAssertEqual(formatted, "$10.00\u{00a0}CAD")
    }

    func test_formatAmount_annotating_when_currency_code_is_lowercased_then_matches_and_appends_uppercased_code() {
        // Given
        let usdStore = CurrencySettings() // defaults to USD
        let formatter = CurrencyFormatter(currencySettings: usdStore)

        // When
        let formatted = formatter.formatAmount("10.00", with: "cad", annotatingNonDefaultCurrencyCode: true, locale: sampleLocale)

        // Then
        XCTAssertEqual(formatted, "$10.00\u{00a0}CAD")
    }

    func test_formatAmount_annotating_when_annotation_is_disabled_then_does_not_append_code() {
        // Given
        let usdStore = CurrencySettings() // defaults to USD
        let formatter = CurrencyFormatter(currencySettings: usdStore)

        // When
        let formatted = formatter.formatAmount("10.00", with: "CAD", annotatingNonDefaultCurrencyCode: false, locale: sampleLocale)

        // Then
        XCTAssertEqual(formatted, "$10.00")
    }

    func test_formatAmount_annotating_when_currency_code_is_unrecognized_then_returns_amount_without_code() {
        // Given
        let usdStore = CurrencySettings() // defaults to USD
        let formatter = CurrencyFormatter(currencySettings: usdStore)

        // When
        let formatted = formatter.formatAmount("10.00", with: "ZZZ", annotatingNonDefaultCurrencyCode: true, locale: sampleLocale)

        // Then — an unrecognized code is ignored (falls back to the store symbol), no annotation appended
        XCTAssertEqual(formatted, "$10.00")
    }

    func test_formatAmount_annotating_when_amount_is_negative_and_currency_differs_then_appends_code_after_amount() {
        // Given
        let usdStore = CurrencySettings() // defaults to USD
        let formatter = CurrencyFormatter(currencySettings: usdStore)

        // When
        let formatted = formatter.formatAmount("-10.00", with: "CAD", annotatingNonDefaultCurrencyCode: true, locale: sampleLocale)

        // Then
        XCTAssertEqual(formatted, "-$10.00\u{00a0}CAD")
    }
}

extension CurrencyFormatterTests {
    /// Returns the SiteSettings output upon receiving `filename` (Data Encoded)
    ///
    static func mapGeneralSettings(from filename: String) -> [SiteSetting] {
        guard let response = Loader.contentsOf(filename) else {
            return []
        }

        return try! SiteSettingsMapper(siteID: 123, settingsGroup: SiteSettingGroup.general).map(response: response)
    }

    /// Returns the OrderNotesMapper output upon receiving `settings-general`
    ///
    static func mapLoadGeneralSiteSettingsResponse() -> [SiteSetting] {
        return mapGeneralSettings(from: "settings-general")
    }
}
