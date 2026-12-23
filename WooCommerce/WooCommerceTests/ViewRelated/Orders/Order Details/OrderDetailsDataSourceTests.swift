import Foundation
import XCTest

import Yosemite
import WooFoundation

import protocol Storage.StorageManagerType
import protocol Storage.StorageType

import YosemiteTestHelpers
@testable import WooCommerce

/// Test cases for `OrderDetailsDataSourceTests`
///
@MainActor
final class OrderDetailsDataSourceTests: XCTestCase {

    private typealias Title = OrderDetailsDataSource.Title

    private var storageManager: MockStorageManager!

    private var storage: StorageType {
        storageManager.viewStorage
    }

    override func setUp() async throws {
        try await super.setUp()
        storageManager = MockStorageManager()
    }

    override func tearDown() async throws {
        storageManager = nil
        try await super.tearDown()
    }

    func test_payment_section_is_shown_right_after_the_products_custom_amounts_refunded_products_and_shipping_sections() throws {
        // Given
        let order = makeOrder()

        insert(refund: makeRefund(refundID: 1, orderID: order.orderID, siteID: order.siteID))
        insertFee(with: order)

        let dataSource = OrderDetailsDataSource(
            order: order,
            storageManager: storageManager,
            cardPresentPaymentsConfiguration: Mocks.configuration,
            receiptEligibilityUseCase: MockReceiptEligibilityUseCase()
        )

        dataSource.configureResultsControllers { }

        // When
        dataSource.reloadSections()

        // Then
        let actualTitles = dataSource.sections.compactMap(\.title)
        let expectedTitles = [
            Title.products,
            Title.customAmounts,
            Title.refundedProducts,
            Title.shippingLines,
            Title.payment,
            Title.information,
            Title.orderAttribution,
            Title.notes
        ]

        XCTAssertEqual(actualTitles, expectedTitles)
    }

    func test_refunds_data_in_unpaid_order_is_acessible_by_indexes() throws {
        // Given
        let refundItems = [
            OrderRefundCondensed(refundID: 1, reason: nil, total: "1"),
            OrderRefundCondensed(refundID: 2, reason: nil, total: "1"),
        ]
        let order = makeOrder().copy(datePaid: .some(nil), refunds: refundItems)

        insert(refund: makeRefund(refundID: 1, orderID: order.orderID, siteID: order.siteID))
        insert(refund: makeRefund(refundID: 2, orderID: order.orderID, siteID: order.siteID))

        let dataSource = OrderDetailsDataSource(
            order: order,
            storageManager: storageManager,
            cardPresentPaymentsConfiguration: Mocks.configuration,
            receiptEligibilityUseCase: MockReceiptEligibilityUseCase()
        )

        dataSource.configureResultsControllers { }

        // Temp tableview to test refunds rows configuration
        let tableView = UITableView()
        tableView.registerNib(for: TwoColumnHeadlineFootnoteTableViewCell.self)

        // When
        dataSource.reloadSections()

        // Get IndexPaths for all `refund` rows
        var refundsRowsIndexes: [IndexPath] = []
        for (sectionIndex, section) in dataSource.sections.enumerated() {
            for (rowIndex, row) in section.rows.enumerated() where row == .refund {
                refundsRowsIndexes.append(IndexPath(row: rowIndex, section: sectionIndex))
            }
        }

        // Then
        // Each `refund` row should be initialized without any issues
        for refundIndexPath in refundsRowsIndexes {
            let _ = dataSource.tableView(tableView, cellForRowAt: refundIndexPath)
        }
        // Each `refund` row should have `Refund` object accessible for its IndexPath
        let expectedRefunds: [Refund] = try refundsRowsIndexes.map { try XCTUnwrap(dataSource.refund(at: $0)) }
        XCTAssertEqual(expectedRefunds.count, refundsRowsIndexes.count)
    }

    func test_reloadSections_when_there_is_no_paid_date_then_customer_paid_row_is_visible() throws {
        // Given
        let order = Order.fake()
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let paymentSection = try section(withTitle: Title.payment, from: dataSource)
        let customerPaidRow = row(row: .customerPaid, in: paymentSection)
        XCTAssertNotNil(customerPaidRow)
    }

    func test_reloadSections_when_there_is_a_paid_date_then_customer_paid_row_is_visible() throws {
        // Given
        let order = Order.fake().copy(datePaid: Date())
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let paymentSection = try section(withTitle: Title.payment, from: dataSource)
        let customerPaidRow = row(row: .customerPaid, in: paymentSection)
        XCTAssertNotNil(customerPaidRow)
    }

    func test_refund_button_is_visible() throws {
        // Given
        let order = makeOrder()
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let paymentSection = try section(withTitle: Title.payment, from: dataSource)
        let issueRefundRow = row(row: .issueRefundButton, in: paymentSection)
        XCTAssertNotNil(issueRefundRow)
    }

    func test_refund_button_is_not_visible_when_there_is_no_date_paid() throws {
        // Given
        let order = makeOrder().copy(datePaid: .some(nil))
        let orderRefundsOptionsDeterminer = MockOrderRefundsOptionsDeterminer(isAnythingToRefund: true)
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                refundableOrderItemsDeterminer: orderRefundsOptionsDeterminer,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let paymentSection = try section(withTitle: Title.payment, from: dataSource)
        let issueRefundRow = row(row: .issueRefundButton, in: paymentSection)
        XCTAssertNil(issueRefundRow)
    }

    func test_refund_button_is_not_visible_when_the_order_status_is_refunded() throws {
        // Given
        let order = MockOrders().makeOrder(status: .refunded, items: [makeOrderItem()])
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let paymentSection = try section(withTitle: Title.payment, from: dataSource)
        let issueRefundRow = row(row: .issueRefundButton, in: paymentSection)
        XCTAssertNil(issueRefundRow)
    }

    func test_refund_button_is_not_visible_when_the_status_is_other_than_refunded_but_the_order_is_not_refundable() throws {
        // Given
        let order = Order.fake().copy(status: .processing, items: [makeOrderItem()], refunds: [OrderRefundCondensed.fake()])
        let orderRefundsOptionsDeterminer = MockOrderRefundsOptionsDeterminer(isAnythingToRefund: false)
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                refundableOrderItemsDeterminer: orderRefundsOptionsDeterminer,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let paymentSection = try section(withTitle: Title.payment, from: dataSource)
        let issueRefundRow = row(row: .issueRefundButton, in: paymentSection)
        XCTAssertNil(issueRefundRow)
    }

    func test_markOrderComplete_button_is_visible_and_primary_style_if_order_is_processing() throws {
        // Given
        let order = makeOrder().copy(status: .processing)
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.isEligibleForShippingLabelCreation = false

        // When
        dataSource.reloadSections()

        // Then
        let productsSection = try section(withTitle: Title.products, from: dataSource)
        XCTAssertNotNil(row(row: .markCompleteButton(style: .primary, showsBottomSpacing: true), in: productsSection))
    }

    func test_markOrderComplete_button_is_hidden_if_order_is_not_processing() throws {
        // Given
        let order = makeOrder().copy(status: .onHold)
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let productsSection = try section(withTitle: Title.products, from: dataSource)
        XCTAssertNil(row(row: .markCompleteButton(style: .primary, showsBottomSpacing: true), in: productsSection))
        XCTAssertNil(row(row: .markCompleteButton(style: .secondary, showsBottomSpacing: false), in: productsSection))
    }

