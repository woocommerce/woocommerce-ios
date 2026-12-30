import XCTest
@testable import Networking
@testable import NetworkingCore


/// OrderMapper Unit Tests
///
final class OrderMapperTests: XCTestCase {

    /// Dummy Site ID.
    ///
    private let dummySiteID: Int64 = 424242


    /// Verifies that all of the Order Fields are parsed correctly.
    ///
    func test_Order_fields_are_properly_parsed() {
        guard let order = mapLoadOrderResponse() else {
            XCTFail()
            return
        }

        let dateCreated = DateFormatter.Defaults.dateTimeFormatter.date(from: "2018-04-03T23:05:12")
        let dateModified = DateFormatter.Defaults.dateTimeFormatter.date(from: "2018-04-03T23:05:14")
        let datePaid = DateFormatter.Defaults.dateTimeFormatter.date(from: "2018-04-03T23:05:14")

        XCTAssertEqual(order.siteID, dummySiteID)
        XCTAssertEqual(order.orderID, 963)
        XCTAssertEqual(order.parentID, 0)
        XCTAssertEqual(order.customerID, 11)
        XCTAssertEqual(order.number, "963")
        XCTAssertEqual(order.status, .processing)
        XCTAssertEqual(order.currency, "USD")
        XCTAssertEqual(order.currencySymbol, "$")
        XCTAssertEqual(order.customerNote, "")
        XCTAssertEqual(order.dateCreated, dateCreated)
        XCTAssertEqual(order.dateModified, dateModified)
        XCTAssertEqual(order.datePaid, datePaid)
        XCTAssertEqual(order.discountTotal, "30.00")
        XCTAssertEqual(order.discountTax, "1.20")
        XCTAssertEqual(order.shippingTotal, "0.00")
        XCTAssertEqual(order.shippingTax, "0.00")
        XCTAssertEqual(order.total, "31.20")
        XCTAssertEqual(order.totalTax, "1.20")
        XCTAssertEqual(order.paymentURL, URL(string: "http://www.automattic.com"))
        XCTAssertEqual(order.createdVia, "rest-api")
    }

    /// Verifies that all of the Order Fields are parsed correctly when response has no data envelope.
    ///
    func test_Order_fields_are_properly_parsed_when_response_has_no_data_envelope() {
        guard let order = mapLoadOrderResponseWithoutDataEnvelope() else {
            XCTFail()
            return
        }

        let dateCreated = DateFormatter.Defaults.dateTimeFormatter.date(from: "2018-04-03T23:05:12")
        let dateModified = DateFormatter.Defaults.dateTimeFormatter.date(from: "2018-04-03T23:05:14")
        let datePaid = DateFormatter.Defaults.dateTimeFormatter.date(from: "2018-04-03T23:05:14")

        XCTAssertEqual(order.siteID, dummySiteID)
        XCTAssertEqual(order.orderID, 963)
        XCTAssertEqual(order.parentID, 0)
        XCTAssertEqual(order.customerID, 11)
        XCTAssertEqual(order.number, "963")
        XCTAssertEqual(order.status, .processing)
        XCTAssertEqual(order.currency, "USD")
        XCTAssertEqual(order.customerNote, "")
        XCTAssertEqual(order.dateCreated, dateCreated)
        XCTAssertEqual(order.dateModified, dateModified)
        XCTAssertEqual(order.datePaid, datePaid)
        XCTAssertEqual(order.discountTotal, "30.00")
        XCTAssertEqual(order.discountTax, "1.20")
        XCTAssertEqual(order.shippingTotal, "0.00")
        XCTAssertEqual(order.shippingTax, "0.00")
        XCTAssertEqual(order.total, "31.20")
        XCTAssertEqual(order.totalTax, "1.20")
        XCTAssertEqual(order.paymentURL, URL(string: "http://www.automattic.com"))
        XCTAssertEqual(order.createdVia, "rest-api")
    }

    /// Verifies that all of the Order Address fields are parsed correctly.
    ///
    func test_Order_addresses_are_correctly_parsed() {
        guard let order = mapLoadOrderResponse() else {
            XCTFail()
            return
        }

        let dummyAddresses = [order.shippingAddress, order.billingAddress].compactMap({ $0 })
        XCTAssertEqual(dummyAddresses.count, 2)

        for address in dummyAddresses {
            XCTAssertEqual(address.firstName, "Johnny")
            XCTAssertEqual(address.lastName, "Appleseed")
            XCTAssertEqual(address.company, "")
            XCTAssertEqual(address.address1, "234 70th Street")
            XCTAssertEqual(address.address2, "")
            XCTAssertEqual(address.city, "Niagara Falls")
            XCTAssertEqual(address.state, "NY")
            XCTAssertEqual(address.postcode, "14304")
            XCTAssertEqual(address.country, "US")
            XCTAssertEqual(address.phone, "333-333-3333")
        }
    }

