import Foundation
import Testing
@testable import PointOfSale
import struct Yosemite.POSCustomAmount
import struct Yosemite.POSItemIdentifier

struct CartViewHelperTests {
    let sut = CartViewHelper()

    @Test(arguments: [PointOfSaleCardPaymentState.cardInserted, .processingPayment, .paymentError, .cardPaymentSuccessful])
    func shouldPreventCartEditing_when_card_was_presented_or_payment_finished_then_returns_true(
        cardState: PointOfSaleCardPaymentState
    ) async throws {
        // When, Then
        #expect(sut.shouldPreventCartEditing(paymentState: PointOfSalePaymentState(card: cardState, cash: .idle)) == true)
    }

    @Test(arguments: [PointOfSaleCardPaymentState.idle,
                      .validatingOrder,
                      .validatingOrderError,
                      .preparingReader,
                      .paymentIntentCreationError,
                      .acceptingCard])
    func shouldPreventCartEditing_when_no_card_was_presented_then_returns_false(
        cardState: PointOfSaleCardPaymentState
    ) async throws {
        // When, Then
        #expect(sut.shouldPreventCartEditing(paymentState: PointOfSalePaymentState(card: cardState, cash: .idle)) == false)
    }

    @Test(arguments: [(PointOfSaleFreeOrderState.idle, false), (.processing, true), (.completed, true)])
    func test_shouldPreventCartEditing_when_free_order_starts_then_locks_cart(freeOrder: PointOfSaleFreeOrderState, expected: Bool) {
        // Given
        var paymentState = PointOfSalePaymentState.idle
        paymentState.freeOrder = freeOrder

        // When, Then
        #expect(sut.shouldPreventCartEditing(paymentState: paymentState) == expected)
    }

    @Test(arguments: zip([0, 1, 2, 3], [nil, "1 item", "2 items", "3 items"]))
    func itemsInCartLabel(_ count: Int, _ expected: String?) async throws {
        // Given

        // When, Then
        #expect(sut.itemsInCartLabel(for: count) == expected)
    }

    @Test(arguments: [PointOfSaleOrderStage.building, .finalizing])
    func displayedOrderStage_when_compact_then_returns_building(orderStage: PointOfSaleOrderStage) {
        // When, Then
        #expect(sut.displayedOrderStage(orderStage: orderStage, isCompact: true) == .building)
    }

    @Test(arguments: [PointOfSaleOrderStage.building, .finalizing])
    func displayedOrderStage_when_not_compact_then_returns_the_order_stage(orderStage: PointOfSaleOrderStage) {
        // When, Then
        #expect(sut.displayedOrderStage(orderStage: orderStage, isCompact: false) == orderStage)
    }

    @Test func shouldShowClearCartButton_empty_cart_false() async throws {
        #expect(sut.shouldShowClearCartButton(cart: .init(), orderStage: .building) == false)
        #expect(sut.shouldShowClearCartButton(cart: .init(), orderStage: .finalizing) == false)
    }

    @Test func shouldShowClearCartButton_items_in_cart_and_building_true() async throws {
        #expect(sut.shouldShowClearCartButton(cart: .init(purchasableItems: [makeItem()]), orderStage: .building) == true)
    }

    @Test func shouldShowClearCartButton_items_in_cart_and_finalizing_false() async throws {
        #expect(sut.shouldShowClearCartButton(cart: .init(purchasableItems: [makeItem()]), orderStage: .finalizing) == false)
    }