    func test_reloadSections_when_isEligibleForPayment_is_false_then_collect_payment_button_is_not_visible() throws {
        //Given
        let order = makeOrder().copy(datePaid: .some(Date())) // Paid orders are not eligible for payment
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let paymentSection = try section(withTitle: Title.payment, from: dataSource)
        XCTAssertNil(row(row: .collectCardPaymentButton, in: paymentSection))
    }

    func test_reloadSections_when_isEligibleForPayment_is_true_then_collect_payment_button_is_visible() throws {
        //Given
        let order = makeOrder().copy(datePaid: .some(nil)) // Unpaid orders are eligible for payment
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let paymentSection = try section(withTitle: Title.payment, from: dataSource)
        XCTAssertNotNil(row(row: .collectCardPaymentButton, in: paymentSection))
    }

    func test_reloadSections_when_refreshing_paid_order_then_hides_collect_payment_until_refresh_finishes() async throws {
        // Given
        let order = makeOrder().copy(datePaid: .some(nil))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        let refresh = dataSource.hideCollectPayment {}
        dataSource.reloadSections()
        let duringRefresh = try section(withTitle: Title.payment, from: dataSource)
        await refresh.value
        dataSource.reloadSections()

        // Then
        XCTAssertNil(row(row: .collectCardPaymentButton, in: duringRefresh))
        let afterRefresh = try section(withTitle: Title.payment, from: dataSource)
        XCTAssertNotNil(row(row: .collectCardPaymentButton, in: afterRefresh))
    }

    func test_more_button_is_visible_in_product_section_for_eligible_order_without_refunded_labels() throws {
        // Given
        var order = makeOrder()
        let shippingLabel = ShippingLabel.fake().copy(siteID: order.siteID, orderID: order.orderID)
        order = order.copy(shippingLabels: [shippingLabel])
        insert(shippingLabel: shippingLabel, order: order)

        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.isEligibleForShippingLabelCreation = true
        dataSource.configureResultsControllers { }

        // When
        dataSource.reloadSections()

        // Then
        let productSection = try section(withTitle: Title.products, from: dataSource)
        guard case .actionablePrimary = productSection.headerStyle else {
            XCTFail("Product section should show more button on the header for eligible order without refunded labels")
            return
        }
    }

    func test_more_button_is_visible_in_product_section_for_eligible_order_with_refunded_labels() throws {
        // Given
        var order = makeOrder()
        let refundedShippingLabel = ShippingLabel.fake().copy(siteID: order.siteID, orderID: order.orderID, refund: ShippingLabelRefund.fake())
        order = order.copy(shippingLabels: [refundedShippingLabel])
        insert(shippingLabel: refundedShippingLabel, order: order)

        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.isEligibleForShippingLabelCreation = true
        dataSource.configureResultsControllers { }

        // When
        dataSource.reloadSections()

        // Then
        let productSection = try section(withTitle: Title.products, from: dataSource)
        guard case .actionablePrimary = productSection.headerStyle else {
            XCTFail("Product section should show more button on the header for eligible order with refunded labels")
            return
        }
    }

    func test_more_button_is_not_visible_in_product_section_for_eligible_order_without_shipping_labels() throws {
        // Given
        let order = makeOrder()

        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.isEligibleForShippingLabelCreation = true
        dataSource.configureResultsControllers { }

        // When
        dataSource.reloadSections()

        // Then
        let productSection = try section(withTitle: Title.products, from: dataSource)
        guard case .twoColumn = productSection.headerStyle else {
            XCTFail("Product section should not show button on the header for eligible order without shipping labels")
            return
        }
    }

    func test_more_button_is_not_visible_in_product_section_for_ineligible_order() throws {
        // Given
        let order = makeOrder()

        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.isEligibleForShippingLabelCreation = false
        dataSource.configureResultsControllers { }

        // When
        dataSource.reloadSections()

        // Then
        let productSection = try section(withTitle: Title.products, from: dataSource)
        guard case .twoColumn = productSection.headerStyle else {
            XCTFail("Product section should not show button on the header for ineligible order")
            return
        }
    }

    func test_more_button_is_not_visible_in_product_section_for_cash_on_delivery_order() throws {
        // Given
        let order = makeOrder().copy(status: .processing, datePaid: .some(nil), total: "100", paymentMethodID: "cod")
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.isEligibleForShippingLabelCreation = true

        // When
        dataSource.configureResultsControllers { }
        dataSource.reloadSections()

        // Then
        let productSection = try section(withTitle: Title.products, from: dataSource)
        guard case .twoColumn = productSection.headerStyle else {
            XCTFail("Product section should not show button on the header for cash on delivery order")
            return
        }
    }

    func test_custom_fields_button_is_visible() throws {
        // Given
        let order = MockOrders().makeOrder(customFields: [
            MetaData(metadataID: 123, key: "Key", value: "Value")
        ])
        let dataSource = OrderDetailsDataSource(
            order: order, storageManager: storageManager,
            cardPresentPaymentsConfiguration: Mocks.configuration,
            receiptEligibilityUseCase: MockReceiptEligibilityUseCase()
        )

        // When
        dataSource.reloadSections()

        // Then
        let customFieldSection = section(withCategory: .customFields, from: dataSource)
        XCTAssertNotNil(customFieldSection)
    }

    func test_custom_fields_button_is_visible_when_order_contains_no_custom_fields_to_display() throws {
        // Given
        let order = MockOrders().makeOrder(customFields: [])
        let dataSource = OrderDetailsDataSource(
            order: order, storageManager: storageManager,
            cardPresentPaymentsConfiguration: Mocks.configuration,
            receiptEligibilityUseCase: MockReceiptEligibilityUseCase()
        )

        // When
        dataSource.reloadSections()

        // Then
        let customFieldSection = section(withCategory: .customFields, from: dataSource)
        XCTAssertNotNil(customFieldSection)
    }

    // MARK: - Additional checkout fields

    func test_reloadSections_when_order_has_contact_and_order_fields_then_additional_checkout_section_follows_custom_fields() throws {
        // Given
        let orderField = OrderAdditionalCheckoutField.fake().copy(group: .order, label: "Delivery notes", value: "Leave at door")
        let contactField = OrderAdditionalCheckoutField.fake().copy(group: .contact, label: "Gift wrap", value: "Yes")
        let order = MockOrders().makeOrder().copy(additionalCheckoutFields: [orderField, contactField])
        let dataSource = OrderDetailsDataSource(
            order: order, storageManager: storageManager,
            cardPresentPaymentsConfiguration: Mocks.configuration,
            receiptEligibilityUseCase: MockReceiptEligibilityUseCase()
        )

        // When
        dataSource.reloadSections()

        // Then
        let sectionIndex = try XCTUnwrap(dataSource.sections.firstIndex { $0.category == .additionalCheckoutFields })
        let section = dataSource.sections[sectionIndex]
        XCTAssertEqual(dataSource.sections[sectionIndex - 1].category, .customFields)
        XCTAssertEqual(section.title, Title.additionalCheckoutFields)
        XCTAssertEqual(section.rows, [.additionalCheckoutField, .additionalCheckoutField])
        XCTAssertEqual(dataSource.additionalCheckoutField(at: IndexPath(row: 0, section: sectionIndex)), contactField)
        XCTAssertEqual(dataSource.additionalCheckoutField(at: IndexPath(row: 1, section: sectionIndex)), orderField)
    }

