import Testing
import UIKit
import Fakes
import Yosemite
@testable import WooCommerce

@MainActor
struct BillingInformationViewControllerTests {
    private static let billingAddress = Address.fake().copy(address1: "1 Main Street", city: "Paris", country: "FR")

    @Test(arguments: [
        ("address exists", billingAddress, billingAddress.formattedPostalAddress ?? ""),
        ("address is missing", nil, "No address specified.")
    ] as [(String, Address?, String)])
    func test_billing_address_cell_when_billing_fields_exist_then_shows_them_under_address_or_placeholder(label: String,
                                                                                                         billingAddress: Address?,
                                                                                                         expectedAddress: String) throws {
        // Given
        let order = Order.fake().copy(billingAddress: billingAddress, additionalCheckoutFields: [
            OrderAdditionalCheckoutField(group: .billing, fieldID: "my/floor", label: "Floor", type: "text", value: "Ground"),
            OrderAdditionalCheckoutField(group: .shipping, fieldID: "my/gate", label: "Gate code", type: "text", value: "1234")
        ])

        // When
        let cell = try billingAddressCell(for: order)

        // Then
        #expect(cell.address == expectedAddress + "\n\nFloor: Ground")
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
