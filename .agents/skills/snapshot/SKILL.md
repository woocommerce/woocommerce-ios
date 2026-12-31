---
name: snapshot
description: Render SwiftUI view snapshots for design comparison and visual iteration. Use for layout, styling, or state variants; use verify for navigation and live app behavior.
user-invocable: true
allowed-tools: "Bash, Read, Write, Edit, Grep, Glob"
argument-hint: "[view-name or test-target]"
---

# Render View Snapshots

Render a SwiftUI view to PNG with swift-snapshot-testing, compare it with the design reference or the described
goal, fix what differs, and repeat until each requested state has a new, inspected image. For a view that already
has snapshot tests, extend them instead of adding a parallel fixture.

## Setup

Reuse existing snapshot tests and the dependency already in `Modules/Package.swift` when present. Otherwise add a
toolchain-compatible release temporarily and note the original package and lockfile state:

```swift
.package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.19.6"),
// in the test target that can import the view, e.g. PointOfSaleTests or WooCommerceTests:
.product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
```

Create a task directory and copy any reference images into it:

```bash
mkdir -p .agent-artifacts
TASK_ARTIFACTS="$(mktemp -d "$PWD/.agent-artifacts/snapshot.XXXXXX")"
```

## Fixture

```swift
import Testing
import SnapshotTesting
import SwiftUI
@testable import TargetModule

@MainActor
struct ViewNameSnapshotTests {
    @Test
    func test_default_state_snapshot() {
        let view = YourView(/* state */)
        let diagnostic = verifySnapshot(
            of: view, as: .image(layout: .fixed(width: 390, height: 844)),
            record: .all, snapshotDirectory: "<task-artifacts>/iteration-1"
        )
        if let diagnostic { Issue.record("\(diagnostic)") }
    }
}
```

- `verifySnapshot` accepts `snapshotDirectory`; `assertSnapshot` does not.
- Match the requested device viewport, size class, theme, text size and state; the size above is illustrative.
  A taller image does not prove the content fits on the device.
- Use a fresh `snapshotDirectory` per iteration; an older PNG is not evidence of the current render.

## Run

```bash
set -o pipefail
TEST_RUNNER_SNAPSHOT_ARTIFACTS='<task-artifacts>/mismatch' \
xcodebuild test -workspace WooCommerce.xcworkspace -scheme '<scheme>' \
  -derivedDataPath "$PWD/DerivedData" \
  -destination 'platform=iOS Simulator,id=<SIMULATOR_UDID>' \
  -only-testing:'<TestTarget>/<SnapshotTestClass>' \
  CODE_SIGNING_ALLOWED=NO 2>&1 | tee '<task-artifacts>/snapshot-<n>.log'
```

Prefer the module scheme that owns the view; use `WooCommerce` for app-target views.
`TEST_RUNNER_SNAPSHOT_ARTIFACTS` keeps comparison-failure images in the task directory; `snapshotDirectory`
only selects reference images. Record mode reports a diagnostic and can fail after writing the PNG, so confirm
the new image exists and read it; it is capture evidence, not a passing comparison. Check the log for any other failure. For a regression check,
keep the recorded directory, switch to `record: .never`, and run the unchanged view before any intended change.

## Cleanup

Restore only the dependency and lockfile edits this task made and remove only its temporary fixtures and images
in the source tree. Keep existing tests, dependencies and baselines, and keep reviewed captures in the task
directory. Report the states reviewed and the runtime behavior that snapshots cannot show (use `/verify` for that).
