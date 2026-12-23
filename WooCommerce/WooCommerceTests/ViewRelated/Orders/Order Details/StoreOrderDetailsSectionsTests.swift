import Foundation
import Testing
import Yosemite
import YosemiteTestHelpers
@testable import WooCommerce

@MainActor
struct StoreOrderDetailsSectionsTests {
    private let storageManager = MockStorageManager()

    @Test
    func test_storeSections_when_sections_are_loaded_then_first_section_has_summary_row_without_header() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        let dataSource = makeDataSource(order: order)
        dataSource.currentSiteStatuses = [OrderStatus(name: "In the works", siteID: order.siteID, slug: order.status.rawValue, total: 1)]

        // When
        let sections = dataSource.storeSections()

        // Then
        let summarySection = try #require(sections.first)
        #expect(summarySection.header == nil)
        #expect(summarySection.rows.map(\.indexPath) == [IndexPath(row: 0, section: 0)])
        guard case .summary(let viewModel) = summarySection.rows.first?.content else {
            Issue.record("Expected a summary row")
            return
        }
        #expect(viewModel.presentation.title == "In the works")
        #expect(viewModel.isEditButtonVisible)
    }

    @Test
    func test_storeSections_when_section_has_two_column_header_then_maps_it_to_caption() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())
        let productsIndex = try #require(dataSource.sections.firstIndex { $0.category == .products })

        // When
        let sections = dataSource.storeSections()

        // Then
        #expect(sections[productsIndex].header == .caption(OrderDetailsDataSource.Title.products))
    }

    @Test
    func test_storeSections_when_section_has_primary_header_then_maps_it_to_title() throws {
        // Given
        let orderWithoutLabels = MockOrders().sampleOrderWithItems()
        let shippingLabel = ShippingLabel.fake().copy(siteID: orderWithoutLabels.siteID, orderID: orderWithoutLabels.orderID, shipmentID: "0")
        let order = orderWithoutLabels.copy(shippingLabels: [shippingLabel])
        storageManager.performAndSave({ storage in
            let storageOrder = storage.insertNewObject(ofType: StorageOrder.self)
            storageOrder.update(with: order)
            let storageShippingLabel = storage.insertNewObject(ofType: StorageShippingLabel.self)
            storageShippingLabel.update(with: shippingLabel)
            storageShippingLabel.order = storageOrder
        }, completion: {}, on: .main)
        let dataSource = makeDataSource(order: order)
        let shippingLabelIndex = try #require(dataSource.sections.firstIndex { $0.category == .shippingLabel })
        let title = try #require(dataSource.sections[shippingLabelIndex].title)

        // When
        let sections = dataSource.storeSections()

        // Then
        #expect(sections[shippingLabelIndex].header == .title(title))
    }

    @Test
    func test_storeSections_when_shipping_labels_can_be_recreated_then_products_header_has_the_create_label_menu() throws {
        // Given
        let orderWithoutLabels = MockOrders().sampleOrderWithItems()
        let shippingLabel = ShippingLabel.fake().copy(siteID: orderWithoutLabels.siteID, orderID: orderWithoutLabels.orderID, shipmentID: "0")
        let order = orderWithoutLabels.copy(shippingLabels: [shippingLabel])
        storageManager.performAndSave({ storage in
            let storageOrder = storage.insertNewObject(ofType: StorageOrder.self)
            storageOrder.update(with: order)
            let storageShippingLabel = storage.insertNewObject(ofType: StorageShippingLabel.self)
            storageShippingLabel.update(with: shippingLabel)
            storageShippingLabel.order = storageOrder
        }, completion: {}, on: .main)
        let dataSource = makeDataSource(order: order) { $0.isEligibleForShippingLabelCreation = true }
        let productsIndex = try #require(dataSource.sections.firstIndex { $0.category == .products })

        // When
        let sections = dataSource.storeSections()

        // Then
        #expect(sections[productsIndex].header == .titleWithCreateShippingLabelMenu(OrderDetailsDataSource.Title.products))
    }

    @Test
    func test_storeSections_when_paid_order_is_processing_then_products_section_has_product_and_mark_complete_rows() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())

        // When
        let sections = dataSource.storeSections()

        // Then
        let rows = try #require(sections.first { dataSource.sections[$0.id].category == .products }?.rows)
        #expect(rows.count == 2)
        guard case .product(let viewModel, let addOns) = rows.first?.content,
              case .button(let button) = rows.last?.content else {
            Issue.record("Expected a product row and a button row")
            return
        }
        #expect(viewModel.name == "Sample Item")
        #expect(addOns.isEmpty)
        #expect(button.title == OrderDetailsDataSource.Titles.markComplete)
        #expect(button.style == .primary)
        guard case .markComplete = button.action else {
            Issue.record("Expected the mark complete action")
            return
        }
    }

    @Test
    func test_storeSections_when_order_has_custom_amount_then_maps_its_name_and_total() throws {
        // Given
        let feeLine = MockOrders().sampleFeeLine()
        let order = MockOrders().makeOrder(fees: [feeLine])
        storageManager.performAndSave({ storage in
            let storageOrder = storage.insertNewObject(ofType: StorageOrder.self)
            storageOrder.update(with: order)
            let storageFeeLine = storage.insertNewObject(ofType: StorageOrderFeeLine.self)
            storageFeeLine.update(with: feeLine)
            storageFeeLine.order = storageOrder
        }, completion: {}, on: .main)
        let dataSource = makeDataSource(order: order)

        // When
        let content = try #require(storeContent(for: .customAmount, in: dataSource))

        // Then
        guard case .customAmount(let viewModel) = content else {
            Issue.record("Expected a custom amount row")
            return
        }
        #expect(viewModel.name == "Fee")
        #expect(viewModel.total == "$100.00")
    }

    @Test
    func test_storeSections_when_order_has_refunded_items_then_refunded_products_row_shows_the_item_count() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        let refund = Refund.fake().copy(refundID: 7, orderID: order.orderID, siteID: order.siteID, items: [OrderItemRefund.fake().copy(quantity: -2)])
        storageManager.performAndSave({ storage in
            let storageRefund = storage.insertNewObject(ofType: StorageRefund.self)
            storageRefund.update(with: refund)
            for item in refund.items {
                let storageItem = storage.insertNewObject(ofType: StorageOrderItemRefund.self)
                storageItem.update(with: item)
                storageRefund.addToItems(storageItem)
            }
        }, completion: {}, on: .main)
        let dataSource = makeDataSource(order: order)

        // When
        let content = try #require(storeContent(for: .refundedProducts, in: dataSource))

        // Then
        guard case .navigation(let navigation) = content else {
            Issue.record("Expected a navigation row")
            return
        }
        #expect(navigation.title == dataSource.refundedProductsText)
        #expect(navigation.title.contains("2"))
        #expect(navigation.showsDisclosureIndicator)
    }

    @Test
    func test_storeSections_when_sections_are_loaded_then_custom_fields_row_has_no_disclosure_indicator() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())

        // When
        let content = try #require(storeContent(for: .customFields, in: dataSource))

        // Then
        guard case .navigation(let navigation) = content else {
            Issue.record("Expected a navigation row")
            return
        }
        #expect(navigation.title == OrderDetailsDataSource.Title.customFields)
        #expect(!navigation.showsDisclosureIndicator)
    }

    @Test
    func test_storeSections_when_order_has_additional_checkout_field_then_maps_its_label_and_value() throws {
        // Given
        let field = OrderAdditionalCheckoutField.fake().copy(group: .order, label: "Gift wrap", value: "Yes")
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems().copy(additionalCheckoutFields: [field]))

        // When
        let content = try #require(storeContent(for: .additionalCheckoutField, in: dataSource))

        // Then
        guard case .titleValue(let titleValue) = content else {
            Issue.record("Expected a title and value row")
            return
        }
        #expect(titleValue.title == "Gift wrap")
        #expect(titleValue.value == "Yes")
        #expect(!titleValue.isValueStrong)
    }

    @Test
    func test_storeSections_when_order_has_subscription_then_maps_it_to_subscription_row() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())
        dataSource.orderSubscriptions = [Subscription.fake().copy(subscriptionID: 321, status: .onHold)]

        // When
        let content = try #require(storeContent(for: .subscriptions, in: dataSource))

        // Then
        guard case .subscription(let viewModel) = content else {
            Issue.record("Expected a subscription row")
            return
        }
        #expect(viewModel.subscriptionTitle.contains("321"))
        #expect(viewModel.status == .onHold)
    }

    @Test
    func test_storeSections_when_order_has_gift_card_then_shows_its_code_and_strong_negative_amount() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().makeOrder(giftCards: MockOrders().sampleGiftCards()))

        // When
        let content = try #require(storeContent(for: .giftCards, in: dataSource))

        // Then
        guard case .titleValue(let titleValue) = content else {
            Issue.record("Expected a title and value row")
            return
        }
        #expect(titleValue.title == "SU9F-MGB5-KS5V-EZFT")
        #expect(titleValue.value == "-$20.00")
        #expect(titleValue.isValueStrong)
    }

    @Test
    func test_storeSections_when_order_has_no_attribution_then_origin_is_unknown() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems().copy(attributionInfo: .some(nil)))

        // When
        let content = try #require(storeContent(for: .attributionOrigin, in: dataSource))

        // Then
        guard case .titleValue(let titleValue) = content else {
            Issue.record("Expected a title and value row")
            return
        }
        #expect(titleValue.title == OrderDetailsDataSource.Localization.AttributionInfo.origin)
        #expect(titleValue.value == OrderDetailsDataSource.Localization.AttributionInfo.unknown)
    }

    @Test
    func test_storeSections_when_order_has_attribution_then_maps_each_available_value() throws {
        // Given
        let attributionInfo = OrderAttributionInfo.fake().copy(sourceType: "utm", campaign: .some(nil), source: "newsletter", medium: "email")
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems().copy(attributionInfo: attributionInfo))

        // When
        let sections = dataSource.storeSections()

        // Then
        let rows = try #require(sections.first { dataSource.sections[$0.id].category == .attribution }?.rows)
        let titlesAndValues: [[String]] = rows.compactMap { row in
            guard case .titleValue(let titleValue) = row.content else {
                return nil
            }
            return [titleValue.title, titleValue.value]
        }
        typealias Strings = OrderDetailsDataSource.Localization.AttributionInfo
        #expect(titlesAndValues == [[Strings.origin, attributionInfo.origin],
                                    [Strings.sourceType, "utm"],
                                    [Strings.source, "newsletter"],
                                    [Strings.medium, "email"]])
    }

    @Test
    func test_storeSections_when_order_has_shipping_line_then_maps_its_title_and_amount() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())

        // When
        let content = try #require(storeContent(for: .shippingLine, in: dataSource))

        // Then
        guard case .shippingLine(let viewModel) = content else {
            Issue.record("Expected a shipping line row")
            return
        }
        #expect(viewModel.shippingTitle == "International Priority Mail Express Flat Rate")
        #expect(viewModel.shippingAmount == "$133.00")
        #expect(!viewModel.editable)
    }

    @Test
    func test_storeSections_when_sections_are_loaded_then_last_section_has_the_trash_row() {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())

        // When
        let sections = dataSource.storeSections()

        // Then
        guard case .trash = sections.last?.rows.last?.content else {
            Issue.record("Expected the trash row")
            return
        }
    }

    @Test
    func test_storeSections_when_sections_are_loaded_then_keeps_table_section_and_row_positions() {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())

        // When
        let sections = dataSource.storeSections()

        // Then
        #expect(sections.map(\.id) == Array(dataSource.sections.indices))
        for section in sections {
            for row in section.rows {
                #expect(row.indexPath.section == section.id)
                #expect(dataSource.sections[section.id].rows.indices.contains(row.indexPath.row))
            }
        }
    }
}

private extension StoreOrderDetailsSectionsTests {
    func makeDataSource(order: Order, configure: (OrderDetailsDataSource) -> Void = { _ in }) -> OrderDetailsDataSource {
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: CardPresentPaymentsConfiguration(country: .US),
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        configure(dataSource)
        dataSource.configureResultsControllers { }
        dataSource.reloadSections()
        return dataSource
    }

    /// The content of the first Store Design System row that comes from the given table row.
    func storeContent(for row: OrderDetailsDataSource.Row, in dataSource: OrderDetailsDataSource) -> StoreOrderDetailsRowContent? {
        dataSource.storeSections()
            .flatMap(\.rows)
            .first { dataSource.rowAtIndexPath($0.indexPath) == row }?
            .content
    }
}