    /// Verifies that all of the Order Items are parsed correctly.
    ///
    func test_Order_items_are_correctly_parsed() {
        guard let order = mapLoadOrderResponse() else {
            XCTFail()
            return
        }

        let firstItem = order.items[0]
        XCTAssertEqual(firstItem.itemID, 890)
        XCTAssertEqual(firstItem.name, "Fruits Basket (Mix & Match Product)")
        XCTAssertEqual(firstItem.productID, 52)
        XCTAssertEqual(firstItem.quantity, 2)
        XCTAssertEqual(firstItem.price, NSDecimalNumber(integerLiteral: 30))
        XCTAssertEqual(firstItem.sku, "")
        XCTAssertEqual(firstItem.subtotal, "50.00")
        XCTAssertEqual(firstItem.subtotalTax, "2.00")
        XCTAssertEqual(firstItem.taxClass, "")
        XCTAssertEqual(firstItem.total, "30.00")
        XCTAssertEqual(firstItem.totalTax, "1.20")
        XCTAssertEqual(firstItem.variationID, 0)
    }

    /// Verifies that Order Items with a decimal quantity are parsed properly
    ///
    func test_Order_items_with_decimal_quantity_are_correctly_parsed() {
        guard let order = mapLoadOrderResponse() else {
            XCTFail()
            return
        }

        let secondItem = order.items[1]
        XCTAssertEqual(secondItem.itemID, 891)
        XCTAssertEqual(secondItem.quantity, 1.5)
    }

    /// Verifies that an Order in a broken state does [gets default values] | [gets skipped while parsing]
    ///
    func test_Order_has_default_dateCreated_when_null_date_received() {
        guard let brokenOrder = mapLoadBrokenOrderResponse() else {
            XCTFail()
            return
        }

        let format = DateFormatter()
        format.dateStyle = .short

        let orderCreatedString = format.string(from: brokenOrder.dateCreated)
        let todayCreatedString = format.string(from: Date())
        XCTAssertEqual(orderCreatedString, todayCreatedString)

        let orderModifiedString = format.string(from: brokenOrder.dateModified)
        XCTAssertEqual(orderModifiedString, todayCreatedString)
    }

    /// Verifies that the coupon fields for an Order are correctly parsed.
    ///
    func test_Order_coupon_fields_are_correctly_parsed() {
        guard let order = mapLoadOrderResponse() else {
            XCTFail()
            return
        }

        XCTAssertNotNil(order.coupons)
        XCTAssertEqual(order.coupons.count, 1)

        guard let coupon = order.coupons.first else {
            XCTFail()
            return
        }

        XCTAssertEqual(coupon.couponID, 894)
        XCTAssertEqual(coupon.code, "30$off")
        XCTAssertEqual(coupon.discount, "30")
        XCTAssertEqual(coupon.discountTax, "1.2")
    }

    /// Verifies that an Order with no refunds is correctly parsed to an empty array.
    ///
    func test_Order_refund_condensed_fields_do_not_exist_are_parsed_correctly() {
        guard let order = mapLoadOrderResponse() else {
            XCTFail()
            return
        }

        XCTAssertEqual(order.refunds, [])
    }

    /// Verifies that an Order with refund fields are correctly parsed.
    ///
    func test_Order_full_refund_fields_are_parsed_correctly() {
        guard let order = mapLoadFullyRefundedOrderResponse() else {
            XCTFail()
            return
        }

        let refunds = order.refunds
        XCTAssertEqual(refunds.count, 1)

        guard let fullRefund = refunds.first else {
            XCTFail()
            return
        }

        XCTAssertEqual(fullRefund.refundID, 622)
        XCTAssertEqual(fullRefund.reason, "Order fully refunded")
        XCTAssertEqual(fullRefund.total, "-223.71")
    }

    /// Verifies that an Order with multiple, partial refunds have the refunds fields correctly parsed.
    ///
    func test_Order_partial_refund_fields_are_parsed_correctly() {
        guard let order = mapLoadPartiallRefundedOrderResponse() else {
            XCTFail()
            return
        }

        let refunds = order.refunds
        XCTAssertEqual(refunds.count, 2)

        let partialRefund1 = refunds[0]
        XCTAssertEqual(partialRefund1.refundID, 549)
        XCTAssertEqual(partialRefund1.reason, "Sold out")
        XCTAssertEqual(partialRefund1.total, "-16.20")

        let partialRefund2 = refunds[1]
        XCTAssertEqual(partialRefund2.refundID, 547)
        XCTAssertEqual(partialRefund2.reason, "")
        XCTAssertEqual(partialRefund2.total, "-8.10")
    }

    /// Verifies that an Order ignores deleted refunds.
    ///
    func test_Order_deleted_refund_fields_are_ignored() throws {
        // When
        let order = try XCTUnwrap(mapLoadOrderWithDeletedRefundsResponse())

        // Then
        XCTAssertEqual(order.refunds.count, 1)

        let refund = try XCTUnwrap(order.refunds.first)
        XCTAssertEqual(refund.refundID, 73)
        XCTAssertEqual(refund.reason, "Cap!")
        XCTAssertEqual(refund.total, "-16.00")
    }

    func test_taxes_are_parsed_correctly() throws {
        // When
        let order = try XCTUnwrap(mapLoadOrderResponse())
        let shippingLine = try XCTUnwrap(order.shippingLines.first)

        // Then
        let expectedTax = ShippingLineTax(taxID: 1, subtotal: "", total: "0.62125")
        XCTAssertEqual(shippingLine.taxes, [expectedTax])
    }

