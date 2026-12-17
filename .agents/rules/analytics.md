---
paths:
  - "**/*.swift"
---

# Analytics

- Event names are cases of `WooAnalyticsStat` in `Modules/Sources/WooFoundationCore/Analytics/WooAnalyticsStat.swift`: a camelCase case with a snake_case raw value, shared with Android.
- An event with properties gets a static factory method on `WooAnalyticsEvent` in `WooCommerce/Classes/Analytics/WooAnalyticsEvent+<Feature>.swift`. Property keys are snake_case.
- Inject `analytics: Analytics` through `init` with `ServiceLocator.analytics` as the default, imported with `import protocol WooFoundation.Analytics`. Track with `analytics.track(.eventName)` or `analytics.track(event: .someFactory(...))`.
- In tests, check event names and properties with `MockAnalyticsProvider`.
