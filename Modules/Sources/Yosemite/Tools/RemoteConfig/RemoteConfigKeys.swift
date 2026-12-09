import Foundation

/// Add a key here and to `all`. Every default must be safe on its own. Never rename a wire name.
public extension RemoteConfigKey {
    static var pushNotificationsMinWooVersion: RemoteConfigKey<String> {
        .init(wireName: "push_notifications_min_woo_version", defaultValue: "10.9.2")
    }
}

public extension AnyRemoteConfigKey {
    /// Every key, for the debug screen.
    static let all: [AnyRemoteConfigKey] = [
        AnyRemoteConfigKey(.pushNotificationsMinWooVersion)
    ]
}
