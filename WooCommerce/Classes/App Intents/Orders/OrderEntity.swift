#if DEBUG
import AppIntents
import Foundation
import WooFoundation
import Yosemite

/// Debug-only proof of concept: an order that Shortcuts can pass from one action to the next.
///
/// Deliberately holds only what a Shortcut needs to show. Contact details, addresses, payment and notes stay out.
@available(iOS 27.3, *)
struct OrderEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Order"
    static var defaultQuery: OrderEntityQuery { OrderEntityQuery() }

    /// `<storeKey>:<orderID>`
    let id: String

    @Property(title: "Order number", description: "The number people use to refer to the order, without the # sign.") var number: String
    @Property(title: "Status", description: "The order's current status, for example Processing or Completed.") var status: String
    @Property(title: "Total", description: "The order's total amount, without the currency.") var total: String
    @Property(title: "Currency", description: "The currency code of the total, for example USD.") var currency: String
    @Property(title: "Date created", description: "When the order was placed.") var dateCreated: Date
    @Property(title: "Customer name", description: "The name of the person who placed the order.") var customerName: String?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "Order #\(number)", subtitle: "\([customerName, status].compactMap { $0 }.joined(separator: " · "))")
    }

    var formattedTotal: String {
        // Loads the store's saved currency format, which nothing else has done yet after a cold launch in the background.
        _ = ServiceLocator.selectedSiteSettings
        return CurrencyFormatter(currencySettings: ServiceLocator.currencySettings).formatAmount(total, with: currency) ?? "\(total) \(currency)"
    }

    init(order: Order, storeKey: String) {
        id = "\(storeKey):\(order.orderID)"
        number = order.number
        status = order.status.localizedName
        total = order.total
        currency = order.currency
        dateCreated = order.dateCreated
        let name = [order.billingAddress?.firstName, order.billingAddress?.lastName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        customerName = name.isEmpty ? nil : name
    }

    /// The site ID, except for stores logged in without WordPress.com. Those all share the placeholder ID (-1),
    /// so their site address tells them apart.
    static func storeKey(siteID: Int64, credentials: Credentials?) -> String {
        guard siteID == WooConstants.placeholderStoreID, let siteAddress = credentials?.siteAddress else {
            return String(siteID)
        }
        return siteAddress.lowercased()
    }

    /// Splits on the last colon, because a site address can contain one (for example a port).
    static func parse(_ id: String) -> (storeKey: String, orderID: Int64)? {
        guard let separator = id.lastIndex(of: ":"),
              let orderID = Int64(id[id.index(after: separator)...]) else {
            return nil
        }
        return (String(id[..<separator]), orderID)
    }
}

@available(iOS 27.3, *)
struct OrderEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [OrderEntity] {
        try await OrderIntentService().entities(for: identifiers)
    }

    @MainActor
    func entities(matching string: String) async throws -> [OrderEntity] {
        try await OrderIntentService().findOrders(searchText: string, status: nil, limit: 10).orders
    }

    @MainActor
    func suggestedEntities() async throws -> [OrderEntity] {
        try await OrderIntentService().findOrders(searchText: nil, status: nil, limit: 10).orders
    }
}
#endif
