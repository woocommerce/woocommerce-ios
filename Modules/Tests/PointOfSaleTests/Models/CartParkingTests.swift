import Foundation
import Testing
@testable import PointOfSale
import enum Yosemite.POSItem
import struct Yosemite.POSCoupon
import struct Yosemite.POSCustomAmount
import struct Yosemite.POSItemIdentifier
import struct Yosemite.POSParkedCartSnapshot
import struct Yosemite.POSSimpleProduct
import struct Yosemite.POSVariation

struct CartParkingTests {
    @Test func test_parkedSnapshot_keeps_cart_order_and_quantities_and_skips_error_rows() {
        // Given
        var cart = Cart()
        cart.purchasableItems = [
            makeRow(.simpleProduct(makeProduct(id: 1, name: "Hat")), quantity: 3),
            Cart.PurchasableItem(id: UUID(), title: "Scan failed", subtitle: nil, quantity: 1, state: .error),
            Cart.PurchasableItem.loading(id: UUID()),
            makeRow(.variation(makeVariation(productID: 2, variationID: 20, parent: "Shirt", name: "Large")), quantity: 2)
        ]
        cart.coupons = [makeCouponItem(code: "B"), makeCouponItem(code: "A")]
        cart.customAmounts = [POSCustomAmount(name: "Fee", amount: "5.00", isTaxable: true)]

        // When
        let snapshot = cart.parkedSnapshot

        // Then
        #expect(snapshot.rows == [
            .product(productID: 1, name: "Hat", quantity: 3),
            .variation(productID: 2, variationID: 20, name: "Shirt - Large", quantity: 2),
            .coupon(code: "B"),
            .coupon(code: "A"),
            .customAmount(name: "Fee", amount: "5.00", isTaxable: true)
        ])
    }

    @Test func test_parkedItemCount_sums_loaded_quantities_and_custom_amounts_but_not_coupons_or_error_rows() {
        // Given
        var cart = Cart()
        cart.purchasableItems = [
            makeRow(.simpleProduct(makeProduct(id: 1, name: "Hat")), quantity: 3),
            Cart.PurchasableItem(id: UUID(), title: "Scan failed", subtitle: nil, quantity: 1, state: .error),
            Cart.PurchasableItem.loading(id: UUID())
        ]
        cart.coupons = [makeCouponItem(code: "A")]
        cart.customAmounts = [POSCustomAmount(name: "Fee", amount: "5.00", isTaxable: true)]

        // When / Then
        #expect(cart.parkedItemCount == 4)
    }

    @Test func test_fromParkedSnapshot_round_trips_products_variations_coupons_and_custom_amounts() {
        // Given
        let hat = makeProduct(id: 1, name: "Hat")
        let shirt = makeVariation(productID: 2, variationID: 20, parent: "Shirt", name: "Large")
        let cap = makeProduct(id: 3, name: "Cap")
        var cart = Cart()
        cart.purchasableItems = [
            makeRow(.simpleProduct(hat), quantity: 3),
            makeRow(.variation(shirt), quantity: 2),
            makeRow(.simpleProduct(cap), quantity: 1)
        ]
        cart.coupons = [makeCouponItem(code: "B"), makeCouponItem(code: "A")]
        cart.customAmounts = [POSCustomAmount(name: "Fee", amount: "5.00", isTaxable: true),
                              POSCustomAmount(name: "Gift", amount: "1.50", isTaxable: false)]
        let coupons = [makeCoupon(code: "A"), makeCoupon(code: "B")]

        // When
        let result = Cart.fromParkedSnapshot(cart.parkedSnapshot,
                                             catalogItems: [.simpleProduct(cap), .variation(shirt), .simpleProduct(hat)],
                                             availableCoupons: coupons)

        // Then
        #expect(result.missingCouponCodes.isEmpty)
        #expect(result.cart.parkedSnapshot == cart.parkedSnapshot)
        #expect(result.cart.purchasableItems.map(\.title) == ["Hat", "Shirt", "Cap"])
        #expect(result.cart.purchasableItems.map(\.quantity) == [3, 2, 1])
        #expect(result.cart.purchasableItems[1].subtitle == "Large")
        #expect(result.cart.purchasableItems.map(\.formattedPrice) == ["$1.00", "$2.00", "$1.00"])
        #expect(result.cart.coupons.map(\.code) == ["B", "A"])
        #expect(result.cart.customAmounts.map(\.name) == ["Fee", "Gift"])
        #expect(result.cart.customAmounts.map(\.amount) == ["5.00", "1.50"])
        #expect(result.cart.customAmounts.map(\.isTaxable) == [true, false])
    }

    @Test func test_fromParkedSnapshot_when_product_missing_then_adds_error_row_with_saved_name() {
        // Given
        let hat = makeProduct(id: 1, name: "Hat")
        let snapshot = POSParkedCartSnapshot(rows: [
            .product(productID: 9, name: "Gone", quantity: 4),
            .variation(productID: 2, variationID: 20, name: "Shirt - Large", quantity: 2),
            .product(productID: 1, name: "Hat", quantity: 1)
        ])

        // When
        let result = Cart.fromParkedSnapshot(snapshot, catalogItems: [.simpleProduct(hat)], availableCoupons: [])

        // Then
        let rows = result.cart.purchasableItems
        #expect(rows.map(\.title) == ["Gone", "Shirt - Large", "Hat"])
        #expect(rows.map(\.quantity) == [4, 2, 1])
        #expect(rows[0].subtitle == "No longer available")
        #expect(rows[1].subtitle == "No longer available")
        #expect(rows[2].subtitle == nil)
        guard case .error = rows[0].state, case .error = rows[1].state, case .loaded = rows[2].state else {
            Issue.record("Unexpected row states")
            return
        }
        #expect(rows[0].posItemIdentifier.underlyingType == .error)
    }

    @Test func test_fromParkedSnapshot_when_coupon_missing_then_leaves_it_out_and_returns_code() {
        // Given
        let snapshot = POSParkedCartSnapshot(rows: [.coupon(code: "OLD"), .coupon(code: "save10"), .coupon(code: "GONE")])

        // When
        let result = Cart.fromParkedSnapshot(snapshot,
                                             catalogItems: [],
                                             availableCoupons: [makeCoupon(code: "SAVE10", appliesToWholeCart: true)])

        // Then
        #expect(result.cart.coupons.map(\.code) == ["SAVE10"])
        #expect(result.cart.coupons.first?.appliesToWholeCart == true)
        #expect(result.missingCouponCodes == ["OLD", "GONE"])
    }

    @Test func test_hasLoadedItems_when_only_error_rows_then_false() {
        // Given
        var cart = Cart()
        cart.purchasableItems = [Cart.PurchasableItem(id: UUID(), title: "x", subtitle: nil, quantity: 1, state: .error),
                                 Cart.PurchasableItem.loading(id: UUID())]
        cart.coupons = [makeCouponItem(code: "A")]

        // When, Then
        #expect(cart.hasLoadedItems == false)
    }

    @Test func test_hasLoadedItems_when_loaded_item_or_custom_amount_then_true() {
        // Given
        var withItem = Cart()
        withItem.purchasableItems = [makeRow(.simpleProduct(makeProduct(id: 1, name: "Hat")), quantity: 1)]
        var withCustomAmount = Cart()
        withCustomAmount.customAmounts = [POSCustomAmount(name: "Fee", amount: "5.00", isTaxable: true)]

        // When, Then
        #expect(withItem.hasLoadedItems)
        #expect(withCustomAmount.hasLoadedItems)
    }
}

private extension CartParkingTests {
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

    func makeVariation(productID: Int64, variationID: Int64, parent: String, name: String) -> POSVariation {
        POSVariation(id: POSItemIdentifier(underlyingType: .variation, itemID: variationID),
                     name: name,
                     formattedPrice: "$2.00",
                     price: "2.00",
                     productID: productID,
                     variationID: variationID,
                     parentProductName: parent)
    }

    func makeRow(_ item: POSItem, quantity: Int) -> Cart.PurchasableItem {
        var cart = Cart()
        cart.add(item)
        let row = cart.purchasableItems[0]
        return Cart.PurchasableItem(id: row.id, title: row.title, subtitle: row.subtitle, quantity: quantity, state: row.state)
    }

    func makeCoupon(code: String, appliesToWholeCart: Bool = false) -> POSCoupon {
        POSCoupon(id: POSItemIdentifier(underlyingType: .coupon, itemID: 1),
                  code: code,
                  summary: "Summary",
                  appliesToWholeCart: appliesToWholeCart)
    }

    func makeCouponItem(code: String) -> Cart.CouponItem {
        Cart.CouponItem(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: code, summary: "Summary")
    }
}
