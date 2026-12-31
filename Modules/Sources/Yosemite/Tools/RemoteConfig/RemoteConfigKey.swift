import Foundation

/// A `mobile/config` value type. Int keys use `Int32`, the contract's int range.
public protocol RemoteConfigValueConvertible: Sendable {
    /// Nil for a value of another type, so resolving falls through to the next layer.
    init?(remoteConfigValue: RemoteConfigValue)
    var remoteConfigValue: RemoteConfigValue { get }
}

/// A typed `mobile/config` key. The keys live in `RemoteConfigKeys.swift`.
public struct RemoteConfigKey<Value: RemoteConfigValueConvertible>: Sendable {
    public let wireName: String
    public let defaultValue: Value
}

/// A key without its Swift type, for code that handles every key, like the debug screen.
public struct AnyRemoteConfigKey: Sendable {
    public let wireName: String
    public let defaultValue: RemoteConfigValue
    /// The value as this key's type, or nil when it is of another type.
    public let convert: @Sendable (RemoteConfigValue) -> RemoteConfigValue?

    public init<Value>(_ key: RemoteConfigKey<Value>) {
        wireName = key.wireName
        defaultValue = key.defaultValue.remoteConfigValue
        convert = { Value(remoteConfigValue: $0)?.remoteConfigValue }
    }
}

extension String: RemoteConfigValueConvertible {
    public init?(remoteConfigValue: RemoteConfigValue) {
        guard case .string(let value) = remoteConfigValue else {
            return nil
        }
        self = value
    }

    public var remoteConfigValue: RemoteConfigValue { .string(self) }
}

extension Int32: RemoteConfigValueConvertible {
    public init?(remoteConfigValue: RemoteConfigValue) {
        guard case .int(let value) = remoteConfigValue, let value = Int32(exactly: value) else {
            return nil
        }
        self = value
    }

    public var remoteConfigValue: RemoteConfigValue { .int(Int(self)) }
}

extension Double: RemoteConfigValueConvertible {
    // JSON has one number type, so a whole double like `1.0` arrives as an int.
    public init?(remoteConfigValue: RemoteConfigValue) {
        switch remoteConfigValue {
        case .double(let value):
            self = value
        case .int(let value):
            self = Double(value)
        default:
            return nil
        }
    }

    public var remoteConfigValue: RemoteConfigValue { .double(self) }
}

extension Bool: RemoteConfigValueConvertible {
    public init?(remoteConfigValue: RemoteConfigValue) {
        guard case .bool(let value) = remoteConfigValue else {
            return nil
        }
        self = value
    }

    public var remoteConfigValue: RemoteConfigValue { .bool(self) }
}
