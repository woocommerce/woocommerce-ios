import Foundation
import Storage


// MARK: - Storage.ShippingZone: ReadOnlyConvertible
//
extension Storage.ShippingZone: ReadOnlyConvertible {

    /// Updates the Storage.ShippingZone with the ReadOnly. Methods are handled by the caller.
    ///
    public func update(with shippingZone: Yosemite.ShippingZone) {
        siteID = shippingZone.siteID
        zoneID = shippingZone.zoneID
        name = shippingZone.name
        order = shippingZone.order
    }

    /// Returns a ReadOnly version of the receiver.
    ///
    public func toReadOnly() -> Yosemite.ShippingZone {
        ShippingZone(siteID: siteID,
                     zoneID: zoneID,
                     name: name ?? "",
                     order: order,
                     methods: methodsArray.map { $0.toReadOnly() })
    }
}

extension Storage.ShippingZone {
    var methodsArray: [Storage.ShippingZoneMethod] {
        methods?.toTypeCheckedArray() ?? []
    }
}
