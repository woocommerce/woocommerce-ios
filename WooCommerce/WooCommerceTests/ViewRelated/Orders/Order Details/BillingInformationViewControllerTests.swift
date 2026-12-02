import Testing
import UIKit
import Fakes
import Yosemite
@testable import WooCommerce

@MainActor
struct BillingInformationViewControllerTests {
    @Test func test_billing_address_cell_when_address_and_billing_fields_exist_then_shows_fields_under_address() throws {
        // Given
        let billingAddress = Address.fake().copy(address1: "1 Main Street", city: "Paris", country: "FR")
        let order = Order.fake().copy(billingAddress: billingAddress, additionalCheckoutFields: [
            OrderAdditionalCheckoutField(group: .billing, fieldID: "my/floor", label: "Floor", type: "text", value: "Ground"),
            OrderAdditionalCheckoutField(group: .shipping, fieldID: "my/gate", label: "Gate code", type: "text", value: "1234")
        ])
        let formattedAddress = try #require(billingAddress.formattedPostalAddress)

        // When
        let cell = try billingAddressCell(for: order)

        // Then
        #expect(cell.address == formattedAddress + "\n\nFloor: Ground")
    }

    @Test func test_billing_address_cell_when_address_is_missing_and_billing_fields_exist_then_shows_fields_under_placeholder() throws {
        // Given
        let order = Order.fake().copy(billingAddress: .some(nil), additionalCheckoutFields: [
            OrderAdditionalCheckoutField(group: .billing, fieldID: "my/floor", label: "Floor", type: "text", value: "Ground")
        ])

        // When
        let cell = try billingAddressCell(for: order)

        // Then
        #expect(cell.address == "No address specified.\n\nFloor: Ground")
    }
}

private extension BillingInformationViewControllerTests {
    func billingAddressCell(for order: Order) throws -> BillingAddressTableViewCell {
        let viewController = BillingInformationViewController(order: order, editingEnabled: false)
        viewController.loadViewIfNeeded()
        let tableView = try #require(viewController.tableView)
        let cell = viewController.tableView(tableView, cellForRowAt: IndexPath(row: 0, section: 0))
        return try #require(cell as? BillingAddressTableViewCell)
    }
}
