import Foundation
import CoreData


extension ShippingZone {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<ShippingZone> {
        return NSFetchRequest<ShippingZone>(entityName: "ShippingZone")
    }

    @NSManaged public var siteID: Int64
    @NSManaged public var zoneID: Int64
    @NSManaged public var name: String?
    @NSManaged public var order: Int64
    @NSManaged public var methods: NSOrderedSet?
}

// MARK: Generated accessors for methods
extension ShippingZone {

    @objc(insertObject:inMethodsAtIndex:)
    @NSManaged public func insertIntoMethods(_ value: ShippingZoneMethod, at idx: Int)

    @objc(removeObjectFromMethodsAtIndex:)
    @NSManaged public func removeFromMethods(at idx: Int)

    @objc(insertMethods:atIndexes:)
    @NSManaged public func insertIntoMethods(_ values: [ShippingZoneMethod], at indexes: NSIndexSet)

    @objc(removeMethodsAtIndexes:)
    @NSManaged public func removeFromMethods(at indexes: NSIndexSet)

    @objc(replaceObjectInMethodsAtIndex:withObject:)
    @NSManaged public func replaceMethods(at idx: Int, with value: ShippingZoneMethod)

    @objc(replaceMethodsAtIndexes:withMethods:)
    @NSManaged public func replaceMethods(at indexes: NSIndexSet, with values: [ShippingZoneMethod])

    @objc(addMethodsObject:)
    @NSManaged public func addToMethods(_ value: ShippingZoneMethod)

    @objc(removeMethodsObject:)
    @NSManaged public func removeFromMethods(_ value: ShippingZoneMethod)

    @objc(addMethods:)
    @NSManaged public func addToMethods(_ values: NSOrderedSet)

    @objc(removeMethods:)
    @NSManaged public func removeFromMethods(_ values: NSOrderedSet)
}

extension ShippingZone: Identifiable {
}
