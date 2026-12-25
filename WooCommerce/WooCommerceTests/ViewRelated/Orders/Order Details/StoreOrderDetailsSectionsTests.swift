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
        let order = insertOrderWithShippingLabel { $0.copy(dateCreated: .distantPast) }
        let dataSource = makeDataSource(order: order)
        let shippingLabelIndex = try #require(dataSource.sections.firstIndex { $0.category == .shippingLabel })
        let title = try #require(dataSource.sections[shippingLabelIndex].title)

        // When
        let sections = dataSource.storeSections()

        // Then
        #expect(sections[shippingLabelIndex].header == .title(title))
    }

    @Test
    func test_storeSections_when_shipping_label_is_refundable_then_its_header_has_the_shipping_label_menu() throws {
        // Given
        let order = insertOrderWithShippingLabel { $0.copy(shippingLabelID: 134, dateCreated: Date()) }
        let dataSource = makeDataSource(order: order)
        let shippingLabelIndex = try #require(dataSource.sections.firstIndex { $0.category == .shippingLabel })

        // When
        let sections = dataSource.storeSections()

        // Then
        guard case .titleWithMenu(let title, .shippingLabel(let shippingLabel)) = sections[shippingLabelIndex].header else {
            Issue.record("Expected a title with the shipping label menu")
            return
        }
        #expect(title == dataSource.sections[shippingLabelIndex].title)
        #expect(shippingLabel.shippingLabelID == 134)
    }

    @Test
    func test_storeSections_when_shipping_labels_can_be_recreated_then_products_header_has_the_create_label_menu() throws {
        // Given
        let order = insertOrderWithShippingLabel()
        let dataSource = makeDataSource(order: order) { $0.isEligibleForShippingLabelCreation = true }
        let productsIndex = try #require(dataSource.sections.firstIndex { $0.category == .products })

        // When
        let sections = dataSource.storeSections()

        // Then
        #expect(sections[productsIndex].header == .titleWithMenu(OrderDetailsDataSource.Title.products, .products))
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
    func test_storeSections_when_order_has_fees_and_gift_cards_then_ledger_has_the_visible_lines_and_ends_with_the_total() throws {
        // Given
        let order = MockOrders().orderWithFeesAndGiftCards()
        let dataSource = makeDataSource(order: order)

        // When
        let content = try #require(storeContent(for: .payment, in: dataSource))

        // Then
        guard case .ledger(let lines) = content else {
            Issue.record("Expected a ledger row")
            return
        }
        let viewModel = OrderPaymentDetailsViewModel(order: order)
        typealias Titles = LedgerTableViewCell.Titles
        // The mock order has a discount without a coupon, and no products or shipping cost.
        #expect(lines.map(\.title) == [nil, Titles.feesLabel, Titles.taxesLabel, viewModel.giftCardsText, Titles.totalLabel])
        #expect(lines.map(\.amount) == ["-$30.00", viewModel.feesValue, "$1.20", viewModel.giftCardsValue, "$31.20"])
        #expect(lines.map(\.isTotal) == [false, false, false, false, true])
    }

    @Test
    func test_storeSections_when_order_is_paid_then_paid_row_shows_the_amount_and_payment_summary() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())

        // When
        let content = try #require(storeContent(for: .customerPaid, in: dataSource))

        // Then
        guard case .paymentLine(let line) = content else {
            Issue.record("Expected a payment line row")
            return
        }
        #expect(line.title == OrderDetailsDataSource.Titles.paidByCustomer)
        #expect(line.amount == "$31.20")
        #expect(line.footnote?.contains("Credit Card (Stripe)") == true)
        #expect(!line.isLink)
    }

    @Test
    func test_storeSections_when_order_has_refunds_then_maps_each_refund_to_a_link_followed_by_the_net_payment() throws {
        // Given
        let condensedRefunds = [OrderRefundCondensed(refundID: 5, reason: nil, total: "-4.00"),
                                OrderRefundCondensed(refundID: 3, reason: nil, total: "-1.20")]
        let order = MockOrders().makeOrder(items: MockOrders().sampleOrderItems(), refunds: condensedRefunds)
        let refunds = condensedRefunds.map { Refund.fake().copy(refundID: $0.refundID, orderID: order.orderID, siteID: order.siteID) }
        storageManager.performAndSave({ storage in
            for refund in refunds {
                storage.insertNewObject(ofType: StorageRefund.self).update(with: refund)
            }
        }, completion: {}, on: .main)
        let dataSource = makeDataSource(order: order)

        // When
        let sections = dataSource.storeSections()

        // Then
        let rows = try #require(sections.first { dataSource.sections[$0.id].category == .payment }?.rows)
        let refundLines: [OrderDetailsDataSource.PaymentLine] = rows.compactMap { row in
            guard case .refund(let line) = row.content else {
                return nil
            }
            return line
        }
        // Refunds are listed from the oldest to the newest.
        #expect(refundLines.map(\.amount) == ["-$1.20", "-$4.00"])
        #expect(refundLines.allSatisfy { $0.title == OrderDetailsDataSource.Titles.refunded && $0.isLink })
        #expect(refundLines.allSatisfy { $0.footnote?.isEmpty == false })
        guard case .paymentLine(let netAmount) = storeContent(for: .netAmount, in: dataSource) else {
            Issue.record("Expected a net payment row")
            return
        }
        #expect(netAmount.title == OrderDetailsDataSource.Titles.netAmount)
        #expect(netAmount.amount == "$26.00")
        #expect(netAmount.footnote == nil)
    }

    @Test
    func test_storeSections_when_order_is_eligible_for_backend_receipt_then_payment_section_has_the_receipt_link() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems()) { $0.isEligibleForBackendReceipt = true }

        // When
        let content = try #require(storeContent(for: .seeReceipt, in: dataSource))

        // Then
        guard case .receiptLink(let line) = content else {
            Issue.record("Expected a receipt link row")
            return
        }
        #expect(line.title == OrderDetailsDataSource.Titles.seeReceipt)
        #expect(line.amount == nil)
        #expect(line.isLink)
    }

    @Test
    func test_storeSections_when_order_is_unpaid_then_payment_section_has_the_collect_payment_button() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().unpaidOrder())

        // When
        let content = try #require(storeContent(for: .collectCardPaymentButton, in: dataSource))

        // Then
        guard case .button(let button) = content, case .collectPayment = button.action else {
            Issue.record("Expected a button row with the collect payment action")
            return
        }
        #expect(button.title == OrderDetailsDataSource.Titles.collectPayment)
        #expect(button.style == .primary)
        #expect(button.accessibilityIdentifier == "order-details-collect-payment-button")
    }

    @Test
    func test_storeSections_when_paid_order_can_be_refunded_then_payment_section_has_the_issue_refund_button() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())

        // When
        let content = try #require(storeContent(for: .issueRefundButton, in: dataSource))

        // Then
        guard case .button(let button) = content, case .issueRefund = button.action else {
            Issue.record("Expected a button row with the issue refund action")
            return
        }
        #expect(button.title == IssueRefundTableViewCell.Localization.buttonTitle)
        #expect(button.style == .secondary)
        #expect(button.accessibilityIdentifier == "order-details-issue-refund-button")
    }

    @Test
    func test_storeSections_when_order_has_customer_note_then_customer_note_row_is_quoted_and_editable() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems().copy(customerNote: "Leave at the door"))

        // When
        let content = try #require(storeContent(for: .customerNote, in: dataSource))

        // Then
        guard case .editableText(let text) = content, case .editCustomerNote = text.action else {
            Issue.record("Expected an editable text row with the edit customer note action")
            return
        }
        #expect(text.title == OrderDetailsDataSource.Title.customerNote)
        #expect(text.lines == ["Leave at the door".quoted])
        #expect(text.isEditable)
        #expect(text.editAccessibilityLabel == OrderDetailsDataSource.Accessibility.updateCustomerNote)
    }

    @Test
    func test_storeSections_when_order_has_no_customer_note_then_customer_note_row_offers_adding_one() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())

        // When
        let content = try #require(storeContent(for: .customerNote, in: dataSource))

        // Then
        guard case .editableText(let text) = content else {
            Issue.record("Expected an editable text row")
            return
        }
        #expect(text.title == nil)
        #expect(text.lines.isEmpty)
        #expect(!text.isEditable)
        #expect(text.addTitle == OrderDetailsDataSource.Titles.addCustomerNote)
    }

    @Test
    func test_storeSections_when_order_has_shipping_address_then_shipping_row_shows_name_and_address_and_is_editable() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        insertShippableProducts(for: order)
        let dataSource = makeDataSource(order: order)

        // When
        let content = try #require(storeContent(for: .shippingAddress, in: dataSource))

        // Then
        guard case .editableText(let text) = content, case .editShippingAddress = text.action else {
            Issue.record("Expected an editable text row with the edit shipping address action")
            return
        }
        let address = try #require(order.shippingAddress)
        #expect(text.title == OrderDetailsDataSource.Title.shippingAddress)
        #expect(text.lines == [address.fullNameWithCompany, address.formattedPostalAddressWithPhone])
        #expect(text.isEditable)
        #expect(text.editAccessibilityLabel == OrderDetailsDataSource.Accessibility.updateShippingAddress)
    }

    @Test
    func test_storeSections_when_shipping_address_is_empty_then_shipping_row_offers_adding_one() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems().copy(shippingAddress: Address.empty)
        insertShippableProducts(for: order)
        let dataSource = makeDataSource(order: order)

        // When
        let content = try #require(storeContent(for: .shippingAddress, in: dataSource))

        // Then
        guard case .editableText(let text) = content else {
            Issue.record("Expected an editable text row")
            return
        }
        #expect(text.title == nil)
        #expect(text.lines.isEmpty)
        #expect(!text.isEditable)
        #expect(text.addTitle == OrderDetailsDataSource.Titles.addShippingAddress)
    }

    @Test
    func test_storeSections_when_sections_are_loaded_then_billing_row_opens_the_billing_information() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())

        // When
        let content = try #require(storeContent(for: .billingDetail, in: dataSource))

        // Then
        guard case .navigation(let navigation) = content else {
            Issue.record("Expected a navigation row")
            return
        }
        #expect(navigation.title == OrderDetailsDataSource.Footer.showBilling)
        #expect(navigation.showsDisclosureIndicator)
        #expect(navigation.accessibilityLabel == OrderDetailsDataSource.Accessibility.billingLabel)
        #expect(navigation.accessibilityHint == OrderDetailsDataSource.Accessibility.billingHint)
    }

    @Test
    func test_storeSections_when_order_can_get_a_shipping_label_then_shipment_row_offers_creating_one() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        insertShippableProducts(for: order)
        let dataSource = makeDataSource(order: order) { $0.isEligibleForShippingLabelCreation = true }

        // When
        let content = try #require(storeContent(for: .shipmentDetails, in: dataSource))

        // Then
        guard case .shipment(let shipment) = content else {
            Issue.record("Expected a shipment row")
            return
        }
        #expect(shipment.title == "Shipment 1/1")
        #expect(shipment.showsCreateLabelButton)
        #expect(shipment.activeLabel == nil)
    }

    @Test
    func test_storeSections_when_order_has_shipments_then_shipping_lines_come_before_them() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        insertShippableProducts(for: order)
        let dataSource = makeDataSource(order: order) { $0.isEligibleForShippingLabelCreation = true }

        // When
        let categories = dataSource.storeSections().map { dataSource.sections[$0.id].category }

        // Then
        let shippingLinesIndex = try #require(categories.firstIndex(of: .shippingLines))
        let shipmentsIndex = try #require(categories.firstIndex(of: .wooShipping))
        #expect(shippingLinesIndex < shipmentsIndex)
    }

    @Test
    func test_shipment_content_when_label_is_purchased_then_it_is_the_active_label_and_no_label_can_be_created() {
        // Given
        let shippingLabel = ShippingLabel.fake().copy(shippingLabelID: 134, refund: .some(nil))
        let shipment = WooShippingShipment.fake().copy(index: "1", shippingLabel: shippingLabel)

        // When
        let content = OrderDetailsShipmentContent(shipment: shipment, totalShipmentCount: 3, eligibleForCreatingShippingLabel: true)

        // Then
        #expect(content.title == "Shipment 2/3")
        #expect(content.activeLabel?.shippingLabelID == 134)
        #expect(!content.canCreateLabel)
        #expect(!content.showsCreateLabelButton)
    }

    @Test
    func test_shipment_content_when_label_refund_was_requested_then_a_new_label_can_be_created() {
        // Given
        let refund = ShippingLabelRefund(dateRequested: Date(), status: .pending)
        let shipment = WooShippingShipment.fake().copy(index: "0", shippingLabel: ShippingLabel.fake().copy(refund: refund))

        // When
        let content = OrderDetailsShipmentContent(shipment: shipment, totalShipmentCount: 1, eligibleForCreatingShippingLabel: true)

        // Then
        #expect(content.activeLabel == nil)
        #expect(content.canCreateLabel)
        #expect(content.showsCreateLabelButton)
    }

    @Test
    func test_storeSections_when_order_has_purchased_shipping_label_then_maps_each_package_row() throws {
        // Given
        let order = insertOrderWithShippingLabel { $0.copy(shippingLabelID: 134, trackingNumber: "1Z-TRACK") }
        let dataSource = makeDataSource(order: order)
        let section = try #require(dataSource.storeSections().first { dataSource.sections[$0.id].category == .shippingLabel })

        // Then
        #expect(section.rows.count == 5)
        guard case .navigation(let items) = section.rows[0].content,
              case .button(let printButton) = section.rows[1].content,
              case .reprintShippingLabel(let printedLabel) = printButton.action,
              case .footnoteLink(let printingInfoTitle, let printingInfoHint) = section.rows[2].content,
              case .iconText(let tracking) = section.rows[3].content,
              case .shippingLabelTracking(let trackedLabel) = tracking.menu,
              case .navigation(let details) = section.rows[4].content else {
            Issue.record("Expected the items, print, printing instructions, tracking number and details rows")
            return
        }
        #expect(items.accessibilityLabel == OrderDetailsDataSource.Accessibility.shippingLabelProductsLabel)
        #expect(printButton.title == OrderDetailsDataSource.Titles.reprintShippingLabel)
        #expect(printButton.style == .secondary)
        #expect(printedLabel.shippingLabelID == 134)
        #expect(!items.showsSeparator)
        #expect(printingInfoTitle == OrderDetailsDataSource.Title.shippingLabelPrintingInfoAction)
        #expect(printingInfoHint == OrderDetailsDataSource.Accessibility.shippingLabelPrintingInfoHint)
        #expect(tracking.title == OrderDetailsDataSource.Title.shippingLabelTrackingNumberTitle)
        #expect(tracking.text == "1Z-TRACK")
        #expect(trackedLabel.shippingLabelID == 134)
        #expect(details.title == OrderDetailsDataSource.Footer.showShippingLabelDetails)
        #expect(details.accessibilityHint == OrderDetailsDataSource.Accessibility.shippingLabelDetailHint)
    }

    @Test
    func test_storeSections_when_shipping_label_refund_was_requested_then_package_has_only_the_refund_row() throws {
        // Given
        let refund = ShippingLabelRefund(dateRequested: Date(), status: .pending)
        let order = insertOrderWithShippingLabel { $0.copy(serviceName: "USPS", refund: refund) }
        let dataSource = makeDataSource(order: order)
        let section = try #require(dataSource.storeSections().first { dataSource.sections[$0.id].category == .shippingLabel })

        // Then
        #expect(section.rows.count == 1)
        guard case .iconText(let refunded) = section.rows.first?.content else {
            Issue.record("Expected the refunded label row")
            return
        }
        #expect(refunded.title == "USPS label refund requested")
        #expect(refunded.text.isNotEmpty)
        #expect(refunded.menu == nil)
    }

    @Test
    func test_storeSections_when_order_has_shipment_tracking_then_tracking_row_shows_it_and_can_be_copied() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        let tracking = ShipmentTracking(siteID: order.siteID,
                                        orderID: order.orderID,
                                        trackingID: "b1",
                                        trackingNumber: "1Z-TRACK",
                                        trackingProvider: "UPS",
                                        trackingURL: nil,
                                        dateShipped: nil)
        storageManager.performAndSave({ storage in
            storage.insertNewObject(ofType: StorageShipmentTracking.self).update(with: tracking)
        }, completion: {}, on: .main)
        let dataSource = makeDataSource(order: order)

        // When
        let row = try #require(dataSource.storeSections().flatMap(\.rows).first { dataSource.rowAtIndexPath($0.indexPath) == .tracking })

        // Then
        guard case .tracking(let provider, let number, let shipmentDate) = row.content else {
            Issue.record("Expected a tracking row")
            return
        }
        #expect(provider == "UPS")
        #expect(number == "1Z-TRACK")
        #expect(shipmentDate == "Not shipped yet")
        #expect(row.canCopy)
    }

    @Test
    func test_storeSections_when_tracking_can_be_added_then_add_tracking_row_has_its_title_and_accessibility() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems()) { $0.trackingIsReachable = true }

        // When
        let content = try #require(storeContent(for: .trackingAdd, in: dataSource))

        // Then
        guard case .add(let add) = content else {
            Issue.record("Expected an add row")
            return
        }
        #expect(add.title == OrderDetailsDataSource.Titles.addTracking)
        #expect(add.accessibilityLabel == OrderDetailsDataSource.Accessibility.addTrackingLabel)
        #expect(add.accessibilityHint == OrderDetailsDataSource.Accessibility.addTrackingHint)
        #expect(add.accessibilityIdentifier == nil)
    }

    @Test
    func test_storeSections_when_sections_are_loaded_then_add_note_row_keeps_the_identifier_that_ui_tests_use() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())

        // When
        let content = try #require(storeContent(for: .addOrderNote, in: dataSource))

        // Then
        guard case .add(let add) = content else {
            Issue.record("Expected an add row")
            return
        }
        #expect(add.title == OrderDetailsDataSource.Titles.addNoteText)
        #expect(add.accessibilityIdentifier == "order-details-add-note-button")
    }

    @Test
    func test_storeSections_when_order_has_notes_then_notes_follow_a_date_row_and_say_who_can_read_them() throws {
        // Given
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems()) {
            $0.orderNotes = [OrderNote(noteID: 1, dateCreated: date, note: "Sent", isCustomerNote: true, author: "Ana"),
                             OrderNote(noteID: 2, dateCreated: date, note: "Paid", isCustomerNote: false, author: "system")]
        }
        let section = try #require(dataSource.storeSections().first { dataSource.sections[$0.id].category == .notes })

        // Then
        #expect(section.rows.count == 4)
        guard case .add = section.rows[0].content,
              case .noteHeader(let header) = section.rows[1].content,
              case .note(let customerHeading, _) = section.rows[2].content,
              case .note(let systemHeading, _) = section.rows[3].content else {
            Issue.record("Expected the add row, a date row and two notes")
            return
        }
        #expect(header == date.toStringInSiteTimeZone(dateStyle: .medium, timeStyle: .none))
        let time = date.toStringInSiteTimeZone(dateStyle: .none, timeStyle: .short)
        #expect(customerHeading.kind == .customer)
        #expect(customerHeading.text == "\(time) - Ana (To Customer)")
        #expect(customerHeading.accessibilityLabel == "\(time), Ana, note to customer")
        #expect(systemHeading.kind == .system)
        #expect(systemHeading.text == "\(time) - system (System)")
    }

    @Test
    func test_storeSections_when_order_has_shipping_address_then_only_that_row_can_be_copied() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        insertShippableProducts(for: order)
        let dataSource = makeDataSource(order: order)

        // When
        let copyableRows = dataSource.storeSections().flatMap(\.rows).filter(\.canCopy)

        // Then
        #expect(copyableRows.map { dataSource.rowAtIndexPath($0.indexPath) } == [.shippingAddress])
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

    /// The shipping address row only shows for an order with a product that is not virtual.
    func insertShippableProducts(for order: Order) {
        let products = order.items.map { Product.fake().copy(siteID: order.siteID, productID: $0.productID, virtual: false) }
        storageManager.performAndSave({ storage in
            for product in products {
                storage.insertNewObject(ofType: StorageProduct.self).update(with: product)
            }
        }, completion: {}, on: .main)
    }

    /// Stores an order with one legacy shipping label, which shows as a package section.
    func insertOrderWithShippingLabel(configure: (ShippingLabel) -> ShippingLabel = { $0 }) -> Order {
        let orderWithoutLabels = MockOrders().sampleOrderWithItems()
        let shippingLabel = configure(ShippingLabel.fake().copy(siteID: orderWithoutLabels.siteID, orderID: orderWithoutLabels.orderID, shipmentID: "0"))
        let order = orderWithoutLabels.copy(shippingLabels: [shippingLabel])
        storageManager.performAndSave({ storage in
            let storageOrder = storage.insertNewObject(ofType: StorageOrder.self)
            storageOrder.update(with: order)
            let storageShippingLabel = storage.insertNewObject(ofType: StorageShippingLabel.self)
            storageShippingLabel.update(with: shippingLabel)
            if let refund = shippingLabel.refund {
                let storageRefund = storage.insertNewObject(ofType: StorageShippingLabelRefund.self)
                storageRefund.update(with: refund)
                storageShippingLabel.refund = storageRefund
            }
            storageShippingLabel.order = storageOrder
        }, completion: {}, on: .main)
        return order
    }

    /// The content of the first Store Design System row that comes from the given table row.
    func storeContent(for row: OrderDetailsDataSource.Row, in dataSource: OrderDetailsDataSource) -> StoreOrderDetailsRowContent? {
        dataSource.storeSections()
            .flatMap(\.rows)
            .first { dataSource.rowAtIndexPath($0.indexPath) == row }?
            .content
    }
}