    func test_reloadSections_when_order_has_no_contact_or_order_fields_then_additional_checkout_section_is_hidden() throws {
        // Given
        let cases: [(label: String, fields: [OrderAdditionalCheckoutField])] = [
            ("only billing and shipping fields", [
                OrderAdditionalCheckoutField.fake().copy(group: .billing, label: "Floor", value: "First"),
                OrderAdditionalCheckoutField.fake().copy(group: .shipping, label: "Floor", value: "Ground")
            ]),
            ("no additional checkout fields", [])
        ]

        for testCase in cases {
            let dataSource = OrderDetailsDataSource(
                order: MockOrders().makeOrder().copy(additionalCheckoutFields: testCase.fields), storageManager: storageManager,
                cardPresentPaymentsConfiguration: Mocks.configuration,
                receiptEligibilityUseCase: MockReceiptEligibilityUseCase()
            )

            // When
            dataSource.reloadSections()

            // Then
            XCTAssertNil(section(withCategory: .additionalCheckoutFields, from: dataSource), testCase.label)
        }
    }

    func test_subscriptions_section_is_visible_when_order_has_associated_subscriptions() throws {
        // Given
        let order = MockOrders().makeOrder()
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase()
        )

        // When
        dataSource.orderSubscriptions = [Subscription.fake()]
        dataSource.reloadSections()

