import Foundation

/// Add a key here and to `all`. Every default must be safe on its own. Never rename a wire name.
public extension RemoteConfigKey {
    static var pushNotificationsMinWooVersion: RemoteConfigKey<String> {
        .init(wireName: "push_notifications_min_woo_version", defaultValue: "10.9.2")
    }

    static var analyticsTopPerformersCount: RemoteConfigKey<Int32> {
        .init(wireName: "analytics_top_performers_count", defaultValue: 3)
    }
}

public extension AnyRemoteConfigKey {
    /// Every key, for the debug screen.
    static let all: [AnyRemoteConfigKey] = [
        AnyRemoteConfigKey(.pushNotificationsMinWooVersion),
        AnyRemoteConfigKey(.analyticsTopPerformersCount)
    ]
}
