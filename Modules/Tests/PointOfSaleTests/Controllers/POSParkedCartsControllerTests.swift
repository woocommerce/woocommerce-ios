import Foundation
import Testing
@testable import PointOfSale
import struct Yosemite.Order
import enum Yosemite.OrderStatusEnum
import enum Yosemite.POSItem
import struct Yosemite.POSCoupon
import struct Yosemite.POSItemIdentifier
import struct Yosemite.POSParkedCart
import struct Yosemite.POSParkedCartSnapshot
import enum Yosemite.POSParkedCartSnapshotError
import struct Yosemite.POSSimpleProduct

@MainActor
struct POSParkedCartsControllerTests {
    private let orderService = MockPOSOrderService()
    private let itemResolver = MockPOSCatalogItemResolver()
    private let couponService = MockPointOfSaleCouponService()
    private let parkedAt = Date(timeIntervalSince1970: 1_765_000_000)
    private let sut: POSParkedCartsController

    init() {
        let parkedAt = self.parkedAt
        sut = POSParkedCartsController(orderService: orderService,
                                       itemResolver: itemResolver,
                                       couponService: couponService,
                                       couponFetchStrategyFactory: MockPointOfSaleCouponFetchStrategyFactory(),
                                       currencySettingsProvider: MockCurrencySettingsProvider(),
                                       now: { parkedAt })
    }

    // MARK: - Park

    @Test func test_park_when_success_then_saves_cart_as_new_order_in_one_call() async throws {
        // Given
        let cart = makeCart()
        let heldOrder = Order.fake().copy(orderID: 1, status: .autoDraft)
        orderService.parkCartOrderID = 2

        // When
        try await sut.park(cart: cart, name: "Sam", heldOrder: heldOrder)

        // Then
        #expect(orderService.parkCartCallCount == 1)
        #expect(orderService.syncOrderWasCalled == false)
        #expect(orderService.loadOrderWasCalled == false)
        #expect(orderService.spyParkCartItemCount == 1)
        #expect(orderService.spyParkCartCurrency == .USD)
        #expect(orderService.spyParkCartName == "Sam")
        #expect(orderService.spyParkCartParkedAt == parkedAt)
        #expect(orderService.spyParkCartSnapshot == cart.parkedSnapshot)
        #expect(orderService.trashOrderWasCalled == false)
    }

    @Test func test_park_when_held_order_is_pending_then_trashes_it_and_parks_new_order() async throws {
        // Given
        let heldOrder = Order.fake().copy(orderID: 1, status: .pending)
        orderService.parkCartOrderID = 2
        orderService.loadOrderResultOverride = .success(heldOrder)

        // When
        try await sut.park(cart: makeCart(), name: nil, heldOrder: heldOrder)

        // Then
        #expect(orderService.spyLoadOrderID == 1)
        #expect(orderService.parkCartCallCount == 1)
        #expect(orderService.trashOrderWasCalled)
        #expect(orderService.spyTrashOrderID == 1)
    }