    func test_shipping_line_instanceID_is_parsed_correctly() throws {
        // When
        let order = try XCTUnwrap(mapLoadOrderResponse())
        let shippingLine = try XCTUnwrap(order.shippingLines.first)

        // Then
        XCTAssertEqual(shippingLine.instanceID, "5")
    }

    func test_shipping_line_instanceID_when_sent_as_number_then_is_parsed_as_string() throws {
        // When
        let order = try XCTUnwrap(mapLoadOrderResponseWithAlternativeTypes())
        let shippingLine = try XCTUnwrap(order.shippingLines.first)

        // Then
        XCTAssertEqual(shippingLine.instanceID, "5")
    }

    func test_OrderLineItem_attributes_are_parsed_correctly() throws {
        let order = try XCTUnwrap(mapLoadOrderWithLineItemAttributesResponse())

        let lineItems = order.items
        XCTAssertEqual(lineItems.count, 2)

        let variationLineItem = lineItems[0]
        // Attributes with `_` prefix in the name are skipped.
        let expectedAttributes: [OrderItemAttribute] = [
            .init(metaID: 6377, name: "Color", value: "Orange"),
            .init(metaID: 6378, name: "Brand", value: "Woo"),
            .init(metaID: 6743, name: "Amount", value: "$22.00")
        ]
        XCTAssertEqual(variationLineItem.attributes, expectedAttributes)
        // `parent_name` is used instead of `name` in the API line item response.
        XCTAssertEqual(variationLineItem.name, "<Variable> Fun Pens!")

        let productLineItem = lineItems[1]
        XCTAssertEqual(productLineItem.attributes, [])
        XCTAssertEqual(productLineItem.name, "(Downloadable) food")
    }

    /// The attributes API support are added in WC version 4.7, and WC version 4.6.1 returns a different structure of order line item attributes.
    func test_OrderLineItem_attributes_are_empty_before_API_support() throws {
        let order = try XCTUnwrap(mapLoadOrderWithLineItemAttributesBeforeAPISupportResponse())

        let lineItems = order.items
        XCTAssertEqual(lineItems.count, 1)

        let variationLineItem = lineItems[0]
        XCTAssertEqual(variationLineItem.attributes, [])
        XCTAssertEqual(variationLineItem.name, "Hoodie - Green, No")
    }

    func test_Order_fees_are_correctly_parsed() {
        guard let order = mapLoadOrderResponse() else {
            XCTFail()
            return
        }

        XCTAssertNotNil(order.fees)
        XCTAssertEqual(order.fees.count, 1)

        guard let fee = order.fees.first else {
            XCTFail()
            return
        }

        XCTAssertEqual(fee.feeID, 60)
        XCTAssertEqual(fee.name, "$125.50 fee")
        XCTAssertEqual(fee.taxClass, "")
        XCTAssertEqual(fee.taxStatus, .taxable)
        XCTAssertEqual(fee.total, "125.50")
        XCTAssertEqual(fee.totalTax, "0.00")
        XCTAssertEqual(fee.taxes, [])
        XCTAssertEqual(fee.attributes, [])
    }

    func test_Order_fees_are_correctly_parsed_when_special_characters() {
        guard let order = mapLoadOrderWithSpecialCharactersResponse() else {
            XCTFail()
            return
        }

        XCTAssertNotNil(order.fees)
        XCTAssertEqual(order.fees.count, 1)

        guard let fee = order.fees.first else {
            XCTFail()
            return
        }

        XCTAssertEqual(fee.feeID, 60)
        XCTAssertEqual(fee.name, "125.50 fee")
        XCTAssertEqual(fee.taxClass, "")
        XCTAssertEqual(fee.taxStatus, .taxable)
        XCTAssertEqual(fee.total, "125.50")
        XCTAssertEqual(fee.totalTax, "0.00")
        XCTAssertEqual(fee.taxes, [])
        XCTAssertEqual(fee.attributes, [])
    }

    func test_order_line_item_attributes_handle_unexpected_formatted_attributes() throws {
        // Given
        let order = try XCTUnwrap(mapLoadOrderWithFaultyAttributesResponse())

        // When
        let attributes = try XCTUnwrap(order.items.first?.attributes)

        // Then
        let expectedAttributes = [OrderItemAttribute(metaID: 3665, name: "Required Weight (kg)", value: "2.3")]
        assertEqual(attributes, expectedAttributes)
    }

    func test_order_tax_lines_are_parsed_successfully() throws {
        let order = try XCTUnwrap(mapLoadOrderResponse())

        XCTAssertNotNil(order.taxes)
        XCTAssertEqual(order.taxes.count, 1)

        let tax = try XCTUnwrap(order.taxes.first)
        XCTAssertEqual(tax.taxID, 1330)
        XCTAssertEqual(tax.rateCode, "US-NY-STATE-2")
        XCTAssertEqual(tax.rateID, 6)
        XCTAssertEqual(tax.label, "State")
        XCTAssertEqual(tax.isCompoundTaxRate, true)
        XCTAssertEqual(tax.totalTax, "7.71")
        XCTAssertEqual(tax.totalShippingTax, "0.00")
        XCTAssertEqual(tax.ratePercent, 4.5)
        XCTAssertEqual(tax.attributes, [])
    }

    func test_order_charge_id_is_parsed_successfully() throws {
        let order = try XCTUnwrap(mapLoadOrderWithChargeResponse())

        XCTAssertEqual(order.chargeID, "ch_3KMuym2EdyGr1FMV0uQZeFqm")
    }

