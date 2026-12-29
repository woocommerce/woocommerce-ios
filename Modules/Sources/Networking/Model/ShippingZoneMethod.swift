import Foundation
import Codegen

/// Represents a shipping method instance configured in a Shipping Zone.
///
public struct ShippingZoneMethod: Decodable, Equatable, Hashable, Sendable, GeneratedCopiable, GeneratedFakeable {
    public let siteID: Int64

    /// Not part of the methods response. Set by the remote from the requested zone.
    public let zoneID: Int64

    public let instanceID: Int64

    /// Method type, e.g. `flat_rate`.
    public let methodID: String

    public let title: String
    public let order: Int64
    public let enabled: Bool

    /// Raw cost setting. Can be a formula, like `10 * [qty]`.
    public let cost: String?

    public init(siteID: Int64,
                zoneID: Int64,
                instanceID: Int64,
                methodID: String,
                title: String,
                order: Int64,
                enabled: Bool,
                cost: String?) {
        self.siteID = siteID
        self.zoneID = zoneID
        self.instanceID = instanceID
        self.methodID = methodID
        self.title = title
        self.order = order
        self.enabled = enabled
        self.cost = cost
    }

    public init(from decoder: any Decoder) throws {
        guard let siteID = decoder.userInfo[.siteID] as? Int64 else {
            throw ShippingZoneMethodDecodingError.missingSiteID
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)

        // The API sends `settings` as an empty JSON array when the method has no settings.
        let settings = container.failsafeDecodeIfPresent(Settings.self, forKey: .settings)

        self.init(siteID: siteID,
                  zoneID: 0,
                  instanceID: try container.decode(Int64.self, forKey: .instanceID),
                  methodID: try container.decode(String.self, forKey: .methodID),
                  // Titles come HTML-encoded, e.g. `Pickup &amp; Go`.
                  title: try container.decode(String.self, forKey: .title).strippedHTML,
                  order: try container.decode(Int64.self, forKey: .order),
                  enabled: try container.decode(Bool.self, forKey: .enabled),
                  cost: settings?.cost?.value)
    }
}

private extension ShippingZoneMethod {
    enum CodingKeys: String, CodingKey {
        case instanceID = "instance_id"
        case methodID = "method_id"
        case title
        case order
        case enabled
        case settings
    }

    struct Settings: Decodable {
        let cost: Setting?
    }

    struct Setting: Decodable {
        let value: String?
    }
}

enum ShippingZoneMethodDecodingError: Error {
    case missingSiteID
}
