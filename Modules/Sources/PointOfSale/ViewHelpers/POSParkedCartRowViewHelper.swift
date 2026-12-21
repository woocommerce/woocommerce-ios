import Foundation
import class WooFoundation.CurrencyFormatter
import struct Yosemite.POSParkedCart

struct POSParkedCartRowViewHelper {
    private let locale: Locale
    private let calendar: Calendar

    init(locale: Locale = .current, calendar: Calendar = .current) {
        self.locale = locale
        self.calendar = calendar
    }

    func title(for cart: POSParkedCart) -> String {
        if let name = trimmedName(of: cart) {
            return name
        }
        return itemSummary(for: cart) ?? Localization.fallbackTitle
    }

    func subtitle(for cart: POSParkedCart, now: Date, currencyFormatter: CurrencyFormatter) -> String {
        let total = formattedTotal(for: cart, currencyFormatter: currencyFormatter)
        let count = itemCountText(for: cart)
        let age = ageText(parkedAt: cart.parkedAt, now: now)
        guard trimmedName(of: cart) != nil, let items = itemSummary(for: cart) else {
            return String.localizedStringWithFormat(Localization.subtitle, total, count, age)
        }
        return String.localizedStringWithFormat(Localization.subtitleWithItems, total, count, age, items)
    }

    func formattedTotal(for cart: POSParkedCart, currencyFormatter: CurrencyFormatter) -> String {
        currencyFormatter.formatAmount(cart.total, with: cart.currency, locale: locale) ?? cart.total
    }
}

private extension POSParkedCartRowViewHelper {
    static let maximumNamedItems = 2

    func trimmedName(of cart: POSParkedCart) -> String? {
        let name = cart.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return name?.isEmpty == false ? name : nil
    }

    func itemSummary(for cart: POSParkedCart) -> String? {
        let names = cart.itemNames
        guard let first = names.first else {
            return nil
        }
        guard names.count > 1 else {
            return first
        }
        let second = names[1]
        let remaining = names.count - Self.maximumNamedItems
        switch remaining {
        case 0:
            return String.localizedStringWithFormat(Localization.twoItems, first, second)
        case 1:
            return String.localizedStringWithFormat(Localization.itemsAndOneMore, first, second, remaining)
        default:
            return String.localizedStringWithFormat(Localization.itemsAndMore, first, second, remaining)
        }
    }

    func itemCountText(for cart: POSParkedCart) -> String {
        let format = cart.itemCount == 1 ? Localization.itemCountSingular : Localization.itemCountPlural
        return String.localizedStringWithFormat(format, cart.itemCount)
    }

    func ageText(parkedAt: Date, now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .short
        formatter.locale = locale
        formatter.calendar = calendar
        return formatter.localizedString(for: parkedAt, relativeTo: now)
    }

    enum Localization {
        static let fallbackTitle = NSLocalizedString(
            "pos.savedCarts.row.fallbackTitle",
            value: "Saved cart",
            comment: "Title of a saved cart row in Point of Sale when the cart has no name and no items to describe it."
        )
        static let twoItems = NSLocalizedString(
            "pos.savedCarts.row.twoItems",
            value: "%1$@, %2$@",
            comment: "Title of an unnamed saved cart row in Point of Sale when the cart has exactly two items. " +
            "%1$@ and %2$@ are the item names."
        )
        static let itemsAndOneMore = NSLocalizedString(
            "pos.savedCarts.row.itemsAndOneMore",
            value: "%1$@, %2$@ +%3$d more",
            comment: "Title of an unnamed saved cart row in Point of Sale when the cart has one item more than the two shown. " +
            "%1$@ and %2$@ are the first two item names, %3$d is the number of other items (singular, always 1)."
        )
        static let itemsAndMore = NSLocalizedString(
            "pos.savedCarts.row.itemsAndMore",
            value: "%1$@, %2$@ +%3$d more",
            comment: "Title of an unnamed saved cart row in Point of Sale. %1$@ and %2$@ are the first two item names, " +
            "%3$d is how many other items the cart has (plural, 2 or more)."
        )
        static let itemCountSingular = NSLocalizedString(
            "pos.savedCarts.row.itemCount.singular",
            value: "%1$d item",
            comment: "Number of items in a saved cart row in Point of Sale, when there is one item. %1$d is the count."
        )
        static let itemCountPlural = NSLocalizedString(
            "pos.savedCarts.row.itemCount.plural",
            value: "%1$d items",
            comment: "Number of items in a saved cart row in Point of Sale, when there are several. %1$d is the count."
        )
        static let subtitle = NSLocalizedString(
            "pos.savedCarts.row.subtitleWithTotal",
            value: "%1$@ · %2$@ · %3$@",
            comment: "Subtitle of a saved cart row in Point of Sale. %1$@ is the cart total, e.g. '$25.50'. " +
            "%2$@ is the item count, e.g. '4 items'. %3$@ is how long ago the cart was saved, e.g. '25 min ago'."
        )
        static let subtitleWithItems = NSLocalizedString(
            "pos.savedCarts.row.subtitleWithTotalAndItems",
            value: "%1$@ · %2$@ · %3$@ · %4$@",
            comment: "Subtitle of a named saved cart row in Point of Sale. %1$@ is the cart total, e.g. '$25.50'. " +
            "%2$@ is the item count, e.g. '4 items'. %3$@ is how long ago the cart was saved, e.g. '25 min ago'. " +
            "%4$@ is a short list of item names."
        )
    }
}
