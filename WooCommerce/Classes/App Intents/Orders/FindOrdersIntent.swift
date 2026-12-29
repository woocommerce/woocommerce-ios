#if DEBUG
import AppIntents
import Foundation
import Yosemite

/// Order statuses the Find orders intent can filter by. Raw values are the WooCommerce status slugs.
enum OrderStatusFilter: String, AppEnum {
    case pending
    case processing
    case onHold = "on-hold"
    case completed
    case cancelled
    case refunded
    case failed

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Order status" }

    static var caseDisplayRepresentations: [OrderStatusFilter: DisplayRepresentation] {
        [
            .pending: "Pending payment",
            .processing: "Processing",
            .onHold: "On hold",
            .completed: "Completed",
            .cancelled: "Cancelled",
            .refunded: "Refunded",
            .failed: "Failed"
        ]
    }

    var orderStatus: OrderStatusEnum {
        OrderStatusEnum(rawValue: rawValue)
    }
}

struct FindOrdersIntent: AppIntent {
    static var title: LocalizedStringResource = "Find orders"

    static var description = IntentDescription("Finds orders in your WooCommerce store by search text or status. Without either, returns the latest orders.")

    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Search text", description: "An order number, a customer name, or any other text in the order.")
    var searchText: String?

    @Parameter(title: "Status", description: "Only return orders with this status.")
    var status: OrderStatusFilter?

    @Parameter(title: "Limit", description: "How many orders to return, from 1 to 50.", default: 10, inclusiveRange: (1, 50))
    var limit: Int

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[OrderEntity]> & ProvidesDialog {
        let (orders, storeName) = try await OrderIntentService().findOrders(searchText: searchText, status: status?.orderStatus, limit: limit)
        let summary = orders.count == 1 ? "Found 1 order" : "Found \(orders.count) orders"
        return .result(value: orders, dialog: IntentDialog(stringLiteral: "\(summary) in \(storeName)."))
    }
}
#endif