    func test_order_custom_fields_correctly_remove_internal_metadata() throws {
        // Given
        let order = try XCTUnwrap(mapLoadFullyRefundedOrderResponse())

        // Then
        XCTAssertEqual(order.customFields.count, 4)
    }

    func test_order_custom_fields_are_parsed_correctly() throws {
        // Given
        let order = try XCTUnwrap(mapLoadFullyRefundedOrderResponse())

        // When
        let customField = try XCTUnwrap(order.customFields.first)

        // Then
        let expectedCustomField = MetaData(metadataID: 18148, key: "Viewed Currency", value: "USD")
        XCTAssertEqual(customField, expectedCustomField)
    }

    func test_order_renewal_subscription_id_is_parsed_successfully() throws {
        let order = try XCTUnwrap(mapLoadOrderWithSubscriptionRenewal())

        XCTAssertEqual(order.renewalSubscriptionID, "282")
    }

    func test_order_applied_gift_cards_are_parsed_successfully() throws {
        // Given
        let order = try XCTUnwrap(mapLoadOrderWithGiftCards())

        // When
        let giftCard = try XCTUnwrap(order.appliedGiftCards.first)

        // Then
        XCTAssertEqual(giftCard.giftCardID, 2)
        XCTAssertEqual(giftCard.code, "SU9F-MGB5-KS5V-EZFT")
        XCTAssertEqual(giftCard.amount, 20)
    }

    func test_order_line_items_parse_bundled_item_parent_correctly() throws {
        // Given
        let order = try XCTUnwrap(mapLoadOrderWithBundledLineItems())

        // When
        let lineItems = order.items
        XCTAssertEqual(lineItems.count, 2)

        // Then
        let bundleItem = try XCTUnwrap(lineItems.first { $0.itemID == 752 })
        let bundledItem = try XCTUnwrap(lineItems.first { $0.itemID == 753 })
        XCTAssertNil(bundleItem.parent)
        XCTAssertEqual(bundledItem.parent, 752)
    }

    func test_order_line_items_parse_composite_product_component_parent_correctly() throws {
        // Given
        let order = try XCTUnwrap(mapLoadOrderWithCompositeProduct())

        // When
        let lineItems = order.items
        XCTAssertEqual(lineItems.count, 4)

        // Then
        let compositeProduct = try XCTUnwrap(lineItems.first { $0.itemID == 830 })
        let component = try XCTUnwrap(lineItems.first { $0.itemID == 831 })
        XCTAssertNil(compositeProduct.parent)
        XCTAssertEqual(component.parent, 830)
    }

    func test_that_order_alternative_types_are_properly_parsed() throws {
        // Given
        let order = try XCTUnwrap(mapLoadOrderResponseWithAlternativeTypes())

        // Then
        XCTAssertEqual(order.shippingLines.first?.taxes.first?.taxID, 1)
        XCTAssertEqual(order.items.first?.sku, "123")
        XCTAssertEqual(order.items.first?.taxes.first?.taxID, 0)
        XCTAssertEqual(order.items.last?.taxes.first?.taxID, 1)
        XCTAssertEqual(order.fees.first?.taxes.first?.taxID, 0)
        XCTAssertEqual(order.taxes.first?.rateID, 0)
    }

    func test_order_line_item_addons_without_ID_are_parsed_correctly() throws {
        // Given
        let order = try XCTUnwrap(mapLoadOrderWithAddOnButNoAddIDResponse())

        // When
        let addOns = try XCTUnwrap(order.items.first?.addOns)

        // Then
        XCTAssertEqual(addOns, [.init(addOnID: nil, key: "As a Gift", value: "No")])
    }

    func test_order_line_item_addons_with_all_types_are_decoded_correctly() throws {
        // Given
        let order = try XCTUnwrap(mapLoadOrderWithAllAddOnTypesResponse())

        // When
        let addOns = try XCTUnwrap(order.items.first?.addOns)

        // Then
        assertEqual(addOns, [
            .init(addOnID: 1690787061, key: "Extra cheese (multiple choice)", value: "20-year parmesan"),
            .init(addOnID: 1691020417, key: "Test checkbox", value: "10% bigger"),
            .init(addOnID: 1691020418, key: "Pizza pattern (file)", value: "https://example.com/wp-content/uploads/product_addons_uploads/file-2.jpg"),
            .init(addOnID: 1691020419, key: "Tip (customer defined price)", value: " ($2.50)"),
            .init(addOnID: 1691020420, key: "Birthday candle (quantity)", value: "10"),
            .init(addOnID: 1691020421, key: "Recipient email (short text)", value: "test@example.com"),
            .init(addOnID: 1692927665, key: "Customizations (long text)", value: "Very long text."),
            .init(addOnID: 1690419140, key: "As a Gift", value: "Yes"),
            .init(addOnID: 1690786915, key: "Wrapping paper", value: "Yes"),
        ])
    }

