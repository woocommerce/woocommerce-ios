import Foundation
import WooFoundation

/// `UnitInputFormatter` implementation for Coupon Amount input.
///
struct CouponAmountInputFormatter: UnitInputFormatter {
    let priceInputFormatter: PriceInputFormatter
    private let currencySettings: CurrencySettings
    private let limitsDecimals: Bool
    private let savedAmount: String?

    /// - Parameters:
    ///   - currencySettings: The store's currency settings.
    ///   - limitsDecimals: Whether to trim the decimals to the number set in the store. Pass `false` for percentages, which aren't currency amounts.
    ///   - savedAmount: The amount already saved in the coupon, if any. It keeps its decimals until the user edits it,
    ///     so that opening a coupon doesn't change its amount.
    ///
    init(currencySettings: CurrencySettings = ServiceLocator.currencySettings,
         limitsDecimals: Bool = true,
         savedAmount: String? = nil) {
        self.priceInputFormatter = PriceInputFormatter(currencySettings: currencySettings)
        self.currencySettings = currencySettings
        self.limitsDecimals = limitsDecimals
        self.savedAmount = savedAmount
    }

    func isValid(input: String) -> Bool {
        guard input.isNotEmpty else {
            return false
        }

        return priceInputFormatter.isValid(input: input)
    }

    func format(input text: String?) -> String {
        guard !text.isNilOrEmpty else {
            return ""
        }

        let formattedText = priceInputFormatter.format(input: text)
        guard limitsDecimals, !isSavedAmount(formattedText) else {
            return formattedText
        }
        return trimDecimals(in: formattedText)
    }
}

private extension CouponAmountInputFormatter {
    func isSavedAmount(_ formattedText: String) -> Bool {
        guard let savedAmount, savedAmount.isNotEmpty else {
            return false
        }
        return formattedText == priceInputFormatter.format(input: savedAmount)
    }

    /// Trims the decimals to the store's number of decimals.
    /// The decimal separator is kept even when the store doesn't use decimals. Otherwise, typing "10.5" would result in "105".
    ///
    func trimDecimals(in text: String) -> String {
        guard let separatorRange = text.range(of: currencySettings.sanitizedDecimalSeparator) else {
            return text
        }

        let decimals = text[separatorRange.upperBound...].prefix(currencySettings.fractionDigits)
        return String(text[..<separatorRange.upperBound] + decimals)
    }
}

extension CouponAmountInputFormatter {
    func value(from input: String) -> NSNumber? {
        priceInputFormatter.value(from: input)
    }
}
