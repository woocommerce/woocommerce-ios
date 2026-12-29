#if DEBUG
import Combine
import Foundation
import enum NetworkingCore.DotcomError
import enum NetworkingCore.NetworkError
import protocol Storage.StorageManagerType
import WooFoundation
import Yosemite

/// Holds the logic behind the order App Intents, so the intents stay thin and tests can run without the system.
@MainActor
final class OrderIntentService {
    private static let maximumLimit = 50

    private let stores: StoresManager
    private let storageManager: StorageManagerType
    private let isBlockedByPOS: @MainActor () -> Bool

    init(stores: StoresManager = ServiceLocator.stores,
         storageManager: StorageManagerType = ServiceLocator.storageManager,
         isBlockedByPOS: @escaping @MainActor () -> Bool = { POSContainment.blocksUnconfirmedRoutes }) {
        self.stores = stores
        self.storageManager = storageManager
        self.isBlockedByPOS = isBlockedByPOS
    }

    func findOrders(searchText: String?, status: OrderStatusEnum?, limit: Int) async throws -> (orders: [OrderEntity], storeName: String) {
        let store = try currentStore()
        let limit = min(max(limit, 1), Self.maximumLimit)
        // The API doesn't match "#123" to order 123.
        let keyword = String((searchText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).trimmingPrefix("#"))
        let orders: [Order]
        if keyword.isEmpty {
            orders = try await fetchLatest(siteID: store.siteID, status: status, limit: limit)
        } else {
            // The search has no status filter, so look through a full page before filtering.
            orders = try await search(siteID: store.siteID, keyword: keyword, limit: status == nil ? limit : Self.maximumLimit)
                .filter { status == nil || $0.status == status }
        }
        let name = try await storeName(for: store.key)
        return (orders.prefix(limit).map { OrderEntity(order: $0, storeKey: store.key) }, name)
    }

    /// Drops IDs from another store and orders that no longer exist.
    func entities(for identifiers: [String]) async throws -> [OrderEntity] {
        let store = try currentStore()
        var entities: [OrderEntity] = []
        for identifier in identifiers {
            guard let parsed = OrderEntity.parse(identifier), parsed.storeKey == store.key else { continue }
            do {
                let order = try await retrieveOrder(siteID: store.siteID, orderID: parsed.orderID)
                entities.append(OrderEntity(order: order, storeKey: store.key))
            } catch OrderIntentError.orderNotFound {
                DDLogInfo("Order intent: dropped an order that no longer exists")
            }
            // Checked every time because Yosemite never answers a request sent after a logout.
            try ensureStillOn(store.key)
        }
        return entities
    }

    /// `confirm` shows the user the details and throws if they decline, which stops the update.
    func completeOrder(_ entity: OrderEntity,
                       confirm: @MainActor (String) async throws -> Void) async throws -> (order: OrderEntity, wasAlreadyCompleted: Bool) {
        let store = try currentStore()
        guard let parsed = OrderEntity.parse(entity.id), parsed.storeKey == store.key else {
            throw OrderIntentError.differentStore
        }

        let order = try await retrieveOrder(siteID: store.siteID, orderID: parsed.orderID)
        let name = try await storeName(for: store.key)
        let current = OrderEntity(order: order, storeKey: store.key)
        if order.status == .completed {
            return (current, true)
        }

        try await confirm("Mark order #\(current.number) for \(current.customerName ?? "a guest") as completed? "
            + "Total \(current.formattedTotal), currently \(current.status), in \(name). "
            + "The customer may be emailed about the change.")
        try ensureStillOn(store.key)
        try await updateToCompleted(siteID: store.siteID, orderID: parsed.orderID)
        return (OrderEntity(order: order.copy(status: .completed), storeKey: store.key), false)
    }

    // MARK: - Access

    /// Logged out, no store selected and POS locked share one error, so the message doesn't reveal which it is.
    private func currentStore() throws -> (siteID: Int64, key: String) {
        guard stores.isAuthenticated,
              !isBlockedByPOS(),
              let siteID = stores.sessionManager.defaultStoreID,
              let credentials = stores.sessionManager.defaultCredentials else {
            throw OrderIntentError.unavailable
        }
        return (siteID, OrderEntity.storeKey(siteID: siteID, credentials: credentials))
    }

    private func ensureStillOn(_ storeKey: String) throws {
        guard try currentStore().key == storeKey else {
            throw OrderIntentError.differentStore
        }
    }