    @Test func couponRowState_building_stage_returns_idle() async throws {
        // Given
        let coupon = Cart.CouponItem(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "TEST10", summary: "")
        let orderState = PointOfSaleOrderState.loaded(PointOfSaleOrderTotals(
            cartTotal: "$10.00",
            orderTotal: "$12.00",
            taxTotal: "$2.00",
            orderTotalDecimal: 12.0))

        // When, Then
        #expect(sut.couponRowState(orderStage: .building,
                                   orderState: orderState,
                                   couponItem: coupon,
                                   cart: Cart()) == .idle)
    }

    @Test func couponRowState_finalizing_and_syncing_returns_validating() async throws {
        // Given
        let coupon = Cart.CouponItem(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "TEST10", summary: "")

        // When, Then
        #expect(sut.couponRowState(orderStage: .finalizing,
                                   orderState: .syncing,
                                   couponItem: coupon,
                                   cart: Cart()) == .validating)
    }

    @Test func couponRowState_finalizing_and_loaded_with_matching_coupon_returns_valid() async throws {
        // Given
        let couponCode = "TEST10"
        let coupon = Cart.CouponItem(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: couponCode, summary: "")
        let couponTotal = PointOfSaleCouponTotal(code: couponCode, total: "10.00")
        let orderTotals = PointOfSaleOrderTotals(
            cartTotal: "$10.00",
            orderTotal: "$12.00",
            taxTotal: "$2.00",
            orderTotalDecimal: 12.0,
            couponsTotals: [couponTotal])

        // When, Then
        #expect(sut.couponRowState(orderStage: .finalizing,
                                   orderState: .loaded(orderTotals),
                                   couponItem: coupon,
                                   cart: Cart()) == .valid(couponTotal))
    }

    @Test func couponRowState_coupon_code_match_is_case_insensitive() async throws {
        // Given
        let coupon = Cart.CouponItem(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "TEST10", summary: "")
        let couponTotal = PointOfSaleCouponTotal(code: "test10", total: "10.00")
        let orderTotals = PointOfSaleOrderTotals(
            cartTotal: "$10.00",
            orderTotal: "$12.00",
            taxTotal: "$2.00",
            orderTotalDecimal: 12.0,
            couponsTotals: [couponTotal])

        // When, Then
        #expect(sut.couponRowState(orderStage: .finalizing,
                                   orderState: .loaded(orderTotals),
                                   couponItem: coupon,
                                   cart: Cart()) == .valid(couponTotal))
    }

    @Test func couponRowState_finalizing_and_loaded_with_no_matching_coupon_returns_idle() async throws {
        // Given
        let coupon = Cart.CouponItem(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "TEST10", summary: "")
        let orderTotals = PointOfSaleOrderTotals(
            cartTotal: "$10.00",
            orderTotal: "$12.00",
            taxTotal: "$2.00",
            orderTotalDecimal: 12.0,
            couponsTotals: [])

        // When, Then
        #expect(sut.couponRowState(orderStage: .finalizing,
                                   orderState: .loaded(orderTotals),
                                   couponItem: coupon,
                                   cart: Cart()) == .idle)
    }

    @Test func couponRowState_finalizing_and_invalid_coupon_error_returns_invalid() async throws {
        // Given
        let coupon = Cart.CouponItem(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "TEST10", summary: "")

        // When, Then
        #expect(sut.couponRowState(orderStage: .finalizing,
                                   orderState: .error(.invalidCoupon("Invalid coupon"), {}),
                                   couponItem: coupon,
                                   cart: Cart()) == .invalid)
    }

    @Test func couponRowState_finalizing_and_other_error_returns_idle() async throws {
        // Given
        let coupon = Cart.CouponItem(id: UUID(), posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "TEST10", summary: "")

        // When, Then
        #expect(sut.couponRowState(orderStage: .finalizing,
                                   orderState: .error(.other("Some other error"), {}),
                                   couponItem: coupon,
                                   cart: Cart()) == .idle)
    }

    @Test func test_couponRowState_when_coupon_is_not_sent_then_returns_notApplied() {
        // Given
        let cart = makeCartWithCoupon(appliesToWholeCart: true)
        let orderStates: [PointOfSaleOrderState] = [.syncing, makeLoadedOrderState()]

        // When, Then
        for orderState in orderStates {
            #expect(sut.couponRowState(orderStage: .finalizing,
                                       orderState: orderState,
                                       couponItem: cart.coupons[0],
                                       cart: cart) == .notApplied)
        }
    }

    @Test func test_couponRowState_when_plugin_coupon_gives_no_discount_on_custom_amounts_then_returns_notApplied() {
        // Given
        let cart = makeCartWithCoupon(appliesToWholeCart: false, mayDiscountCustomAmounts: true)
        let orderState = makeLoadedOrderState(couponsTotals: [makeCouponTotal(hasDiscount: false)])

        // When, Then
        #expect(sut.couponRowState(orderStage: .finalizing,
                                   orderState: orderState,
                                   couponItem: cart.coupons[0],
                                   cart: cart) == .notApplied)
    }

    @Test func couponRowState_coupon_without_discount_and_products_in_cart_returns_valid() async throws {
        // Given
        var cart = makeCartWithCoupon(appliesToWholeCart: true)
        cart.purchasableItems = [makeItem()]
        let couponTotal = makeCouponTotal(hasDiscount: false)
        let orderState = makeLoadedOrderState(couponsTotals: [couponTotal])

        // When, Then
        #expect(sut.couponRowState(orderStage: .finalizing,
                                   orderState: orderState,
                                   couponItem: cart.coupons[0],
                                   cart: cart) == .valid(couponTotal))
    }

    @Test func couponRowState_plugin_coupon_with_discount_and_only_custom_amounts_returns_valid() async throws {
        // Given
        let cart = makeCartWithCoupon(appliesToWholeCart: false, mayDiscountCustomAmounts: true)
        let couponTotal = makeCouponTotal(hasDiscount: true)
        let orderState = makeLoadedOrderState(couponsTotals: [couponTotal])

        // When, Then
        #expect(sut.couponRowState(orderStage: .finalizing,
                                   orderState: orderState,
                                   couponItem: cart.coupons[0],
                                   cart: cart) == .valid(couponTotal))
    }

    @Test func discountNotAppliedNote_building_stage_returns_false() async throws {
        // Given
        let cart = makeCartWithCoupon(appliesToWholeCart: true)
        let orderState = makeLoadedOrderState(couponsTotals: [makeCouponTotal(hasDiscount: true)])

        // When, Then
        #expect(sut.shouldShowCustomAmountDiscountNotAppliedNote(orderStage: .building,
                                                                 orderState: orderState,
                                                                 cart: cart) == false)
    }

    @Test func discountNotAppliedNote_finalizing_and_syncing_returns_false() async throws {
        // Given
        let cart = makeCartWithCoupon(appliesToWholeCart: true)

        // When, Then
        #expect(sut.shouldShowCustomAmountDiscountNotAppliedNote(orderStage: .finalizing,
                                                                 orderState: .syncing,
                                                                 cart: cart) == false)
    }

    @Test func discountNotAppliedNote_finalizing_and_error_returns_false() async throws {
        // Given
        let cart = makeCartWithCoupon(appliesToWholeCart: true)

        // When, Then
        #expect(sut.shouldShowCustomAmountDiscountNotAppliedNote(orderStage: .finalizing,
                                                                 orderState: .error(.invalidCoupon("Invalid coupon"), {}),
                                                                 cart: cart) == false)
    }

    @Test func discountNotAppliedNote_whole_cart_coupon_with_discount_returns_true() async throws {
        // Given
        let cart = makeCartWithCoupon(appliesToWholeCart: true)
        let orderState = makeLoadedOrderState(couponsTotals: [makeCouponTotal(hasDiscount: true)])

        // When, Then
        #expect(sut.shouldShowCustomAmountDiscountNotAppliedNote(orderStage: .finalizing,
                                                                 orderState: orderState,
                                                                 cart: cart) == true)
    }

    @Test func discountNotAppliedNote_whole_cart_coupon_without_discount_returns_false() async throws {
        // Given
        let cart = makeCartWithCoupon(appliesToWholeCart: true)
        let orderState = makeLoadedOrderState(couponsTotals: [makeCouponTotal(hasDiscount: false)])

        // When, Then
        #expect(sut.shouldShowCustomAmountDiscountNotAppliedNote(orderStage: .finalizing,
                                                                 orderState: orderState,
                                                                 cart: cart) == false)
    }

    @Test func discountNotAppliedNote_restricted_coupon_with_discount_returns_false() async throws {
        // Given
        let cart = makeCartWithCoupon(appliesToWholeCart: false)
        let orderState = makeLoadedOrderState(couponsTotals: [makeCouponTotal(hasDiscount: true)])

        // When, Then
        #expect(sut.shouldShowCustomAmountDiscountNotAppliedNote(orderStage: .finalizing,
                                                                 orderState: orderState,
                                                                 cart: cart) == false)
    }

    @Test func discountNotAppliedNote_no_coupons_in_cart_returns_false() async throws {
        // Given
        let cart = Cart(customAmounts: [POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: true)])
        let orderState = makeLoadedOrderState(couponsTotals: [makeCouponTotal(hasDiscount: true)])

        // When, Then
        #expect(sut.shouldShowCustomAmountDiscountNotAppliedNote(orderStage: .finalizing,
                                                                 orderState: orderState,
                                                                 cart: cart) == false)
    }

    @Test func discountNotAppliedNote_coupon_code_match_is_case_insensitive() async throws {
        // Given
        let cart = makeCartWithCoupon(code: "test10", appliesToWholeCart: true)
        let orderState = makeLoadedOrderState(couponsTotals: [makeCouponTotal(code: "TEST10", hasDiscount: true)])

        // When, Then
        #expect(sut.shouldShowCustomAmountDiscountNotAppliedNote(orderStage: .finalizing,
                                                                 orderState: orderState,
                                                                 cart: cart) == true)
    }

    @Test func discountNotAppliedNote_discount_from_different_coupon_returns_false() async throws {
        // Given
        let cart = makeCartWithCoupon(code: "WHOLECART", appliesToWholeCart: true)
        let orderState = makeLoadedOrderState(couponsTotals: [makeCouponTotal(code: "OTHER", hasDiscount: true)])

        // When, Then
        #expect(sut.shouldShowCustomAmountDiscountNotAppliedNote(orderStage: .finalizing,
                                                                 orderState: orderState,
                                                                 cart: cart) == false)
    }

    @Test func itemDiscountedNote_building_stage_returns_false() async throws {
        // Given
        let cartItem = makeItem()
        let orderState = makeLoadedOrderState(discountedCartItemIDs: [cartItem.id])

        // When, Then
        #expect(sut.shouldShowItemDiscountedNote(orderStage: .building,
                                                 orderState: orderState,
                                                 cartItem: cartItem) == false)
    }

    @Test func itemDiscountedNote_finalizing_and_syncing_returns_false() async throws {
        // Given
        let cartItem = makeItem()

        // When, Then
        #expect(sut.shouldShowItemDiscountedNote(orderStage: .finalizing,
                                                 orderState: .syncing,
                                                 cartItem: cartItem) == false)
    }

    @Test func itemDiscountedNote_finalizing_and_item_discounted_returns_true() async throws {
        // Given
        let cartItem = makeItem()
        let orderState = makeLoadedOrderState(discountedCartItemIDs: [cartItem.id])

        // When, Then
        #expect(sut.shouldShowItemDiscountedNote(orderStage: .finalizing,
                                                 orderState: orderState,
                                                 cartItem: cartItem) == true)
    }

    @Test func itemDiscountedNote_finalizing_and_item_not_discounted_returns_false() async throws {
        // Given
        let cartItem = makeItem()
        let orderState = makeLoadedOrderState(discountedCartItemIDs: [UUID()])

        // When, Then
        #expect(sut.shouldShowItemDiscountedNote(orderStage: .finalizing,
                                                 orderState: orderState,
                                                 cartItem: cartItem) == false)
    }

    @Test func shouldShowCheckout_when_not_building_stage_returns_false() async throws {
        // Given
        let cart = Cart(purchasableItems: [makeItem()])

        // When, Then
        #expect(sut.shouldShowCheckout(orderStage: .finalizing, cart: cart) == false)
    }

    @Test func shouldShowCheckout_when_building_stage_and_empty_cart_returns_false() async throws {
        // Given
        let cart = Cart()

        // When, Then
        #expect(sut.shouldShowCheckout(orderStage: .building, cart: cart) == false)
    }

    @Test func shouldShowCheckout_when_building_stage_and_cart_has_purchasable_items_returns_true() async throws {
        // Given
        let cart = Cart(purchasableItems: [makeItem()])

        // When, Then
        #expect(sut.shouldShowCheckout(orderStage: .building, cart: cart) == true)
    }

    @Test func shouldShowCheckout_when_building_stage_and_cart_has_only_custom_amounts_returns_true() async throws {
        // Given
        let cart = Cart(customAmounts: [POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: true)])

        // When, Then
        #expect(sut.shouldShowCheckout(orderStage: .building, cart: cart) == true)
    }

    @Test func hasUnresolvedItems_when_cart_is_empty_returns_false() async throws {
        // Given
        let cart = Cart()

        // When, Then
        #expect(sut.hasUnresolvedItems(cart: cart) == false)
    }

    @Test func hasUnresolvedItems_when_cart_has_only_loaded_items_returns_false() async throws {
        // Given
        let cart = Cart(purchasableItems: [makeItem()])

        // When, Then
        #expect(sut.hasUnresolvedItems(cart: cart) == false)
    }

    @Test func hasUnresolvedItems_when_cart_has_loading_item_returns_true() async throws {
        // Given
        let loadingItem = Cart.PurchasableItem.loading(id: UUID())
        let cart = Cart(purchasableItems: [loadingItem])

        // When, Then
        #expect(sut.hasUnresolvedItems(cart: cart) == true)
    }

    @Test func hasUnresolvedItems_when_cart_has_error_item_returns_true() async throws {
        // Given
        let errorItem = Cart.PurchasableItem(
            id: UUID(),
            title: "",
            subtitle: "",
            quantity: 1,
            state: .error
        )
        let cart = Cart(purchasableItems: [errorItem])

        // When, Then
        #expect(sut.hasUnresolvedItems(cart: cart) == true)
    }

    @Test func hasUnresolvedItems_when_cart_has_mixed_items_returns_true() async throws {
        // Given
        let loadingItem = Cart.PurchasableItem.loading(id: UUID())
        let loadedItem = makeItem()
        let cart = Cart(purchasableItems: [loadingItem, loadedItem])

        // When, Then
        #expect(sut.hasUnresolvedItems(cart: cart) == true)
    }
}

