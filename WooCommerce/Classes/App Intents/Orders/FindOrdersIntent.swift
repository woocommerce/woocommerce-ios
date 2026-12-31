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

/// Siri takes the length of a plain list as the total, so the result carries the real total too.
@available(iOS 27.3, *)
struct OrderSearchResult: TransientAppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Order search result"

    @Property(title: "Total count",
              description: "How many orders match in the whole store. Can be higher than the number of orders in this result. Empty if unknown.")
    var totalCount: Int?

    @Property(title: "Orders", description: "The newest matching orders, up to the limit.")
    var orders: [OrderEntity]

    var displayRepresentation: DisplayRepresentation {
        guard let totalCount else { return "Orders" }
        return DisplayRepresentation(title: totalCount == 1 ? "1 order" : "\(totalCount) orders")
    }

    init() {
        orders = []
    }
}

@available(iOS 27.3, *)
@AppIntent(.tool)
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
    func perform() async throws -> some IntentResult & ReturnsValue<OrderSearchResult> {
        let found = try await OrderIntentService().findOrders(searchText: searchText, status: status?.orderStatus, limit: limit)
        var result = OrderSearchResult()
        result.totalCount = found.totalCount
        result.orders = found.orders
        return .result(value: result)
    }
}
#endif
