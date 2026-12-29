#if DEBUG
import Fakes
import Foundation
import enum NetworkingCore.DotcomError
import enum NetworkingCore.NetworkError
import class Storage.OrderSearchResults
import Testing
import Yosemite
import YosemiteTestHelpers
@testable import WooCommerce

@MainActor
struct OrderIntentServiceTests {
    private struct UpdateFailure: Error {}

    private let session: SessionManager

    init() throws {
        // `SessionManager.makeForTesting` shares one set of defaults, so switching store here would affect tests that run at the same time.
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        session = SessionManager(defaults: defaults, keychainServiceName: UUID().uuidString)
        session.defaultCredentials = .wpcom(username: "username", authToken: "token", siteAddress: "https://example.com")
        session.defaultStoreID = 1
        session.defaultSite = .fake().copy(siteID: 1, name: "Store")
    }

    @Test func test_completeOrder_when_logged_out_then_throws_unavailable() async {
        // Given
        session.defaultCredentials = nil
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: OrderIntentError.unavailable) {
            try await sut.completeOrder(entity(), confirm: { _ in })
        }
    }

    @Test func test_findOrders_when_POS_blocks_then_throws_unavailable() async {
        // Given
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { true })

        // Then
        await #expect(throws: OrderIntentError.unavailable) {
            try await sut.findOrders(searchText: nil, status: nil, limit: 10)
        }
    }

    @Test func test_completeOrder_when_order_is_from_another_store_then_throws_different_store() async {
        // Given
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: OrderIntentError.differentStore) {
            try await sut.completeOrder(entity(storeKey: "2"), confirm: { _ in })
        }
    }

    @Test func test_storeKey_when_two_stores_share_placeholder_ID_then_keys_differ() {
        // Given
        let first = Credentials.wporg(username: "user", password: "pass", siteAddress: "https://first.example.com")
        let second = Credentials.wporg(username: "user", password: "pass", siteAddress: "https://second.example.com")

        // When
        let firstKey = OrderEntity.storeKey(siteID: WooConstants.placeholderStoreID, credentials: first)
        let secondKey = OrderEntity.storeKey(siteID: WooConstants.placeholderStoreID, credentials: second)

        // Then
        #expect(firstKey != secondKey)
    }

    @Test func test_parse_when_store_key_has_port_then_splits_on_last_colon() {
        // When
        let parsed = OrderEntity.parse("https://example.com:8443:42")

        // Then
        #expect(parsed?.storeKey == "https://example.com:8443")
        #expect(parsed?.orderID == 42)
    }

    @Test func test_completeOrder_when_already_completed_then_writes_nothing() async throws {
        // Given
        let stores = makeStores(order: order(status: .completed))
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // When
        let result = try await sut.completeOrder(entity(), confirm: { _ in throw CancellationError() })

        // Then
        #expect(result.wasAlreadyCompleted)
        #expect(updateCount(stores) == 0)
    }

    @Test func test_completeOrder_when_confirmation_declined_then_writes_nothing() async {
        // Given
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: CancellationError.self) {
            try await sut.completeOrder(entity(), confirm: { _ in throw CancellationError() })
        }
        #expect(updateCount(stores) == 0)
    }

    @Test func test_completeOrder_when_store_changes_during_confirmation_then_writes_nothing() async {
        // Given
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: OrderIntentError.differentStore) {
            try await sut.completeOrder(entity(), confirm: { _ in session.defaultStoreID = 2 })
        }
        #expect(updateCount(stores) == 0)
    }

    @Test func test_completeOrder_when_POS_locks_during_confirmation_then_writes_nothing() async {
        // Given
        var isLocked = false
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { isLocked })

        // Then
        await #expect(throws: OrderIntentError.unavailable) {
            try await sut.completeOrder(entity(), confirm: { _ in isLocked = true })
        }
        #expect(updateCount(stores) == 0)
    }

    @Test func test_completeOrder_when_confirmed_then_updates_to_completed() async throws {
        // Given
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // When
        var confirmation = ""
        let result = try await sut.completeOrder(entity(), confirm: { confirmation = $0 })

        // Then
        #expect(confirmation.contains("#42 for Ana Lima"))
        #expect(confirmation.contains("in Store."))
        #expect(result.wasAlreadyCompleted == false)
        #expect(result.order.status == OrderStatusEnum.completed.localizedName)
        #expect(updateCount(stores) == 1)
        guard case let .updateOrderStatus(siteID, orderID, status, _) = orderActions(stores).last else {
            Issue.record("The last action should be the status update")
            return
        }
        #expect(siteID == 1)
        #expect(orderID == 42)
        #expect(status == .completed)
    }

    @Test func test_completeOrder_when_update_fails_then_throws_update_not_confirmed() async {
        // Given
        let stores = makeStores(updateError: UpdateFailure())
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: OrderIntentError.updateNotConfirmed) {
            try await sut.completeOrder(entity(), confirm: { _ in })
        }
    }

    @Test(arguments: [
        NetworkError.notFound(),
        DotcomError.unknown(code: "woocommerce_rest_shop_order_invalid_id", message: nil, data: nil)
    ] as [any Error])
    func test_entities_when_order_no_longer_exists_then_drops_it(error: any Error) async throws {
        // Given
        let stores = makeStores(retrieveError: error)
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // When
        let entities = try await sut.entities(for: ["1:42"])

        // Then
        #expect(entities.isEmpty)
    }

    @Test func test_entities_when_order_fails_to_load_then_throws_load_failed() async {
        // Given
        let stores = makeStores(retrieveError: NetworkError.timeout())
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: OrderIntentError.loadFailed) {
            try await sut.entities(for: ["1:42"])
        }
    }

    @Test func test_entities_when_ID_is_from_another_store_then_does_not_load_it() async throws {
        // Given
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // When
        let entities = try await sut.entities(for: ["2:41", "1:42"])

        // Then
        #expect(entities.map(\.id) == ["1:42"])
        #expect(orderActions(stores).count == 1)
    }

    @Test func test_entities_when_access_ends_while_loading_then_stops() async {
        // Given
        var isLocked = false
        let stores = makeStores(onRetrieve: { isLocked = true })
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { isLocked })

        // Then
        await #expect(throws: OrderIntentError.unavailable) {
            try await sut.entities(for: ["1:42", "1:43"])
        }
        #expect(orderActions(stores).count == 1)
    }

    @Test func test_completeOrder_when_store_changes_while_order_loads_then_throws_different_store() async {
        // Given
        let stores = makeStores(onRetrieve: {
            // The app clears the site on a store switch until the new one loads.
            session.defaultStoreID = 2
            session.defaultSite = nil
        })
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: OrderIntentError.differentStore) {
            try await sut.completeOrder(entity(), confirm: { _ in Issue.record("The order must not be shown") })
        }
    }

    @Test func test_completeOrder_when_POS_locks_while_store_loads_then_does_not_ask() async {
        // Given
        session.defaultSite = nil
        var isLocked = false
        let stores = makeStores(onRetrieve: {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isLocked = true
                session.defaultSite = .fake().copy(siteID: 1, name: "Store")
            }
        })
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { isLocked })

        // Then
        await #expect(throws: OrderIntentError.unavailable) {
            try await sut.completeOrder(entity(), confirm: { _ in Issue.record("The order must not be shown") })
        }
    }

    @Test func test_findOrders_when_no_search_text_then_requests_latest_without_storing() async throws {
        // Given
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // When
        let result = try await sut.findOrders(searchText: " ", status: .processing, limit: -1)

        // Then
        #expect(result.orders.map(\.id) == ["1:42"])
        #expect(result.storeName == "Store")
        guard case let .fetchFilteredOrders(siteID, statuses, _, _, _, _, _, _, writeStrategy, pageSize, _) = orderActions(stores).last else {
            Issue.record("The last action should be the request for the latest orders")
            return
        }
        #expect(siteID == 1)
        #expect(statuses == ["processing"])
        #expect(writeStrategy == .doNotSave)
        #expect(pageSize == 1)
    }

    @Test func test_findOrders_when_search_text_and_status_given_then_filters_a_full_page_of_matches() async throws {
        // Given
        let storageManager = MockStorageManager()
        await insertSearchResults([order(id: 1), order(id: 2, status: .completed)], keyword: "42", into: storageManager)
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, storageManager: storageManager, isBlockedByPOS: { false })

        // When
        let result = try await sut.findOrders(searchText: " #42", status: .completed, limit: 10)

        // Then
        #expect(result.orders.map(\.id) == ["1:2"])
        guard case let .searchOrders(_, keyword, _, pageSize, _) = orderActions(stores).last else {
            Issue.record("The last action should be the search")
            return
        }
        #expect(keyword == "42")
        #expect(pageSize == 50)
    }
}

