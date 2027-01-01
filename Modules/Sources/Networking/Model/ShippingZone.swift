import Foundation
import Codegen

/// Represents a Shipping Zone Entity.
///
public struct ShippingZone: Decodable, Equatable, Hashable, Sendable, GeneratedCopiable, GeneratedFakeable {
    public let siteID: Int64
    public let zoneID: Int64
    public let name: String
    public let order: Int64

    /// Not part of the zones response. Loaded with a separate request per zone.
    public let methods: [ShippingZoneMethod]

    public init(siteID: Int64,
                zoneID: Int64,
                name: String,
                order: Int64,
                methods: [ShippingZoneMethod]) {
        self.siteID = siteID
        self.zoneID = zoneID
        self.name = name
        self.order = order
        self.methods = methods
    }

    public init(from decoder: any Decoder) throws {
        guard let siteID = decoder.userInfo[.siteID] as? Int64 else {
            throw ShippingZoneDecodingError.missingSiteID
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.init(siteID: siteID,
                  zoneID: try container.decode(Int64.self, forKey: .zoneID),
                  // Names come HTML-encoded, e.g. `Europe &amp; UK`.
                  name: try container.decode(String.self, forKey: .name).strippedHTML,
                  order: try container.decode(Int64.self, forKey: .order),
                  methods: [])
    }
}

private extension ShippingZone {
    enum CodingKeys: String, CodingKey {
        case zoneID = "id"
        case name
        case order
    }
}

enum ShippingZoneDecodingError: Error {
    case missingSiteID
}