        // Then
        let subscriptionSection = section(withCategory: .subscriptions, from: dataSource)
        XCTAssertNotNil(subscriptionSection)
    }

    func test_subscriptions_section_is_hidden_when_order_has_no_associated_subscriptions() throws {
        // Given
        let order = MockOrders().makeOrder()
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase()
        )

        // When
        dataSource.orderSubscriptions = []

        // Then
        let subscriptionSection = section(withCategory: .subscriptions, from: dataSource)
        XCTAssertNil(subscriptionSection)
    }

    func test_reloadSections_when_order_has_custom_amounts_then_custom_amounts_section_is_visible() throws {
        // Given
        let order = MockOrders().makeOrder(fees: [OrderFeeLine.fake()])
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        insertFee(with: order)
        dataSource.configureResultsControllers { }
        dataSource.reloadSections()

        // Then
        let customAmountsSection = section(withCategory: .customAmounts, from: dataSource)
        XCTAssertNotNil(customAmountsSection)
    }

    func test_reloadSections_when_order_has_not_custom_amounts_then_custom_amounts_section_is_hidden() throws {
        // Given
        let order = MockOrders().makeOrder(fees: [])
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let customAmountsSection = section(withCategory: .customAmounts, from: dataSource)
        XCTAssertNil(customAmountsSection)
    }

    func test_giftCards_section_is_visible_when_order_has_gift_cards() throws {
        // Given
        let order = Order.fake().copy(appliedGiftCards: [.init(giftCardID: 2, code: "SU9F-MGB5-KS5V-EZFT", amount: 20)])
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let giftCardsSection = section(withCategory: .giftCards, from: dataSource)
        XCTAssertNotNil(giftCardsSection)
    }

    func test_giftCards_section_is_hidden_when_order_has_no_gift_cards() throws {
        // Given
        let order = Order.fake()
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let giftCardsSection = section(withCategory: .giftCards, from: dataSource)
        XCTAssertNil(giftCardsSection)
    }

    // MARK: Order Attribution

    func test_order_attribution_section_is_shown_with_origin_row_even_if_order_has_no_attribution_info() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .some(nil))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let originRow = row(row: .attributionOrigin, in: attributionSection)
        XCTAssertNotNil(originRow)
    }

    func test_order_attribution_section_hides_source_type_row_when_sourceType_is_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(sourceType: .some(nil)))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionSourceType, in: attributionSection)
        XCTAssertNil(row)
    }

    func test_order_attribution_section_shows_source_type_row_when_sourceType_is_not_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(sourceType: "Source type"))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionSourceType, in: attributionSection)
        XCTAssertNotNil(row)
    }

    func test_order_attribution_section_hides_campaign_row_when_campaign_is_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(campaign: .some(nil)))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionCampaign, in: attributionSection)
        XCTAssertNil(row)
    }

    func test_order_attribution_section_shows_campaign_row_when_campaign_is_not_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(campaign: "Campaign"))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionCampaign, in: attributionSection)
        XCTAssertNotNil(row)
    }

    func test_order_attribution_section_hides_source_row_when_source_is_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(source: .some(nil)))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionSource, in: attributionSection)
        XCTAssertNil(row)
    }

    func test_order_attribution_section_shows_source_row_when_source_is_not_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(source: "Source"))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionSource, in: attributionSection)
        XCTAssertNotNil(row)
    }

    func test_order_attribution_section_hides_medium_row_when_medium_is_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(medium: .some(nil)))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionMedium, in: attributionSection)
        XCTAssertNil(row)
    }

    func test_order_attribution_section_shows_medium_row_when_medium_is_not_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(medium: "Medium"))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionMedium, in: attributionSection)
        XCTAssertNotNil(row)
    }

    func test_order_attribution_section_hides_deviceType_row_when_deviceType_is_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(deviceType: .some(nil)))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionDeviceType, in: attributionSection)
        XCTAssertNil(row)
    }

    func test_order_attribution_section_shows_deviceType_row_when_deviceType_is_not_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(deviceType: "Device type"))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionDeviceType, in: attributionSection)
        XCTAssertNotNil(row)
    }

    func test_order_attribution_section_hides_sessionPageViews_row_when_sessionPageViews_is_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(sessionPageViews: .some(nil)))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionSessionPageViews, in: attributionSection)
        XCTAssertNil(row)
    }

    func test_order_attribution_section_shows_sessionPageViews_row_when_sessionPageViews_is_not_nil() throws {
        // Given
        let order = Order.fake().copy(attributionInfo: .fake().copy(sessionPageViews: "3"))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let attributionSection = try section(withTitle: Title.orderAttribution, from: dataSource)
        let row = row(row: .attributionSessionPageViews, in: attributionSection)
        XCTAssertNotNil(row)
    }

    func test_shipping_section_hidden_when_order_has_no_shipping_lines() throws {
        // Given
        let order = Order.fake()
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let shippingSection = section(withCategory: .shippingLines, from: dataSource)
        XCTAssertNil(shippingSection)
    }

    func test_shipping_section_shows_shipping_line_row_when_order_has_shipping_line() throws {
        // Given
        let order = Order.fake().copy(shippingLines: [.fake()])
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        dataSource.reloadSections()

        // Then
        let shippingSection = try section(withTitle: Title.shippingLines, from: dataSource)
        let row = row(row: .shippingLine, in: shippingSection)
        XCTAssertNotNil(row)
    }

    func test_purchased_shipping_labels_sections_are_ordered_and_have_correct_titles() throws {
        // Given
        var order = makeOrder()
        let shippingLabel1 = ShippingLabel.fake().copy(siteID: order.siteID, orderID: order.orderID, shipmentID: "1")
        let shippingLabel2 = ShippingLabel.fake().copy(siteID: order.siteID, orderID: order.orderID, shipmentID: "0")
        order = order.copy(shippingLabels: [shippingLabel1, shippingLabel2])
        insert(shippingLabel: shippingLabel1, order: order)
        insert(shippingLabel: shippingLabel2, order: order)

        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.configureResultsControllers { }

        // When
        dataSource.reloadSections()

        // Then
        // Get IndexPaths for all shipping label rows
        var shippingLabelSectionsIndices: [IndexPath] = []
        for (sectionIndex, section) in dataSource.sections.enumerated() {
            for (rowIndex, row) in section.rows.enumerated() where row == .shippingLabelDetail {
                shippingLabelSectionsIndices.append(IndexPath(row: rowIndex, section: sectionIndex))
            }
        }

        XCTAssertEqual(shippingLabelSectionsIndices.count, 2)

        let firstLabelSection = dataSource.sections[shippingLabelSectionsIndices[0].section]
        XCTAssertEqual(firstLabelSection.title, "Package 1")
        let firstLabel = dataSource.shippingLabel(at: shippingLabelSectionsIndices[0])
        XCTAssertEqual(firstLabel, shippingLabel2)

        let secondLabelSection = dataSource.sections[shippingLabelSectionsIndices[1].section]
        XCTAssertEqual(secondLabelSection.title, "Package 2")
        let secondLabel = dataSource.shippingLabel(at: shippingLabelSectionsIndices[1])
        XCTAssertEqual(secondLabel, shippingLabel1)

        let shipmentsSection = dataSource.sections.first { $0.category == .wooShipping }
        XCTAssertNil(shipmentsSection)
    }

    func test_purchased_shipping_labels_are_unified_in_a_single_section_if_shipments_are_available() throws {
        // Given
        var order = makeOrder()
        let shippingLabel1 = ShippingLabel.fake().copy(siteID: order.siteID, orderID: order.orderID, shipmentID: "1")
        let shippingLabel2 = ShippingLabel.fake().copy(siteID: order.siteID, orderID: order.orderID, shipmentID: "0")
        order = order.copy(shippingLabels: [shippingLabel1, shippingLabel2])
        let shipment1 = WooShippingShipment.fake().copy(siteID: order.siteID, orderID: order.orderID, index: "1")
        let shipment2 = WooShippingShipment.fake().copy(siteID: order.siteID, orderID: order.orderID, index: "0")
        insert(shipment: shipment1, shippingLabel: shippingLabel1, order: order)
        insert(shipment: shipment2, shippingLabel: shippingLabel2, order: order)

        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.configureResultsControllers { }

        // When
        dataSource.reloadSections()

        // Then
        // Get IndexPaths for all shipping label rows
        var shippingLabelSectionsIndices: [IndexPath] = []
        for (sectionIndex, section) in dataSource.sections.enumerated() {
            for (rowIndex, row) in section.rows.enumerated() where row == .shippingLabelDetail {
                shippingLabelSectionsIndices.append(IndexPath(row: rowIndex, section: sectionIndex))
            }
        }
        XCTAssertEqual(shippingLabelSectionsIndices.count, 0)

        let shipmentsSection = dataSource.sections.first { $0.category == .wooShipping }
        XCTAssertEqual(shipmentsSection?.rows.count, 2)
    }

    func test_shipping_labels_section_is_available_when_no_shipments_are_available_and_eligible_for_label_creation() throws {
        // Given
        let order = makeOrder()
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.isEligibleForShippingLabelCreation = true
        dataSource.configureResultsControllers { }

        // When
        dataSource.reloadSections()

        // Then
        let shipmentsSection = dataSource.sections.first { $0.category == .wooShipping }
        XCTAssertEqual(shipmentsSection?.rows.count, 1)
    }

    func test_shipping_labels_section_is_unavailable_when_no_shipments_are_available_and_ineligible_for_label_creation() throws {
        // Given
        let order = makeOrder()
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.isEligibleForShippingLabelCreation = false
        dataSource.configureResultsControllers { }

        // When
        dataSource.reloadSections()

        // Then
        let shipmentsSection = dataSource.sections.first { $0.category == .wooShipping }
        XCTAssertNil(shipmentsSection)
    }

    func test_isEligibleForBackendReceipt_when_initialized_then_defaults_to_false() {
        // Given
        let order = Order.fake()
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // Then
        XCTAssertFalse(dataSource.isEligibleForBackendReceipt)
    }

    func test_payment_section_when_eligible_for_backend_receipt_then_renders_see_receipt_row() throws {
         // Given
         let order = Order.fake()
         let dataSource = OrderDetailsDataSource(order: order,
                                                 storageManager: storageManager,
                                                 cardPresentPaymentsConfiguration: Mocks.configuration,
                                                 receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
         dataSource.isEligibleForBackendReceipt = true

         // When
         dataSource.reloadSections()

         // Then
         let paymentSection = try section(withTitle: Title.payment, from: dataSource)
         let seeReceiptRow = row(row: .seeReceipt, in: paymentSection)
         XCTAssertNotNil(seeReceiptRow)
     }

    func test_payment_section_when_backend_receipt_is_not_eligible_then_does_not_render_see_receipt_row() throws {
        // Given
        let order = Order.fake()
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.isEligibleForBackendReceipt = false

        // When
        dataSource.reloadSections()

        // Then
        let paymentSection = try section(withTitle: Title.payment, from: dataSource)
        let seeReceiptRow = row(row: .seeReceipt, in: paymentSection)
        XCTAssertNil(seeReceiptRow)
    }

    // MARK: - Attribution rows

    func test_attribution_cells_when_order_has_attribution_then_each_shows_its_title_and_value() throws {
        // Given
        let attributionInfo = OrderAttributionInfo.fake().copy(sourceType: "utm",
                                                               campaign: "spring_sale",
                                                               source: "newsletter",
                                                               medium: "email",
                                                               deviceType: "Mobile",
                                                               sessionPageViews: "5")
        let (dataSource, tableView, sectionIndex) = try makeDataSourceWithAttributionSection(attributionInfo: attributionInfo)

        // When
        let titlesAndValues = try dataSource.sections[sectionIndex].rows.indices.map { rowIndex in
            let cell = dataSource.tableView(tableView, cellForRowAt: IndexPath(row: rowIndex, section: sectionIndex))
            return labelTexts(in: try XCTUnwrap(cell as? TitleAndValueTableViewCell))
        }

        // Then
        typealias Strings = OrderDetailsDataSource.Localization.AttributionInfo
        XCTAssertEqual(titlesAndValues, [[Strings.origin, attributionInfo.origin],
                                         [Strings.sourceType, "utm"],
                                         [Strings.campaign, "spring_sale"],
                                         [Strings.source, "newsletter"],
                                         [Strings.medium, "email"],
                                         [Strings.deviceType, "Mobile"],
                                         [Strings.sessionPageViews, "5"]])
    }

    func test_attribution_cells_when_order_has_no_attribution_then_origin_is_unknown() throws {
        // Given
        let (dataSource, tableView, sectionIndex) = try makeDataSourceWithAttributionSection(attributionInfo: nil)

        // When
        let cell = dataSource.tableView(tableView, cellForRowAt: IndexPath(row: 0, section: sectionIndex))

        // Then
        typealias Strings = OrderDetailsDataSource.Localization.AttributionInfo
        XCTAssertEqual(dataSource.sections[sectionIndex].rows, [.attributionOrigin])
        XCTAssertEqual(labelTexts(in: try XCTUnwrap(cell as? TitleAndValueTableViewCell)), [Strings.origin, Strings.unknown])
    }

    // MARK: - Payment rows

    func test_payment_cells_when_order_has_a_refund_then_each_shows_its_title_amount_and_footnote() throws {
        // Given
        let condensedRefund = OrderRefundCondensed(refundID: 3, reason: nil, total: "-1.20")
        let order = MockOrders().makeOrder(items: MockOrders().sampleOrderItems(), refunds: [condensedRefund])
        let refund = Refund.fake().copy(refundID: 3, orderID: order.orderID, siteID: order.siteID)
        storageManager.performAndSave({ storage in
            storage.insertNewObject(ofType: StorageRefund.self).update(with: refund)
        }, completion: {}, on: .main)
        let (dataSource, tableView) = makeDataSourceWithTable(order: order, cellType: TwoColumnHeadlineFootnoteTableViewCell.self) { dataSource in
            dataSource.isEligibleForBackendReceipt = true
        }

        // When
        let texts = try [OrderDetailsDataSource.Row.customerPaid, .refund, .netAmount, .seeReceipt].map { row in
            let cell = dataSource.tableView(tableView, cellForRowAt: try XCTUnwrap(indexPath(of: row, in: dataSource)))
            return visibleLabelTexts(in: cell)
        }

        // Then
        let refundSummary = try XCTUnwrap(OrderPaymentDetailsViewModel(order: order, refund: refund).refundSummary)
        let paymentSummary = try XCTUnwrap(OrderPaymentDetailsViewModel(order: order).paymentSummary)
        XCTAssertEqual(texts, [[OrderDetailsDataSource.Titles.paidByCustomer, "$31.20", paymentSummary],
                               [OrderDetailsDataSource.Titles.refunded, "-$1.20", refundSummary],
                               [OrderDetailsDataSource.Titles.netAmount, "$30.00"],
                               [OrderDetailsDataSource.Titles.seeReceipt]])
    }

    func test_payment_cells_when_configured_then_refund_is_an_accessible_button_and_receipt_has_its_identifier() throws {
        // Given
        let condensedRefund = OrderRefundCondensed(refundID: 3, reason: nil, total: "-1.20")
        let order = MockOrders().makeOrder(items: MockOrders().sampleOrderItems(), refunds: [condensedRefund])
        let (dataSource, tableView) = makeDataSourceWithTable(order: order, cellType: TwoColumnHeadlineFootnoteTableViewCell.self) { dataSource in
            dataSource.isEligibleForBackendReceipt = true
        }

        // When
        let refundCell = dataSource.tableView(tableView, cellForRowAt: try XCTUnwrap(indexPath(of: .refund, in: dataSource)))
        let receiptCell = dataSource.tableView(tableView, cellForRowAt: try XCTUnwrap(indexPath(of: .seeReceipt, in: dataSource)))

        // Then
        XCTAssertEqual(refundCell.accessibilityTraits, .button)
        XCTAssertEqual(refundCell.accessibilityLabel, OrderDetailsDataSource.Accessibility.refundDetailsLabel)
        XCTAssertEqual(refundCell.accessibilityHint, OrderDetailsDataSource.Accessibility.refundDetailsHint)
        XCTAssertEqual(receiptCell.accessibilityIdentifier, "order-details-see-receipt-button")
    }

    // MARK: - Customer note and billing rows

    func test_customer_note_cell_when_order_has_a_note_then_shows_the_quoted_note_with_edit() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems().copy(customerNote: "Leave at the door")
        let (dataSource, tableView) = makeDataSourceWithTable(order: order, cellType: CustomerNoteTableViewCell.self)

        // When
        let indexPath = try XCTUnwrap(indexPath(of: .customerNote, in: dataSource))
        let cell = try XCTUnwrap(dataSource.tableView(tableView, cellForRowAt: indexPath) as? CustomerNoteTableViewCell)

        // Then
        XCTAssertEqual(cell.headline, Title.customerNote)
        XCTAssertEqual(cell.body, "Leave at the door".quoted)
        XCTAssertNotNil(cell.onEditTapped)
        XCTAssertNil(cell.onAddTapped)
    }

    func test_customer_note_cell_when_order_has_no_note_then_shows_the_add_button() throws {
        // Given
        let (dataSource, tableView) = makeDataSourceWithTable(order: MockOrders().sampleOrderWithItems(), cellType: CustomerNoteTableViewCell.self)

        // When
        let indexPath = try XCTUnwrap(indexPath(of: .customerNote, in: dataSource))
        let cell = try XCTUnwrap(dataSource.tableView(tableView, cellForRowAt: indexPath) as? CustomerNoteTableViewCell)

        // Then
        XCTAssertNil(cell.headline)
        XCTAssertTrue(cell.body?.isEmpty ?? true)
        XCTAssertNil(cell.onEditTapped)
        XCTAssertNotNil(cell.onAddTapped)
    }

    func test_billing_cell_when_configured_then_has_the_billing_title_and_accessibility() throws {
        // Given
        let (dataSource, tableView) = makeDataSourceWithTable(order: MockOrders().sampleOrderWithItems(), cellType: WooBasicTableViewCell.self)

        // When
        let cell = dataSource.tableView(tableView, cellForRowAt: try XCTUnwrap(indexPath(of: .billingDetail, in: dataSource)))

        // Then
        XCTAssertEqual(visibleLabelTexts(in: cell), [OrderDetailsDataSource.Footer.showBilling])
        XCTAssertEqual(cell.accessibilityLabel, OrderDetailsDataSource.Accessibility.billingLabel)
        XCTAssertEqual(cell.accessibilityHint, OrderDetailsDataSource.Accessibility.billingHint)
    }

    func test_add_cells_when_configured_then_each_has_its_title_and_accessibility() throws {
        // Given
        let (dataSource, tableView) = makeDataSourceWithTable(order: MockOrders().sampleOrderWithItems(),
                                                              cellType: LargeHeightLeftImageTableViewCell.self) {
            $0.trackingIsReachable = true
        }

        // When
        let addNoteCell = dataSource.tableView(tableView, cellForRowAt: try XCTUnwrap(indexPath(of: .addOrderNote, in: dataSource)))
        let addTrackingCell = dataSource.tableView(tableView, cellForRowAt: try XCTUnwrap(indexPath(of: .trackingAdd, in: dataSource)))

        // Then
        XCTAssertEqual(addNoteCell.textLabel?.text, OrderDetailsDataSource.Titles.addNoteText)
        XCTAssertEqual(addNoteCell.accessibilityLabel, OrderDetailsDataSource.Accessibility.addNoteLabel)
        XCTAssertEqual(addNoteCell.accessibilityHint, OrderDetailsDataSource.Accessibility.addNoteHint)
        XCTAssertEqual(addNoteCell.accessibilityIdentifier, "order-details-add-note-button")
        XCTAssertEqual(addTrackingCell.textLabel?.text, OrderDetailsDataSource.Titles.addTracking)
        XCTAssertEqual(addTrackingCell.accessibilityLabel, OrderDetailsDataSource.Accessibility.addTrackingLabel)
        XCTAssertEqual(addTrackingCell.accessibilityHint, OrderDetailsDataSource.Accessibility.addTrackingHint)
        XCTAssertNil(addTrackingCell.accessibilityIdentifier)
    }

    func test_tracking_cell_when_tracking_has_no_shipping_date_then_shows_provider_number_and_not_shipped_yet() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        let tracking = ShipmentTracking(siteID: order.siteID,
                                        orderID: order.orderID,
                                        trackingID: "b1",
                                        trackingNumber: "1Z-TRACK",
                                        trackingProvider: "UPS",
                                        trackingURL: nil,
                                        dateShipped: nil)
        storage.insertNewObject(ofType: StorageShipmentTracking.self).update(with: tracking)
        let (dataSource, tableView) = makeDataSourceWithTable(order: order, cellType: OrderTrackingTableViewCell.self)

        // When
        let indexPath = try XCTUnwrap(indexPath(of: .tracking, in: dataSource))
        let cell = try XCTUnwrap(dataSource.tableView(tableView, cellForRowAt: indexPath) as? OrderTrackingTableViewCell)

        // Then
        XCTAssertEqual(cell.topText, "UPS")
        XCTAssertEqual(cell.middleText, "1Z-TRACK")
        XCTAssertEqual(cell.bottomText, "Not shipped yet")
    }

    func test_order_note_cells_when_order_has_a_customer_note_then_show_its_date_and_heading() throws {
        // Given
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let (dataSource, tableView) = makeDataSourceWithTable(order: MockOrders().sampleOrderWithItems(), cellType: OrderNoteTableViewCell.self) {
            $0.orderNotes = [OrderNote(noteID: 1, dateCreated: date, note: "Sent", isCustomerNote: true, author: "Ana")]
        }
        tableView.registerNib(for: OrderNoteHeaderTableViewCell.self)

        // When
        let headerIndexPath = try XCTUnwrap(indexPath(of: .orderNoteHeader, in: dataSource))
        let headerCell = try XCTUnwrap(dataSource.tableView(tableView, cellForRowAt: headerIndexPath) as? OrderNoteHeaderTableViewCell)
        let noteCell = dataSource.tableView(tableView, cellForRowAt: try XCTUnwrap(indexPath(of: .orderNote, in: dataSource)))

        // Then
        let time = date.toStringInSiteTimeZone(dateStyle: .none, timeStyle: .short)
        XCTAssertEqual(headerCell.dateCreated, date.toStringInSiteTimeZone(dateStyle: .medium, timeStyle: .none))
        XCTAssertEqual(visibleLabelTexts(in: noteCell), ["\(time) - Ana (To Customer)"])
        XCTAssertEqual(noteCell.accessibilityLabel, "\(time), Ana, note to customer")
    }

    func test_shipping_label_cells_when_label_is_purchased_then_show_the_item_count_and_the_details_link() throws {
        // Given
        let orderWithoutLabels = MockOrders().sampleOrderWithItems()
        let shippingLabel = ShippingLabel.fake().copy(siteID: orderWithoutLabels.siteID, orderID: orderWithoutLabels.orderID, shipmentID: "0")
        let order = orderWithoutLabels.copy(shippingLabels: [shippingLabel])
        insert(shippingLabel: shippingLabel, order: order)
        let (dataSource, tableView) = makeDataSourceWithTable(order: order, cellType: WooBasicTableViewCell.self)

        // When
        let productsCell = dataSource.tableView(tableView, cellForRowAt: try XCTUnwrap(indexPath(of: .shippingLabelProducts, in: dataSource)))
        let detailCell = dataSource.tableView(tableView, cellForRowAt: try XCTUnwrap(indexPath(of: .shippingLabelDetail, in: dataSource)))

        // Then
        XCTAssertEqual(visibleLabelTexts(in: productsCell), ["0 items"])
        XCTAssertEqual(productsCell.accessibilityLabel, OrderDetailsDataSource.Accessibility.shippingLabelProductsLabel)
        XCTAssertEqual(productsCell.accessibilityHint, OrderDetailsDataSource.Accessibility.shippingLabelProductsHint)
        XCTAssertEqual(visibleLabelTexts(in: detailCell), [OrderDetailsDataSource.Footer.showShippingLabelDetails])
        XCTAssertEqual(detailCell.accessibilityLabel, OrderDetailsDataSource.Accessibility.shippingLabelDetailLabel)
        XCTAssertEqual(detailCell.accessibilityHint, OrderDetailsDataSource.Accessibility.shippingLabelDetailHint)
    }

    // MARK: - Shipping address row

    func test_shipping_address_cell_when_address_has_phone_then_address_ends_with_phone_and_edit_is_available() throws {
        // Given
        let shippingAddress = Self.shippingPostalAddress.copy(phone: "2125550199")
        let (dataSource, tableView, indexPath) = try makeDataSourceWithShippingRow(shippingAddress: shippingAddress)

        // When
        let cell = try XCTUnwrap(dataSource.tableView(tableView, cellForRowAt: indexPath) as? CustomerInfoTableViewCell)

        // Then
        XCTAssertTrue(try XCTUnwrap(cell.address).hasSuffix("\n2125550199"))
        XCTAssertEqual(cell.address, shippingAddress.formattedPostalAddressWithPhone)
        XCTAssertNotNil(cell.onEditTapped)
    }

    func test_shipping_address_cell_when_address_has_only_phone_then_address_is_phone_and_edit_is_available() throws {
        // Given
        let shippingAddress = Address.empty.copy(phone: "2125550199")
        let (dataSource, tableView, indexPath) = try makeDataSourceWithShippingRow(shippingAddress: shippingAddress)

        // When
        let cell = try XCTUnwrap(dataSource.tableView(tableView, cellForRowAt: indexPath) as? CustomerInfoTableViewCell)

        // Then
        XCTAssertEqual(cell.address, "2125550199")
        XCTAssertNotNil(cell.onEditTapped)
        XCTAssertNil(cell.onAddTapped)
    }

    func test_shipping_address_cell_when_address_has_no_phone_then_address_equals_formattedPostalAddress() throws {
        // Given
        let shippingAddress = Self.shippingPostalAddress.copy(phone: .some(nil))
        let (dataSource, tableView, indexPath) = try makeDataSourceWithShippingRow(shippingAddress: shippingAddress)

        // When
        let cell = try XCTUnwrap(dataSource.tableView(tableView, cellForRowAt: indexPath) as? CustomerInfoTableViewCell)

        // Then
        XCTAssertNotNil(shippingAddress.formattedPostalAddress)
        XCTAssertEqual(cell.address, shippingAddress.formattedPostalAddress)
    }

    func test_shipping_address_cell_when_address_is_empty_and_phone_is_blank_then_add_button_is_shown() throws {
        // Given
        let shippingAddress = Address.empty.copy(phone: "  ")
        let (dataSource, tableView, indexPath) = try makeDataSourceWithShippingRow(shippingAddress: shippingAddress)

        // When
        let cell = try XCTUnwrap(dataSource.tableView(tableView, cellForRowAt: indexPath) as? CustomerInfoTableViewCell)

        // Then
        XCTAssertNil(cell.address)
        XCTAssertNotNil(cell.onAddTapped)
        XCTAssertNil(cell.onEditTapped)
    }

    func test_shipping_address_cell_when_order_has_shipping_fields_then_address_ends_with_field_lines() throws {
        // Given
        let shippingAddress = Self.shippingPostalAddress.copy(phone: .some(nil))
        let fields = [
            OrderAdditionalCheckoutField.fake().copy(group: .shipping, label: "Floor", value: "Ground"),
            OrderAdditionalCheckoutField.fake().copy(group: .billing, label: "Floor", value: "First"),
            OrderAdditionalCheckoutField.fake().copy(group: .contact, label: "Gift wrap", value: "Yes")
        ]
        let (dataSource, tableView, indexPath) = try makeDataSourceWithShippingRow(shippingAddress: shippingAddress,
                                                                                   additionalCheckoutFields: fields)

        // When
        let cell = try XCTUnwrap(dataSource.tableView(tableView, cellForRowAt: indexPath) as? CustomerInfoTableViewCell)

        // Then
        let formattedPostalAddress = try XCTUnwrap(shippingAddress.formattedPostalAddress)
        XCTAssertEqual(cell.address, formattedPostalAddress + "\n\nFloor: Ground")
        XCTAssertEqual(cell.title, Title.shippingAddress)
        XCTAssertNotNil(cell.onEditTapped)
    }

    func test_shipping_address_cell_when_address_is_empty_or_nil_and_order_has_shipping_fields_then_shows_fields_and_add_button() throws {
        // Given
        let fields = [
            OrderAdditionalCheckoutField.fake().copy(group: .shipping, label: "Floor", value: "Ground"),
            OrderAdditionalCheckoutField.fake().copy(group: .shipping, label: "Gate code", value: "1234")
        ]
        let cases: [(label: String, shippingAddress: Address?)] = [
            ("empty address", Address.empty),
            ("nil address still shows the row", nil)
        ]

        for testCase in cases {
            let (dataSource, tableView, indexPath) = try makeDataSourceWithShippingRow(shippingAddress: testCase.shippingAddress,
                                                                                       additionalCheckoutFields: fields)

            // When
            let cell = try XCTUnwrap(dataSource.tableView(tableView, cellForRowAt: indexPath) as? CustomerInfoTableViewCell, testCase.label)

            // Then
            XCTAssertEqual(cell.title, Title.shippingAddress, testCase.label)
            XCTAssertEqual(cell.address, "Floor: Ground\nGate code: 1234", testCase.label)
            XCTAssertNotNil(cell.onAddTapped, testCase.label)
            XCTAssertNil(cell.onEditTapped, testCase.label)
            if testCase.shippingAddress == nil {
                XCTAssertFalse(dataSource.checkIfCopyingIsAllowed(for: indexPath), testCase.label)
            }
        }
    }

    func test_shipping_address_cell_when_address_is_empty_and_order_has_no_shipping_fields_then_title_is_hidden() throws {
        // Given
        let fields = [OrderAdditionalCheckoutField.fake().copy(group: .billing, label: "Floor", value: "First")]
        let (dataSource, tableView, indexPath) = try makeDataSourceWithShippingRow(shippingAddress: Address.empty,
                                                                                   additionalCheckoutFields: fields)

        // When
        let cell = try XCTUnwrap(dataSource.tableView(tableView, cellForRowAt: indexPath) as? CustomerInfoTableViewCell)

        // Then
        XCTAssertNil(cell.title)
        XCTAssertNil(cell.address)
        XCTAssertNotNil(cell.onAddTapped)
    }

    func test_reloadSections_when_shipping_address_is_nil_and_no_shipping_fields_apply_then_shipping_row_is_hidden() {
        // Given
        let cases: [(label: String, fields: [OrderAdditionalCheckoutField], productIsVirtual: Bool)] = [
            ("no shipping fields", [OrderAdditionalCheckoutField.fake().copy(group: .billing, label: "Floor", value: "First")], false),
            ("virtual-only order ignores shipping fields",
             [OrderAdditionalCheckoutField.fake().copy(group: .shipping, label: "Floor", value: "Ground")], true)
        ]

        for testCase in cases {
            // Each row inserts product 100, so a shared store would mix the virtual flags.
            storageManager = MockStorageManager()

            // When
            let dataSource = makeDataSource(shippingAddress: nil,
                                            additionalCheckoutFields: testCase.fields,
                                            productIsVirtual: testCase.productIsVirtual)

            // Then
            XCTAssertNil(shippingAddressIndexPath(in: dataSource), testCase.label)
        }
    }

    func test_copyText_when_row_is_shipping_address_then_pasteboard_contains_phone() throws {
        // Given
        let shippingAddress = Self.shippingPostalAddress.copy(phone: "2125550199")
        let (dataSource, _, indexPath) = try makeDataSourceWithShippingRow(shippingAddress: shippingAddress)
        UIPasteboard.general.string = ""

        // When
        dataSource.copyText(at: indexPath)

        // Then
        let copiedText = try XCTUnwrap(UIPasteboard.general.string)
        XCTAssertTrue(copiedText.contains("2125550199"))
        XCTAssertEqual(copiedText, shippingAddress.fullNameWithCompanyAddressAndPhone + "\n")
    }

    func test_aggregateOrderItemContent_when_product_is_loaded_then_view_model_uses_item_name_and_product_image() throws {
        // Given
        let imageURL = try XCTUnwrap(URL(string: "https://example.com/image.png"))
        let dataSource = OrderDetailsDataSource(order: makeOrder(),
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.products = [OrderDetailsProduct(productID: 100,
                                                   productTypeKey: "simple",
                                                   sku: nil,
                                                   price: "1",
                                                   virtual: false,
                                                   imageURL: imageURL,
                                                   addOns: [])]

        // When
        let content = try XCTUnwrap(dataSource.aggregateOrderItemContent(at: 0))

        // Then
        XCTAssertEqual(content.viewModel.name, "Order Item Name")
        XCTAssertEqual(content.viewModel.imageURL, imageURL)
        XCTAssertFalse(content.viewModel.hasAddOns)
        XCTAssertTrue(content.addOns.isEmpty)
    }

    func test_aggregateOrderItemContent_when_row_is_out_of_range_then_returns_nil() {
        // Given
        let dataSource = OrderDetailsDataSource(order: makeOrder(),
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())

        // When
        let content = dataSource.aggregateOrderItemContent(at: dataSource.aggregateOrderItems.count)

        // Then
        XCTAssertNil(content)
    }
}

