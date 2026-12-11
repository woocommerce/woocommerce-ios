import Foundation
import Testing
import Fakes
@testable import Yosemite

struct POSParkedCartTests {
    private static let parkedAtString = "2026-12-09T10:30:00Z"

    private static func snapshotJSON(version: Int = 1) -> String {
        #"{"version":\#(version),"rows":[{"type":"product","productID":1,"name":"Apples","quantity":2}]}"#
    }

    private static func meta(_ key: String, _ value: String) -> MetaData {
        MetaData(metadataID: 0, key: key, value: value)
    }

    private static func order(status: OrderStatusEnum = .custom("checkout-draft"),
                              fields: [MetaData]? = nil,
                              dateCreated: Date = Date(timeIntervalSince1970: 1)) -> Order {
        Order.fake().copy(
            orderID: 42,
            status: status,
            currency: "USD",
            dateCreated: dateCreated,
            total: "12.50",
            items: [OrderItem.fake().copy(name: "Apples", quantity: 2),
                    OrderItem.fake().copy(name: "Jam", quantity: 1)],
            customFields: fields ?? [
                meta(POSParkedCartMetaKey.parked, "1"),
                meta(POSParkedCartMetaKey.name, "Sam"),
                meta(POSParkedCartMetaKey.parkedAt, parkedAtString),
                meta(POSParkedCartMetaKey.cart, snapshotJSON())
            ]
        )
    }

    @Test func test_snapshot_round_trips_through_JSON() throws {
        // Given
        let snapshot = POSParkedCartSnapshot(version: 1, rows: [
            .product(productID: 1, name: "Apples", quantity: 2),
            .variation(productID: 2, variationID: 3, name: "Shirt - L", quantity: 1),
            .coupon(code: "SAVE10"),
            .customAmount(name: "Delivery", amount: "5.00", isTaxable: true)
        ])

        // When
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(POSParkedCartSnapshot.self, from: data)

        // Then
        #expect(decoded == snapshot)
    }

