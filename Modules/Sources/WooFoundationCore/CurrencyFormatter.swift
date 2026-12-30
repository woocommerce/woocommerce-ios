import Foundation

// MARK: - Manual currency formatting
//
public class CurrencyFormatter {
    private let currencySettings: CurrencySettings

    public init(currencySettings: CurrencySettings) {
        self.currencySettings = currencySettings
    }

    /// Returns a decimal value from a given API amount string.
    /// - Parameters:
    ///   - stringValue: the string received from the API
    ///   - locale: the locale that the currency string is based on.
    ///
    /// Caution – this function is flawed, and should not be used for user input, or any string other than an API amount.
    /// It may appear to work (e.g. removing the currency symbol, using `.` as the decimal separator, but it can't cope with arbitrary currency strings.
    ///
    /// For example, this will fail:
    ///
    /// ```
    /// let input = "$1,000.00"
    /// let formatted = currencyFormatter.convertToDecimal(input)
    ///
    /// print(String(decimal: formatted)) // 1
    /// ```
    ///
    /// or, if done for a store which doesn't use `$`, it will print nil.
    ///
    /// Fixing this will take time to do correctly. For more correctness, rely on built-in formatters, which are less convenient but more correct.
    /// See https://github.com/woocommerce/woocommerce-ios/issues/13829 for discussion and further work to fix this.
    public func convertToDecimal(_ stringValue: String, locale: Locale = .current) -> NSDecimalNumber? {

        // `.toLatin` alone leaves combining marks on Persian digits.
        let asciiDigitsValue = stringValue.withASCIIDigits
        let latinValue = asciiDigitsValue.applyingTransform(StringTransform.toLatin, reverse: false) ?? asciiDigitsValue

        // NSDecimalNumber use by default the local decimal separator to evaluate a decimal amount.
        // We substitute the current decimal separator with the locale decimal separator.
        let localeDecimalSeparator = locale.decimalSeparator ?? currencySettings.decimalSeparator
        var newStringValue = latinValue.replacingOccurrences(of: ",", with: localeDecimalSeparator)
        newStringValue = newStringValue.replacingOccurrences(of: ".", with: localeDecimalSeparator)

        // Removes the currency symbol, if any.
        let currencyCode = currencySettings.currencyCode
        let unit = currencySettings.symbol(from: currencyCode)
        newStringValue = newStringValue.replacingOccurrences(of: unit, with: "")

        let decimalValue = NSDecimalNumber(string: newStringValue, locale: locale)

        guard decimalValue != NSDecimalNumber.notANumber else {
            DDLogError("Error: string input is not a number: \(stringValue)")
            return nil
        }

        return decimalValue
    }

    /// Returns a formatted string for the amount. Does not contain currency symbol.
    /// - Parameters:
    ///     - decimal: a valid NSDecimalNumber, preferably converted using `convertToDecimal()`
    ///     - decimalSeparator: a string representing the user's preferred decimal symbol
    ///     - fractionDigits: how many fraction digits do we want to show
    ///     - groupingSeparator: a string representing the user's preferred thousand symbol*
    ///       *Assumes thousands grouped by 3, because a user can't indicate a preference and it's a majority default.
    ///       Note this assumption will be wrong for India.
    ///
    public func localize(_ decimalAmount: NSDecimalNumber,
                         decimalSeparator: String? = ".",
                         fractionDigits: Int = 2,
                         groupingSeparator: String? = ",") -> String? {

        // If the decimal amount is negative, change it to a positive.
        // We'll add our own custom negative sign in `formatAmount(with:)`
        let absoluteAmount = decimalAmount.isNegative() ? decimalAmount.multiplying(by: -1) : decimalAmount

        let numberFormatter = NumberFormatter()
        numberFormatter.usesGroupingSeparator = true
        numberFormatter.groupingSeparator = groupingSeparator
        numberFormatter.decimalSeparator = decimalSeparator
        numberFormatter.groupingSize = 3
        numberFormatter.formatterBehavior = .behavior10_4
        numberFormatter.numberStyle = .decimal
        numberFormatter.generatesDecimalNumbers = true
        numberFormatter.minimumFractionDigits = fractionDigits
        numberFormatter.maximumFractionDigits = fractionDigits
        numberFormatter.roundingMode = .halfUp

        return numberFormatter.string(from: absoluteAmount)
    }