    @Test(arguments: [OrderStatusEnum.processing, .completed, .onHold])
    func test_park_when_held_order_was_paid_meanwhile_then_throws_parkFailed_and_does_not_park_or_trash(
        paidStatus: OrderStatusEnum
    ) async {
        // Given
        let heldOrder = Order.fake().copy(orderID: 1, status: .pending)
        orderService.loadOrderResultOverride = .success(heldOrder.copy(status: paidStatus))

        // When / Then
        await #expect(throws: POSParkedCartsError.parkFailed) {
            try await sut.park(cart: makeCart(), name: nil, heldOrder: heldOrder)
        }
        #expect(orderService.parkCartCallCount == 0)
        #expect(orderService.trashOrderWasCalled == false)
    }

    @Test func test_park_when_held_order_is_no_longer_pending_and_not_paid_then_parks_without_trashing() async throws {
        // Given
        let heldOrder = Order.fake().copy(orderID: 1, status: .pending)
        orderService.loadOrderResultOverride = .success(heldOrder.copy(status: .cancelled))

        // When
        try await sut.park(cart: makeCart(), name: nil, heldOrder: heldOrder)

        // Then
        #expect(orderService.parkCartCallCount == 1)
        #expect(orderService.trashOrderWasCalled == false)
    }

    @Test func test_park_when_held_order_reload_fails_then_parks_without_trashing() async throws {
        // Given
        let heldOrder = Order.fake().copy(orderID: 1, status: .pending)
        orderService.loadOrderResultOverride = .failure(TestError.any)

        // When
        try await sut.park(cart: makeCart(), name: nil, heldOrder: heldOrder)

        // Then
        #expect(orderService.parkCartCallCount == 1)
        #expect(orderService.trashOrderWasCalled == false)
    }

    @Test func test_park_when_trash_of_held_order_fails_then_still_succeeds() async throws {
        // Given
        await sut.loadParkedCarts()
        let heldOrder = Order.fake().copy(orderID: 1, status: .pending)
        orderService.parkCartOrderID = 2
        orderService.loadOrderResultOverride = .success(heldOrder)
        orderService.trashOrderResult = .failure(TestError.any)

        // When
        try await sut.park(cart: makeCart(), name: nil, heldOrder: heldOrder)

        // Then
        #expect(orderService.trashOrderWasCalled)
        #expect(orderService.parkCartCallCount == 1)
        #expect(sut.listState.carts?.map(\.id) == [2])
        #expect(sut.parkedCount == 1)
    }

    @Test func test_park_when_save_fails_then_throws_parkFailed_and_leaves_no_order_behind() async {
        // Given
        let heldOrder = Order.fake().copy(orderID: 1, status: .pending)
        orderService.loadOrderResultOverride = .success(heldOrder)
        orderService.parkCartResult = .failure(TestError.any)

        // When / Then
        await #expect(throws: POSParkedCartsError.parkFailed) {
            try await sut.park(cart: makeCart(), name: nil, heldOrder: heldOrder)
        }
        #expect(orderService.parkCartCallCount == 1)
        #expect(orderService.syncOrderWasCalled == false)
        #expect(orderService.deleteOrderWasCalled == false)
        #expect(orderService.trashOrderWasCalled == false)
    }

    @Test func test_park_when_list_loaded_then_inserts_new_cart_first_and_updates_count() async throws {
        // Given
        orderService.loadParkedCartsResult = .success([makeParkedCart(id: 10)])
        await sut.loadParkedCarts()
        orderService.parkCartOrderID = 2

        // When
        try await sut.park(cart: makeCart(), name: nil, heldOrder: nil)

        // Then
        #expect(sut.listState.carts?.map(\.id) == [2, 10])
        #expect(sut.parkedCount == 2)
    }

    @Test func test_park_when_list_never_loaded_then_count_stays_nil() async throws {
        // When
        try await sut.park(cart: makeCart(), name: nil, heldOrder: nil)

        // Then
        #expect(sut.listState == .idle)
        #expect(sut.parkedCount == nil)
    }

    @Test func test_park_when_another_park_in_flight_then_throws_parkFailed_without_network_calls() async throws {
        // Given
        var parkContinuation: CheckedContinuation<Void, Never>?
        var firstPark: Task<Void, Error>?
        await withCheckedContinuation { started in
            orderService.onParkCartCalled = {
                await withCheckedContinuation { continuation in
                    parkContinuation = continuation
                    started.resume()
                }
            }
            firstPark = Task {
                try await sut.park(cart: makeCart(), name: nil, heldOrder: nil)
            }
        }
        orderService.onParkCartCalled = nil
        #expect(sut.isParking)

        // When / Then
        await #expect(throws: POSParkedCartsError.parkFailed) {
            try await sut.park(cart: makeCart(), name: nil, heldOrder: nil)
        }
        #expect(orderService.parkCartCallCount == 1)

        parkContinuation?.resume()
        try await #require(firstPark).value
        #expect(orderService.parkCartCallCount == 1)
        #expect(sut.isParking == false)
    }

    // MARK: - Load

    @Test func test_loadParkedCarts_when_success_then_state_is_loaded_and_count_set() async {
        // Given
        let carts = [makeParkedCart(id: 2), makeParkedCart(id: 1)]
        orderService.loadParkedCartsResult = .success(carts)

        // When
        await sut.loadParkedCarts()

        // Then
        #expect(sut.listState == .loaded(carts))
        #expect(sut.parkedCount == 2)
    }

    @Test func test_loadParkedCarts_when_fails_then_state_is_error_and_count_unchanged() async {
        // Given
        orderService.loadParkedCartsResult = .success([makeParkedCart(id: 1)])
        await sut.loadParkedCarts()
        orderService.loadParkedCartsResult = .failure(TestError.any)

        // When
        await sut.loadParkedCarts()

        // Then
        #expect(sut.listState == .error)
        #expect(sut.parkedCount == 1)
    }

    // MARK: - Resume

    @Test func test_resume_when_success_then_deletes_order_removes_row_and_returns_cart() async throws {
        // Given
        let hat = makeProduct(id: 1, name: "Hat")
        let parkedCart = makeParkedCart(id: 5, rows: [.product(productID: 1, name: "Hat", quantity: 2),
                                                      .variation(productID: 2, variationID: 20, name: "Shirt - Large", quantity: 1)])
        orderService.loadParkedCartsResult = .success([parkedCart, makeParkedCart(id: 4)])
        await sut.loadParkedCarts()
        orderService.loadParkedCartResult = .success(parkedCart)
        itemResolver.itemsToReturn = [.simpleProduct(hat)]

        // When
        let resumed = try await sut.resume(parkedCart)

        // Then
        #expect(itemResolver.spyProductIDs == [1])
        #expect(itemResolver.spyVariationIDs == [20])
        #expect(couponService.provideLocalCouponsCallCount == 0)
        #expect(orderService.spyLoadParkedCartOrderID == 5)
        #expect(orderService.spyDeleteOrderID == 5)
        #expect(resumed.cart.purchasableItems.map(\.title) == ["Hat", "Shirt - Large"])
        #expect(resumed.cart.purchasableItems.map(\.quantity) == [2, 1])
        #expect(resumed.missingCouponCodes.isEmpty)
        #expect(sut.listState.carts?.map(\.id) == [4])
        #expect(sut.parkedCount == 1)
    }

    @Test func test_resume_when_order_is_gone_then_throws_alreadyResumed_and_keeps_cart() async {
        // Given
        let parkedCart = makeParkedCart(id: 5)
        orderService.loadParkedCartsResult = .success([parkedCart])
        await sut.loadParkedCarts()
        orderService.loadParkedCartResult = .success(nil)
        orderService.loadParkedCartsResult = .success([])
        orderService.loadParkedCartsWasCalled = false

        // When / Then
        await #expect(throws: POSParkedCartsError.alreadyResumed) {
            _ = try await sut.resume(parkedCart)
        }
        #expect(orderService.deleteOrderWasCalled == false)
        #expect(orderService.loadParkedCartsWasCalled)
        #expect(sut.listState == .loaded([]))
    }

    @Test func test_resume_when_delete_fails_then_throws_and_cart_is_unchanged() async {
        // Given
        let parkedCart = makeParkedCart(id: 5)
        orderService.loadParkedCartsResult = .success([parkedCart])
        await sut.loadParkedCarts()
        orderService.loadParkedCartResult = .success(parkedCart)
        orderService.deleteOrderResult = .failure(TestError.any)

        // When / Then
        await #expect(throws: POSParkedCartsError.resumeFailed) {
            _ = try await sut.resume(parkedCart)
        }
        #expect(orderService.spyDeleteOrderID == 5)
        #expect(sut.listState == .loaded([parkedCart]))
        #expect(sut.parkedCount == 1)
    }

    @Test func test_resume_when_snapshot_version_unknown_then_throws_unsupportedSnapshot_and_does_not_delete() async {
        // Given
        let parkedCart = makeParkedCart(id: 5, snapshot: .failure(.unsupportedVersion(2)))

        // When / Then
        await #expect(throws: POSParkedCartsError.unsupportedSnapshot) {
            _ = try await sut.resume(parkedCart)
        }
        #expect(itemResolver.itemsCallCount == 0)
        #expect(couponService.provideLocalCouponsCallCount == 0)
        #expect(orderService.loadParkedCartWasCalled == false)
        #expect(orderService.deleteOrderWasCalled == false)
    }

    @Test func test_resume_when_item_resolver_fails_then_throws_resumeFailed_and_does_not_delete() async {
        // Given
        let parkedCart = makeParkedCart(id: 5)
        itemResolver.errorToThrow = TestError.any

        // When / Then
        await #expect(throws: POSParkedCartsError.resumeFailed) {
            _ = try await sut.resume(parkedCart)
        }
        #expect(orderService.deleteOrderWasCalled == false)
    }

    @Test func test_resume_when_coupon_not_found_then_returns_missing_code() async throws {
        // Given
        let parkedCart = makeParkedCart(id: 5, rows: [.product(productID: 1, name: "Hat", quantity: 1),
                                                      .coupon(code: "SAVE10"),
                                                      .coupon(code: "GONE")])
        orderService.loadParkedCartResult = .success(parkedCart)
        itemResolver.itemsToReturn = [.simpleProduct(makeProduct(id: 1, name: "Hat"))]
        couponService.localCouponsToReturn = [.coupon(makeCoupon(code: "save10"))]

        // When
        let resumed = try await sut.resume(parkedCart)

        // Then
        #expect(couponService.provideLocalCouponsCallCount == 1)
        #expect(resumed.cart.coupons.map(\.code) == ["save10"])
        #expect(resumed.missingCouponCodes == ["GONE"])
    }

    @Test func test_resume_when_coupon_fetch_fails_then_returns_all_codes_as_missing() async throws {
        // Given
        let parkedCart = makeParkedCart(id: 5, rows: [.product(productID: 1, name: "Hat", quantity: 1),
                                                      .coupon(code: "SAVE10")])
        orderService.loadParkedCartResult = .success(parkedCart)
        couponService.localErrorToThrow = .couponsDisabled

        // When
        let resumed = try await sut.resume(parkedCart)

        // Then
        #expect(resumed.cart.coupons.isEmpty)
        #expect(resumed.missingCouponCodes == ["SAVE10"])
        #expect(orderService.deleteOrderWasCalled)
    }

    @Test func test_resume_when_another_resume_in_flight_then_throws_resumeFailed_without_network_calls() async throws {
        // Given
        let first = makeParkedCart(id: 5)
        let second = makeParkedCart(id: 6)
        orderService.loadParkedCartResult = .success(first)
        var itemsContinuation: CheckedContinuation<Void, Never>?
        var firstResume: Task<POSResumedCart, Error>?
        await withCheckedContinuation { started in
            itemResolver.onItemsCalled = {
                await withCheckedContinuation { continuation in
                    itemsContinuation = continuation
                    started.resume()
                }
            }
            firstResume = Task {
                try await sut.resume(first)
            }
        }
        itemResolver.onItemsCalled = nil
        #expect(sut.isResuming)

        // When / Then
        await #expect(throws: POSParkedCartsError.resumeFailed) {
            _ = try await sut.resume(second)
        }
        #expect(itemResolver.itemsCallCount == 1)
        #expect(orderService.loadParkedCartWasCalled == false)
        #expect(orderService.deleteOrderWasCalled == false)

        itemsContinuation?.resume()
        _ = try await #require(firstResume).value
        #expect(orderService.spyDeleteOrderID == 5)
        #expect(sut.isResuming == false)
    }

    @Test func test_resume_when_loadParkedCart_throws_then_throws_resumeFailed_and_does_not_delete() async {
        // Given
        let parkedCart = makeParkedCart(id: 5)
        orderService.loadParkedCartResult = .failure(TestError.any)

        // When / Then
        await #expect(throws: POSParkedCartsError.resumeFailed) {
            _ = try await sut.resume(parkedCart)
        }
        #expect(orderService.spyLoadParkedCartOrderID == 5)
        #expect(orderService.deleteOrderWasCalled == false)
        #expect(sut.isResuming == false)
    }

    @Test func test_resume_when_snapshot_unreadable_then_throws_unsupportedSnapshot_and_does_not_delete() async {
        // Given
        let parkedCart = makeParkedCart(id: 5, snapshot: .failure(.unreadable))

        // When / Then
        await #expect(throws: POSParkedCartsError.unsupportedSnapshot) {
            _ = try await sut.resume(parkedCart)
        }
        #expect(itemResolver.itemsCallCount == 0)
        #expect(orderService.loadParkedCartWasCalled == false)
        #expect(orderService.deleteOrderWasCalled == false)
        #expect(sut.isResuming == false)
    }

    // MARK: - Delete

    @Test func test_delete_when_still_parked_then_deletes_order_and_removes_row() async throws {
        // Given
        let first = makeParkedCart(id: 2)
        let second = makeParkedCart(id: 1)
        orderService.loadParkedCartsResult = .success([first, second])
        await sut.loadParkedCarts()
        orderService.loadParkedCartResult = .success(first)

        // When
        let deleted = try await sut.delete(first)

        // Then
        #expect(deleted)
        #expect(orderService.spyLoadParkedCartOrderID == 2)
        #expect(orderService.spyDeleteOrderID == 2)
        #expect(sut.listState == .loaded([second]))
        #expect(sut.parkedCount == 1)
    }

    @Test func test_delete_when_order_is_no_longer_parked_then_removes_row_without_deleting() async throws {
        // Given
        let first = makeParkedCart(id: 2)
        let second = makeParkedCart(id: 1)
        orderService.loadParkedCartsResult = .success([first, second])
        await sut.loadParkedCarts()
        orderService.loadParkedCartResult = .success(nil)

        // When
        let deleted = try await sut.delete(first)

        // Then
        #expect(deleted == false)
        #expect(orderService.spyLoadParkedCartOrderID == 2)
        #expect(orderService.deleteOrderWasCalled == false)
        #expect(sut.listState == .loaded([second]))
        #expect(sut.parkedCount == 1)
    }

    @Test func test_delete_when_recheck_fails_then_throws_deleteFailed_without_deleting_and_keeps_row() async {
        // Given
        let parkedCart = makeParkedCart(id: 2)
        orderService.loadParkedCartsResult = .success([parkedCart])
        await sut.loadParkedCarts()
        orderService.loadParkedCartResult = .failure(TestError.any)

        // When / Then
        await #expect(throws: POSParkedCartsError.deleteFailed) {
            try await sut.delete(parkedCart)
        }
        #expect(orderService.deleteOrderWasCalled == false)
        #expect(sut.listState == .loaded([parkedCart]))
        #expect(sut.parkedCount == 1)
    }

    @Test func test_delete_when_fails_then_throws_deleteFailed_and_keeps_row() async {
        // Given
        let parkedCart = makeParkedCart(id: 2)
        orderService.loadParkedCartsResult = .success([parkedCart])
        await sut.loadParkedCarts()
        orderService.loadParkedCartResult = .success(parkedCart)
        orderService.deleteOrderResult = .failure(TestError.any)

        // When / Then
        await #expect(throws: POSParkedCartsError.deleteFailed) {
            try await sut.delete(parkedCart)
        }
        #expect(orderService.spyDeleteOrderID == 2)
        #expect(sut.listState == .loaded([parkedCart]))
        #expect(sut.parkedCount == 1)
    }
}