// MARK: - Test Data

private extension OrderDetailsDataSourceTests {
    static var shippingPostalAddress: Address {
        Address.fake().copy(firstName: "Skylar",
                            lastName: "Ferry",
                            address1: "60 29th Street",
                            city: "San Francisco",
                            state: "CA",
                            postcode: "94110",
                            country: "US")
    }

    /// Builds a data source whose order has a non-virtual product, so the shipping address row is present.
    ///
    func makeDataSourceWithAttributionSection(
        attributionInfo: OrderAttributionInfo?
    ) throws -> (dataSource: OrderDetailsDataSource, tableView: UITableView, sectionIndex: Int) {
        let order = MockOrders().sampleOrderWithItems().copy(attributionInfo: .some(attributionInfo))
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.configureResultsControllers { }
        dataSource.reloadSections()
        let tableView = UITableView()
        tableView.registerNib(for: TitleAndValueTableViewCell.self)
        let sectionIndex = try XCTUnwrap(dataSource.sections.firstIndex { $0.category == .attribution })
        return (dataSource, tableView, sectionIndex)
    }

    /// The title and value labels of the cell, in layout order.
    func labelTexts(in cell: TitleAndValueTableViewCell) -> [String] {
        visibleLabelTexts(in: cell)
    }

    /// The texts of the labels that are not hidden, in layout order.
    func visibleLabelTexts(in cell: UITableViewCell) -> [String] {
        func labels(in view: UIView) -> [UILabel] {
            view.subviews.filter { !$0.isHidden }.flatMap { subview in
                (subview as? UILabel).map { [$0] } ?? labels(in: subview)
            }
        }
        return labels(in: cell.contentView).compactMap(\.text)
    }

