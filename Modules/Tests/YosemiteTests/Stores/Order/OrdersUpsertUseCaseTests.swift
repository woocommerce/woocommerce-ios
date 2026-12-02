import XCTest

import Fakes
import Storage
import YosemiteTestHelpers
@testable import Networking
@testable import Yosemite

final class OrdersUpsertUseCaseTests: XCTestCase {

    private let defaultSiteID: Int64 = 10
    private var storageManager: MockStorageManager!
    private var viewStorage: StorageType {
        storageManager.viewStorage
    }

    override func setUp() {
        super.setUp()
        storageManager = MockStorageManager()
    }

    override func tearDown() {
        storageManager = nil
        super.tearDown()
    }

    func test_it_inserts_orders_with_permanent_ids() throws {
        // Given
        let orders = [makeOrder(), makeOrder()]
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        let storageOrders = useCase.upsert(orders)

        // Then
        XCTAssertEqual(storageOrders.count, 2)
        storageOrders.forEach { storageOrder in
            XCTAssertFalse(storageOrder.objectID.isTemporaryID)
        }
    }

    func test_it_persists_orders_in_storage() throws {
        // Given
        let orders = [
            makeOrder().copy(orderID: 98, number: "dignissimos"),
            makeOrder().copy(orderID: 9001, number: "omnis"),
        ]
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert(orders)

        // Then
        let persistedOrder98 = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 98))
        XCTAssertEqual(persistedOrder98.toReadOnly(), orders.first)

        let persistedOrder9001 = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 9001))
        XCTAssertEqual(persistedOrder9001.toReadOnly(), orders.last)
    }

    func test_it_persists_order_relationships_in_storage() throws {
        // Given
        let coupon = Networking.OrderCouponLine(couponID: 1, code: "", discount: "", discountTax: "")
        let refund = Networking.OrderRefundCondensed(refundID: 122, reason: "", total: "1.6")
        let shippingLine = Networking.ShippingLine(shippingID: 25, methodTitle: "dodo", methodID: "", total: "2.1", totalTax: "0.8", taxes: [])
        let order = makeOrder().copy(orderID: 98, number: "dignissimos", shippingLines: [shippingLine], coupons: [coupon], refunds: [refund])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let persistedOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 98))
        XCTAssertEqual(persistedOrder.toReadOnly(), order)
        let persistedCoupon = try XCTUnwrap(viewStorage.loadOrderCoupon(siteID: defaultSiteID, couponID: coupon.couponID))
        XCTAssertEqual(persistedCoupon.toReadOnly(), coupon)
        let persistedRefund = try XCTUnwrap(viewStorage.loadOrderRefundCondensed(siteID: defaultSiteID, refundID: refund.refundID))
        XCTAssertEqual(persistedRefund.toReadOnly(), refund)
        let persistedShippingLine = try XCTUnwrap(viewStorage.loadOrderShippingLine(siteID: defaultSiteID, shippingID: shippingLine.shippingID))
        XCTAssertEqual(persistedShippingLine.toReadOnly(), shippingLine)
    }

    func test_it_persists_order_item_taxes_in_storage() throws {
        // Given
        let taxes = [
            Networking.OrderItemTax(taxID: 2, subtotal: "", total: "0.2"),
            Networking.OrderItemTax(taxID: 3, subtotal: "", total: "0.6")
        ]
        let item = makeOrderItem(itemID: 22, taxes: taxes)
        let order = makeOrder().copy(orderID: 98).copy(items: [item])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let tax1 = try XCTUnwrap(viewStorage.loadOrderItemTax(itemID: 22, taxID: 2))
        XCTAssertEqual(tax1.toReadOnly(), taxes[0])

        let tax2 = try XCTUnwrap(viewStorage.loadOrderItemTax(itemID: 22, taxID: 3))
        XCTAssertEqual(tax2.toReadOnly(), taxes[1])
    }

    func test_it_persists_shipping_line_taxes_in_storage() throws {
        // Given
        let taxes = [
            Networking.ShippingLineTax(taxID: 2, subtotal: "", total: "0.2"),
            Networking.ShippingLineTax(taxID: 3, subtotal: "", total: "0.6")
        ]
        let shippingLine = Networking.ShippingLine(shippingID: 25, methodTitle: "dodo", methodID: "", total: "2.1", totalTax: "0.8", taxes: taxes)
        let order = makeOrder().copy(orderID: 98, shippingLines: [shippingLine])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let tax1 = try XCTUnwrap(viewStorage.loadShippingLineTax(shippingID: 25, taxID: 2))
        XCTAssertEqual(tax1.toReadOnly(), taxes[0])

        let tax2 = try XCTUnwrap(viewStorage.loadShippingLineTax(shippingID: 25, taxID: 3))
        XCTAssertEqual(tax2.toReadOnly(), taxes[1])
    }

    func test_it_persists_order_tax_line_in_storage() throws {
        // Given
        let taxLine = OrderTaxLine.fake().copy(taxID: 1)
        let order = makeOrder().copy(siteID: 3, taxes: [taxLine])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let storageTaxLine = try XCTUnwrap(viewStorage.loadOrderTaxLine(siteID: 3, taxID: 1))
        XCTAssertEqual(storageTaxLine.toReadOnly(), taxLine)
    }

    func test_it_replaces_existing_order_tax_line_in_storage() throws {
        // Given
        let originalTaxLine = OrderTaxLine.fake().copy(taxID: 1, ratePercent: 0.0)
        let order = makeOrder().copy(siteID: 3, taxes: [originalTaxLine])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        let taxLine = OrderTaxLine.fake().copy(taxID: 1, ratePercent: 5.0)
        useCase.upsert([order.copy(taxes: [taxLine])])

        // Then
        let storageTaxLine = try XCTUnwrap(viewStorage.loadOrderTaxLine(siteID: 3, taxID: 1))
        XCTAssertEqual(storageTaxLine.toReadOnly(), taxLine)
    }

    func test_order_with_createdVia_field_when_upsert_to_storage_then_field_is_persisted_correctly() throws {
        // Given
        let order = makeOrder().copy(siteID: defaultSiteID, orderID: 123, createdVia: "pos-rest-api")
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let persistedOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 123))
        XCTAssertEqual(persistedOrder.createdVia, "pos-rest-api")
        XCTAssertEqual(persistedOrder.toReadOnly().createdVia, "pos-rest-api")
    }

    func test_order_with_createdVia_field_when_updated_then_field_is_updated_correctly() throws {
        // Given
        let originalOrder = makeOrder().copy(siteID: defaultSiteID, orderID: 123, createdVia: nil)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([originalOrder])

        // When
        let updatedOrder = originalOrder.copy(createdVia: "pos-rest-api")
        useCase.upsert([updatedOrder])

        // Then
        let persistedOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 123))
        XCTAssertEqual(persistedOrder.createdVia, "pos-rest-api")
        XCTAssertEqual(persistedOrder.toReadOnly().createdVia, "pos-rest-api")
    }

    func test_it_persists_order_item_attributes_in_storage() throws {
        // Given
        let attributes = [
            Networking.OrderItemAttribute(metaID: 2, name: "Type", value: "Water"),
            Networking.OrderItemAttribute(metaID: 2, name: "Strong against", value: "Fire")
        ]
        let orderItem = makeOrderItem(itemID: 76, attributes: attributes)
        let order = makeOrder().copy(siteID: 3, orderID: 98, items: [orderItem])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let storageOrderItem = try XCTUnwrap(viewStorage.loadOrderItem(siteID: 3, orderID: 98, itemID: 76))
        XCTAssertEqual(storageOrderItem.toReadOnly(), orderItem)
    }

    func test_it_replaces_existing_order_item_attributes_in_storage() throws {
        // Given
        let originalAttributes = [Networking.OrderItemAttribute(metaID: 2, name: "Type", value: "Water")]
        let originalOrderItem = makeOrderItem(itemID: 76, attributes: originalAttributes)
        let order = makeOrder().copy(siteID: 3, orderID: 98, items: [originalOrderItem])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        let attributes = [
            Networking.OrderItemAttribute(metaID: 2, name: "Type", value: "Flying"),
            Networking.OrderItemAttribute(metaID: 2, name: "Strong against", value: "Rock")
        ]
        let orderItem = makeOrderItem(itemID: 76, attributes: attributes)
        useCase.upsert([order.copy(items: [orderItem])])

        // Then
        let storageOrderItem = try XCTUnwrap(viewStorage.loadOrderItem(siteID: 3, orderID: 98, itemID: 76))
        XCTAssertEqual(storageOrderItem.toReadOnly(), orderItem)
    }

    func test_it_persists_order_item_addons_in_storage() throws {
        // Given
        let addOns = [
            Networking.OrderItemProductAddOn(addOnID: nil, key: "Is a gift", value: "Yes"),
            Networking.OrderItemProductAddOn(addOnID: 685, key: "Has logo", value: "No")
        ]
        let orderItem = OrderItem.fake().copy(itemID: 76, addOns: addOns)
        let order = Order.fake().copy(siteID: 3, orderID: 98, items: [orderItem])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let storageOrderItem = try XCTUnwrap(viewStorage.loadOrderItem(siteID: 3, orderID: 98, itemID: 76))
        XCTAssertEqual(storageOrderItem.toReadOnly(), orderItem)
        XCTAssertEqual(storageOrderItem.toReadOnly().addOns, addOns)
    }

    func test_it_replaces_existing_order_item_addons_in_storage() throws {
        // Given
        let originalAddOns = [Networking.OrderItemProductAddOn(addOnID: 685, key: "Extra cheese", value: "Parmasan")]
        let originalOrderItem = OrderItem.fake().copy(itemID: 76, addOns: originalAddOns)
        let order = Order.fake().copy(siteID: 3, orderID: 98, items: [originalOrderItem])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        let addOns = [
            Networking.OrderItemProductAddOn(addOnID: nil, key: "Extra cheese", value: "Emmental"),
            Networking.OrderItemProductAddOn(addOnID: 685, key: "Hot pepper", value: "Yes")
        ]
        let orderItem = OrderItem.fake().copy(itemID: 76, addOns: addOns)
        useCase.upsert([order.copy(items: [orderItem])])

        // Then
        let storageOrderItem = try XCTUnwrap(viewStorage.loadOrderItem(siteID: 3, orderID: 98, itemID: 76))
        XCTAssertEqual(storageOrderItem.toReadOnly(), orderItem)
        XCTAssertEqual(storageOrderItem.toReadOnly().addOns, addOns)
    }

    func test_it_persists_order_custom_field_in_storage() throws {
        // Given
        let customField = MetaData(metadataID: 1, key: "Key", value: "Value")
        let order = makeOrder().copy(siteID: 3, customFields: [customField])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let storageCustomField = try XCTUnwrap(viewStorage.loadOrderMetaData(siteID: 3, orderID: order.orderID, metadataID: 1))
        XCTAssertEqual(storageCustomField.toReadOnly(), customField)
    }

    func test_it_sorts_order_custom_fields_by_metadata_id_when_converting_from_storage() throws {
        // Given
        let customFields = [
            MetaData(metadataID: 3, key: "Third", value: "Value 3"),
            MetaData(metadataID: 1, key: "First", value: "Value 1"),
            MetaData(metadataID: 2, key: "Second", value: "Value 2")
        ]
        let order = makeOrder().copy(siteID: 3, orderID: 98, customFields: customFields)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: 3, orderID: 98))
        XCTAssertEqual(storageOrder.toReadOnly().customFields.map { $0.metadataID }, [1, 2, 3])
    }

    func test_it_replaces_existing_order_custom_field_in_storage() throws {
        // Given
        let originalCustomField = MetaData(metadataID: 1, key: "Key", value: "Value")
        let order = makeOrder().copy(siteID: 3, customFields: [originalCustomField])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        let customField = MetaData(metadataID: 1, key: "Key", value: "New Value")
        useCase.upsert([order.copy(customFields: [customField])])

        // Then
        let storageCustomField = try XCTUnwrap(viewStorage.loadOrderMetaData(siteID: 3, orderID: order.orderID, metadataID: 1))
        XCTAssertEqual(storageCustomField.toReadOnly(), customField)
    }

    func test_it_separates_identical_custom_fields_between_order_and_product() throws {
        // Given
        let customField = MetaData(metadataID: 1, key: "Key", value: "Value")
        let order = makeOrder().copy(siteID: 3, orderID: 98, customFields: [customField])
        let product = Product.fake().copy(siteID: 3, productID: 99, customFields: [customField])
        let orderUseCase = OrdersUpsertUseCase(storage: viewStorage)
        let dispatcher = Dispatcher()
        let network = MockNetwork()
        let productStore = ProductStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        orderUseCase.upsert([order])
        productStore.upsertStoredProducts(readOnlyProducts: [product], in: viewStorage)

        // Then
        let storageOrderCustomField = try XCTUnwrap(viewStorage.loadOrderMetaData(siteID: 3, orderID: 98, metadataID: 1))
        XCTAssertEqual(storageOrderCustomField.toReadOnly(), customField)

        let storageProductCustomField = try XCTUnwrap(viewStorage.loadProductMetaData(siteID: 3, productID: 99, metadataID: 1))
        XCTAssertEqual(storageProductCustomField.toReadOnly(), customField)

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.MetaData.self), 2)
    }

    func test_it_persists_changes_to_identical_custom_fields_separately_for_order_and_product() throws {
        // Given
        let initialCustomField = MetaData(metadataID: 1, key: "Key", value: "Value")
        let order = makeOrder().copy(siteID: 3, orderID: 98, customFields: [initialCustomField])
        let product = Product.fake().copy(siteID: 3, productID: 99, customFields: [initialCustomField])
        let orderUseCase = OrdersUpsertUseCase(storage: viewStorage)
        let dispatcher = Dispatcher()
        let network = MockNetwork()
        let productStore = ProductStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        orderUseCase.upsert([order])
        productStore.upsertStoredProducts(readOnlyProducts: [product], in: viewStorage)

        // Update the custom field for order
        let updatedOrderCustomField = MetaData(metadataID: 1, key: "Key", value: "Updated Order Value")
        orderUseCase.upsert([order.copy(customFields: [updatedOrderCustomField])])

        // Update the custom field for product
        let updatedProductCustomField = MetaData(metadataID: 1, key: "Key", value: "Updated Product Value")
        productStore.upsertStoredProducts(readOnlyProducts: [product.copy(customFields: [updatedProductCustomField])], in: viewStorage)

        // Then
        let storageOrderCustomField = try XCTUnwrap(viewStorage.loadOrderMetaData(siteID: 3, orderID: 98, metadataID: 1))
        XCTAssertEqual(storageOrderCustomField.toReadOnly(), updatedOrderCustomField)

        let storageProductCustomField = try XCTUnwrap(viewStorage.loadProductMetaData(siteID: 3, productID: 99, metadataID: 1))
        XCTAssertEqual(storageProductCustomField.toReadOnly(), updatedProductCustomField)

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.MetaData.self), 2)
    }

    func test_it_deletes_order_custom_field_but_persists_product_custom_field() throws {
        // Given
        let initialCustomField = MetaData(metadataID: 1, key: "Key", value: "Value")
        let order = makeOrder().copy(siteID: 3, orderID: 98, customFields: [initialCustomField])
        let product = Product.fake().copy(siteID: 3, productID: 99, customFields: [initialCustomField])
        let orderUseCase = OrdersUpsertUseCase(storage: viewStorage)
        let dispatcher = Dispatcher()
        let network = MockNetwork()
        let productStore = ProductStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        orderUseCase.upsert([order])
        productStore.upsertStoredProducts(readOnlyProducts: [product], in: viewStorage)

        // Delete the custom field for order
        orderUseCase.upsert([order.copy(customFields: [])])

        // Then
        let storageOrderCustomField = viewStorage.loadOrderMetaData(siteID: 3, orderID: 98, metadataID: 1)
        XCTAssertNil(storageOrderCustomField)

        let storageProductCustomField = try XCTUnwrap(viewStorage.loadProductMetaData(siteID: 3, productID: 99, metadataID: 1))
        XCTAssertEqual(storageProductCustomField.toReadOnly(), initialCustomField)

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.MetaData.self), 1)
    }

    func test_it_handles_large_number_of_custom_fields_for_order_and_product_without_deadlock_in_small_amount_of_time() throws {
        // Given
        let customFields = (1...2500).map { MetaData(metadataID: $0, key: "Key\($0)", value: "Value\($0)") }
        let order = makeOrder().copy(siteID: 3, orderID: 98, customFields: customFields)
        let product = Product.fake().copy(siteID: 3, productID: 99, customFields: customFields)
        let backgroundContext = storageManager.writerDerivedStorage
        let orderUseCase = OrdersUpsertUseCase(storage: backgroundContext)
        let dispatcher = Dispatcher()
        let network = MockNetwork()
        let productStore = ProductStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        backgroundContext.perform {
            orderUseCase.upsert([order])
            productStore.upsertStoredProducts(readOnlyProducts: [product], in: backgroundContext)
        }
        storageManager.saveDerivedType(derivedStorage: backgroundContext, {})

        // Then
        self.waitUntil {
            self.viewStorage.countObjects(ofType: Storage.MetaData.self) == 5000
        }
    }

    func test_upsert_when_order_has_additional_checkout_fields_then_they_are_stored_in_order() throws {
        // Given
        let fields = makeAdditionalCheckoutFields()
        let order = makeOrder().copy(orderID: 11, additionalCheckoutFields: fields)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 11))
        XCTAssertEqual(storageOrder.toReadOnly().additionalCheckoutFields, fields)
    }

    func test_upsert_when_additional_checkout_fields_change_then_stored_fields_are_replaced() throws {
        // Given
        let order = makeOrder().copy(orderID: 11, additionalCheckoutFields: makeAdditionalCheckoutFields())
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])
        let newField = OrderAdditionalCheckoutField(group: .order, fieldID: "namespace/notes", label: "Notes", type: "text", value: "Ring twice")

        // When
        useCase.upsert([order.copy(additionalCheckoutFields: [newField])])

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 11))
        XCTAssertEqual(storageOrder.toReadOnly().additionalCheckoutFields, [newField])
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderAdditionalCheckoutField.self), 1)
    }

    func test_toReadOnly_when_stored_additional_checkout_field_group_is_unknown_then_field_is_dropped() throws {
        // Given
        let fields = makeAdditionalCheckoutFields()
        let order = makeOrder().copy(orderID: 11, additionalCheckoutFields: fields)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 11))

        // When
        storageOrder.additionalCheckoutFieldsArray.first?.group = "unknown"

        // Then
        XCTAssertEqual(storageOrder.toReadOnly().additionalCheckoutFields, Array(fields.dropFirst()))
    }

    func test_it_persists_order_gift_card_in_storage() throws {
        // Given
        let giftCard = OrderGiftCard(giftCardID: 2, code: "SU9F-MGB5-KS5V-EZFT", amount: 20)
        let order = makeOrder().copy(siteID: 3, orderID: 11, appliedGiftCards: [giftCard])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: 3, orderID: 11))
        XCTAssertEqual(storageOrder.appliedGiftCards?.map { $0.toReadOnly() }, [giftCard])
    }

    func test_it_replaces_existing_order_gift_card_in_storage_for_the_same_order() throws {
        // Given
        let originalGiftCard = OrderGiftCard(giftCardID: 2, code: "SU9F-MGB5-KS5V-EZFT", amount: 20)
        let order = makeOrder().copy(siteID: 3, orderID: 11, appliedGiftCards: [originalGiftCard])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        let giftCard = OrderGiftCard(giftCardID: 2, code: "SU9F-MGB5-KS5V-EZFT", amount: 25)
        useCase.upsert([order.copy(appliedGiftCards: [giftCard])])

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: 3, orderID: 11))
        XCTAssertEqual(storageOrder.appliedGiftCards?.map { $0.toReadOnly() }, [giftCard])
    }

    func test_it_does_not_replace_existing_order_gift_card_in_storage_for_a_different_order() throws {
        // Given
        let originalGiftCard = OrderGiftCard(giftCardID: 2, code: "SU9F-MGB5-KS5V-EZFT", amount: 20)
        let originalOrder = makeOrder().copy(siteID: 3, orderID: 11, appliedGiftCards: [originalGiftCard])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([originalOrder])

        // When
        let giftCard = OrderGiftCard(giftCardID: 2, code: "SU9F-MGB5-KS5V-EZFT", amount: 25)
        let order = makeOrder().copy(siteID: 3, orderID: 12, appliedGiftCards: [giftCard])
        useCase.upsert([order])

        // Then
        let originalStorageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: 3, orderID: 11))
        XCTAssertEqual(originalStorageOrder.appliedGiftCards?.map { $0.toReadOnly() }, [originalGiftCard])
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: 3, orderID: 12))
        XCTAssertEqual(storageOrder.appliedGiftCards?.map { $0.toReadOnly() }, [giftCard])
    }

    func test_it_allows_multiple_gift_cards_of_the_same_giftCardID_for_the_same_order_in_storage() throws {
        // Given
        let giftCard1 = OrderGiftCard(giftCardID: 2, code: "SU9F-MGB5-KS5V-EZFT", amount: 25)
        let giftCard2 = OrderGiftCard(giftCardID: 2, code: "SU9F-MGB5-KS5V-EZFT", amount: 5)
        let order = makeOrder().copy(siteID: 3, orderID: 11, appliedGiftCards: [giftCard1, giftCard2])

        // When
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: 3, orderID: 11))
        // `appliedGiftCards` is a Set and sorting is required to guarantee the order.
        XCTAssertEqual(storageOrder.appliedGiftCards?.map { $0.toReadOnly() }.sorted(by: { $0.amount > $1.amount }),
                       [giftCard1, giftCard2])
    }

    func test_it_persists_order_attribution_info_in_storage() throws {
        // Given
        let attributionInfo = OrderAttributionInfo.fake()
        let order = makeOrder().copy(siteID: 3, orderID: 11, attributionInfo: attributionInfo)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order])

        // Then
        let storageAttributionInfo = try XCTUnwrap(viewStorage.loadOrder(siteID: 3, orderID: 11)?.attributionInfo)
        XCTAssertEqual(storageAttributionInfo.toReadOnly(), attributionInfo)
    }

    func test_it_replaces_existing_order_attribution_info_in_storage() throws {
        // Given
        let originalAttributionInfo = OrderAttributionInfo.fake().copy(source: "admin")
        let order = makeOrder().copy(siteID: 3, orderID: 11, attributionInfo: originalAttributionInfo)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        let attributionInfo = OrderAttributionInfo.fake().copy(source: "blaze")
        useCase.upsert([order.copy(attributionInfo: attributionInfo)])

        // Then
        let storageAttributionInfo = try XCTUnwrap(viewStorage.loadOrder(siteID: 3, orderID: 11)?.attributionInfo)
        XCTAssertEqual(storageAttributionInfo.toReadOnly(), attributionInfo)
    }

    func test_it_removes_existing_order_attribution_info_from_storage_if_removed_in_remote() throws {
        // Given
        let siteID: Int64 = 3
        let orderID: Int64 = 11
        let originalAttributionInfo = OrderAttributionInfo.fake().copy(source: "admin")
        let order = makeOrder().copy(siteID: siteID, orderID: orderID, attributionInfo: originalAttributionInfo)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        useCase.upsert([order.copy(attributionInfo: .some(nil))])

        // Then
        XCTAssertNil(viewStorage.loadOrderAttributionInfo(siteID: siteID, orderID: orderID))
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: siteID, orderID: orderID))
        XCTAssertNil(storageOrder.attributionInfo)
    }

    // MARK: - Excluding metadata-derived fields (orders fetched without `meta_data`)

    func test_upsert_when_excluding_metadata_derived_fields_then_existing_custom_fields_are_preserved() throws {
        // Given
        let customField = MetaData(metadataID: 1, key: "Key", value: "Value")
        let order = makeOrder().copy(siteID: 3, customFields: [customField])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        useCase.upsert([order.copy(customFields: [])], includingMetadataDerivedFields: false)

        // Then
        let storageCustomField = try XCTUnwrap(viewStorage.loadOrderMetaData(siteID: 3, orderID: order.orderID, metadataID: 1))
        XCTAssertEqual(storageCustomField.toReadOnly(), customField)
    }

    func test_upsert_when_excluding_metadata_derived_fields_then_existing_additional_checkout_fields_are_preserved() throws {
        // Given
        let fields = makeAdditionalCheckoutFields()
        let order = makeOrder().copy(orderID: 11, additionalCheckoutFields: fields)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        useCase.upsert([order.copy(additionalCheckoutFields: [])], includingMetadataDerivedFields: false)

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 11))
        XCTAssertEqual(storageOrder.toReadOnly().additionalCheckoutFields, fields)
    }

    func test_upsert_when_excluding_metadata_derived_fields_then_existing_attribution_info_is_preserved() throws {
        // Given
        let siteID: Int64 = 3
        let orderID: Int64 = 11
        let attributionInfo = OrderAttributionInfo.fake().copy(source: "admin")
        let order = makeOrder().copy(siteID: siteID, orderID: orderID, attributionInfo: attributionInfo)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        useCase.upsert([order.copy(attributionInfo: .some(nil))], includingMetadataDerivedFields: false)

        // Then
        let storageAttributionInfo = try XCTUnwrap(viewStorage.loadOrder(siteID: siteID, orderID: orderID)?.attributionInfo)
        XCTAssertEqual(storageAttributionInfo.toReadOnly(), attributionInfo)
    }

    func test_upsert_when_excluding_metadata_derived_fields_then_existing_metadata_derived_attributes_are_preserved() throws {
        // Given
        let orderID: Int64 = 11
        let order = makeOrder().copy(orderID: orderID,
                                     chargeID: "ch_123",
                                     fulfillmentStatus: .fulfilled,
                                     renewalSubscriptionID: "281")
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        useCase.upsert([order.copy(chargeID: .some(nil), fulfillmentStatus: .unknown, renewalSubscriptionID: .some(nil))],
                       includingMetadataDerivedFields: false)

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: orderID))
        XCTAssertEqual(storageOrder.chargeID, "ch_123")
        XCTAssertEqual(storageOrder.fulfillmentStatusKey, OrderFulfillmentStatus.fulfilled.rawValue)
        XCTAssertEqual(storageOrder.renewalSubscriptionID, "281")
    }

    func test_upsert_when_excluding_metadata_derived_fields_then_other_fields_are_still_updated() throws {
        // Given
        let orderID: Int64 = 11
        let order = makeOrder().copy(orderID: orderID, status: .processing)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        useCase.upsert([order.copy(status: .completed)], includingMetadataDerivedFields: false)

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: orderID))
        XCTAssertEqual(storageOrder.statusKey, OrderStatusEnum.completed.rawValue)
    }

    // MARK: - Full sync flag

    func test_upsert_when_excluding_metadata_derived_fields_and_order_is_new_then_order_needs_full_sync() throws {
        // Given
        let order = makeOrder().copy(orderID: 11)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)

        // When
        useCase.upsert([order], includingMetadataDerivedFields: false)

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 11))
        XCTAssertTrue(storageOrder.needsFullSync)
    }

    func test_upsert_when_including_metadata_derived_fields_then_order_does_not_need_full_sync() throws {
        // Given
        let order = makeOrder().copy(orderID: 11, additionalCheckoutFields: [])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order], includingMetadataDerivedFields: false)

        // When
        useCase.upsert([order])

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 11))
        XCTAssertFalse(storageOrder.needsFullSync)
    }

    func test_upsert_when_excluding_metadata_derived_fields_and_dateModified_is_unchanged_then_full_sync_flag_is_kept() throws {
        // Given
        let order = makeOrder().copy(orderID: 11, dateModified: Date(timeIntervalSince1970: 1_000))
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        useCase.upsert([order.copy(status: .completed)], includingMetadataDerivedFields: false)

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 11))
        XCTAssertFalse(storageOrder.needsFullSync)
    }

    func test_upsert_when_excluding_metadata_derived_fields_and_dateModified_changed_then_order_needs_full_sync() throws {
        // Given
        let fields = makeAdditionalCheckoutFields()
        let order = makeOrder().copy(orderID: 11, dateModified: Date(timeIntervalSince1970: 1_000), additionalCheckoutFields: fields)
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        useCase.upsert([order.copy(dateModified: Date(timeIntervalSince1970: 2_000), additionalCheckoutFields: [])],
                       includingMetadataDerivedFields: false)

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 11))
        XCTAssertTrue(storageOrder.needsFullSync)
        XCTAssertEqual(storageOrder.toReadOnly().additionalCheckoutFields, fields)
    }

    func test_upsert_when_inserting_search_results_and_dateModified_changed_then_order_needs_full_sync() throws {
        // Given
        let order = makeOrder().copy(orderID: 11, dateModified: Date(timeIntervalSince1970: 1_000))
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        useCase.upsert([order.copy(dateModified: Date(timeIntervalSince1970: 2_000))],
                       insertingSearchResults: true,
                       includingMetadataDerivedFields: false)

        // Then
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: 11))
        XCTAssertTrue(storageOrder.needsFullSync)
    }

    func test_it_removes_existing_order_items_from_storage_if_removed_in_remote() throws {
        // Given
        let orderID: Int64 = 11
        let itemID: Int64 = 22
        let item = makeOrderItem(itemID: itemID)
        let order = makeOrder().copy(orderID: orderID, items: [item])
        let useCase = OrdersUpsertUseCase(storage: viewStorage)
        useCase.upsert([order])

        // When
        useCase.upsert([order.copy(items: [])])

        // Then
        XCTAssertNil(viewStorage.loadOrderItem(siteID: defaultSiteID, orderID: orderID, itemID: itemID))
        let storageOrder = try XCTUnwrap(viewStorage.loadOrder(siteID: defaultSiteID, orderID: orderID))
        XCTAssertEqual(0, storageOrder.items?.count)
    }
}

