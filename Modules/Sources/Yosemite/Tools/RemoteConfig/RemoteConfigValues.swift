import Foundation

/// Typed values fetched from WPCOM `mobile/config`. Every default must be safe on its own.
/// To add a key, add a `var` with its default and a `CodingKeys` case. Never rename a wire name.
public struct RemoteConfigValues: Codable, Sendable, Equatable {
    public var pushNotificationsMinWooVersion = "10.9.2"

    public init() {}

    enum CodingKeys: String, CodingKey {
        case pushNotificationsMinWooVersion = "push_notifications_min_woo_version"
    }
}