    func makeDataSourceWithTable(
        order: Order,
        cellType: UITableViewCell.Type,
        configure: (OrderDetailsDataSource) -> Void = { _ in }
    ) -> (dataSource: OrderDetailsDataSource, tableView: UITableView) {
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: Mocks.configuration,
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        configure(dataSource)
        dataSource.configureResultsControllers { }
        dataSource.reloadSections()
        let tableView = UITableView()
        tableView.registerNib(for: cellType)
        return (dataSource, tableView)
    }

    func indexPath(of row: OrderDetailsDataSource.Row, in dataSource: OrderDetailsDataSource) -> IndexPath? {
        for (sectionIndex, section) in dataSource.sections.enumerated() {
            if let rowIndex = section.rows.firstIndex(of: row) {
                return IndexPath(row: rowIndex, section: sectionIndex)
            }
        }
        return nil
    }

    func makeDataSourceWithShippingRow(
        shippingAddress: Address?,
        additionalCheckoutFields: [OrderAdditionalCheckoutField] = []
    ) throws -> (OrderDetailsDataSource, UITableView, IndexPath) {
        let dataSource = makeDataSource(shippingAddress: shippingAddress, additionalCheckoutFields: additionalCheckoutFields)

        let tableView = UITableView()
        tableView.registerNib(for: CustomerInfoTableViewCell.self)

        return (dataSource, tableView, try XCTUnwrap(shippingAddressIndexPath(in: dataSource)))
    }

