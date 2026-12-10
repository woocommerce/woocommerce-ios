import Foundation

/// `mobile/config` values by wire name.
public typealias RemoteConfigValues = [String: RemoteConfigValue]

/// One `mobile/config` value, in one of the four types the contract allows.
public enum RemoteConfigValue: Codable, Equatable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)

    // `JSONDecoder` keeps `true` and `1` apart, so the order only matters between int and double.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        let value: any Encodable = switch self {
        case .string(let value): value
        case .int(let value): value
        case .double(let value): value
        case .bool(let value): value
        }
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}
