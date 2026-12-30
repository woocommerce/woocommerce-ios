import Foundation
import WooFoundation

/// `UnitInputFormatter` implementation for Coupon Amount input.
///
struct CouponAmountInputFormatter: UnitInputFormatter {
    let priceInputFormatter: PriceInputFormatter
    private let currencySettings: CurrencySettings
    private let limitsDecimals: Bool

    /// - Parameters:
    ///   - currencySettings: The store's currency settings.
    ///   - limitsDecimals: Whether to trim the decimals to the number set in the store. Pass `false` for percentages, which aren't currency amounts.
    ///
    init(currencySettings: CurrencySettings = ServiceLocator.currencySettings, limitsDecimals: Bool = true) {
        self.priceInputFormatter = PriceInputFormatter(currencySettings: currencySettings)
        self.currencySettings = currencySettings
        self.limitsDecimals = limitsDecimals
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
        return limitsDecimals ? trimDecimals(in: formattedText) : formattedText
    }
}

private extension CouponAmountInputFormatter {
    /// Trims the decimals to the store's number of decimals, and removes the decimal separator when the store doesn't use decimals.
    ///
    func trimDecimals(in text: String) -> String {
        guard let separatorRange = text.range(of: currencySettings.sanitizedDecimalSeparator) else {
            return text
        }

        let integerPart = text[..<separatorRange.lowerBound]
        guard currencySettings.fractionDigits > 0 else {
            return String(integerPart)
        }

        let decimals = text[separatorRange.upperBound...].prefix(currencySettings.fractionDigits)
        return String(integerPart + text[separatorRange] + decimals)
    }
}

extension CouponAmountInputFormatter {
    func value(from input: String) -> NSNumber? {
        priceInputFormatter.value(from: input)
    }
}
