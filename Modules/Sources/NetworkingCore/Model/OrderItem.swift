import Foundation
import Codegen

/// Represents an Order's Item Entity.
///
public struct OrderItem: Codable, Equatable, Hashable, Sendable, GeneratedFakeable, GeneratedCopiable {
    public let itemID: Int64
    public let name: String

    /// The product ID of a product order item, or the ID of the variable product if the order item is a product variation.
    public let productID: Int64
    public let variationID: Int64
    public let quantity: Decimal

    /// Price is a currency.
    /// When handling currencies, `NSDecimalNumber` is a powerhouse
    /// for localization and string-to-number conversions.
    /// `Decimal` doesn't yet have all of the `NSDecimalNumber` APIs.
    ///
    public let price: NSDecimalNumber
    public let sku: String?
    public let subtotal: String
    public let subtotalTax: String
    public let taxClass: String
    public let taxes: [OrderItemTax]
    public let total: String
    public let totalTax: String

    public let attributes: [OrderItemAttribute]

    public let addOns: [OrderItemProductAddOn]

    public let image: OrderItemProductImage?

    /// Item ID of parent `OrderItem`, if any.
    ///
    /// An `OrderItem` can have a parent if, for example, it is a bundled item within a product bundle.
    /// Note that this reflects a parent-child relationship between items in an order; it is not the parent variable product of a product variation in an order.
    ///
    public let parent: Int64?

    /// Networking layer only, used when Product Bundles extension/plugin is active.
    /// The property is non-empty when the order item is a bundle product with configuration for each bundled item.
    public let bundleConfiguration: [OrderItemBundleItem]

    /// OrderItem struct initializer.
    ///
    public init(itemID: Int64,
                name: String,
                productID: Int64,
                variationID: Int64,
                quantity: Decimal,
                price: NSDecimalNumber,
                sku: String?,
                subtotal: String,
                subtotalTax: String,
                taxClass: String,
                taxes: [OrderItemTax],
                total: String,
                totalTax: String,
                attributes: [OrderItemAttribute],
                addOns: [OrderItemProductAddOn],
                image: OrderItemProductImage?,
                parent: Int64?,
                bundleConfiguration: [OrderItemBundleItem]) {
        self.itemID = itemID
        self.name = name
        self.productID = productID
        self.variationID = variationID
        self.quantity = quantity
        self.price = price
        self.sku = sku
        self.subtotal = subtotal
        self.subtotalTax = subtotalTax
        self.taxClass = taxClass
        self.taxes = taxes
        self.total = total
        self.totalTax = totalTax
        self.attributes = attributes
        self.addOns = addOns
        self.image = image
        self.parent = parent
        self.bundleConfiguration = bundleConfiguration
    }

    /// The public initializer for OrderItem.
    ///
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let itemID = try container.decode(Int64.self, forKey: .itemID)
        let productID = try container.decode(Int64.self, forKey: .productID)
        let variationID = try container.decode(Int64.self, forKey: .variationID)

        let isVariation = variationID > 0
        let name: String
        let attributes: [OrderItemAttribute]
        if isVariation {
            name = try ((container.decodeIfPresent(String.self, forKey: .variationParentName))
                        ?? container.decode(String.self, forKey: .name)).strippedHTML
        } else {
            name = try container.decode(String.self, forKey: .name).strippedHTML
        }

        let quantity = try container.decode(Decimal.self, forKey: .quantity)
        let decimalPrice = try container.decodeIfPresent(Decimal.self, forKey: .price) ?? Decimal(0)
        let price = NSDecimalNumber(decimal: decimalPrice)

        // Even though a plain install of WooCommerce Core provides String values,
        // some plugins alter the field value from String to Int or Decimal.
        let sku = container.failsafeDecodeIfPresent(targetType: String.self,
                                                    forKey: .sku,
                                                    alternativeTypes: [.decimal(transform: { NSDecimalNumber(decimal: $0).stringValue })])
        let subtotal = try container.decode(String.self, forKey: .subtotal)
        let subtotalTax = try container.decode(String.self, forKey: .subtotalTax)
        let taxClass = try container.decode(String.self, forKey: .taxClass)
        let taxes = try container.decode([OrderItemTax].self, forKey: .taxes)
        let total = try container.decode(String.self, forKey: .total)
        let totalTax = try container.decode(String.self, forKey: .totalTax)

        // Use failsafe lossy decoding to silently discard any attributes with non-string values.
        // Non-string values are not supported; instead of silently decoding them as empty strings (causing confusion in the UI) we now discard them.
        let allAttributes = container.failsafeDecodeIfPresent(lossyList: [OrderItemAttribute].self, forKey: .attributes)
        attributes = allAttributes.filter { !$0.name.hasPrefix("_") } // Exclude private items (marked with an underscore)

        // Product add-ons became available in `_pao_ids` with Product Add-Ons plugin v5.0.2+.
        let recordedAddOns = container.failsafeDecodeIfPresent(lossyList: [OrderItemProductAddOnContainer].self,
                                                               forKey: .attributes)
            .first(where: { $0.key == "_pao_ids" })?.value ?? []
        // Date add-ons are recorded as timestamps. The store sends the formatted date in the matching attribute.
        let displayValues = recordedAddOns.contains(where: { $0.isDate }) ?
            container.failsafeDecodeIfPresent(lossyList: [OrderItemAttributeDisplayValue].self, forKey: .attributes) : []
        let productAddOns = recordedAddOns.map { $0.addOn(displayValues: displayValues) }