    func test_order_line_item_addon_prices_are_decoded_when_sent_as_number_or_string() throws {
        // Given
        let json = """
        [
            {"key": "Topping", "value": "Salami", "id": 1, "raw_price": 3.5, "price_type": "flat_fee"},
            {"key": "Priority", "value": "Yes", "id": "2", "raw_price": "10", "price_type": "percentage_based"},
            {"key": "Soda ($7.00)", "value": "Yes", "id": 3}
        ]
        """

        // When
        let addOns = try JSONDecoder().decode([OrderItemProductAddOn].self, from: Data(json.utf8))

        // Then
        assertEqual(addOns, [
            .init(addOnID: 1, key: "Topping", value: "Salami", rawPrice: "3.5", priceType: "flat_fee"),
            .init(addOnID: 2, key: "Priority", value: "Yes", rawPrice: "10", priceType: "percentage_based"),
            .init(addOnID: 3, key: "Soda ($7.00)", value: "Yes", rawPrice: nil, priceType: nil)
        ])
    }

    func test_order_line_item_date_addons_use_the_formatted_date_sent_by_the_store() throws {
        // Given
        let metaData = """
        [
            {"id": 1, "key": "Date", "value": "1799884800", "display_key": "Date", "display_value": "<p>January 14, 2027</p>"},
            {"id": 2, "key": "Date", "value": 1799971200, "display_key": "Date", "display_value": "January 15, 2027"},
            {"id": 3, "key": "Code", "value": "1799884800", "display_key": "Code", "display_value": "Formatted code"},
            {"id": 4, "key": "_pao_ids", "value": [
                {"key": "Date", "value": 1799971200, "id": 10, "timestamp": 1799971200, "offset": -1},
                {"key": "Date", "value": 1799884800, "id": 10, "timestamp": 1799884800, "offset": -1},
                {"key": "Code", "value": "1799884800", "id": 11},
                {"key": "Unmatched date", "value": 1799884800, "id": 12, "timestamp": 1799884800, "offset": -1}
            ]}
        ]
        """

        // When
        let addOns = try orderItem(metaData: metaData).addOns

        // Then
        assertEqual(["January 15, 2027", "January 14, 2027", "1799884800", "1799884800"], addOns.map { $0.value })
    }

    // MARK: - Additional Checkout Fields

    func test_additionalCheckoutFields_when_all_groups_are_sent_then_valid_fields_are_parsed_in_group_order() throws {
        // When
        let order = try XCTUnwrap(mapOrder(from: "order-with-additional-checkout-fields"))

        // Then
        XCTAssertEqual(order.additionalCheckoutFields, [
            .init(group: .billing, fieldID: "my-plugin/floor", label: "Floor", type: "select", value: "First"),
            .init(group: .shipping, fieldID: "my-plugin/floor", label: "Floor", type: "select", value: "Ground"),
            .init(group: .shipping, fieldID: "my-plugin/door-code", label: "Door code", type: "text", value: "1234"),
            .init(group: .contact, fieldID: "my-plugin/gift-wrap", label: "Gift wrap", type: "checkbox", value: "Yes"),
            .init(group: .order, fieldID: "my-plugin/delivery-notes", label: "Delivery notes", type: "text", value: "Leave at door")
        ])
    }

    func test_customFields_when_additional_checkout_fields_are_sent_then_internal_wc_keys_stay_hidden() throws {
        // When
        let order = try XCTUnwrap(mapOrder(from: "order-with-additional-checkout-fields"))

        // Then
        XCTAssertTrue(order.customFields.isEmpty)
    }

    func test_additionalCheckoutFields_in_groups_returns_fields_in_the_passed_group_order() throws {
        // Given
        let order = try XCTUnwrap(mapOrder(from: "order-with-additional-checkout-fields"))

        // When
        let fields = order.additionalCheckoutFields(in: [.order, .contact])

        // Then
        XCTAssertEqual(fields.map(\.fieldID), ["my-plugin/delivery-notes", "my-plugin/gift-wrap"])
    }

    func test_additionalCheckoutFields_when_a_group_is_invalid_or_missing_then_only_that_group_is_empty() throws {
        // Given
        let json = """
        {
            "billing": [{ "id": "a/billing", "label": "Billing", "type": "text", "value": "B" }],
            "shipping": [{ "id": "a/shipping", "label": "Shipping", "type": "text", "value": "S" }],
            "contact": "not a group",
            "unknown": [{ "id": "a/unknown", "label": "Unknown", "type": "text", "value": "U" }]
        }
        """

        // When
        let order = try makeOrder(withAdditionalCheckoutFieldsJSON: json)

        // Then
        XCTAssertEqual(order.additionalCheckoutFields.map(\.group), [.billing, .shipping])
        XCTAssertEqual(order.additionalCheckoutFields.map(\.value), ["B", "S"])
    }

    func test_additionalCheckoutFields_when_a_group_is_a_keyed_object_then_fields_follow_key_order() throws {
        // Given
        let cases: [(label: String, json: String, expectedIDs: [String])] = [
            ("sorted by numeric key, non-objects dropped", """
            { "billing": {
                "10": { "id": "a/ten", "label": "Ten", "type": "text", "value": "10" },
                "x": 5,
                "2": { "id": "a/two", "label": "Two", "type": "text", "value": "2" }
            } }
            """, ["a/two", "a/ten"]),
            ("numeric keys before text keys", """
            { "billing": {
                "b": { "id": "a/b", "label": "B", "type": "text", "value": "b" },
                "1a": { "id": "a/1a", "label": "1a", "type": "text", "value": "1a" },
                "10": { "id": "a/ten", "label": "Ten", "type": "text", "value": "10" },
                "2": { "id": "a/two", "label": "Two", "type": "text", "value": "2" }
            } }
            """, ["a/two", "a/ten", "a/1a", "a/b"])
        ]

        for testCase in cases {
            // When
            let order = try makeOrder(withAdditionalCheckoutFieldsJSON: testCase.json)

            // Then
            XCTAssertEqual(order.additionalCheckoutFields.map(\.fieldID), testCase.expectedIDs, testCase.label)
        }
    }

