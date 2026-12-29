---
name: test
description: Run tests for WooCommerce iOS (full suite or targeted)
user-invocable: true
allowed-tools: "Bash, Read, Grep, Glob"
argument-hint: "[target] [class] [method]"
---

Run unit tests with the Fastlane `test` lane on a device picked with `/simulator`. Scope from $ARGUMENTS:

- None: omit `scheme` and `only_testing` to run the lane's full unit test suite.
- Module-only change: use the module's scheme and test target, for example `scheme:PointOfSale only_testing:PointOfSaleTests`. It builds much faster than `WooCommerce`.
- Class or method: pass its identifier to `only_testing`, for example `WooCommerceTests/MyClass/test_method`.
- Stale build output suspected or a clean build requested: add `clean:true`.

```bash
bundle exec fastlane test device:"<simulator-name>" scheme:PointOfSale only_testing:PointOfSaleTests
```

To keep a console log, run in one shell with `pipefail`, because a successful `tee` does not mean the tests passed:
```bash
set -o pipefail
mkdir -p .agent-artifacts
TASK_ARTIFACTS="$(mktemp -d "$PWD/.agent-artifacts/test.XXXXXX")"
bundle exec fastlane test device:"<simulator-name>" \
  scheme:PointOfSale only_testing:PointOfSaleTests 2>&1 | tee "$TASK_ARTIFACTS/test.log"
```

Report pass and fail counts, and for failures the test names and assertion messages.
