import Foundation
import Yosemite

/// A struct that keeps information about items contained in a package in Shipping Label purchase flow.
///
struct ShippingLabelPackageItem: Equatable {
    /// Unique ID of the package item
    let id = UUID().uuidString

    /// ID of the product or variation
    let productOrVariationID: Int64

    /// ID of the order Item
    let orderItemID: Int64

    /// Name of the product or variation
    let name: String

    /// Weight of the product or variation
    let weight: Double

    /// Quantity of the product or variation
    let quantity: Decimal

    /// Value of the product or variation
    let value: Double

    /// Dimensions of the product or variation
    let dimensions: ProductDimensions

    /// Attributes of the variation
    let attributes: [VariationAttributeViewModel]

    /// Image URL of the product or variation
    let imageURL: URL?
}

// MARK: Custom initializers
//
extension ShippingLabelPackageItem {
    init(copy: ShippingLabelPackageItem, quantity: Decimal) {
        self.name = copy.name
        self.orderItemID = copy.orderItemID
        self.productOrVariationID = copy.productOrVariationID
        self.quantity = quantity
        self.weight = copy.weight
        self.dimensions = copy.dimensions
        self.attributes = copy.attributes
        self.value = copy.value
        self.imageURL = copy.imageURL
    }

    init?(orderItem: OrderItem, products: [ShippingLabelProduct], productVariations: [ProductVariation]) {
        // Orders can have lines with a negative quantity, which have no units to ship.
        guard orderItem.quantity >= 0 else {
            return nil
        }

        self.name = orderItem.name
        self.orderItemID = orderItem.itemID
        self.quantity = orderItem.quantity
        self.value = orderItem.price.doubleValue
        self.attributes = orderItem.attributes.map { VariationAttributeViewModel(orderItemAttribute: $0) }

        let isVariation = orderItem.variationID > 0
        let product = products.first { $0.productID == orderItem.productID }
        let productVariation = productVariations.first { $0.productVariationID == orderItem.variationID }

        if isVariation, let productVariation, !productVariation.virtual {
            self.productOrVariationID = productVariation.productVariationID
            self.weight = Double(productVariation.weight ?? "0") ?? 0
            self.dimensions = productVariation.dimensions
            self.imageURL = productVariation.imageURL
        } else if let product, !product.virtual {
            self.productOrVariationID = product.productID
            self.weight = Double(product.weight ?? "0") ?? 0
            self.dimensions = product.dimensions
            self.imageURL = product.imageURL
        } else {
            return nil
        }
    }
}
