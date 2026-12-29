import Foundation
import Codegen

/// A field added to the checkout with the Additional Checkout Fields API, read from the order's `additional_checkout_fields` key.
///
public struct OrderAdditionalCheckoutField: Equatable, Sendable, GeneratedCopiable, GeneratedFakeable {
    public enum Group: String, CaseIterable, Sendable, GeneratedFakeable {
        case billing
        case shipping
        case contact
        case order
    }

    public let group: Group
    public let fieldID: String
    public let label: String
    public let type: String
    /// Display value sent by the server, e.g. "Yes" for a checkbox or the option label for a select.
    public let value: String

    public init(group: Group, fieldID: String, label: String, type: String, value: String) {
        self.group = group
        self.fieldID = fieldID
        self.label = label
        self.type = type
        self.value = value
    }
}

/// Decodes the `additional_checkout_fields` object, keyed by group, into a flat list ordered by group.
/// Every level is lossy so an odd payload never fails the order decode.
///
struct OrderAdditionalCheckoutFieldsResponse: Decodable {
    let fields: [OrderAdditionalCheckoutField]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: GroupKey.self)
        fields = OrderAdditionalCheckoutField.Group.allCases.flatMap { group in
            Self.decodeGroup(group, from: container)
        }
    }

    private static func decodeGroup(_ group: OrderAdditionalCheckoutField.Group,
                                    from container: KeyedDecodingContainer<GroupKey>) -> [OrderAdditionalCheckoutField] {
        let key = GroupKey(group)
        let rawFields: [RawField] = {
            // PHP sends a keyed object instead of a list when the array keys are not sequential.
            if let keyed = container.failsafeDecodeIfPresent([String: LossyRawField].self, forKey: key) {
                // Swift dictionaries lose the JSON order, so sorting by key is the closest match.
                // Numeric keys come first so the comparator stays a strict weak ordering.
                return keyed
                    .sorted { lhs, rhs in
                        switch (Int(lhs.key), Int(rhs.key)) {
                        case let (lhsIndex?, rhsIndex?) where lhsIndex != rhsIndex:
                            return lhsIndex < rhsIndex
                        case (_?, nil):
                            return true
                        case (nil, _?):
                            return false
                        default:
                            return lhs.key < rhs.key
                        }
                    }
                    .compactMap(\.value.field)
            }
            return container.failsafeDecodeIfPresent(lossyList: [RawField].self, forKey: key)
        }()

        return rawFields.compactMap { raw in
            guard let label = raw.label, let value = raw.value else {
                return nil
            }
            return OrderAdditionalCheckoutField(group: group, fieldID: raw.fieldID, label: label, type: raw.type, value: value)
        }
    }
}

private extension OrderAdditionalCheckoutFieldsResponse {
    struct GroupKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil

        init(_ group: OrderAdditionalCheckoutField.Group) {
            stringValue = group.rawValue
        }

        init?(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            return nil
        }
    }

    /// Wraps `RawField` so a non-object item is skipped instead of failing its group.
    struct LossyRawField: Decodable {
        let field: RawField?

        init(from decoder: Decoder) throws {
            field = try? RawField(from: decoder)
        }
    }

    /// One field item. `label` and `value` are nil when missing, blank or not text (bool, array, object).
    struct RawField: Decodable {
        let fieldID: String
        let label: String?
        let type: String
        let value: String?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            fieldID = container.failsafeDecodeIfPresent(stringForKey: .fieldID) ?? ""
            type = container.failsafeDecodeIfPresent(stringForKey: .type) ?? ""
            label = Self.trimmedText(container.failsafeDecodeIfPresent(stringForKey: .label))
            value = Self.trimmedText(container.failsafeDecodeIfPresent(stringForKey: .value))
        }

        private static func trimmedText(_ text: String?) -> String? {
            guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return nil
            }
            return trimmed
        }

        private enum CodingKeys: String, CodingKey {
            case fieldID = "id"
            case label
            case type
            case value
        }
    }
}