    @Test func test_init_order_when_pos_parked_meta_and_checkout_draft_then_maps_fields() throws {
        // Given
        let order = Self.order()

        // When
        let cart = try #require(POSParkedCart(order: order))

        // Then
        #expect(cart.id == 42)
        #expect(cart.name == "Sam")
        #expect(cart.itemNames == ["Apples", "Jam"])
        #expect(cart.itemCount == 3)
        #expect(cart.total == "12.50")
        #expect(cart.currency == "USD")
        #expect(cart.parkedAt == ISO8601DateFormatter().date(from: Self.parkedAtString))
        #expect(cart.snapshot == .success(POSParkedCartSnapshot(version: 1, rows: [
            .product(productID: 1, name: "Apples", quantity: 2)
        ])))
    }

    @Test func test_init_order_when_pos_parked_missing_then_nil() {
        // Given
        let order = Self.order(fields: [Self.meta(POSParkedCartMetaKey.cart, Self.snapshotJSON())])

        // When
        let cart = POSParkedCart(order: order)

        // Then
        #expect(cart == nil)
    }

    @Test func test_init_order_when_status_pending_then_nil() {
        // Given
        let order = Self.order(status: .pending)

        // When
        let cart = POSParkedCart(order: order)

        // Then
        #expect(cart == nil)
    }

    @Test func test_init_order_when_snapshot_version_2_then_snapshot_is_unsupportedVersion() throws {
        // Given
        let order = Self.order(fields: [Self.meta(POSParkedCartMetaKey.parked, "1"),
                                        Self.meta(POSParkedCartMetaKey.cart, Self.snapshotJSON(version: 2))])

        // When
        let cart = try #require(POSParkedCart(order: order))

        // Then
        #expect(cart.snapshot == .failure(.unsupportedVersion(2)))
    }

    @Test func test_init_order_when_snapshot_is_not_json_then_snapshot_is_unreadable() throws {
        // Given
        let order = Self.order(fields: [Self.meta(POSParkedCartMetaKey.parked, "1"),
                                        Self.meta(POSParkedCartMetaKey.cart, "not json")])

        // When
        let cart = try #require(POSParkedCart(order: order))

        // Then
        #expect(cart.snapshot == .failure(.unreadable))
    }

    @Test func test_init_order_when_snapshot_meta_missing_then_snapshot_is_missing() throws {
        // Given
        let order = Self.order(fields: [Self.meta(POSParkedCartMetaKey.parked, "1")])

        // When
        let cart = try #require(POSParkedCart(order: order))

        // Then
        #expect(cart.snapshot == .failure(.missing))
    }

    @Test func test_init_order_when_version_1_rows_malformed_then_snapshot_is_unreadable() throws {
        // Given
        let json = #"{"version":1,"rows":[{"type":"bogus"}]}"#
        let order = Self.order(fields: [Self.meta(POSParkedCartMetaKey.parked, "1"),
                                        Self.meta(POSParkedCartMetaKey.cart, json)])

        // When
        let cart = try #require(POSParkedCart(order: order))

        // Then
        #expect(cart.snapshot == .failure(.unreadable))
    }

    @Test func test_init_order_when_pos_parked_at_missing_then_uses_dateCreated() throws {
        // Given
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let order = Self.order(fields: [Self.meta(POSParkedCartMetaKey.parked, "1")], dateCreated: created)

        // When
        let cart = try #require(POSParkedCart(order: order))

        // Then
        #expect(cart.parkedAt == created)
    }

    @Test func test_init_order_when_name_is_whitespace_then_name_is_nil() throws {
        // Given
        let order = Self.order(fields: [Self.meta(POSParkedCartMetaKey.parked, "1"),
                                        Self.meta(POSParkedCartMetaKey.name, "   ")])

        // When
        let cart = try #require(POSParkedCart(order: order))

        // Then
        #expect(cart.name == nil)
    }

    @Test func test_snapshot_decodes_pinned_JSON_for_every_row_type() throws {
        // Given
        let json = #"""
        {"version":1,"rows":[
        {"type":"product","productID":1,"name":"Apples","quantity":2},
        {"type":"variation","productID":2,"variationID":3,"name":"Shirt - L","quantity":1},
        {"type":"coupon","code":"SAVE10"},
        {"type":"customAmount","name":"Delivery","amount":"5.00","isTaxable":true}
        ]}
        """#

        // When
        let snapshot = try JSONDecoder().decode(POSParkedCartSnapshot.self, from: Data(json.utf8))

        // Then
        #expect(snapshot == POSParkedCartSnapshot(version: 1, rows: [
            .product(productID: 1, name: "Apples", quantity: 2),
            .variation(productID: 2, variationID: 3, name: "Shirt - L", quantity: 1),
            .coupon(code: "SAVE10"),
            .customAmount(name: "Delivery", amount: "5.00", isTaxable: true)
        ]))
    }

    @Test func test_init_order_when_pos_parked_at_has_fractional_seconds_then_parses_it() throws {
        // Given
        let order = Self.order(fields: [Self.meta(POSParkedCartMetaKey.parked, "1"),
                                        Self.meta(POSParkedCartMetaKey.parkedAt, "2026-12-09T10:30:00.500Z")])

        // When
        let cart = try #require(POSParkedCart(order: order))

        // Then
        #expect(cart.parkedAt == Date(timeIntervalSince1970: 1_796_812_200.5))
    }

    @Test func test_init_order_when_quantity_is_fractional_then_item_count_rounds_to_nearest() throws {
        // Given
        let order = Self.order().copy(items: [OrderItem.fake().copy(name: "Cheese", quantity: 2.5),
                                              OrderItem.fake().copy(name: "Ham", quantity: 1.4)])

        // When
        let cart = try #require(POSParkedCart(order: order))

        // Then
        #expect(cart.itemCount == 4)
    }

    @Test func test_init_order_when_custom_amount_only_then_item_count_counts_custom_amounts() throws {
        // Given
        let json = #"{"version":1,"rows":[{"type":"customAmount","name":"Delivery","amount":"5.00","isTaxable":true}]}"#
        let order = Self.order(fields: [Self.meta(POSParkedCartMetaKey.parked, "1"),
                                        Self.meta(POSParkedCartMetaKey.cart, json)])
            .copy(items: [], fees: [OrderFeeLine.fake().copy(name: "Delivery"), OrderFeeLine.fake().copy(name: "Plugin fee")])

        // When
        let cart = try #require(POSParkedCart(order: order))

        // Then
        #expect(cart.itemCount == 1)
    }

    @Test func test_init_order_when_snapshot_unreadable_then_item_count_falls_back_to_fee_lines() throws {
        // Given
        let order = Self.order(fields: [Self.meta(POSParkedCartMetaKey.parked, "1"),
                                        Self.meta(POSParkedCartMetaKey.cart, "not json")])
            .copy(items: [OrderItem.fake().copy(name: "Apples", quantity: 2)], fees: [OrderFeeLine.fake().copy(name: "Delivery")])

        // When
        let cart = try #require(POSParkedCart(order: order))

        // Then
        #expect(cart.itemCount == 3)
    }
}