// MARK: - Helpers

private extension OrderIntentServiceTests {
    func order(id: Int64 = 42, status: OrderStatusEnum = .processing) -> Order {
        Order.fake().copy(siteID: 1,
                          orderID: id,
                          number: "\(id)",
                          status: status,
                          billingAddress: .fake().copy(firstName: "Ana ", lastName: "Lima"))
    }

    func entity(storeKey: String = "1") -> OrderEntity {
        OrderEntity(order: order(), storeKey: storeKey)
    }

    /// Answers the order actions the service dispatches. Writes are recorded in `receivedActions`.
    func makeStores(order: Order? = nil,
                    retrieveError: Error? = nil,
                    updateError: Error? = nil,
                    onRetrieve: @escaping () -> Void = {}) -> MockStoresManager {
        let stores = MockStoresManager(sessionManager: session)
        let fetchedOrder = order ?? self.order()
        stores.whenReceivingAction(ofType: OrderAction.self) { action in
            switch action {
            case let .retrieveOrderRemotely(_, _, onCompletion):
                onRetrieve()
                onCompletion(retrieveError.map { .failure($0) } ?? .success(fetchedOrder))
            case let .updateOrderStatus(_, _, _, onCompletion):
                onCompletion(updateError)
            case let .fetchFilteredOrders(_, _, _, _, _, _, _, _, _, _, onCompletion):
                onCompletion(0, .success([fetchedOrder]))
            case let .searchOrders(_, _, _, _, onCompletion):
                onCompletion(nil)
            default:
                break
            }
        }
        return stores
    }

    func orderActions(_ stores: MockStoresManager) -> [OrderAction] {
        stores.receivedActions.compactMap { $0 as? OrderAction }
    }

    func updateCount(_ stores: MockStoresManager) -> Int {
        orderActions(stores).count {
            if case .updateOrderStatus = $0 { true } else { false }
        }
    }

    func insertSearchResults(_ orders: [Order], keyword: String, into storageManager: MockStorageManager) async {
        await storageManager.performAndSaveAsync { storage in
            let results = storage.insertNewObject(ofType: OrderSearchResults.self)
            results.keyword = keyword
            for order in orders {
                let storedOrder = storage.insertNewObject(ofType: StorageOrder.self)
                storedOrder.update(with: order)
                storedOrder.addToSearchResults(results)
            }
        }
    }
}
#endif