    /// On a cold launch from Shortcuts the app may not have restored the store yet, so this waits for it.
    /// Access is checked before the wait, which a logout would otherwise run to its end, and after it.
    private func storeName(for storeKey: String) async throws -> String {
        try ensureStillOn(storeKey)
        let sites = stores.sessionManager.defaultSitePublisher
            .compactMap { $0 }
            .timeout(.seconds(10), scheduler: DispatchQueue.main)
            .values
        for await site in sites {
            try ensureStillOn(storeKey)
            return site.name
        }
        throw OrderIntentError.storeNotLoaded
    }

    // MARK: - Yosemite

    private func fetchLatest(siteID: Int64, status: OrderStatusEnum?, limit: Int) async throws -> [Order] {
        do {
            return try await run { completion in
                .fetchFilteredOrders(siteID: siteID, statuses: status.map { [$0.rawValue] }, writeStrategy: .doNotSave, pageSize: limit) { _, result in
                    completion(result)
                }
            }
        } catch {
            throw logged(error, as: .loadFailed)
        }
    }

    /// Like the in-app order search, this can also return an order that only an earlier search for the same text matched,
    /// because Yosemite keeps old search results.
    private func search(siteID: Int64, keyword: String, limit: Int) async throws -> [Order] {
        let results = ResultsController<StorageOrder>(storageManager: storageManager,
                                                      matching: NSPredicate(format: "siteID == %lld AND ANY searchResults.keyword = %@", siteID, keyword),
                                                      fetchLimit: limit,
                                                      sortedBy: [NSSortDescriptor(keyPath: \StorageOrder.dateCreated, ascending: false)])
        do {
            try await run { completion in
                .searchOrders(siteID: siteID, keyword: keyword, pageNumber: 1, pageSize: limit) { completion($0.map { .failure($0) } ?? .success(())) }
            }
            try results.performFetch()
            return results.fetchedObjects
        } catch {
            throw logged(error, as: .loadFailed)
        }
    }

    private func retrieveOrder(siteID: Int64, orderID: Int64) async throws -> Order {
        do {
            return try await run { .retrieveOrderRemotely(siteID: siteID, orderID: orderID, onCompletion: $0) }
        } catch NetworkError.notFound {
            throw OrderIntentError.orderNotFound
        } catch DotcomError.unknown(code: "woocommerce_rest_shop_order_invalid_id", _, _) {
            // How Jetpack-connected stores report a missing order.
            throw OrderIntentError.orderNotFound
        } catch {
            throw logged(error, as: .loadFailed)
        }
    }

    private func updateToCompleted(siteID: Int64, orderID: Int64) async throws {
        do {
            try await run { completion in
                .updateOrderStatus(siteID: siteID, orderID: orderID, status: .completed) { completion($0.map { .failure($0) } ?? .success(())) }
            }
        } catch {
            throw logged(error, as: .updateNotConfirmed)
        }
    }

    private func run<T: Sendable>(_ makeAction: (@escaping @Sendable (Result<T, Error>) -> Void) -> OrderAction) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(makeAction { continuation.resume(with: $0) })
        }
    }

    /// Logs only the type and code, because an error's description can hold the server's response with customer data.
    private func logged(_ error: Error, as intentError: OrderIntentError) -> OrderIntentError {
        let code = (error as? DotcomError)?.rawCode ?? String(error.errorCode)
        DDLogError("⛔️ Order intent \(intentError): \(type(of: error)), code \(code)")
        return intentError
    }
}

enum OrderIntentError: Error, CustomLocalizedStringResourceConvertible {
    case unavailable, storeNotLoaded, differentStore, orderNotFound, loadFailed, updateNotConfirmed

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .unavailable:
            "WooCommerce can't do this right now. Open the app and try again."
        case .storeNotLoaded:
            "WooCommerce couldn't load your store. Open the app and try again."
        case .differentStore:
            "That order isn't in the store WooCommerce is using now. Nothing was changed."
        case .orderNotFound:
            "WooCommerce couldn't find that order. Nothing was changed."
        case .loadFailed:
            "WooCommerce couldn't load your orders. Nothing was changed. Try again."
        case .updateNotConfirmed:
            "Couldn't confirm that the order was updated. Check it in WooCommerce before trying again."
        }
    }
}
#endif