    func makeDataSource(
        shippingAddress: Address?,
        additionalCheckoutFields: [OrderAdditionalCheckoutField] = [],
        productIsVirtual: Bool = false
    ) -> OrderDetailsDataSource {
        let order = makeOrder().copy(shippingAddress: shippingAddress, additionalCheckoutFields: additionalCheckoutFields)
        insert(product: Product.fake().copy(siteID: order.siteID, productID: 100, virtual: productIsVirtual))

        let dataSource = OrderDetailsDataSource(
            order: order,
            storageManager: storageManager,
            cardPresentPaymentsConfiguration: Mocks.configuration,
            receiptEligibilityUseCase: MockReceiptEligibilityUseCase()
        )
        dataSource.configureResultsControllers { }
        dataSource.reloadSections()
        return dataSource
    }

    func shippingAddressIndexPath(in dataSource: OrderDetailsDataSource) -> IndexPath? {
        for (sectionIndex, section) in dataSource.sections.enumerated() {
            for (rowIndex, row) in section.rows.enumerated() where row == .shippingAddress {
                return IndexPath(row: rowIndex, section: sectionIndex)
            }
        }
        return nil
    }

    func insert(product: Product) {
        storageManager.performAndSave({ storage in
            let storageProduct = storage.insertNewObject(ofType: StorageProduct.self)
            storageProduct.update(with: product)
        }, completion: {}, on: .main)
    }