    func test_additionalCheckoutFields_when_items_have_blank_padded_or_non_text_values_then_they_are_cleaned_or_dropped() throws {
        // Given
        let json = """
        {
            "order": [
                { "id": "a/blank-label", "label": "  ", "type": "text", "value": "Blank" },
                { "id": "a/padded", "label": "  Padded  ", "type": "text", "value": "  Value \\n" },
                { "id": "a/bool", "label": "Bool", "type": "checkbox", "value": true },
                { "id": "a/number", "label": "Number", "type": "text", "value": 42 },
                { "label": "No ID", "value": "Kept" }
            ]
        }
        """

        // When
        let order = try makeOrder(withAdditionalCheckoutFieldsJSON: json)

        // Then
        XCTAssertEqual(order.additionalCheckoutFields, [
            .init(group: .order, fieldID: "a/padded", label: "Padded", type: "text", value: "Value"),
            .init(group: .order, fieldID: "a/number", label: "Number", type: "text", value: "42"),
            .init(group: .order, fieldID: "", label: "No ID", type: "", value: "Kept")
        ])
    }

    func test_additionalCheckoutFields_when_key_is_not_an_object_then_order_decodes_with_no_fields() throws {
        for json in ["[]", "null", "\"x\"", "42"] {
            // When
            let order = try makeOrder(withAdditionalCheckoutFieldsJSON: json)

            // Then
            XCTAssertEqual(order.orderID, 99999, "Order should decode when the key is \(json)")
            XCTAssertTrue(order.additionalCheckoutFields.isEmpty, "Expected no fields when the key is \(json)")
        }
    }

    func test_additionalCheckoutFields_when_key_is_missing_then_returns_empty() throws {
        // When
        let order = try XCTUnwrap(mapLoadOrderResponse())

        // Then
        XCTAssertTrue(order.additionalCheckoutFields.isEmpty)
    }

    func test_order_attribution_info_is_parsed_correctly() throws {
        // Given
        let order = try XCTUnwrap(mapLoadOrderWithAttributionInfo())

        // When
        let attributionInfo = try XCTUnwrap(order.attributionInfo)

        // Then
        XCTAssertEqual(attributionInfo.sourceType, "referral")
        XCTAssertEqual(attributionInfo.campaign, "sale")
        XCTAssertEqual(attributionInfo.source, "woocommerce.com")
        XCTAssertEqual(attributionInfo.medium, "referral")
        XCTAssertEqual(attributionInfo.deviceType, "Desktop")
        XCTAssertEqual(attributionInfo.sessionPageViews, "2")
    }

    // MARK: - Fulfillment Status Tests

    func test_order_fulfillmentStatus_when_meta_is_fulfilled() throws {
        // Given
        let order = try makeOrder(withFulfillmentStatus: "fulfilled")

        // Then
        XCTAssertEqual(order.fulfillmentStatus, .fulfilled)
    }

    func test_order_fulfillmentStatus_when_meta_is_unfulfilled() throws {
        // Given
        let order = try makeOrder(withFulfillmentStatus: "unfulfilled")

        // Then
        XCTAssertEqual(order.fulfillmentStatus, .unfulfilled)
    }

    func test_order_fulfillmentStatus_when_meta_is_partially_fulfilled() throws {
        // Given
        let order = try makeOrder(withFulfillmentStatus: "partially_fulfilled")

        // Then
        XCTAssertEqual(order.fulfillmentStatus, .partiallyFulfilled)
    }

    func test_order_fulfillmentStatus_when_meta_is_no_fulfillments() throws {
        // Given
        let order = try makeOrder(withFulfillmentStatus: "no_fulfillments")

        // Then
        XCTAssertEqual(order.fulfillmentStatus, .noFulfillments)
    }

    func test_order_fulfillmentStatus_when_meta_key_is_missing_then_returns_unknown() throws {
        // Given
        let order = try XCTUnwrap(mapLoadOrderResponse())

        // Then
        XCTAssertEqual(order.fulfillmentStatus, .unknown)
    }

    func test_order_fulfillmentStatus_when_meta_has_unrecognized_value_then_returns_unknown() throws {
        // Given
        let order = try makeOrder(withFulfillmentStatus: "some_future_value")

        // Then
        XCTAssertEqual(order.fulfillmentStatus, .unknown)
    }
}


/// Private Methods.
///
private extension OrderMapperTests {

    /// Returns the Order output upon receiving `filename` (Data Encoded)
    ///
    func mapOrder(from filename: String) -> Order? {
        guard let response = Loader.contentsOf(filename) else {
            return nil
        }

        return try! OrderMapper(siteID: dummySiteID).map(response: response)
    }

