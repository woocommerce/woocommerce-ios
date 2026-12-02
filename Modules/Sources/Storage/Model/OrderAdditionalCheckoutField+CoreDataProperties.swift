import Foundation
import CoreData


extension OrderAdditionalCheckoutField {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<OrderAdditionalCheckoutField> {
        return NSFetchRequest<OrderAdditionalCheckoutField>(entityName: "OrderAdditionalCheckoutField")
    }

    @NSManaged public var group: String?
    @NSManaged public var fieldID: String?
    @NSManaged public var label: String?
    @NSManaged public var type: String?
    @NSManaged public var value: String?
    @NSManaged public var order: Order?
}

extension OrderAdditionalCheckoutField: Identifiable {
}
