import Codegen

/// Represents a product add-on (from the Product Add-ons extension) of an `OrderItem` in its `attributes` (meta) property.
/// The value type is string but could be from different types like numbers in the API.
///
public struct OrderItemProductAddOn: Decodable, Hashable, Equatable, Sendable, GeneratedFakeable, GeneratedCopiable {
    /// The ID can be `nil` (e.g. when WCPay plugin is active).
    public let addOnID: Int64?
    public let key: String
    public let value: String
    /// The price of the add-on, or its percentage when `priceType` is `percentage_based`.
    /// `nil` for orders placed with Product Add-Ons older than 6.9.0.
    public let rawPrice: String?
    /// How the price is applied, like `flat_fee`. `nil` for orders placed with Product Add-Ons older than 6.9.0.
    public let priceType: String?

    public init(addOnID: Int64?, key: String, value: String, rawPrice: String? = nil, priceType: String? = nil) {
        self.addOnID = addOnID
        self.key = key
        self.value = value
        self.rawPrice = rawPrice
        self.priceType = priceType
    }

    /// The public initializer for OrderItemProductAddOn.
    ///
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let addOnID = container.failsafeDecodeIfPresent(integerForKey: .addOnID).map { Int64($0) }
        let key = try container.decode(String.self, forKey: .key)
        guard let value = container.failsafeDecodeIfPresent(stringForKey: .value) else {
            throw OrderItemProductAddOnDecodingError.invalidValue
        }
        let rawPrice = container.failsafeDecodeIfPresent(stringForKey: .rawPrice)
        let priceType = container.failsafeDecodeIfPresent(stringForKey: .priceType)
        self.init(addOnID: addOnID, key: key, value: value, rawPrice: rawPrice, priceType: priceType)
    }
}

/// Defines all of the OrderItemProductAddOn's CodingKeys.
///
private extension OrderItemProductAddOn {
    enum CodingKeys: String, CodingKey {
        case addOnID = "id"
        case key
        case value
        case rawPrice = "raw_price"
        case priceType = "price_type"
    }
}

enum OrderItemProductAddOnDecodingError: Error {
    case invalidValue
}