    /// Returns the Order output upon receiving `order`
    ///
    func mapLoadOrderResponse() -> Order? {
        return mapOrder(from: "order")
    }

    func mapLoadOrderWithSpecialCharactersResponse() -> Order? {
        return mapOrder(from: "order-with-special-character-currency")
    }

    /// Returns the Order output upon receiving `order-without-data`
    ///
    func mapLoadOrderResponseWithoutDataEnvelope() -> Order? {
        return mapOrder(from: "order-without-data")
    }

    /// Returns the Order output upon receiving `broken-order`
    ///
    func mapLoadBrokenOrderResponse() -> Order? {
        return mapOrder(from: "broken-order")
    }

    /// Returns the Order output upon receiving `order-fully-refunded`
    ///
    func mapLoadFullyRefundedOrderResponse() -> Order? {
        return mapOrder(from: "order-fully-refunded")
    }

    /// Returns the Order output upon receiving `order-details-partially-refunded`
    ///
    func mapLoadPartiallRefundedOrderResponse() -> Order? {
        return mapOrder(from: "order-details-partially-refunded")
    }

    /// Returns the Order output upon receiving `order-with-line-item-attributes`
    ///
    func mapLoadOrderWithLineItemAttributesResponse() -> Order? {
        return mapOrder(from: "order-with-line-item-attributes")
    }

    /// Returns the Order output upon receiving `order-with-faulty-attributes`
    /// Where the `value` to `_measurement_data` is not a `string` but a `JSON object`
    ///
    func mapLoadOrderWithFaultyAttributesResponse() -> Order? {
        return mapOrder(from: "order-with-faulty-attributes")
    }

    /// Returns the Order output with a line item with a product add-on but no ID.
    func mapLoadOrderWithAddOnButNoAddIDResponse() -> Order? {
        mapOrder(from: "order-with-subscription-renewal")
    }

    /// Returns an order item with the given `meta_data` JSON.
    func orderItem(metaData: String) throws -> OrderItem {
        let json = """
        {
            "id": 1, "name": "Shades", "product_id": 2, "variation_id": 0, "quantity": 1, "price": 10, "sku": "",
            "subtotal": "10.00", "subtotal_tax": "0.00", "tax_class": "", "taxes": [], "total": "10.00", "total_tax": "0.00",
            "meta_data": \(metaData)
        }
        """
        return try JSONDecoder().decode(OrderItem.self, from: Data(json.utf8))
    }

    /// Returns the Order output with a line item with all types of product add-ons.
    func mapLoadOrderWithAllAddOnTypesResponse() -> Order? {
        return mapOrder(from: "order-with-all-addon-types")
    }

    /// Returns the Order output upon receiving `order-with-line-item-attributes-before-API-support`
    ///
    func mapLoadOrderWithLineItemAttributesBeforeAPISupportResponse() -> Order? {
        return mapOrder(from: "order-with-line-item-attributes-before-API-support")
    }

    /// Returns the Order output upon receiving `order-with-deleted-refunds`
    ///
    func mapLoadOrderWithDeletedRefundsResponse() -> Order? {
        return mapOrder(from: "order-with-deleted-refunds")
    }

    /// Returns the Order output upon receiving `order-with-charge`
    ///
    func mapLoadOrderWithChargeResponse() -> Order? {
        return mapOrder(from: "order-with-charge")
    }

    /// Returns the Order output upon receiving `order-with-subscription-renewal`
    ///
    func mapLoadOrderWithSubscriptionRenewal() -> Order? {
        return mapOrder(from: "order-with-subscription-renewal")
    }

    /// Returns the Order output upon receiving `order-with-gift-cards`
    ///
    func mapLoadOrderWithGiftCards() -> Order? {
        return mapOrder(from: "order-with-gift-cards")
    }

    /// Returns the Order output upon receiving `order-with-bundled-line-items`
    ///
    func mapLoadOrderWithBundledLineItems() -> Order? {
        return mapOrder(from: "order-with-bundled-line-items")
    }

    /// Returns the Order output upon receiving `order-with-composite-product`
    ///
    func mapLoadOrderWithCompositeProduct() -> Order? {
        return mapOrder(from: "order-with-composite-product")
    }

    /// Returns the Order output upon receiving `order-alternative-types`
    ///
    func mapLoadOrderResponseWithAlternativeTypes() -> Order? {
        return mapOrder(from: "order-alternative-types")
    }

    /// Returns the Order output upon receiving `order-with-attribution-info`
    ///
    func mapLoadOrderWithAttributionInfo() -> Order? {
        return mapOrder(from: "order-with-attribution-info")
    }