        // Order item product image can be either a string URL or an object with src field
        // Use failsafeDecodeIfPresent with alternative types to handle both formats gracefully
        let image: OrderItemProductImage? = {
            if let imageObject = container.failsafeDecodeIfPresent(OrderItemProductImage.self, forKey: .image) {
                return imageObject
            }
            if let urlString = container.failsafeDecodeIfPresent(stringForKey: .image),
               !urlString.isEmpty {
                return OrderItemProductImage(src: urlString)
            }
            return nil
        }()

        // Product Bundle extension properties:
        // If the order item is part of a product bundle, `bundledBy` is the parent order item (product bundle).
        // If it's not a bundled item, the API returns an empty string for `bundledBy` and the value will be `nil`.
        let bundledBy = container.failsafeDecodeIfPresent(Int64.self, forKey: .bundledBy)

        // Composite Products extension properties:
        // If the order item is a composite component, `compositeParent` is the parent order item (composite product).
        // If it's not a composite component, the API returns an empty string for `compositeParent` and the value will be `nil`.
        let compositeParent = container.failsafeDecodeIfPresent(Int64.self, forKey: .compositeParent)

        // initialize the struct
        self.init(itemID: itemID,
                  name: name,
                  productID: productID,
                  variationID: variationID,
                  quantity: quantity,
                  price: price,
                  sku: sku,
                  subtotal: subtotal,
                  subtotalTax: subtotalTax,
                  taxClass: taxClass,
                  taxes: taxes,
                  total: total,
                  totalTax: totalTax,
                  attributes: attributes,
                  addOns: productAddOns,
                  image: image,
                  parent: bundledBy ?? compositeParent,
                  bundleConfiguration: [])
    }

    /// Encodes an order item.
    ///
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(itemID, forKey: .itemID)

        let parentID = variationID != 0 ? variationID : productID
        try container.encode(parentID, forKey: .productID)

        let nonDecimalQuantity = (quantity as NSDecimalNumber).int64Value
        try container.encode(nonDecimalQuantity, forKey: .quantity)

        if !subtotal.isEmpty {
            try container.encode(subtotal, forKey: .subtotal)
        }

        if !total.isEmpty {
            try container.encode(total, forKey: .total)
        }

        if let image {
            try container.encode(image, forKey: .image)
        }

        if !bundleConfiguration.isEmpty {
            try container.encode(bundleConfiguration, forKey: .bundleConfiguration)
        }
    }
}


/// Defines all of the OrderItem's CodingKeys.
///
extension OrderItem {

    enum CodingKeys: String, CodingKey {
        case itemID         = "id"
        case name
        case variationParentName = "parent_name"
        case attributes = "meta_data"
        case productID      = "product_id"
        case variationID    = "variation_id"
        case quantity
        case price
        case sku
        case subtotal
        case subtotalTax    = "subtotal_tax"
        case taxClass       = "tax_class"
        case taxes
        case total
        case totalTax       = "total_tax"
        case bundledBy      = "bundled_by"
        case compositeParent = "composite_parent"
        case bundleConfiguration = "bundle_configuration"
        case image
    }
}


// MARK: - Comparable Conformance
//
extension OrderItem: Comparable {
    public static func < (lhs: OrderItem, rhs: OrderItem) -> Bool {
        return lhs.itemID < rhs.itemID ||
            (lhs.itemID == rhs.itemID && lhs.productID < rhs.productID) ||
            (lhs.itemID == rhs.itemID && lhs.productID == rhs.productID && lhs.name < rhs.name)
    }
}

private struct OrderItemProductAddOnContainer: Decodable {
    let key: String
    let value: [RecordedProductAddOn]
}

/// A product add-on as recorded in the order, before its value is made readable.
///
private struct RecordedProductAddOn: Decodable {
    let isDate: Bool
    private let addOn: OrderItemProductAddOn

    init(from decoder: Decoder) throws {
        addOn = try OrderItemProductAddOn(from: decoder)
        // Only date add-ons have a timestamp (Product Add-Ons 6.8.0+).
        isDate = try decoder.container(keyedBy: CodingKeys.self).failsafeDecodeIfPresent(stringForKey: .timestamp) != nil
    }

    /// Returns the add-on, with the store's formatted date as its value when it's a date.
    ///
    func addOn(displayValues: [OrderItemAttributeDisplayValue]) -> OrderItemProductAddOn {
        guard isDate,
              let displayValue = displayValues.first(where: { $0.key == addOn.key && $0.value == addOn.value })?.displayValue,
              displayValue.isNotEmpty else {
            return addOn
        }
        return addOn.copy(value: displayValue)
    }

    private enum CodingKeys: String, CodingKey {
        case timestamp
    }
}

/// The recorded value of an order item attribute, with the text that the store shows for it.
///
private struct OrderItemAttributeDisplayValue: Decodable {
    let key: String
    let value: String?
    let displayValue: String

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        value = container.failsafeDecodeIfPresent(stringForKey: .value)
        displayValue = try container.decode(String.self, forKey: .displayValue).strippedHTML
    }

    private enum CodingKeys: String, CodingKey {
        case key
        case value
        case displayValue = "display_value"
    }
}


// MARK: - Order Item Product Image
//
public struct OrderItemProductImage: Codable, Equatable, Hashable, Sendable {
    public let src: String

    public init(src: String) {
        self.src = src
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.src = try container.decode(String.self, forKey: .src)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(src, forKey: .src)
    }

    private enum CodingKeys: String, CodingKey {
        case src
    }
}
