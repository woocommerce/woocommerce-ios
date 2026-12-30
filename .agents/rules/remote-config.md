---
paths:
  - "**/*.swift"
---

# Remote config

- A hardcoded value that depends on something outside the app, such as a minimum plugin version, goes in `RemoteConfigKeys.swift` with the current value as its default. Use the same wire name as Android.
- Inject `remoteConfig: RemoteConfigProviding` through `init` with `ServiceLocator.remoteConfig` as the default, and read it with `remoteConfig.value(for: .someKey)`.
- Only the type of a server value is checked. Guard against values that would crash or break the feature, such as a negative count.
- In tests, use `MockRemoteConfig`.
