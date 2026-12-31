import Foundation

/// ShippingZonesRemote: Remote Endpoints
///
public final class ShippingZonesRemote: Remote, @unchecked Sendable {

    /// Loads the shipping zones of a site, without their methods.
    ///
    public func loadShippingZones(siteID: Int64) async throws -> [ShippingZone] {
        let request = JetpackRequest(wooApiVersion: .mark3,
                                     method: .get,
                                     siteID: siteID,
                                     path: Path.zones,
                                     parameters: nil,
                                     availableAsRESTRequest: true)
        let mapper = ListMapper<ShippingZone>(siteID: siteID)

        return try await enqueue(request, mapper: mapper)
    }

    /// Loads the shipping method instances of a shipping zone.
    ///
    public func loadShippingZoneMethods(siteID: Int64, zoneID: Int64) async throws -> [ShippingZoneMethod] {
        let request = JetpackRequest(wooApiVersion: .mark3,
                                     method: .get,
                                     siteID: siteID,
                                     path: "\(Path.zones)/\(zoneID)/methods",
                                     parameters: nil,
                                     availableAsRESTRequest: true)
        let mapper = ListMapper<ShippingZoneMethod>(siteID: siteID)

        let methods = try await enqueue(request, mapper: mapper)
        return methods.map { $0.copy(zoneID: zoneID) }
    }
}

private extension ShippingZonesRemote {
    enum Path {
        static let zones = "shipping/zones"
    }
}
