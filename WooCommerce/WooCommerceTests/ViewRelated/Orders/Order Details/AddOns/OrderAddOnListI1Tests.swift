import XCTest
import Fakes
import WooFoundation

@testable import WooCommerce
@testable import Yosemite

final class OrderAddOnListI1Tests: XCTestCase {

    func tests_addOns_view_models_are_correctly_converted_from_addOns() {
        // Given
        let addOns = [
            OrderItemProductAddOn(addOnID: 1, key: "Topping ($3.00)", value: "Salami"),
            OrderItemProductAddOn(addOnID: 2, key: "Fast Delivery ($7.00)", value: "Yes"),
            OrderItemProductAddOn(addOnID: 3, key: "Soda (No Sugar) ($7.00)", value: "5"),
            OrderItemProductAddOn(addOnID: 4, key: "Engraving", value: "Earned Not Given"),
        ]

        // When
        let viewModel = OrderAddOnListI1ViewModel(addOns: addOns)

        // Then
        XCTAssertEqual(viewModel.addOns, [
            OrderAddOnI1ViewModel(addOnID: 1, title: "Topping", content: "Salami", price: "$3.00"),
            OrderAddOnI1ViewModel(addOnID: 2, title: "Fast Delivery", content: "Yes", price: "$7.00"),
            OrderAddOnI1ViewModel(addOnID: 3, title: "Soda (No Sugar)", content: "5", price: "$7.00"),
            OrderAddOnI1ViewModel(addOnID: 4, title: "Engraving", content: "Earned Not Given", price: "")
        ])
    }

    func tests_addOns_view_models_are_correctly_converted_from_addOns_of_the_same_key() {
        // Given
        let addOns = [
            OrderItemProductAddOn(addOnID: 1, key: "Topping", value: "Salami"),
            OrderItemProductAddOn(addOnID: 2, key: "Topping", value: "Edamame"),
        ]

        // When
        let viewModel = OrderAddOnListI1ViewModel(addOns: addOns)

        // Then
        XCTAssertEqual(viewModel.addOns, [
            OrderAddOnI1ViewModel(addOnID: 1, title: "Topping", content: "Salami", price: ""),
            OrderAddOnI1ViewModel(addOnID: 2, title: "Topping", content: "Edamame", price: ""),
        ])
    }

    func test_recorded_prices_are_formatted_by_type_and_names_are_kept_untouched() {
        // Given
        let addOns = [
            OrderItemProductAddOn(addOnID: 1, key: "Topping", value: "Salami", rawPrice: "3", priceType: "flat_fee"),
            OrderItemProductAddOn(addOnID: 2, key: "Gift wrap (optional)", value: "Yes", rawPrice: "7.5", priceType: "quantity_based"),
            OrderItemProductAddOn(addOnID: 3, key: "Priority", value: "Yes", rawPrice: "10", priceType: "percentage_based"),
            OrderItemProductAddOn(addOnID: 4, key: "Engraving (free)", value: "Mira", rawPrice: "0", priceType: "flat_fee")
        ]

        // When
        let viewModel = OrderAddOnListI1ViewModel(addOns: addOns, currencyFormatter: CurrencyFormatter(currencySettings: CurrencySettings()))

        // Then
        XCTAssertEqual(viewModel.addOns, [
            OrderAddOnI1ViewModel(addOnID: 1, title: "Topping", content: "Salami", price: "$3.00"),
            OrderAddOnI1ViewModel(addOnID: 2, title: "Gift wrap (optional)", content: "Yes", price: "$7.50"),
            OrderAddOnI1ViewModel(addOnID: 3, title: "Priority", content: "Yes", price: "10%"),
            OrderAddOnI1ViewModel(addOnID: 4, title: "Engraving (free)", content: "Mira", price: "")
        ])
    }

    func test_recorded_price_is_not_repeated_when_the_content_is_the_price() {
        // Given
        let addOns = [OrderItemProductAddOn(addOnID: 1, key: "Tip", value: "$2.50", rawPrice: "2.5", priceType: "")]

        // When
        let viewModel = OrderAddOnListI1ViewModel(addOns: addOns, currencyFormatter: CurrencyFormatter(currencySettings: CurrencySettings()))

        // Then
        XCTAssertEqual(viewModel.addOns, [OrderAddOnI1ViewModel(addOnID: 1, title: "Tip", content: "$2.50", price: "")])
    }

    func test_updateNotice_is_nil_when_addOns_are_recorded_in_the_order() {
        // Given
        let addOns = [OrderItemProductAddOn(addOnID: 1, key: "Topping", value: "Salami")]

        // When
        let viewModel = OrderAddOnListI1ViewModel(addOns: addOns)

        // Then
        XCTAssertNil(viewModel.updateNotice)
    }

    func test_updateNotice_is_shown_when_addOns_are_matched_by_name() {
        // Given
        let addOns = [OrderItemProductAddOn(addOnID: nil, key: "Topping", value: "Salami")]

        // When
        let viewModel = OrderAddOnListI1ViewModel(addOns: addOns)

        // Then
        XCTAssertNotNil(viewModel.updateNotice)
    }

    func test_addOns_are_properly_tracked() throws {
        // Given
        let analytics = MockAnalyticsProvider()
        let addOns = [
            OrderItemProductAddOn(addOnID: 1, key: "Topping ($3.00)", value: "Salami"),
            OrderItemProductAddOn(addOnID: 2, key: "Fast Delivery ($7.00)", value: "Yes"),
            OrderItemProductAddOn(addOnID: 3, key: "Soda (No Sugar) ($7.00)", value: "5"),
            OrderItemProductAddOn(addOnID: 4, key: "Engraving", value: "Earned Not Given"),
        ]
        let viewModel = OrderAddOnListI1ViewModel(addOns: addOns, analytics: WooAnalytics(analyticsProvider: analytics))

        // When
        viewModel.trackAddOns()

        // Then
        XCTAssertEqual(analytics.receivedEvents, [WooAnalyticsStat.orderDetailAddOnsViewed.rawValue])

        let properties = try XCTUnwrap(analytics.receivedProperties.first?["add_ons"] as? String)
        XCTAssertEqual(properties, "Topping,Fast Delivery,Soda (No Sugar),Engraving")
    }
}
