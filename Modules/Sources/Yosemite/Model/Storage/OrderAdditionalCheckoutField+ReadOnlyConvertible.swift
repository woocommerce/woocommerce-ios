import Foundation
import Storage


// MARK: - Storage.OrderAdditionalCheckoutField
//
// Not `ReadOnlyConvertible`: `toReadOnly()` is optional because a stored group may be unknown to this app version.
//
extension Storage.OrderAdditionalCheckoutField {

    /// Updates the Storage.OrderAdditionalCheckoutField with the ReadOnly.
    ///
    public func update(with field: Yosemite.OrderAdditionalCheckoutField) {
        group = field.group.rawValue
        fieldID = field.fieldID
        label = field.label
        type = field.type
        value = field.value
    }

    /// Returns a ReadOnly version of the receiver, or `nil` when the stored group is unknown.
    ///
    public func toReadOnly() -> Yosemite.OrderAdditionalCheckoutField? {
        guard let group = group.flatMap(Yosemite.OrderAdditionalCheckoutField.Group.init(rawValue:)) else {
            return nil
        }
        return OrderAdditionalCheckoutField(group: group,
                                            fieldID: fieldID ?? "",
                                            label: label ?? "",
                                            type: type ?? "",
                                            value: value ?? "")
    }
}
