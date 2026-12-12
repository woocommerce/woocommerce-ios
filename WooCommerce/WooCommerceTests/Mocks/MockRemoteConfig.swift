import Yosemite

struct MockRemoteConfig: RemoteConfigProviding {
    var values: RemoteConfigValues = [:]

    func value<Value>(for key: RemoteConfigKey<Value>) -> Value {
        values[key.wireName].flatMap(Value.init(remoteConfigValue:)) ?? key.defaultValue
    }
}
