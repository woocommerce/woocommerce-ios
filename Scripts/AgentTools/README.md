# Local checks

Run these commands from the repository root with Python 3.9 or later and Xcode.

## Run test files

```sh
/usr/bin/python3 Scripts/AgentTools/suite.py Modules/Tests/PointOfSaleTests/Presentation/POSPaymentStartGateTests.swift
/usr/bin/python3 Scripts/AgentTools/suite.py --base HEAD Modules/Tests/HardwareTests/StatementDescriptorTests.swift
```

Pass Swift files from one test target under `Modules/Tests` or `WooCommerce/WooCommerceTests`. The runner supports XCTest and Swift Testing. It compiles for Mac Catalyst. The first run needs the pinned packages in a worktree's `DerivedData/SourcePackages`. Leave the shared cache in `~/Library/Caches/woo-local-tests`. The runner stops if less than 1 GB is free.

Use `--base` with a nearby revision to run today's tests against its production Swift code. The same test in the same suite must fail twice. The comparison stops if the test files, their helpers or bundled fixtures change between runs.

If the tests need a new API, the runner tries to undo individual changes in memory. A failure after a partial revert shows coverage of that change. It cannot confirm the original bug.

- Exit 0 means the tests passed. With `--base`, a test also failed on the old code or after a partial revert.
- Exit 1 means a test failed, crashed or timed out, or the comparison did not show a fix.
- Exit 2 means no valid result, including a compile error or zero tests.

Run trusted tests only. They run as you with a temporary home, an in-memory Keychain, local network access only and the en_US locale. Each test process has a two-minute limit. Use the simulator for iOS layout, system behavior and SDKs without Catalyst support, including Stripe, StarIO10 and Zendesk.

## Check Swift changes

```sh
/usr/bin/python3 Scripts/AgentTools/preflight.py --base origin/trunk
```

Use the target branch as the base. The checker includes uncommitted changes. It exits 1 for new app imports of Networking or Storage or new XCTestCase suites. It exits 0 for warnings alone or no findings. Review warnings by hand. The checker matches names and source text and can miss or misidentify code.
