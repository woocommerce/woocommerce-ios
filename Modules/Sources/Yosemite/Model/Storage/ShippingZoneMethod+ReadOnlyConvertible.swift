import Foundation
import Storage


// MARK: - Storage.ShippingZoneMethod: ReadOnlyConvertible
//
extension Storage.ShippingZoneMethod: ReadOnlyConvertible {

    /// Updates the Storage.ShippingZoneMethod with the ReadOnly.
    ///
    public func update(with method: Yosemite.ShippingZoneMethod) {
        siteID = method.siteID
        zoneID = method.zoneID
        instanceID = method.instanceID
        methodID = method.methodID
        title = method.title
        order = method.order
        cost = method.cost
    }

    /// Returns a ReadOnly version of the receiver.
    /// `enabled` is not stored: `ShippingZoneStore` only saves enabled methods.
    ///
    public func toReadOnly() -> Yosemite.ShippingZoneMethod {
        ShippingZoneMethod(siteID: siteID,
                           zoneID: zoneID,
                           instanceID: instanceID,
                           methodID: methodID ?? "",
                           title: title ?? "",
                           order: order,
                           enabled: true,
                           cost: cost)
    }
}
