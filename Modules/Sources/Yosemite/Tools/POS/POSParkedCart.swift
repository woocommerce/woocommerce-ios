import Foundation
import struct NetworkingCore.Order

public enum POSParkedCartMetaKey {
    public static let parked = "pos_parked"
    public static let name = "pos_parked_name"
    public static let parkedAt = "pos_parked_at"
    public static let cart = "pos_parked_cart"
}

/// The cart contents stored as JSON in the `pos_parked_cart` order meta.
///
/// The JSON is read by other app versions, so the format is explicit and stable:
/// `{"version":1,"rows":[ROW,...]}` where each ROW is an object with a `type` discriminator:
/// - `product`: `productID`, `name`, `quantity`
/// - `variation`: `productID`, `variationID`, `name`, `quantity`
/// - `coupon`: `code`
/// - `customAmount`: `name`, `amount` (decimal string), `isTaxable`
///
public struct POSParkedCartSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public let version: Int
    public let rows: [Row]

    public init(version: Int = POSParkedCartSnapshot.currentVersion, rows: [Row]) {
        self.version = version
        self.rows = rows
    }

    public enum Row: Codable, Equatable, Sendable {
        case product(productID: Int64, name: String, quantity: Int)
        case variation(productID: Int64, variationID: Int64, name: String, quantity: Int)
        case coupon(code: String)
        case customAmount(name: String, amount: String, isTaxable: Bool)

        private enum CodingKeys: String, CodingKey {
            case type, productID, variationID, name, quantity, code, amount, isTaxable
        }

        private enum RowType: String, Codable {
            case product, variation, coupon, customAmount
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(RowType.self, forKey: .type) {
            case .product:
                self = .product(productID: try container.decode(Int64.self, forKey: .productID),
                                name: try container.decode(String.self, forKey: .name),
                                quantity: try container.decode(Int.self, forKey: .quantity))
            case .variation:
                self = .variation(productID: try container.decode(Int64.self, forKey: .productID),
                                  variationID: try container.decode(Int64.self, forKey: .variationID),
                                  name: try container.decode(String.self, forKey: .name),
                                  quantity: try container.decode(Int.self, forKey: .quantity))
            case .coupon:
                self = .coupon(code: try container.decode(String.self, forKey: .code))
            case .customAmount:
                self = .customAmount(name: try container.decode(String.self, forKey: .name),
                                     amount: try container.decode(String.self, forKey: .amount),
                                     isTaxable: try container.decode(Bool.self, forKey: .isTaxable))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case let .product(productID, name, quantity):
                try container.encode(RowType.product, forKey: .type)
                try container.encode(productID, forKey: .productID)
                try container.encode(name, forKey: .name)
                try container.encode(quantity, forKey: .quantity)
            case let .variation(productID, variationID, name, quantity):
                try container.encode(RowType.variation, forKey: .type)
                try container.encode(productID, forKey: .productID)
                try container.encode(variationID, forKey: .variationID)
                try container.encode(name, forKey: .name)
                try container.encode(quantity, forKey: .quantity)
            case let .coupon(code):
                try container.encode(RowType.coupon, forKey: .type)
                try container.encode(code, forKey: .code)
            case let .customAmount(name, amount, isTaxable):
                try container.encode(RowType.customAmount, forKey: .type)
                try container.encode(name, forKey: .name)
                try container.encode(amount, forKey: .amount)
                try container.encode(isTaxable, forKey: .isTaxable)
            }
        }
    }
}

public enum POSParkedCartSnapshotError: Error, Equatable, Sendable {
    case missing
    case unreadable
    case unsupportedVersion(Int)
}

public struct POSParkedCart: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let name: String?
    public let parkedAt: Date
    public let total: String
    public let currency: String
    public let itemNames: [String]
    public let itemCount: Int
    public let snapshot: Result<POSParkedCartSnapshot, POSParkedCartSnapshotError>

    public init(id: Int64,
                name: String?,
                parkedAt: Date,
                total: String,
                currency: String,
                itemNames: [String],
                itemCount: Int,
                snapshot: Result<POSParkedCartSnapshot, POSParkedCartSnapshotError>) {
        self.id = id
        self.name = name
        self.parkedAt = parkedAt
        self.total = total
        self.currency = currency
        self.itemNames = itemNames
        self.itemCount = itemCount
        self.snapshot = snapshot
    }
}

extension POSParkedCart {
    /// Returns nil when the order is not a parked cart: no `pos_parked = 1`, or status is not checkout-draft.
    public init?(order: Order) {
        guard order.status == .custom("checkout-draft"),
              Self.metaValue(POSParkedCartMetaKey.parked, in: order) == "1" else {
            return nil
        }

        let trimmedName = Self.metaValue(POSParkedCartMetaKey.name, in: order)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let snapshot = Self.decodeSnapshot(Self.metaValue(POSParkedCartMetaKey.cart, in: order))
        // Custom amounts are fee lines on the order. A readable snapshot tells them apart from fees a plugin added.
        let customAmountCount: Int
        if case .success(let readableSnapshot) = snapshot {
            customAmountCount = readableSnapshot.rows.filter { if case .customAmount = $0 { return true } else { return false } }.count
        } else {
            customAmountCount = order.fees.count
        }

        self.init(id: order.orderID,
                  name: trimmedName?.isEmpty == false ? trimmedName : nil,
                  parkedAt: Self.metaValue(POSParkedCartMetaKey.parkedAt, in: order).flatMap(Self.parseDate) ?? order.dateCreated,
                  total: order.total,
                  currency: order.currency,
                  itemNames: order.items.map(\.name),
                  // Quantities are Decimal; a fractional quantity is rounded to the nearest whole unit.
                  itemCount: order.items.reduce(0) { $0 + Self.wholeQuantity($1.quantity) } + customAmountCount,
                  snapshot: snapshot)
    }

    private static func metaValue(_ key: String, in order: Order) -> String? {
        order.customFields.first(where: { $0.key == key })?.value.stringValue
    }

    private static let quantityRounding = NSDecimalNumberHandler(roundingMode: .plain,
                                                                 scale: 0,
                                                                 raiseOnExactness: false,
                                                                 raiseOnOverflow: false,
                                                                 raiseOnUnderflow: false,
                                                                 raiseOnDivideByZero: false)

    private static func wholeQuantity(_ quantity: Decimal) -> Int {
        NSDecimalNumber(decimal: quantity).rounding(accordingToBehavior: quantityRounding).intValue
    }

    // ISO8601DateFormatter is thread-safe for parsing but not annotated Sendable.
    nonisolated(unsafe) private static let plainDateFormatter = ISO8601DateFormatter()
    nonisolated(unsafe) private static let fractionalDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func parseDate(_ string: String) -> Date? {
        plainDateFormatter.date(from: string) ?? fractionalDateFormatter.date(from: string)
    }

    private static func decodeSnapshot(_ json: String?) -> Result<POSParkedCartSnapshot, POSParkedCartSnapshotError> {
        guard let json else {
            return .failure(.missing)
        }
        struct VersionOnly: Decodable {
            let version: Int
        }
        let decoder = JSONDecoder()
        guard let data = json.data(using: .utf8),
              let versionOnly = try? decoder.decode(VersionOnly.self, from: data) else {
            return .failure(.unreadable)
        }
        guard versionOnly.version == POSParkedCartSnapshot.currentVersion else {
            return .failure(.unsupportedVersion(versionOnly.version))
        }
        guard let snapshot = try? decoder.decode(POSParkedCartSnapshot.self, from: data) else {
            return .failure(.unreadable)
        }
        return .success(snapshot)
    }
}
