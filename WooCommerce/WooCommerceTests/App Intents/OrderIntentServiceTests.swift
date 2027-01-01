#if DEBUG
import Fakes
import Foundation
import enum NetworkingCore.DotcomError
import enum NetworkingCore.NetworkError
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

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
    @Test func test_findOrders_when_POS_blocks_then_throws_unavailable() async {
        // Given
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { true })

        // Then
        await #expect(throws: OrderIntentError.unavailable) {
            try await sut.findOrders(searchText: nil, status: nil, limit: 10)
        }
    }

    @available(iOS 27.3, *)
    @Test func test_completeOrder_when_order_is_from_another_store_then_throws_different_store() async {
        // Given
        let stores = makeStores()
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: OrderIntentError.differentStore) {
            try await sut.completeOrder(entity(storeKey: "2"), confirm: { _ in })
        }
    }

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
    @Test func test_parse_when_store_key_has_port_then_splits_on_last_colon() {
        // When
        let parsed = OrderEntity.parse("https://example.com:8443:42")

        // Then
        #expect(parsed?.storeKey == "https://example.com:8443")
        #expect(parsed?.orderID == 42)
    }

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
    @Test func test_completeOrder_when_update_fails_then_throws_update_not_confirmed() async {
        // Given
        let stores = makeStores(updateError: UpdateFailure())
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: OrderIntentError.updateNotConfirmed) {
            try await sut.completeOrder(entity(), confirm: { _ in })
        }
    }

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
    @Test func test_entities_when_order_fails_to_load_then_throws_load_failed() async {
        // Given
        let stores = makeStores(retrieveError: NetworkError.timeout())
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: OrderIntentError.loadFailed) {
            try await sut.entities(for: ["1:42"])
        }
    }

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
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

    @available(iOS 27.3, *)
    @Test func test_findOrders_when_more_orders_match_than_requested_then_returns_the_page_and_the_total() async throws {
        // Given
        let stores = makeStores(totalItems: 101)
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // When
        let result = try await sut.findOrders(searchText: " #42", status: .processing, limit: -1)

        // Then
        #expect(result.orders.map(\.id) == ["1:42"])
        #expect(result.totalCount == 101)
        guard case let .findOrders(siteID, keyword, status, pageSize, _) = orderActions(stores).last else {
            Issue.record("The last action should be the search")
            return
        }
        #expect(siteID == 1)
        #expect(keyword == "42")
        #expect(status == .processing)
        #expect(pageSize == 1)
    }

    @available(iOS 27.3, *)
    @Test func test_findOrders_when_store_changes_while_loading_then_throws_different_store() async {
        // Given
        let stores = makeStores(onFind: { session.defaultStoreID = 2 })
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: OrderIntentError.differentStore) {
            try await sut.findOrders(searchText: nil, status: nil, limit: 10)
        }
    }

    @available(iOS 27.3, *)
    @Test func test_findOrders_when_search_fails_then_throws_load_failed() async {
        // Given
        let stores = makeStores(findError: NetworkError.timeout())
        let sut = OrderIntentService(stores: stores, isBlockedByPOS: { false })

        // Then
        await #expect(throws: OrderIntentError.loadFailed) {
            try await sut.findOrders(searchText: nil, status: nil, limit: 10)
        }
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

    @available(iOS 27.3, *)
    func entity(storeKey: String = "1") -> OrderEntity {
        OrderEntity(order: order(), storeKey: storeKey)
    }

    /// Answers the order actions the service dispatches. Writes are recorded in `receivedActions`.
    func makeStores(order: Order? = nil,
                    retrieveError: Error? = nil,
                    updateError: Error? = nil,
                    findError: Error? = nil,
                    totalItems: Int? = nil,
                    onRetrieve: @escaping () -> Void = {},
                    onFind: @escaping () -> Void = {}) -> MockStoresManager {
        let stores = MockStoresManager(sessionManager: session)
        let fetchedOrder = order ?? self.order()
        stores.whenReceivingAction(ofType: OrderAction.self) { action in
            switch action {
            case let .retrieveOrderRemotely(_, _, onCompletion):
                onRetrieve()
                onCompletion(retrieveError.map { .failure($0) } ?? .success(fetchedOrder))
            case let .updateOrderStatus(_, _, _, onCompletion):
                onCompletion(updateError)
            case let .findOrders(_, _, _, _, onCompletion):
                onFind()
                onCompletion(findError.map { .failure($0) } ?? .success(PagedItems(items: [fetchedOrder], hasMorePages: false, totalItems: totalItems)))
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
}
#endif
