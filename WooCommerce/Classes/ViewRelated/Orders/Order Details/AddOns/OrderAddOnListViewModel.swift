import Foundation
import Yosemite
import class WooFoundation.CurrencyFormatter
import protocol WooFoundation.Analytics

/// ViewModel for `OrderAddOnListI1View`
///
final class OrderAddOnListI1ViewModel: ObservableObject {
    /// AddOns to render
    ///
    let addOns: [OrderAddOnI1ViewModel]

    /// Navigation title
    ///
    let title = Localization.title

    /// Update add-ons notice. `nil` when the add-ons are recorded in the order, because renaming them later doesn't affect it.
    ///
    let updateNotice: String?

    /// Indicates if the top banner should be shown or not.
    ///
    @Published var shouldShowBetaBanner: Bool = true

    /// Indicates if the survey flow should be shown or not.
    ///
    @Published var shouldShowSurvey: Bool = false

    /// Analytics service
    ///
    private let analytics: Analytics

    /// Member-wise initializer, useful for `SwiftUI` previews
    ///
    init(addOnViewModels: [OrderAddOnI1ViewModel], analytics: Analytics = ServiceLocator.analytics) {
        self.addOns = addOnViewModels
        self.updateNotice = Self.updateNotice(for: addOnViewModels.map(\.addOnID))
        self.analytics = analytics
    }

    /// Initializer: Converts order item attributes into add-on view models
    ///
    init(addOns: [OrderItemProductAddOn],
         currencyFormatter: CurrencyFormatter = CurrencyFormatter(currencySettings: ServiceLocator.currencySettings),
         analytics: Analytics = ServiceLocator.analytics) {
        self.addOns = addOns.map { addOn in
            // With a recorded price the name never includes it, so any text in brackets belongs to the name.
            if let rawPrice = addOn.rawPrice {
                let price = Self.recordedPrice(rawPrice, of: addOn, currencyFormatter: currencyFormatter)
                return OrderAddOnI1ViewModel(addOnID: addOn.addOnID, title: addOn.key, content: addOn.value, price: price)
            }
            let name = Self.addOnName(from: addOn.key)
            let price = Self.addOnPrice(from: addOn.key, withDecodedName: name)
            return OrderAddOnI1ViewModel(addOnID: addOn.addOnID, title: name, content: addOn.value, price: price)
        }
        self.updateNotice = Self.updateNotice(for: addOns.map(\.addOnID))
        self.analytics = analytics
    }

    /// Add-ons found by matching names never have an ID. Recorded ones can lack it too, and then the notice is shown to be safe.
    ///
    private static func updateNotice(for addOnIDs: [Int64?]) -> String? {
        addOnIDs.contains(nil) ? Localization.updateNotice : nil
    }

    /// Formats the price recorded in the order. It's empty for free add-ons, and for those with a price chosen by the customer,
    /// because their content already is the price.
    ///
    private static func recordedPrice(_ rawPrice: String, of addOn: OrderItemProductAddOn, currencyFormatter: CurrencyFormatter) -> String {
        guard Decimal(string: rawPrice) != 0 else {
            return ""
        }
        let price = ProductAddOnViewModel.formatPrice(rawPrice,
                                                      type: addOn.priceType.flatMap(AddOnPriceType.init(rawValue:)),
                                                      currencyFormatter: currencyFormatter)
        return price == addOn.value ? "" : price
    }

    /// Decodes the name of the add-on from the `attribute.name` property.
    /// The `attribute.name` comes in the form of "add-on-title (add-on-price)". EG: "Topping (Spicy) ($30.00)"
    ///
    private static func addOnName(from key: String) -> String {
        let components = key.components(separatedBy: " (") // "Topping (Spicy) ($30.00)" -> ["Topping", "Spicy)", "$30.00)"]

        // If name does not match our format assumptions, return the raw name.
        guard components.count > 1 else {
            return key
        }

        return components.dropLast() // ["Topping", "Spicy)", "$30.00)"] -> ["Topping", "Spicy)"]
            .joined(separator: " (") // ["Topping", "Spicy)"] -> "Topping (Spicy)"
    }

    /// Decodes the price of the add-on from the `attribute.name` property using an already decoded add-on name.
    /// The `attribute.name` comes in the form of "add-on-title (add-on-price)". EG: "Topping (Spicy) ($30.00)"
    ///
    private static func addOnPrice(from key: String, withDecodedName name: String) -> String {
        key.replacingOccurrences(of: name, with: "")     // "Topping (Spicy) ($30.00)" -> " ($30.00)"
            .trimmingCharacters(in: CharacterSet([" ", "(", ")"]))  // " ($30.00)" -> "$30.00"
    }
}

// MARK: Inputs
extension OrderAddOnListI1ViewModel {
    /// Sends a track report to the displayed add-ons to the analytics service.
    ///
    func trackAddOns() {
        let addOnNames = addOns.map { $0.title }
        analytics.track(event: .OrderDetailAddOns.orderAddOnsViewed(addOnNames: addOnNames))
    }
}

// MARK: Constants
private extension OrderAddOnListI1ViewModel {
    enum Localization {
        static let title = NSLocalizedString("Product Add-ons", comment: "The title on the navigation bar when viewing an order item add-ons")
        static let updateNotice = NSLocalizedString("If renaming an add-on in your web dashboard, " +
                                                    "please note that previous orders will no longer show that add-on within the app.",
                                                    comment: "The text below the order add-ons list indicating that the content could be stale.")
    }
}


/// ViewModel for `OrderAddOnI1View`
///
struct OrderAddOnI1ViewModel: Identifiable, Equatable {
    /// Unique identifier, required by `SwiftUI`
    /// Discussion: The add-on ID can be `nil`,  and `0` is used in this case to have elements with unique title and content.
    ///
    var id: String {
        "\(addOnID ?? 0)-\(title)-\(content)"
    }

    let addOnID: Int64?

    /// Add-on title
    ///
    let title: String

    /// Add-on content
    ///
    let content: String

    /// Add-on price
    ///
    let price: String
}