private enum TestError: Error {
    case any
}

private extension POSParkedCartsListState {
    var carts: [POSParkedCart]? {
        guard case .loaded(let carts) = self else { return nil }
        return carts
    }
}

private extension POSParkedCartsControllerTests {
    func makeCart() -> Cart {
        var cart = Cart()
        cart.add(.simpleProduct(makeProduct(id: 1, name: "Hat")))
        return cart
    }

    func makeParkedCart(id: Int64,
                        rows: [POSParkedCartSnapshot.Row] = [.product(productID: 1, name: "Hat", quantity: 1)]) -> POSParkedCart {
        makeParkedCart(id: id, snapshot: .success(POSParkedCartSnapshot(rows: rows)))
    }

    func makeParkedCart(id: Int64, snapshot: Result<POSParkedCartSnapshot, POSParkedCartSnapshotError>) -> POSParkedCart {
        POSParkedCart(id: id,
                      name: nil,
                      parkedAt: parkedAt,
                      total: "1.00",
                      currency: "USD",
                      itemNames: ["Hat"],
                      itemCount: 1,
                      snapshot: snapshot)
    }

    func makeProduct(id: Int64, name: String) -> POSSimpleProduct {
        POSSimpleProduct(id: POSItemIdentifier(underlyingType: .product, itemID: id),
                         name: name,
                         formattedPrice: "$1.00",
                         productID: id,
                         price: "1.00",
                         manageStock: false,
                         stockQuantity: nil,
                         stockStatusKey: "instock")
    }

    func makeCoupon(code: String) -> POSCoupon {
        POSCoupon(id: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: code, summary: "Summary")
    }
}
