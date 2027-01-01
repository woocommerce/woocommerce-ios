import Foundation
import Testing
@testable import Yosemite
import enum Networking.DotcomError
import enum Networking.NetworkError
import enum Alamofire.AFError
import struct Networking.AnyDecodable

struct POSOrderServiceTests {
    let sut: POSOrderService
    let mockOrdersRemote: MockPOSOrdersRemote

    init() {
        let mockOrdersRemote = MockPOSOrdersRemote()
        self.mockOrdersRemote = mockOrdersRemote
        self.sut = POSOrderService(siteID: 123, ordersRemote: mockOrdersRemote)
    }

    @Test
    func syncOrder_creates_a_new_order() async throws {
        // Given

        // When
        _ = try await sut.syncOrder(cart: .init(), currency: .USD)

        // Then
        #expect(mockOrdersRemote.createPOSOrderCalled == true)
    }

    @Test
    func syncOrder_creates_a_new_order_using_passed_currency() async throws {
        // Given

        // When
        _ = try await sut.syncOrder(cart: .init(), currency: .EUR)

        // Then
        #expect(mockOrdersRemote.spyCreatePOSOrder?.currency.uppercased() == "EUR")
        let fields = try #require(mockOrdersRemote.spyCreatePOSOrderFields)
        #expect(fields.contains(.currency) == true)
    }

