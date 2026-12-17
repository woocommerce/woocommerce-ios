import Foundation
import CoreData


extension ShippingZoneMethod {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<ShippingZoneMethod> {
        return NSFetchRequest<ShippingZoneMethod>(entityName: "ShippingZoneMethod")
    }

    @NSManaged public var siteID: Int64
    @NSManaged public var zoneID: Int64
    @NSManaged public var instanceID: Int64
    @NSManaged public var methodID: String?
    @NSManaged public var title: String?
    @NSManaged public var order: Int64
    @NSManaged public var cost: String?
    @NSManaged public var zone: ShippingZone?
}

extension ShippingZoneMethod: Identifiable {
}