    /// Returns a formatted string for the amount. Does not contain currency symbol.
    /// - Parameters:
    ///     - decimal: a valid Decimal number
    ///     - decimalSeparator: a string representing the user's preferred decimal symbol
    ///     - fractionDigits: how many fraction digits do we want to show
    ///     - groupingSeparator: a string representing the user's preferred thousand symbol*
    ///       *Assumes thousands grouped by 3, because a user can't indicate a preference and it's a majority default.
    ///       Note this assumption will be wrong for India.
    ///
    public func localize(_ decimalAmount: Decimal,
                         decimalSeparator: String? = ".",
                         fractionDigits: Int = 2,
                         groupingSeparator: String? = ",") -> String? {
        localize(decimalAmount as NSDecimalNumber, decimalSeparator: decimalSeparator, fractionDigits: fractionDigits, groupingSeparator: groupingSeparator)
    }

    /// Returns a string that displays the amount using all of the specified currency settings
    /// - Parameters:
    ///     - stringValue: a formatted string, preferably converted using `localize(_:in:with:including:)`.
    ///     - currencyPosition: the currency position enum, either right, left, right_space, or left_space.
    ///     - currencySymbol: the currency symbol as a string, to be used with the amount.
    ///     - isNegative: whether the value is negative or not.
    ///     - locale: Locale used to protect signed numeric values in right-to-left language contexts. Currency order is derived from store settings.
    ///
    public func formatCurrency(using amount: String,
                               currencyPosition position: CurrencySettings.CurrencyPosition,
                               currencySymbol symbol: String,
                               isNegative: Bool,
                               locale: Locale = .current) -> String {
        let space = "\u{00a0}" // unicode equivalent of &nbsp;

        // Remove all occurrences of the minus sign from the string amount.
        // We want to position the minus sign manually.
        //
        // A plain space between digit groups is direction-neutral, so next to a right-to-left currency symbol
        // (like the Algerian dinar's) the groups are reordered: 9 000,00 shows as 000,00 9.
        // A no-break space is a number separator like "." and ",", which keeps the digits in order.
        //
        // This is done for every currency on purpose, not only for right-to-left symbols: the amount looks
        // the same, and it is the space already used between the symbol and the amount.
        let amount = amount
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: space)

        if isNegative && BidirectionalText.containsStrongRightToLeftCharacter(in: symbol) {
            return formatNegativeCurrencyWithStrongRightToLeftSymbol(using: amount,
                                                                     currencyPosition: position,
                                                                     currencySymbol: symbol,
                                                                     space: space)
        }

        let negative = isNegative ? negativePrefix(for: locale) : ""