private extension OrdersUpsertUseCaseTests {

    func makeOrderItem(itemID: Int64, taxes: [Networking.OrderItemTax]) -> Networking.OrderItem {
        OrderItem(itemID: itemID,
                  name: "",
                  productID: 0,
                  variationID: 0,
                  quantity: 0,
                  price: 0,
                  sku: nil,
                  subtotal: "",
                  subtotalTax: "",
                  taxClass: "",
                  taxes: taxes,
                  total: "",
                  totalTax: "",
                  attributes: [],
                  addOns: [],
                  image: nil,
                  parent: nil,
                  bundleConfiguration: [])
    }

    func makeOrder() -> Networking.Order {
        Order.fake().copy(siteID: defaultSiteID, customerNote: "", items: [])
    }

    func makeAdditionalCheckoutFields() -> [Networking.OrderAdditionalCheckoutField] {
        [
            .init(group: .shipping, fieldID: "namespace/floor", label: "Floor", type: "select", value: "Ground"),
            .init(group: .contact, fieldID: "namespace/gift-wrap", label: "Gift wrap", type: "checkbox", value: "Yes"),
            .init(group: .order, fieldID: "namespace/notes", label: "Delivery notes", type: "text", value: "Leave at door")
        ]
    }

    func makeOrderItem(itemID: Int64 = 76, attributes: [Networking.OrderItemAttribute] = []) -> Networking.OrderItem {
        .init(itemID: itemID,
              name: "Poke",
              productID: 22,
              variationID: 0,
              quantity: -1,
              price: 18,
              sku: "poke-month",
              subtotal: "-18.0",
              subtotalTax: "0.00",
              taxClass: "",
              taxes: [],
              total: "-18.00",
              totalTax: "0.00",
              attributes: attributes,
              addOns: [],
              image: nil,
              parent: nil,
              bundleConfiguration: [])
    }
}