    @Test
    func syncOrder_adds_cart_items_to_new_order() async throws {
        // Given
        let cart = POSCart(items: [
            makePOSCartItem(productID: 100, quantity: 2),
            makePOSCartItem(productID: 102, quantity: 1)
        ])

        // When
        _ = try await sut.syncOrder(cart: cart, currency: .USD)

        // Then
        let createdOrderItems = try #require(mockOrdersRemote.spyCreatePOSOrder?.items)
        #expect(createdOrderItems.contains(where: { (item: OrderItem) -> Bool in
            item.productID == 100 && item.quantity == 2
        }))
        #expect(createdOrderItems.contains(where: { (item: OrderItem) -> Bool in
            item.productID == 102 && item.quantity == 1
        }))
    }

    @Test
    func syncOrder_adds_cart_coupons_to_new_order() async throws {
        // Given
        let cart = POSCart(
            items: [makePOSCartItem(productID: 100, quantity: 1)],
            coupons: [.init(id: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "SAVE10")]
        )

        // When
        _ = try await sut.syncOrder(cart: cart, currency: .USD)

        // Then
        let createdOrderCoupons = try #require(mockOrdersRemote.spyCreatePOSOrder?.coupons)
        #expect(createdOrderCoupons.count == 1)
        #expect(createdOrderCoupons.first?.code == "SAVE10")
    }

    @Test
    func syncOrder_with_multiple_coupons_adds_all_to_new_order() async throws {
        // Given
        let cart = POSCart(
            items: [makePOSCartItem(productID: 100, quantity: 1)],
            coupons: [
                .init(id: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "SAVE10"),
                .init(id: POSItemIdentifier(underlyingType: .coupon, itemID: 2), code: "FREESHIP"),
                .init(id: POSItemIdentifier(underlyingType: .coupon, itemID: 3), code: "EXTRA5")
            ]
        )

        // When
        _ = try await sut.syncOrder(cart: cart, currency: .USD)

        // Then
        let createdOrderCoupons = try #require(mockOrdersRemote.spyCreatePOSOrder?.coupons)
        #expect(createdOrderCoupons.count == 3)
        #expect(createdOrderCoupons.contains(where: { $0.code == "SAVE10" }))
        #expect(createdOrderCoupons.contains(where: { $0.code == "FREESHIP" }))
        #expect(createdOrderCoupons.contains(where: { $0.code == "EXTRA5" }))
    }

    @Test
    func syncOrder_adds_cart_custom_amounts_to_new_order() async throws {
        // Given
        let cart = POSCart(
            items: [makePOSCartItem(productID: 100, quantity: 1)],
            customAmounts: [
                POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: true),
                POSCustomAmount(name: "Delivery", amount: "5.50", isTaxable: false)
            ]
        )

        // When
        _ = try await sut.syncOrder(cart: cart, currency: .USD)

        // Then
        let createdOrderFees = try #require(mockOrdersRemote.spyCreatePOSOrder?.fees)
        #expect(createdOrderFees.count == 2)

        let serviceFee = try #require(createdOrderFees.first(where: { $0.name == "Service fee" }))
        #expect(serviceFee.total == "10.00")
        #expect(serviceFee.taxStatus == .taxable)

        let delivery = try #require(createdOrderFees.first(where: { $0.name == "Delivery" }))
        #expect(delivery.total == "5.50")
        #expect(delivery.taxStatus == .none)
    }

    @Test
    func syncOrder_when_returned_order_fees_dont_match_cart_then_throws() async throws {
        // Given - cart has one fee, server returns the same order shape but with no fees
        let cart = POSCart(
            items: [makePOSCartItem(productID: 100, quantity: 1)],
            customAmounts: [POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: true)]
        )
        let orderWithMatchingItemsButNoFees = OrderFactory.newOrder(currency: .USD)
            .copy(
                siteID: 123,
                status: .autoDraft,
                items: [OrderItem.fake().copy(productID: 100, quantity: 1)],
                fees: []
            )
        mockOrdersRemote.createPOSOrderResult = .success(orderWithMatchingItemsButNoFees)

        // When / Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: isOrderMismatchError)
    }

    @Test
    func syncOrder_when_returned_order_has_more_fees_than_cart_then_succeeds() async throws {
        // Given - cart has one fee, server echoes back that fee plus a remote-added fee
        let cart = POSCart(
            items: [makePOSCartItem(productID: 100, quantity: 1)],
            customAmounts: [POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: true)]
        )
        let orderWithExtraFee = OrderFactory.newOrder(currency: .USD)
            .copy(
                siteID: 123,
                status: .autoDraft,
                items: [OrderItem.fake().copy(productID: 100, quantity: 1)],
                fees: [
                    OrderFeeLine.fake().copy(name: "Service fee", total: "10.00"),
                    OrderFeeLine.fake().copy(name: "Surprise fee", total: "2.00")
                ]
            )
        mockOrdersRemote.createPOSOrderResult = .success(orderWithExtraFee)

        // When
        let syncedOrder = try await sut.syncOrder(cart: cart, currency: .USD)

        // Then
        #expect(syncedOrder.fees.count == 2)
    }

    @Test
    func syncOrder_when_returned_order_has_lower_product_quantity_than_cart_then_throws() async throws {
        // Given
        let cart = POSCart(items: [makePOSCartItem(productID: 100, quantity: 2)])
        let orderWithLowerProductQuantity = OrderFactory.newOrder(currency: .USD)
            .copy(
                siteID: 123,
                status: .autoDraft,
                items: [OrderItem.fake().copy(productID: 100, quantity: 1)]
            )
        mockOrdersRemote.createPOSOrderResult = .success(orderWithLowerProductQuantity)

        // When / Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: isOrderMismatchError)
    }

    @Test
    func syncOrder_when_returned_order_has_extra_product_not_in_cart_then_throws() async throws {
        // Given
        let cart = POSCart(items: [makePOSCartItem(productID: 100, quantity: 1)])
        let orderWithExtraProduct = OrderFactory.newOrder(currency: .USD)
            .copy(
                siteID: 123,
                status: .autoDraft,
                items: [
                    OrderItem.fake().copy(productID: 100, quantity: 1),
                    OrderItem.fake().copy(productID: 200, quantity: 1)
                ]
            )
        mockOrdersRemote.createPOSOrderResult = .success(orderWithExtraProduct)

        let comparison = cart.compareWithOrder(orderWithExtraProduct)
        #expect(comparison.extraItemsCount == 1)
        #expect(comparison.hasDiscrepancies == true)

        // When / Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: isOrderMismatchError)
    }

    @Test
    func syncOrder_when_returned_order_omits_cart_coupon_then_throws() async throws {
        // Given
        let cart = POSCart(
            items: [makePOSCartItem(productID: 100, quantity: 1)],
            coupons: [.init(id: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "SAVE10")]
        )
        let orderWithMatchingItemsButNoCoupons = OrderFactory.newOrder(currency: .USD)
            .copy(
                siteID: 123,
                status: .autoDraft,
                items: [OrderItem.fake().copy(productID: 100, quantity: 1)],
                coupons: []
            )
        mockOrdersRemote.createPOSOrderResult = .success(orderWithMatchingItemsButNoCoupons)

        // When / Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: isOrderMismatchError)
    }

    @Test
    func syncOrder_when_returned_order_has_extra_product_and_omits_cart_coupon_then_throws() async throws {
        // Given
        let cart = POSCart(
            items: [makePOSCartItem(productID: 100, quantity: 1)],
            coupons: [.init(id: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "SAVE10")]
        )
        let orderWithExtraProductButNoCoupons = OrderFactory.newOrder(currency: .USD)
            .copy(
                siteID: 123,
                status: .autoDraft,
                items: [
                    OrderItem.fake().copy(productID: 100, quantity: 1),
                    OrderItem.fake().copy(productID: 200, quantity: 1)
                ],
                coupons: []
            )
        mockOrdersRemote.createPOSOrderResult = .success(orderWithExtraProductButNoCoupons)

        // When / Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: isOrderMismatchError)
    }

    @Test
    func syncOrder_includes_feeLines_in_request_fields_when_cart_has_custom_amounts() async throws {
        // Given
        let cart = POSCart(
            customAmounts: [POSCustomAmount(name: "Tip", amount: "3.00", isTaxable: false)]
        )

        // When
        _ = try await sut.syncOrder(cart: cart, currency: .USD)

        // Then
        let fields = try #require(mockOrdersRemote.spyCreatePOSOrderFields)
        #expect(fields.contains(.feeLines))
    }

    @Test
    func syncOrder_always_includes_feeLines_in_request_fields_even_for_empty_cart() async throws {
        // Given

        // When
        _ = try await sut.syncOrder(cart: .init(), currency: .USD)

        // Then
        let fields = try #require(mockOrdersRemote.spyCreatePOSOrderFields)
        #expect(fields.contains(.feeLines))
    }

    @Test
    func syncOrder_sanitizes_items_before_sending_to_remote() async throws {
        // Given
        let cart = POSCart(items: [
            makePOSCartItem(productID: 100, quantity: 2),
            makePOSCartItem(productID: 101, quantity: 1)
        ])

        // When
        _ = try await sut.syncOrder(cart: cart, currency: .USD)

        // Then
        let orderSentToRemote = try #require(mockOrdersRemote.spyCreatePOSOrder)

        // Verify all items in the order are sanitized
        for item in orderSentToRemote.items {
            #expect(item.itemID == 0, "Item ID should be zero for new items")
            #expect(item.total.isEmpty, "Total should be empty string")
            #expect(item.subtotal.isEmpty, "Subtotal should be empty string")
        }
    }

    @Test
    func markOrderAsCompletedWithCashPayment_updates_order_status_and_payment_method() async throws {
        // Given
        let order = OrderFactory.newOrder(currency: .USD)

        // When
        try await sut.markOrderAsCompletedWithCashPayment(order: order, changeDueAmount: nil)

        // Then
        let updatedOrder = try #require(mockOrdersRemote.spyUpdatePOSOrder)
        #expect(updatedOrder.status == .completed)
        #expect(updatedOrder.paymentMethodID == PaymentGateway.Constants.cashOnDeliveryGatewayID)
        #expect(updatedOrder.paymentMethodTitle == "Pay in Person")

        let fields = try #require(mockOrdersRemote.spyUpdatePOSOrderFields)
        #expect(fields.contains(.status))
        #expect(fields.contains(.paymentMethodID))
        #expect(fields.contains(.paymentMethodTitle))
    }

    @Test
    func markOrderAsCompletedWithCashPayment_returns_the_order_from_the_remote() async throws {
        // Given
        let order = OrderFactory.newOrder(currency: .USD)
        let remoteOrder = Order.fake().copy(orderID: 42, paymentMethodTitle: "Pay in Person")
        mockOrdersRemote.updatePOSOrderResult = .success(remoteOrder)

        // When
        let paidOrder = try await sut.markOrderAsCompletedWithCashPayment(order: order, changeDueAmount: nil)

        // Then
        #expect(paidOrder.orderID == 42)
        #expect(paidOrder.paymentMethodTitle == "Pay in Person")
    }

    @Test
    func markOrderAsCompletedWithCashPayment_passes_change_due_amount() async throws {
        // Given
        let order = OrderFactory.newOrder(currency: .USD)

        // When
        try await sut.markOrderAsCompletedWithCashPayment(order: order, changeDueAmount: "$6.02")

        // Then
        let changeDueAmount = try #require(mockOrdersRemote.spyUpdatePOSOrderCashPaymentChangeDueAmount)
        #expect(changeDueAmount == "$6.02")
    }

    @Test
    func markOrderAsCompletedWithCashPayment_throws_error_when_update_fails() async throws {
        // Given
        let order = OrderFactory.newOrder(currency: .USD)
        mockOrdersRemote.updatePOSOrderResult = .failure(NSError(domain: "", code: 0))

        // When/Then
        await #expect(performing: {
            try await sut.markOrderAsCompletedWithCashPayment(order: order, changeDueAmount: nil)
        }, throws: { _ in
            // The actual error `POSOrderServiceError.updateOrderFailed` is private, thus we cannot check against the exact error.
            return true
        })
    }

    @Test
    func markOrderAsCompletedManually_updates_order_status_and_payment_method() async throws {
        // Given
        let order = OrderFactory.newOrder(currency: .USD)

        // When
        try await sut.markOrderAsCompletedManually(order: order)

        // Then
        let updatedOrder = try #require(mockOrdersRemote.spyUpdatePOSOrder)
        #expect(updatedOrder.status == .completed)
        #expect(updatedOrder.paymentMethodID == "other")
        #expect(updatedOrder.paymentMethodTitle == "Other")

        let fields = try #require(mockOrdersRemote.spyUpdatePOSOrderFields)
        #expect(fields.contains(.status))
        #expect(fields.contains(.paymentMethodID))
        #expect(fields.contains(.paymentMethodTitle))
    }

    @Test
    func completeFreeOrder_updates_only_status() async throws {
        // Given
        let order = OrderFactory.newOrder(currency: .USD)

        // When
        _ = try await sut.completeFreeOrder(order: order)

        // Then
        let updatedOrder = try #require(mockOrdersRemote.spyUpdatePOSOrder)
        #expect(updatedOrder.status == .completed)
        #expect(updatedOrder.paymentMethodID == order.paymentMethodID)
        #expect(mockOrdersRemote.spyUpdatePOSOrderFields == [.status])
    }

    @Test(arguments: [
        (OrderStatusEnum.processing, false, [OrderUpdateField.status], "Stripe"),
        (OrderStatusEnum.processing, true, [OrderUpdateField.status, .paymentMethodTitle], "Scan to Pay"),
        (OrderStatusEnum.completed, true, [OrderUpdateField.paymentMethodTitle], "Scan to Pay")
    ])
    func completeScanToPayOrder_sends_only_the_fields_that_change(status: OrderStatusEnum,
                                                                  setsPaymentMethodTitle: Bool,
                                                                  expectedFields: [OrderUpdateField],
                                                                  expectedTitle: String) async throws {
        // Given
        let order = OrderFactory.newOrder(currency: .USD)
            .copy(status: status,
                  paymentMethodID: "stripe",
                  paymentMethodTitle: "Stripe")

        // When
        try await sut.completeScanToPayOrder(order: order, setsPaymentMethodTitle: setsPaymentMethodTitle)

        // Then
        let updatedOrder = try #require(mockOrdersRemote.spyUpdatePOSOrder)
        #expect(updatedOrder.status == .completed)
        #expect(updatedOrder.paymentMethodID == "stripe")
        #expect(updatedOrder.paymentMethodTitle == expectedTitle)
        #expect(mockOrdersRemote.spyUpdatePOSOrderFields == expectedFields)
    }

    @Test
    func completeScanToPayOrder_throws_error_when_update_fails() async throws {
        // Given
        let order = OrderFactory.newOrder(currency: .USD)
        mockOrdersRemote.updatePOSOrderResult = .failure(NSError(domain: "", code: 0))

        // When/Then
        await #expect(performing: {
            try await sut.completeScanToPayOrder(order: order, setsPaymentMethodTitle: true)
        }, throws: { _ in
            // The actual error `POSOrderServiceError.updateOrderFailed` is private, thus we cannot check against the exact error.
            return true
        })
    }

    @Test func updatePOSOrder_calls_remote_updatePOSOrderEmail_with_correct_parameters() async throws {
        // Given
        let siteID: Int64 = 123
        let orderID: Int64 = 456
        let recipientEmail = "test@example.com"

        // When
        try await sut.updatePOSOrder(orderID: orderID, recipientEmail: recipientEmail)

        // Then
        #expect(mockOrdersRemote.updatePOSOrderEmailCalled == true)
        #expect(mockOrdersRemote.spyUpdatePOSOrderEmailSiteID == siteID)
        #expect(mockOrdersRemote.spyUpdatePOSOrderEmailOrderID == orderID)
        #expect(mockOrdersRemote.spyUpdatePOSOrderEmailAddress == recipientEmail)
    }

    @Test func updatePOSOrder_throws_error_when_remote_call_fails() async throws {
        // Given
        mockOrdersRemote.updatePOSOrderEmailResult = .failure(NSError(domain: "", code: 0))

        // When/Then
        await #expect(performing: {
            try await sut.updatePOSOrder(orderID: 456, recipientEmail: "test@example.com")
        }, throws: { _ in
            // The actual error `POSOrderServiceError.updateOrderFailed` is private, thus we cannot check against the exact error.
            return true
        })
    }

    // MARK: - Missing Products Tests

    @Test func syncOrder_throws_error_when_order_is_missing_cart_products() async throws {
        // Given
        let cart = POSCart(items: [
            makePOSCartItem(productID: 100, quantity: 1),
            makePOSCartItem(productID: 200, quantity: 2)
        ])

        // Mock returns an order with only one of the products
        let orderWithMissingProduct = OrderFactory.newOrder(currency: .USD)
            .copy(
                siteID: 123,
                status: .autoDraft,
                items: [
                    OrderItem.fake().copy(productID: 100, quantity: 1)
                ]
            )
        mockOrdersRemote.createPOSOrderResult = .success(orderWithMissingProduct)

        // When/Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: { error in
            if case .missingProductsInOrder(let missingItems) = error as? POSOrderService.POSOrderServiceError {
                #expect(missingItems.count == 1)
                #expect(missingItems.first?.productID == 200)
                #expect(missingItems.first?.name.isEmpty == true)
                return true
            }
            return false
        })
    }

    @Test func syncOrder_succeeds_when_all_cart_items_in_order() async throws {
        // Given
        let cart = POSCart(items: [
            makePOSCartItem(productID: 100, quantity: 1),
            makePOSCartItem(productID: 200, quantity: 2)
        ])

        // Mock returns an order with all cart items
        let completeOrder = OrderFactory.newOrder(currency: .USD)
            .copy(
                siteID: 123,
                status: .autoDraft,
                items: [
                    OrderItem.fake().copy(productID: 100, quantity: 1),
                    OrderItem.fake().copy(productID: 200, quantity: 2)
                ]
            )
        mockOrdersRemote.createPOSOrderResult = .success(completeOrder)

        // When/Then - Should not throw
        _ = try await sut.syncOrder(cart: cart, currency: .USD)
    }

    @Test func syncOrder_throws_error_when_order_missing_variation() async throws {
        // Given
        let cart = POSCart(items: [
            POSCartItem(
                item: POSVariation(
                    id: POSItemIdentifier(underlyingType: .variation, itemID: 500),
                    name: "Large",
                    formattedPrice: "$20",
                    price: "20",
                    productID: 100,
                    variationID: 500,
                    parentProductName: "T-Shirt"
                ),
                quantity: 1
            )
        ])

        // Mock returns an empty order
        mockOrdersRemote.createPOSOrderResult = .success(OrderFactory.newOrder(currency: .USD))

        // When/Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: { error in
            if case .missingProductsInOrder(let missingItems) = error as? POSOrderService.POSOrderServiceError {
                #expect(missingItems.count == 1)
                #expect(missingItems.first?.variationID == 500)
                #expect(missingItems.first?.productID == 100)
                return true
            }
            return false
        })
    }

    @Test func syncOrder_distinguishes_between_variations_of_same_product() async throws {
        // Given
        let cart = POSCart(items: [
            POSCartItem(
                item: POSVariation(
                    id: POSItemIdentifier(underlyingType: .variation, itemID: 500),
                    name: "Small",
                    formattedPrice: "$15",
                    price: "15",
                    productID: 100,
                    variationID: 500,
                    parentProductName: "T-Shirt"
                ),
                quantity: 1
            ),
            POSCartItem(
                item: POSVariation(
                    id: POSItemIdentifier(underlyingType: .variation, itemID: 501),
                    name: "Large",
                    formattedPrice: "$20",
                    price: "20",
                    productID: 100,
                    variationID: 501,
                    parentProductName: "T-Shirt"
                ),
                quantity: 1
            )
        ])

        // Mock returns order with only one variation
        let orderWithOneVariation = OrderFactory.newOrder(currency: .USD)
            .copy(
                siteID: 123,
                status: .autoDraft,
                items: [
                    OrderItem.fake().copy(productID: 100, variationID: 500, quantity: 1)
                ]
            )
        mockOrdersRemote.createPOSOrderResult = .success(orderWithOneVariation)

        // When/Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: { error in
            if case .missingProductsInOrder(let missingItems) = error as? POSOrderService.POSOrderServiceError {
                // Should only report the missing variation (variationID 501)
                #expect(missingItems.count == 1)
                #expect(missingItems.first?.variationID == 501)
                #expect(missingItems.first?.productID == 100)
                return true
            }
            return false
        })
    }

    // MARK: - Server-side Validation Error Tests

    @Test func syncOrder_throws_missingProducts_error_for_DotcomError_with_invalid_variation_code() async throws {
        // Given
        let cart = POSCart(items: [makePOSCartItem(productID: 100, quantity: 1)])
        let dotcomError = DotcomError.unknown(code: "order_item_product_invalid_variation_id", message: "Invalid variation", data: nil)
        mockOrdersRemote.createPOSOrderResult = .failure(dotcomError)

        // When/Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: { error in
            if case .missingProductsInOrder(let missingItems) = error as? POSOrderService.POSOrderServiceError {
                #expect(missingItems.count == 1)
                #expect(missingItems.first?.productID == 0) // Generic error
                #expect(missingItems.first?.variationID == 0)
                #expect(missingItems.first?.name == "One or more products")
                return true
            }
            return false
        })
    }

    @Test func syncOrder_throws_missingProducts_error_for_NetworkError_with_invalid_variation_code_and_variation_id() async throws {
        // Given
        let cart = POSCart(items: [
            POSCartItem(
                item: POSVariation(
                    id: POSItemIdentifier(underlyingType: .variation, itemID: 500),
                    name: "Large",
                    formattedPrice: "$20",
                    price: "20",
                    productID: 100,
                    variationID: 500,
                    parentProductName: "T-Shirt"
                ),
                quantity: 1
            )
        ])

        let errorJSON = """
        {
            "code": "order_item_product_invalid_variation_id",
            "message": "Invalid variation",
            "data": {
                "variation_id": 500
            }
        }
        """
        let errorData = errorJSON.data(using: .utf8)!
        let networkError = NetworkError.unacceptableStatusCode(statusCode: 400, response: errorData)
        mockOrdersRemote.createPOSOrderResult = .failure(networkError)

        // When/Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: { error in
            if case .missingProductsInOrder(let missingItems) = error as? POSOrderService.POSOrderServiceError {
                #expect(missingItems.count == 1)
                #expect(missingItems.first?.productID == 100)
                #expect(missingItems.first?.variationID == 500)
                #expect(missingItems.first?.name == "T-Shirt - Large")
                return true
            }
            return false
        })
    }

    @Test func syncOrder_throws_missingProducts_error_for_NetworkError_without_variation_id() async throws {
        // Given
        let cart = POSCart(items: [makePOSCartItem(productID: 100, quantity: 1)])
        let errorJSON = """
        {
            "code": "order_item_product_invalid_variation_id",
            "message": "Invalid variation"
        }
        """
        let errorData = errorJSON.data(using: .utf8)!
        let networkError = NetworkError.unacceptableStatusCode(statusCode: 400, response: errorData)
        mockOrdersRemote.createPOSOrderResult = .failure(networkError)

        // When/Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: { error in
            if case .missingProductsInOrder(let missingItems) = error as? POSOrderService.POSOrderServiceError {
                #expect(missingItems.count == 1)
                #expect(missingItems.first?.productID == 0) // Generic error
                #expect(missingItems.first?.variationID == 0)
                return true
            }
            return false
        })
    }

    @Test func syncOrder_throws_missingProducts_error_for_AFError_wrapping_DotcomError() async throws {
        // Given
        let cart = POSCart(items: [makePOSCartItem(productID: 100, quantity: 1)])
        let dotcomError = DotcomError.unknown(code: "order_item_product_invalid_variation_id", message: "Invalid", data: nil)
        let afError = AFError.sessionTaskFailed(error: dotcomError)
        mockOrdersRemote.createPOSOrderResult = .failure(afError)

        // When/Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: { error in
            if case .missingProductsInOrder(let missingItems) = error as? POSOrderService.POSOrderServiceError {
                #expect(missingItems.count == 1)
                return true
            }
            return false
        })
    }

    @Test func syncOrder_throws_original_error_for_unrecognized_DotcomError_code() async throws {
        // Given
        let cart = POSCart(items: [makePOSCartItem(productID: 100, quantity: 1)])
        let dotcomError = DotcomError.unknown(code: "some_other_error_code", message: "Different error", data: nil)
        mockOrdersRemote.createPOSOrderResult = .failure(dotcomError)

        // When/Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: { error in
            // Should throw the original DotcomError, not missingProductsInOrder
            if case .unknown = error as? DotcomError {
                return true
            }
            return false
        })
    }

    @Test func syncOrder_throws_missingProducts_with_generic_name_when_variation_not_in_cart() async throws {
        // Given
        let cart = POSCart(items: [makePOSCartItem(productID: 100, quantity: 1)])
        let errorJSON = """
        {
            "code": "order_item_product_invalid_variation_id",
            "message": "Invalid variation",
            "data": {
                "variation_id": 999
            }
        }
        """
        let errorData = errorJSON.data(using: .utf8)!
        let networkError = NetworkError.unacceptableStatusCode(statusCode: 400, response: errorData)
        mockOrdersRemote.createPOSOrderResult = .failure(networkError)

        // When/Then
        await #expect(performing: {
            try await sut.syncOrder(cart: cart, currency: .USD)
        }, throws: { error in
            if case .missingProductsInOrder(let missingItems) = error as? POSOrderService.POSOrderServiceError {
                #expect(missingItems.count == 1)
                #expect(missingItems.first?.productID == 0)
                #expect(missingItems.first?.variationID == 999)
                #expect(missingItems.first?.name == "One or more products")
                return true
            }
            return false
        })
    }

    // MARK: - Parked carts

    @Test
    func test_parkCart_creates_order_in_one_request_with_cart_contents_and_meta_with_snapshot_json() async throws {
        // Given
        let cart = POSCart(
            items: [makePOSCartItem(productID: 100, quantity: 2)],
            coupons: [.init(id: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "SAVE10")],
            customAmounts: [POSCustomAmount(name: "Tip", amount: "3.00", isTaxable: false)]
        )
        let snapshot = POSParkedCartSnapshot(rows: [
            .product(productID: 100, name: "Shirt", quantity: 2),
            .coupon(code: "SAVE10")
        ])
        let parkedAt = Date(timeIntervalSince1970: 1_765_275_330) // 2025-12-09T10:15:30Z

        // When
        let parkedCart = try await sut.parkCart(cart, currency: .EUR, name: "Table 4", parkedAt: parkedAt, snapshot: snapshot)

        // Then
        #expect(parkedCart.name == "Table 4")
        #expect(parkedCart.parkedAt == parkedAt)
        #expect(mockOrdersRemote.createParkedPOSOrderCallCount == 1)
        #expect(mockOrdersRemote.deletePOSOrderCalled == false)
        #expect(mockOrdersRemote.createPOSOrderCalled == false)
        #expect(mockOrdersRemote.updatePOSOrderCalled == false)
        #expect(mockOrdersRemote.spySiteID == 123)
        let order = try #require(mockOrdersRemote.spyCreateParkedPOSOrder)
        #expect(order.currency.uppercased() == "EUR")
        #expect(order.items.map(\.productID) == [100])
        #expect(order.items.map(\.quantity) == [2])
        #expect(order.coupons.map(\.code) == ["SAVE10"])
        #expect(order.fees.map(\.name) == ["Tip"])
        let fields = try #require(mockOrdersRemote.spyCreateParkedPOSOrderFields)
        #expect(Set(fields) == [.items, .status, .currency, .couponLines, .feeLines])
        let meta = try #require(mockOrdersRemote.spyCreateParkedPOSOrderMetaData)
        #expect(Set(meta.keys) == [POSParkedCartMetaKey.parked, POSParkedCartMetaKey.parkedAt, POSParkedCartMetaKey.cart, POSParkedCartMetaKey.name])
        #expect(meta[POSParkedCartMetaKey.parked] == "1")
        #expect(meta[POSParkedCartMetaKey.name] == "Table 4")
        #expect(meta[POSParkedCartMetaKey.parkedAt] == "2025-12-09T10:15:30Z")
        let cartJSON = try #require(meta[POSParkedCartMetaKey.cart])
        let decoded = try JSONDecoder().decode(POSParkedCartSnapshot.self, from: Data(cartJSON.utf8))
        #expect(decoded == snapshot)
    }

    @Test(arguments: [nil, "", "  ", " \n "])
    func test_parkCart_when_name_is_blank_then_omits_name_meta(name: String?) async throws {
        // Given
        mockOrdersRemote.createParkedPOSOrderResult = .success(makeParkedOrder(id: 55, parkedAt: "2025-12-09T10:15:30Z"))

        // When
        _ = try await sut.parkCart(POSCart(), currency: .USD, name: name, parkedAt: Date(), snapshot: POSParkedCartSnapshot(rows: []))

        // Then
        let meta = try #require(mockOrdersRemote.spyCreateParkedPOSOrderMetaData)
        #expect(meta[POSParkedCartMetaKey.name] == nil)
        #expect(meta.keys.contains(POSParkedCartMetaKey.parked))
    }

    @Test
    func test_parkCart_when_name_given_then_sends_trimmed_name() async throws {
        // Given
        mockOrdersRemote.createParkedPOSOrderResult = .success(makeParkedOrder(id: 55, parkedAt: "2025-12-09T10:15:30Z"))

        // When
        _ = try await sut.parkCart(POSCart(), currency: .USD, name: "  Table 4 \n", parkedAt: Date(), snapshot: POSParkedCartSnapshot(rows: []))

        // Then
        #expect(mockOrdersRemote.spyCreateParkedPOSOrderMetaData?[POSParkedCartMetaKey.name] == "Table 4")
    }

    @Test
    func test_parkCart_when_created_order_is_missing_cart_items_then_deletes_it_and_throws_missingProductsInOrder() async throws {
        // Given
        let cart = POSCart(items: [makePOSCartItem(productID: 100, quantity: 1)])
        mockOrdersRemote.createParkedPOSOrderResult = .success(makeParkedOrder(id: 55, parkedAt: "2025-12-09T10:15:30Z"))

        // When/Then
        await #expect(performing: {
            try await sut.parkCart(cart, currency: .USD, name: nil, parkedAt: Date(), snapshot: POSParkedCartSnapshot(rows: []))
        }, throws: { error in
            guard case .missingProductsInOrder(let missingItems) = error as? POSOrderService.POSOrderServiceError else {
                return false
            }
            return missingItems.map(\.productID) == [100]
        })
        #expect(mockOrdersRemote.deletePOSOrderCalled)
        #expect(mockOrdersRemote.spyDeletePOSOrderID == 55)
        #expect(mockOrdersRemote.spyDeletePOSOrderForce == true)
    }

    @Test
    func test_parkCart_when_created_order_coupons_do_not_match_then_deletes_it_and_throws_orderDoesNotMatchCart() async throws {
        // Given
        let cart = POSCart(coupons: [.init(id: POSItemIdentifier(underlyingType: .coupon, itemID: 1), code: "SAVE10")])
        mockOrdersRemote.createParkedPOSOrderResult = .success(makeParkedOrder(id: 55, parkedAt: "2025-12-09T10:15:30Z"))

        // When/Then
        await #expect(performing: {
            try await sut.parkCart(cart, currency: .USD, name: nil, parkedAt: Date(), snapshot: POSParkedCartSnapshot(rows: []))
        }, throws: { error in
            guard case .orderDoesNotMatchCart = error as? POSOrderService.POSOrderServiceError else {
                return false
            }
            return true
        })
        #expect(mockOrdersRemote.spyDeletePOSOrderID == 55)
        #expect(mockOrdersRemote.spyDeletePOSOrderForce == true)
    }

    @Test
    func test_parkCart_when_order_does_not_match_and_delete_fails_then_still_throws_mismatch_error() async throws {
        // Given
        let cart = POSCart(items: [makePOSCartItem(productID: 100, quantity: 1)])
        mockOrdersRemote.createParkedPOSOrderResult = .success(makeParkedOrder(id: 55, parkedAt: "2025-12-09T10:15:30Z"))
        mockOrdersRemote.deletePOSOrderResult = .failure(NetworkError.timeout())

        // When/Then
        await #expect(performing: {
            try await sut.parkCart(cart, currency: .USD, name: nil, parkedAt: Date(), snapshot: POSParkedCartSnapshot(rows: []))
        }, throws: { error in
            guard case .missingProductsInOrder = error as? POSOrderService.POSOrderServiceError else {
                return false
            }
            return true
        })
        #expect(mockOrdersRemote.spyDeletePOSOrderID == 55)
    }

    @Test
    func test_parkCart_when_server_rejects_invalid_variation_then_throws_missingProductsInOrder() async throws {
        // Given
        let cart = POSCart(items: [makePOSCartItem(productID: 100, quantity: 1)])
        let dotcomError = DotcomError.unknown(code: "order_item_product_invalid_variation_id", message: "Invalid variation", data: nil)
        mockOrdersRemote.createParkedPOSOrderResult = .failure(dotcomError)

        // When/Then
        await #expect(performing: {
            try await sut.parkCart(cart, currency: .USD, name: nil, parkedAt: Date(), snapshot: POSParkedCartSnapshot(rows: []))
        }, throws: { error in
            guard case .missingProductsInOrder = error as? POSOrderService.POSOrderServiceError else {
                return false
            }
            return true
        })
        #expect(mockOrdersRemote.deletePOSOrderCalled == false)
    }

    @Test
    func test_parkCart_when_response_is_not_a_parked_order_then_throws_unexpectedResponse() async throws {
        // Given
        mockOrdersRemote.createParkedPOSOrderResult = .success(Order.fake().copy(status: .pending))

        // When/Then
        await #expect(throws: POSParkedCartServiceError.unexpectedResponse) {
            try await sut.parkCart(POSCart(), currency: .USD, name: nil, parkedAt: Date(), snapshot: POSParkedCartSnapshot(rows: []))
        }
    }

    @Test
    func test_loadParkedCarts_when_drafts_without_pos_parked_meta_then_excludes_them() async throws {
        // Given
        mockOrdersRemote.loadParkedPOSOrdersResult = .success([
            makeParkedOrder(id: 1, parkedAt: "2025-12-09T10:00:00Z"),
            makeParkedOrder(id: 2, parkedAt: nil, parkedFlag: nil),
            makeParkedOrder(id: 3, parkedAt: nil, parkedFlag: "0")
        ])

        // When
        let carts = try await sut.loadParkedCarts()

        // Then
        #expect(carts.map(\.id) == [1])
        #expect(mockOrdersRemote.spyLoadParkedPOSOrdersPageSize == 100)
    }

    @Test
    func test_loadParkedCarts_when_order_not_created_via_pos_then_excludes_it() async throws {
        // Given
        mockOrdersRemote.loadParkedPOSOrdersResult = .success([
            makeParkedOrder(id: 1, parkedAt: "2025-12-09T10:00:00Z"),
            makeParkedOrder(id: 2, parkedAt: "2025-12-09T11:00:00Z", createdVia: "checkout")
        ])

        // When
        let carts = try await sut.loadParkedCarts()

        // Then
        #expect(carts.map(\.id) == [1])
    }

    @Test
    func test_loadParkedCarts_sorts_newest_first() async throws {
        // Given
        mockOrdersRemote.loadParkedPOSOrdersResult = .success([
            makeParkedOrder(id: 1, parkedAt: "2025-12-09T09:00:00Z"),
            makeParkedOrder(id: 2, parkedAt: "2025-12-09T11:00:00Z"),
            makeParkedOrder(id: 3, parkedAt: "2025-12-09T10:00:00Z")
        ])

        // When
        let carts = try await sut.loadParkedCarts()

        // Then
        #expect(carts.map(\.id) == [2, 3, 1])
    }

    @Test
    func test_loadParkedCart_when_remote_returns_404_then_nil() async throws {
        // Given
        mockOrdersRemote.loadPOSOrderResult = .failure(NetworkError.notFound())

        // When
        let cart = try await sut.loadParkedCart(orderID: 9)

        // Then
        #expect(cart == nil)
    }

    @Test
    func test_loadParkedCart_when_jetpack_tunnel_returns_order_invalid_id_then_nil() async throws {
        // Given
        mockOrdersRemote.loadPOSOrderResult = .failure(DotcomError.unknown(code: "woocommerce_rest_shop_order_invalid_id",
                                                                          message: "Invalid ID.",
                                                                          data: nil))

        // When
        let cart = try await sut.loadParkedCart(orderID: 9)

        // Then
        #expect(cart == nil)
    }

    @Test
    func test_loadParkedCart_when_jetpack_tunnel_returns_other_error_then_rethrows() async throws {
        // Given
        mockOrdersRemote.loadPOSOrderResult = .failure(DotcomError.unknown(code: "rest_forbidden", message: nil, data: nil))

        // When/Then
        await #expect(throws: DotcomError.self) {
            try await sut.loadParkedCart(orderID: 9)
        }
    }

    @Test
    func test_loadParkedCart_when_remote_returns_other_error_then_rethrows() async throws {
        // Given
        mockOrdersRemote.loadPOSOrderResult = .failure(NetworkError.timeout())

        // When/Then
        await #expect(throws: NetworkError.self) {
            try await sut.loadParkedCart(orderID: 9)
        }
    }

    @Test
    func test_deleteOrder_when_remote_returns_404_then_throws_orderNotFound() async {
        // Given
        mockOrdersRemote.deletePOSOrderResult = .failure(NetworkError.notFound())

        // When/Then
        await #expect(throws: POSParkedCartServiceError.orderNotFound) {
            try await sut.deleteOrder(orderID: 9)
        }
    }

    @Test
    func test_deleteOrder_when_jetpack_tunnel_returns_order_invalid_id_then_throws_orderNotFound() async {
        // Given
        mockOrdersRemote.deletePOSOrderResult = .failure(DotcomError.unknown(code: "woocommerce_rest_shop_order_invalid_id",
                                                                            message: "Invalid ID.",
                                                                            data: nil))

        // When/Then
        await #expect(throws: POSParkedCartServiceError.orderNotFound) {
            try await sut.deleteOrder(orderID: 9)
        }
    }

    @Test
    func test_deleteOrder_when_remote_returns_other_error_then_rethrows() async {
        // Given
        mockOrdersRemote.deletePOSOrderResult = .failure(NetworkError.timeout())

        // When/Then
        await #expect(throws: NetworkError.self) {
            try await sut.deleteOrder(orderID: 9)
        }
    }

    @Test
    func test_loadParkedCart_when_order_is_not_a_parked_cart_then_nil() async throws {
        // Given
        mockOrdersRemote.loadPOSOrderResult = .success(Order.fake().copy(status: .pending))

        // When
        let cart = try await sut.loadParkedCart(orderID: 9)

        // Then
        #expect(cart == nil)
    }

    @Test
    func test_loadParkedCart_when_order_is_parked_then_returns_cart() async throws {
        // Given
        mockOrdersRemote.loadPOSOrderResult = .success(makeParkedOrder(id: 9, parkedAt: "2025-12-09T10:00:00Z"))

        // When
        let cart = try await sut.loadParkedCart(orderID: 9)

        // Then
        #expect(cart?.id == 9)
    }

    @Test
    func test_loadParkedCart_when_order_not_created_via_pos_then_nil() async throws {
        // Given
        mockOrdersRemote.loadPOSOrderResult = .success(makeParkedOrder(id: 9, parkedAt: "2025-12-09T10:00:00Z", createdVia: "checkout"))

        // When
        let cart = try await sut.loadParkedCart(orderID: 9)

        // Then
        #expect(cart == nil)
    }

    @Test
    func test_parkCart_when_remote_fails_then_rethrows_without_other_requests() async throws {
        // Given
        mockOrdersRemote.createParkedPOSOrderResult = .failure(NetworkError.timeout())

        // When/Then
        await #expect(throws: NetworkError.self) {
            try await sut.parkCart(POSCart(), currency: .USD, name: nil, parkedAt: Date(), snapshot: POSParkedCartSnapshot(rows: []))
        }
        #expect(mockOrdersRemote.createParkedPOSOrderCallCount == 1)
        #expect(mockOrdersRemote.createPOSOrderCalled == false)
        #expect(mockOrdersRemote.updatePOSOrderCalled == false)
        #expect(mockOrdersRemote.deletePOSOrderCalled == false)
    }

    @Test
    func test_loadParkedCarts_when_remote_fails_then_rethrows() async throws {
        // Given
        mockOrdersRemote.loadParkedPOSOrdersResult = .failure(NetworkError.timeout())

        // When/Then
        await #expect(throws: NetworkError.self) {
            try await sut.loadParkedCarts()
        }
    }

    @Test
    func test_deleteOrder_calls_remote_with_force_true() async throws {
        // Given
        mockOrdersRemote.deletePOSOrderResult = .success(())

        // When
        try await sut.deleteOrder(orderID: 77)

        // Then
        #expect(mockOrdersRemote.spySiteID == 123)
        #expect(mockOrdersRemote.spyDeletePOSOrderID == 77)
        #expect(mockOrdersRemote.spyDeletePOSOrderForce == true)
    }

    @Test
    func test_trashOrder_calls_remote_with_force_false() async throws {
        // Given
        mockOrdersRemote.deletePOSOrderResult = .success(())

        // When
        try await sut.trashOrder(orderID: 78)

        // Then
        #expect(mockOrdersRemote.spySiteID == 123)
        #expect(mockOrdersRemote.spyDeletePOSOrderID == 78)
        #expect(mockOrdersRemote.spyDeletePOSOrderForce == false)
    }
}