        switch position {
        case .left:
            return negative + symbol + amount
        case .right:
            return negative + amount + symbol
        case .leftSpace:
            return negative + symbol + space + amount
        case .rightSpace:
            return negative + amount + space + symbol
        }
    }

    private func formatNegativeCurrencyWithStrongRightToLeftSymbol(using amount: String,
                                                                   currencyPosition position: CurrencySettings.CurrencyPosition,
                                                                   currencySymbol symbol: String,
                                                                   space: String) -> String {
        // Preserve the symbol's RTL base direction while keeping the signed Western-number amount together.
        let signedAmount = BidirectionalText.isolateLeftToRight("-\(amount)")

        switch position {
        case .left:
            return BidirectionalText.rightToLeftMark + symbol + signedAmount
        case .right:
            return BidirectionalText.rightToLeftMark + signedAmount + symbol
        case .leftSpace:
            return BidirectionalText.rightToLeftMark + symbol + space + signedAmount
        case .rightSpace:
            return BidirectionalText.rightToLeftMark + signedAmount + space + symbol
        }
    }

    private func negativePrefix(for locale: Locale) -> String {
        guard locale.usesRightToLeftLanguage else {
            return "-"
        }

        return BidirectionalText.leftToRightMark + "-"
    }

    /// Applies currency option settings to the amount (as String) for the given currency.
    ///
    /// - Parameters:
    ///     - amount: a raw string representation of the amount, from the API, with no formatting applied. e.g. "19.87"
    ///     - currency: a 3-letter country code for currencies that are supported in the API. e.g. "USD"
    ///     - locale: the locale that is used to format the currency amount string.
    ///     - isNegative: optional enforce number presentation as negative. e.g "-$19.23"
    ///
    public func formatAmount(_ amount: String,
                             with currency: String? = nil,
                             locale: Locale = .current,
                             isNegative: Bool? = nil) -> String? {
        guard let decimalAmount = convertToDecimal(amount, locale: locale) else {
            return nil
        }

        return formatAmount(decimalAmount,
                            with: currency ?? currencySettings.currencyCode.rawValue,
                            locale: locale,
                            isNegative: isNegative)
    }

    /// Applies currency option settings to the amount (as String) and, when `currency` differs from the
    /// store's default currency, appends its ISO code (e.g. "$10.00 CAD") so that amounts in a non-default
    /// currency are unambiguous.
    ///
    /// Many currencies share the same symbol (USD, CAD, AUD, MXN… all render as "$"), so a bare symbol can't
    /// tell them apart. When `currency` matches the store default this behaves exactly like
    /// `formatAmount(_:with:)`; otherwise the ISO code is appended after the formatted amount.
    ///
    /// - Parameters:
    ///     - amount: a raw string representation of the amount, from the API, with no formatting applied. e.g. "19.87"
    ///     - currency: a 3-letter code for the currency the amount is in. e.g. "CAD"
    ///     - annotatingNonDefaultCurrencyCode: when `true`, appends the ISO code for currencies other than the store default.
    ///     - locale: the locale that is used to format the currency amount string.
    ///
    public func formatAmount(_ amount: String,
                             with currency: String,
                             annotatingNonDefaultCurrencyCode: Bool,
                             locale: Locale = .current) -> String? {
        guard let formattedAmount = formatAmount(amount, with: currency, locale: locale) else {
            return nil
        }

        guard annotatingNonDefaultCurrencyCode,
              let code = CurrencyCode(caseInsensitiveRawValue: currency),
              code != currencySettings.currencyCode else {
            return formattedAmount
        }

        // Non-breaking space keeps the amount and its code together on one line.
        return "\(formattedAmount)\u{00a0}\(code.rawValue)"
    }

    /// Formats the provided `amount` param into a human readable value and applies the currency option
    /// settings for the given currency.
    ///
    /// - Parameters:
    ///   - amount: a NSDecimalNumber representation of the amount, from the API, with no formatting applied. e.g. "19.87"
    ///   - currency: a 3-letter country code for currencies that are supported in the API. e.g. "USD"
    ///   - roundSmallNumbers: if `true`, small numbers are rounded, if `false`, no rounding occurs (defaults to true)
    ///   - locale: the locale that is used to format the currency amount string.
    /// - Returns: a formatted amount string
    ///
    /// For our purposes here, a "small number" is anything in-between -1000 and 1000 (exclusive).
    ///
    /// - Note: This func leverages the formatter from our `NSDecimalNumber` extension.
    ///         See: `NSDecimalNumber+Helpers.swift` for more details.
    ///
    /// Examples with currency code of "USD" (`roundSmallNumbers` is set to `true`):
    ///  - 0 becomes "$0"
    ///  - 198.44 becomes "$198"
    ///  - 198.88 becomes "$198"
    ///  - 999 becomes "$999"
    ///  - 1000 becomes "$1.0k"
    ///  - 5800199.56 becomes "$5.8m"
    ///
    /// Examples with currency code of "USD" (`roundSmallNumbers` is set to `false`):
    ///  - 0 becomes "$0.00"
    ///  - 198.44 becomes "$198.44"
    ///  - 198.88 becomes "$198.88"
    ///  - 999 becomes "$999.00"
    ///  - 1000 becomes "$1.0k"
    ///  - 5800199.56 becomes "$5.8m"
    ///
    public func formatHumanReadableAmount(_ amount: NSDecimalNumber,
                                          with currency: String? = nil,
                                          roundSmallNumbers: Bool = true,
                                          locale: Locale = .current) -> String? {
        let currency = currency ?? currencySettings.currencyCode.rawValue

        let humanReadableAmount = amount.abs().humanReadableString(roundSmallNumbers: roundSmallNumbers)
        if humanReadableAmount == amount.stringValue, roundSmallNumbers == false {
            // The human readable version of amount is the same as the converted param value which means this is a "small"
            // number — format it normally *without* rounding.
            return formatAmount(amount, with: currency, locale: locale)
        }

        // If we are here, the human readable version of the amount param is a "large" number *OR* a small number but rounding has been requested,
        // so let's just put the currency symbol on the correct side of the string with proper spacing (based on the site settings).
        let code = CurrencyCode(rawValue: currency) ?? currencySettings.currencyCode
        let symbol = currencySettings.symbol(from: code)
        let position = currencySettings.currencyPosition
        let isNegative = amount.isNegative()

        return formatCurrency(using: humanReadableAmount,
                              currencyPosition: position,
                              currencySymbol: symbol,
                              isNegative: isNegative,
                              locale: locale)
    }

    /// Formats the provided `stringAmount` param into a human readable value and applies the currency option
    /// settings for the given currency.
    ///
    /// - Parameters:
    ///   - stringAmount: a raw string representation of the amount, from the API, with no formatting applied. e.g. "19.87"
    ///   - currency: a 3-letter country code for currencies that are supported in the API. e.g. "USD"
    ///   - roundSmallNumbers: if `true`, small numbers are rounded, if `false`, no rounding occurs (defaults to true)
    ///   - locale: the locale that is used to format the currency amount string.
    /// - Returns: a formatted amount string
    ///
    public func formatHumanReadableAmount(_ stringAmount: String,
                                          with currency: String? = nil,
                                          roundSmallNumbers: Bool = true,
                                          locale: Locale = .current) -> String? {
        guard let amount = convertToDecimal(stringAmount, locale: locale) else {
            assertionFailure("Cannot convert the amount \"\(stringAmount)\" to decimal value with locale \(locale.identifier)")
            return nil
        }

        return formatHumanReadableAmount(amount, with: currency, roundSmallNumbers: roundSmallNumbers, locale: locale)
    }

    /// Formats the provided `amount` param into a human readable value and applies the currency option
    /// settings for the given currency.
    ///
    /// - Parameters:
    ///   - amount: a Decimal representation of the amount, from the API, with no formatting applied. e.g. "19.87"
    ///   - currency: a 3-letter country code for currencies that are supported in the API. e.g. "USD"
    ///   - roundSmallNumbers: if `true`, small numbers are rounded, if `false`, no rounding occurs (defaults to true)
    ///   - locale: the locale that is used to format the currency amount string.
    /// - Returns: a formatted amount string
    ///
    public func formatHumanReadableAmount(_ amount: Decimal,
                                          with currency: String? = nil,
                                          roundSmallNumbers: Bool = true,
                                          locale: Locale = .current) -> String? {
        return formatHumanReadableAmount(amount as NSDecimalNumber, with: currency, roundSmallNumbers: roundSmallNumbers, locale: locale)
    }

    /// Applies currency option settings to the amount for the given currency.
    /// - Parameters:
    ///     - amount: a NSDecimalNumber representation of the amount, from the API, with no formatting applied. e.g. "19.87"
    ///     - currency: a 3-letter country code for currencies that are supported in the API. e.g. "USD"
    ///     - locale: the locale that is used to format the currency amount string.
    ///     - numberOfDecimals: optional number of decimal points to show for the amount. If nil, the currency settings value is used.
    ///     - isNegative: optional enforce number presentation as negative. e.g "-$19.23"
    ///
    public func formatAmount(_ amount: NSDecimalNumber,
                             with currency: String? = nil,
                             locale: Locale = .current,
                             numberOfDecimals: Int? = nil,
                             isNegative: Bool? = nil) -> String? {
        let currency = currency ?? currencySettings.currencyCode.rawValue
        // Get the currency code
        let code = CurrencyCode(rawValue: currency.uppercased()) ?? currencySettings.currencyCode
        // Grab the read-only currency options. These are set by the user in Site > Settings.
        let symbol = currencySettings.symbol(from: code)
        let separator = currencySettings.decimalSeparator
        let numberOfDecimals = numberOfDecimals ?? currencySettings.fractionDigits
        let position = currencySettings.currencyPosition
        let thousandSeparator = currencySettings.groupingSeparator

        // Put all the pieces of user preferences on currency formatting together
        // and spit out a string that has the formatted amount.
        let localized = localize(amount,
                                 decimalSeparator: separator,
                                 fractionDigits: numberOfDecimals,
                                 groupingSeparator: thousandSeparator)

        guard let localizedAmount = localized else {
            return nil
        }

        // Now take the formatted amount and piece it together with
        // the currency symbol, negative sign, and any requisite spaces.
        let formattedAmount = formatCurrency(using: localizedAmount,
                                             currencyPosition: position,
                                             currencySymbol: symbol,
                                             isNegative: isNegative ?? amount.isNegative(),
                                             locale: locale)

        return formattedAmount
    }

    /// Applies currency option settings to the amount for the given currency.
    /// - Parameters:
    ///     - amount: a Decimal representation of the amount, from the API, with no formatting applied. e.g. "19.87"
    ///     - currency: a 3-letter country code for currencies that are supported in the API. e.g. "USD"
    ///     - locale: the locale that is used to format the currency amount string.
    ///     - numberOfDecimals: optional number of decimal points to show for the amount. If nil, the currency settings value is used.
    ///     - isNegative: optional enforce number presentation as negative. e.g "-$19.23"
    ///
    public func formatAmount(_ amount: Decimal,
                             with currency: String? = nil,
                             locale: Locale = .current,
                             numberOfDecimals: Int? = nil,
                             isNegative: Bool? = nil) -> String? {
        formatAmount(amount as NSDecimalNumber,
                     with: currency,
                     locale: locale,
                     numberOfDecimals: numberOfDecimals,
                     isNegative: isNegative)
    }
}

private extension Locale {
    var usesRightToLeftLanguage: Bool {
        guard let languageCode = language.languageCode?.identifier else {
            return false
        }

        return Locale.Language(identifier: languageCode).characterDirection == .rightToLeft
    }
}