private func makeItem() -> Cart.PurchasableItem {
    .init(id: UUID(),
          item: MockPOSOrderableItem(name: "Item", formattedPrice: "$1.00"),
          title: "Item",
          subtitle: nil,
          quantity: 1)
}

private func makeCartWithCoupon(code: String = "TEST10",
                                appliesToWholeCart: Bool,
                                mayDiscountCustomAmounts: Bool = false) -> Cart {
    Cart(coupons: [Cart.CouponItem(id: UUID(),
                                   posItemIdentifier: POSItemIdentifier(underlyingType: .coupon, itemID: 1),
                                   code: code,
                                   summary: "",
                                   appliesToWholeCart: appliesToWholeCart,
                                   mayDiscountCustomAmounts: mayDiscountCustomAmounts)],
         customAmounts: [POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: true)])
}

private func makeCouponTotal(code: String = "TEST10", hasDiscount: Bool) -> PointOfSaleCouponTotal {
    PointOfSaleCouponTotal(code: code, total: "-$1.00", hasDiscount: hasDiscount)
}

private func makeLoadedOrderState(couponsTotals: [PointOfSaleCouponTotal] = [],
                                  discountedCartItemIDs: Set<UUID> = []) -> PointOfSaleOrderState {
    .loaded(PointOfSaleOrderTotals(
        cartTotal: "$10.00",
        orderTotal: "$12.00",
        taxTotal: "$2.00",
        orderTotalDecimal: 12.0,
        couponsTotals: couponsTotals,
        discountedCartItemIDs: discountedCartItemIDs))
}