    func makeOrder() -> Order {
        MockOrders().makeOrder(items: [makeOrderItem(), makeOrderItem()], fees: [OrderFeeLine.fake()])
    }

    func makeOrderItem() -> OrderItem {
        OrderItem(itemID: 1,
                  name: "Order Item Name",
                  productID: 100,
                  variationID: 0,
                  quantity: 1,
                  price: NSDecimalNumber(integerLiteral: 1),
                  sku: nil,
                  subtotal: "1",
                  subtotalTax: "1",
                  taxClass: "TaxClass",
                  taxes: [],
                  total: "1",
                  totalTax: "1",
                  attributes: [],
                  addOns: [],
                  image: nil,
                  parent: nil,
                  bundleConfiguration: [])
    }

    func makeRefund(refundID: Int64, orderID: Int64, siteID: Int64) -> Refund {
        let orderItemRefund = OrderItemRefund(itemID: 1,
                                              name: "OrderItemRefund",
                                              productID: 1,
                                              variationID: 1,
                                              refundedItemID: "1",
                                              quantity: 1,
                                              price: NSDecimalNumber(integerLiteral: 1),
                                              sku: nil,
                                              subtotal: "1",
                                              subtotalTax: "1",
                                              taxClass: "TaxClass",
                                              taxes: [],
                                              total: "1",
                                              totalTax: "1")
        return Refund(refundID: refundID,
                      orderID: orderID,
                      siteID: siteID,
                      dateCreated: Date(),
                      amount: "1",
                      reason: "Reason",
                      refundedByUserID: 1,
                      isAutomated: nil,
                      createAutomated: nil,
                      items: [orderItemRefund],
                      shippingLines: [])
    }

    func insert(refund: Refund) {
        let storageOrderItemRefunds: Set<StorageOrderItemRefund> = Set(refund.items.map { orderItemRefund in
            let storageOrderItemRefund = storage.insertNewObject(ofType: StorageOrderItemRefund.self)
            storageOrderItemRefund.update(with: orderItemRefund)
            return storageOrderItemRefund
        })

        let storageRefund = storage.insertNewObject(ofType: StorageRefund.self)
        storageRefund.update(with: refund)
        storageRefund.addToItems(storageOrderItemRefunds as NSSet)
    }

    func insertFee(with order: Order) {
        let storageOrder = storage.insertNewObject(ofType: StorageOrder.self)
        storageOrder.update(with: order)
        let storageFee = storage.insertNewObject(ofType: StorageOrderFeeLine.self)
        storageFee.order = storageOrder
    }

    /// Inserts the shipping label into storage, and then shipping label into order
    ///
    func insert(shippingLabel: ShippingLabel, order: Order) {
        let storageOrder = storage.insertNewObject(ofType: StorageOrder.self)
        storageOrder.update(with: order)

        let storageShippingLabel = storage.insertNewObject(ofType: StorageShippingLabel.self)
        storageShippingLabel.update(with: shippingLabel)
        if let shippingLabelRefund = shippingLabel.refund {
            let storageRefund = storage.insertNewObject(ofType: StorageShippingLabelRefund.self)
            storageRefund.update(with: shippingLabelRefund)
            storageShippingLabel.refund = storageRefund
        }
        storageShippingLabel.order = storageOrder
    }

    func insert(shipment: WooShippingShipment, shippingLabel: ShippingLabel, order: Order) {
        let storageOrder = storage.insertNewObject(ofType: StorageOrder.self)
        storageOrder.update(with: order)

        let storageShipment = storage.insertNewObject(ofType: StorageWooShippingShipment.self)
        storageShipment.update(with: shipment)
        storageShipment.order = storageOrder

        let storageShippingLabel = storage.insertNewObject(ofType: StorageShippingLabel.self)
        storageShippingLabel.update(with: shippingLabel)
        if let shippingLabelRefund = shippingLabel.refund {
            let storageRefund = storage.insertNewObject(ofType: StorageShippingLabelRefund.self)
            storageRefund.update(with: shippingLabelRefund)
            storageShippingLabel.refund = storageRefund
        }
        storageShippingLabel.order = storageOrder
        storageShippingLabel.shipment = storageShipment
    }

    func insert(_ readOnlyPlugin: Yosemite.SitePlugin) {
        let plugin = storage.insertNewObject(ofType: StorageSitePlugin.self)
        plugin.update(with: readOnlyPlugin)
    }

    /// Finds first section with a given title from the provided data source.
    ///
    private func section(withTitle title: String, from dataSource: OrderDetailsDataSource) throws -> OrderDetailsDataSource.Section {
        let section = dataSource.sections.first { $0.title == title }
        return try XCTUnwrap(section)
    }

    /// Finds first section with a given category from the provided data source.
    ///
    private func section(withCategory category: OrderDetailsDataSource.Section.Category,
                         from dataSource: OrderDetailsDataSource) -> OrderDetailsDataSource.Section? {
        let section = dataSource.sections.first { $0.category == category }
        return section
    }

    /// Finds the first row that matches the given row from the provided section.
    ///
    func row(row: OrderDetailsDataSource.Row, in section: OrderDetailsDataSource.Section) -> OrderDetailsDataSource.Row? {
        section.rows.first { $0 == row }
    }
}

private extension OrderDetailsDataSourceTests {
    enum Mocks {
        static let configuration = CardPresentPaymentsConfiguration(country: .US)
    }
}
