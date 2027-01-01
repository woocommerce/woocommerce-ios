import Testing
import Yosemite
import YosemiteTestHelpers

@testable import WooCommerce

@MainActor
struct ShippingLabelPackageItemTests {
    @Test func test_init_when_the_order_item_has_negative_quantity_then_returns_nil() {
        // Given
        let product = Product.fake().copy(productID: 100, virtual: false)
        let storageManager = MockStorageManager()
        let storageProduct = storageManager.insertSampleProduct(readOnlyProduct: product)
        let orderItem = OrderItem.fake().copy(productID: product.productID, quantity: -1)

        // When
        let item = ShippingLabelPackageItem(orderItem: orderItem,
                                            products: [ShippingLabelProduct(storageProduct: storageProduct)],
                                            productVariations: [])

        // Then
        #expect(item == nil)
    }
}
