---
paths:
  - "**/*Tests/**/*.swift"
  - "**/*Tests.swift"
  - "Modules/Tests/**/*.swift"
  - "Modules/Sources/UITestsFoundation/**/*.swift"
---

# Testing

- New test files use Swift Testing (`@Test`, `#expect`). If you must use XCTest, say what the limitation is. When you add to an existing XCTest class, follow its framework.
- Name tests in snake_case, `test_<operation>_when_<condition>_then_<expected_result>()`, keeping the original casing of type and property names: `test_loadOrders_when_error_occurs_then_shows_error_state()`.
- Split each test into `// Given`, `// When` and `// Then` blocks.
- Mocks are hand-written, named `Mock<ServiceName>`, and live in the test target's `Mocks/` directory. Do not use mocking frameworks.
- Build test data with `.fake()` from the Fakes module and `.copy(...)`.
- Mark `async` XCTest methods `@MainActor`; without it they fail intermittently from threading issues.
- In Core Data tests, insert and change objects only through `storageManager.performAndSave({ storage in ... }, completion: {}, on: .main)`, not `storage.insertNewObject(...)` directly, which causes threading failures.
- UIKit presentation tests keep the `UIWindow` in a test-case property and release it in `tearDown`. A local window can be deallocated before presentation finishes and makes tests order-dependent.
- In a UI test, when content can appear as one of several element types, match them in one query and wait once. Back-to-back `waitForExistence` calls split the timeout, so content that arrives during a later wait for another type is missed.
- UI tests of in-app universal link routing use `ExternalAppScreen`, which passes the URL to the app through `XCUIApplication.open(_:)`. This relaunches the app, so keep the mock launch arguments and leave out `logout-at-launch`. It does not test that iOS picks the app for a link. `XCUIDevice.shared.system.open(_:)` does, but it depends on a domain association that each simulator downloads from Apple after install; until then the link opens in Safari, and opening it again does not help.
- The unit test plan is `WooCommerce/WooCommerceTests/UnitTests.xctestplan`. Async patterns and `@Observable` testing: `Modules/Tests/AGENTS.md`.
