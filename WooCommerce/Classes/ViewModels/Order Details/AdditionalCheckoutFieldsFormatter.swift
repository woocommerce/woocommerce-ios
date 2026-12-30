import Foundation
import Yosemite

/// Formats additional checkout fields as `Label: Value` lines for the address cells.
///
enum AdditionalCheckoutFieldsFormatter {
    /// Returns `nil` when there are no fields, so callers can skip the blank line before them.
    static func lines(for fields: [OrderAdditionalCheckoutField]) -> String? {
        guard fields.isNotEmpty else {
            return nil
        }
        return fields
            .map { String.localizedStringWithFormat(Localization.line, $0.label, $0.value) }
            .joined(separator: "\n")
    }
}

private extension AdditionalCheckoutFieldsFormatter {
    enum Localization {
        static let line = NSLocalizedString(
            "orderDetails.additionalCheckoutField.line",
            value: "%1$@: %2$@",
            comment: "An additional checkout field shown under an address in order details. " +
            "%1$@ is the field label, e.g. Floor. %2$@ is the field value, e.g. Ground."
        )
    }
}
