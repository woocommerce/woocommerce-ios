import Testing
import Yosemite
import YosemiteTestHelpers

@testable import WooCommerce

@MainActor
struct OrderDetailsDataSourcePlaceholderShipmentTests {
    @Test func test_reloadSections_when_an_item_has_negative_quantity_then_leaves_it_out_of_the_placeholder_shipment() {
        // Given
        let siteID: Int64 = 1
        let productID: Int64 = 100
        let storageManager = MockStorageManager()
        storageManager.insertSampleProduct(readOnlyProduct: .fake().copy(siteID: siteID, productID: productID, virtual: false))

        let order = Order.fake().copy(siteID: siteID, items: [
            .fake().copy(itemID: 1, productID: productID, quantity: 2),
            .fake().copy(itemID: 2, productID: productID, quantity: -1)
        ])
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: CardPresentPaymentsConfiguration(country: .US),
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.isEligibleForShippingLabelCreation = true
        dataSource.configureResultsControllers {}

        // When
        dataSource.reloadSections()

        // Then
        #expect(dataSource.shipments.map(\.items) == [[WooShippingShipmentItem(id: 1, subItems: ["1-sub-0", "1-sub-1"])]])
    }
}