private func makeParkedOrder(id: Int64,
                             parkedAt: String?,
                             parkedFlag: String? = "1",
                             createdVia: String = "pos-rest-api") -> Order {
    var meta: [MetaData] = []
    if let parkedFlag {
        meta.append(MetaData(metadataID: 1, key: POSParkedCartMetaKey.parked, value: parkedFlag))
    }
    if let parkedAt {
        meta.append(MetaData(metadataID: 2, key: POSParkedCartMetaKey.parkedAt, value: parkedAt))
    }
    return Order.fake().copy(orderID: id, status: .custom("checkout-draft"), customFields: meta, createdVia: createdVia)
}

private func makePOSCartItem(
    productID: Int64,
    quantity: Decimal) -> POSCartItem {
        return POSCartItem(
            item: POSSimpleProduct(id: POSItemIdentifier(underlyingType: .product, itemID: productID),
                                   name: "",
                                   formattedPrice: "",
                                   productID: productID,
                                   price: "",
                                   manageStock: false,
                                   stockQuantity: nil,
                                   stockStatusKey: ""),
            quantity: quantity
        )
    }

private func isOrderMismatchError(_ error: Error) -> Bool {
    if case .orderDoesNotMatchCart = error as? POSOrderService.POSOrderServiceError {
        return true
    }
    return false
}