    /// Tests that Order can decode metadata from array format
    ///
    func test_order_decodes_metadata_from_array_format() throws {
        // Given - JSON with metadata as array
        let jsonString = """
        {
            "id": 12345,
            "parent_id": 0,
            "number": "12345",
            "order_key": "wc_order_abc123",
            "created_via": "rest-api",
            "version": "5.0.0",
            "status": "processing",
            "currency": "USD",
            "currency_symbol": "$",
            "date_created": "2023-01-01T00:00:00",
            "date_modified": "2023-01-01T00:00:00",
            "discount_total": "0.00",
            "discount_tax": "0.00",
            "shipping_total": "0.00",
            "shipping_tax": "0.00",
            "cart_tax": "0.00",
            "total": "10.00",
            "total_tax": "0.00",
            "customer_id": 0,
            "billing": {},
            "shipping": {},
            "payment_method": "",
            "payment_method_title": "",
            "line_items": [],
            "tax_lines": [],
            "shipping_lines": [],
            "fee_lines": [],
            "coupon_lines": [],
            "refunds": [],
            "meta_data": [
                {
                    "id": 1001,
                    "key": "custom_field_1",
                    "value": "value1"
                },
                {
                    "id": 1002,
                    "key": "_internal_field",
                    "value": "internal_value"
                },
                {
                    "id": 1003,
                    "key": "custom_field_2",
                    "value": "value2"
                }
            ]
        }
        """

        let data = jsonString.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .formatted(DateFormatter.Defaults.dateTimeFormatter)

        // When
        let order = try decoder.decode(Order.self, from: data)

        // Then
        XCTAssertEqual(order.customFields.count, 2) // Internal field should be filtered out
        XCTAssertEqual(order.customFields[0].metadataID, 1001)
        XCTAssertEqual(order.customFields[0].key, "custom_field_1")
        XCTAssertEqual(order.customFields[0].value.stringValue, "value1")
        XCTAssertEqual(order.customFields[1].metadataID, 1003)
        XCTAssertEqual(order.customFields[1].key, "custom_field_2")
        XCTAssertEqual(order.customFields[1].value.stringValue, "value2")
    }

    /// Tests that Order can decode metadata from dictionary format
    ///
    func test_Order_decodes_metadata_from_dictionary_format() throws {
        // Given - JSON with metadata as object keyed by index strings
        let jsonString = """
        {
            "id": 12345,
            "parent_id": 0,
            "number": "12345",
            "order_key": "wc_order_abc123",
            "created_via": "rest-api",
            "version": "5.0.0",
            "status": "processing",
            "currency": "USD",
            "currency_symbol": "$",
            "date_created": "2023-01-01T00:00:00",
            "date_modified": "2023-01-01T00:00:00",
            "discount_total": "0.00",
            "discount_tax": "0.00",
            "shipping_total": "0.00",
            "shipping_tax": "0.00",
            "cart_tax": "0.00",
            "total": "10.00",
            "total_tax": "0.00",
            "customer_id": 0,
            "billing": {},
            "shipping": {},
            "payment_method": "",
            "payment_method_title": "",
            "line_items": [],
            "tax_lines": [],
            "shipping_lines": [],
            "fee_lines": [],
            "coupon_lines": [],
            "refunds": [],
            "meta_data": {
                "0": {
                    "id": 2001,
                    "key": "dict_field_1",
                    "value": "dict_value1"
                },
                "1": {
                    "id": 2002,
                    "key": "_internal_dict_field",
                    "value": "internal_dict_value"
                },
                "2": {
                    "id": 2003,
                    "key": "dict_field_2",
                    "value": "dict_value2"
                }
            }
        }
        """

        let data = jsonString.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .formatted(DateFormatter.Defaults.dateTimeFormatter)

        // When
        let order = try decoder.decode(Order.self, from: data)

        // Then
        XCTAssertEqual(order.customFields.count, 2) // Internal field should be filtered out
        let fieldNames = Set(order.customFields.map { $0.key })
        XCTAssertTrue(fieldNames.contains("dict_field_1"))
        XCTAssertTrue(fieldNames.contains("dict_field_2"))
        XCTAssertFalse(fieldNames.contains("_internal_dict_field"))
    }

    // MARK: - Helpers

    private func makeOrder(withAdditionalCheckoutFieldsJSON json: String) throws -> Order {
        try makeOrder(extraJSON: "\"additional_checkout_fields\": \(json)")
    }

    /// Creates an Order by decoding inline JSON with a specific `_fulfillment_status` meta value.
    private func makeOrder(withFulfillmentStatus status: String) throws -> Order {
        try makeOrder(extraJSON: """
        "meta_data": [{ "id": 12345, "key": "_fulfillment_status", "value": "\(status)" }]
        """)
    }

    private func makeOrder(extraJSON: String) throws -> Order {
        let jsonString = """
        {
            "id": 99999,
            "parent_id": 0,
            "number": "99999",
            "order_key": "wc_order_test",
            "created_via": "rest-api",
            "status": "processing",
            "currency": "USD",
            "currency_symbol": "$",
            "date_created_gmt": "2024-01-01T00:00:00",
            "date_modified_gmt": "2024-01-01T00:00:00",
            "discount_total": "0.00",
            "discount_tax": "0.00",
            "shipping_total": "0.00",
            "shipping_tax": "0.00",
            "total": "10.00",
            "total_tax": "0.00",
            "customer_id": 0,
            "customer_note": "",
            "billing": {},
            "shipping": {},
            "payment_method": "",
            "payment_method_title": "",
            "line_items": [],
            "tax_lines": [],
            "shipping_lines": [],
            "fee_lines": [],
            "coupon_lines": [],
            "refunds": [],
            \(extraJSON)
        }
        """
        let data = try XCTUnwrap(jsonString.data(using: .utf8))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .formatted(DateFormatter.Defaults.dateTimeFormatter)
        decoder.userInfo = [.siteID: dummySiteID]
        return try decoder.decode(Order.self, from: data)
    }
}
