---
name: verify
description: "Verify a requested app flow or changed feature on an iOS simulator with UI evidence. Reuse a suitable session or set up mocks by default."
user-invocable: true
allowed-tools: "Bash, Read, Grep, Glob, mcp__mobile-mcp__*"
---

# E2E Simulator Verification

Show that the requested flow or the changed feature works in the running app, with screenshots and
UI elements as evidence. Needs Node.js (`.nvmrc`) for mobile-mcp, a booted simulator from `/simulator`,
and Java only for WireMock.

## Environment

Most checks happen mid-development on a simulator that already has a session: rebuild, relaunch, check.
Reuse a session only when its store and data fit the task. When setup is needed, use WireMock unless the
task requests or requires a live store: `/auto-login mocks` for mocks, `/auto-login` for a live store.
For authentication tests, launch with `logout-at-launch` and use the login UI, not a reused session or the DEBUG shortcut.
Logout deletes the session's application password on the store, so use a signed-out simulator or a disposable session.

## Scope

Use the requested flow first. For changed features, collect committed (against the parent branch for stacked
work, otherwise `trunk`), staged, unstaged and relevant untracked paths, and match them against
`.agents/references/feature-map.json`. If nothing matches and no flow was requested, report the unmatched
paths as a verification gap instead of claiming success.

## Build and install

```bash
set -o pipefail
mkdir -p .agent-artifacts
TASK_ARTIFACTS="$(mktemp -d "$PWD/.agent-artifacts/verify.XXXXXX")"
xcodebuild -workspace WooCommerce.xcworkspace -scheme WooCommerce \
  -derivedDataPath "$PWD/DerivedData" \
  -destination "platform=iOS Simulator,id=<UDID>" \
  build 2>&1 | tee "$TASK_ARTIFACTS/build.log"
```

Verifying a code change requires a successful current build; on failure, report the first error.
Find the app through `TARGET_BUILD_DIR` and `FULL_PRODUCT_NAME` from `xcodebuild -showBuildSettings` with the
same workspace, scheme, destination and derived-data path, then `xcrun simctl install <UDID> <path-to-.app>`.

## Launch

Use `xcrun simctl launch`, which accepts launch arguments (mobile-mcp's launch tool does not):

```bash
xcrun simctl launch <UDID> com.automattic.woocommerce <args>
```

- **New live session**: follow `/auto-login`.
- **Reused live session**: launch without arguments.
- **Reused mocked session**: pass its mock arguments and API override again on every launch, without `logout-at-launch`.
- **New mocked session**: `logout-at-launch disable-animations mocked-wpcom-api -ui_testing -mocks-port 8282`, plus the feature's
  `launchArgs` from the feature map. Log in through "Login (from prologue)" in `.agents/references/screen-identifiers.md`:
  site address `http://localhost:8282`, email `t@wp.com`, password `pw`, any 6-digit 2FA code. The mocked store URL is `https://yourwoosite.com`.

For a mock server on another port, omit `mocked-wpcom-api` (it pins the API to 8282), pass `-mocks-port <port>`, and set
`SIMCTL_CHILD_wpcom-api-base-url=http://localhost:<port>/` through `env` on each launch, because the name has hyphens.
`-mocks-port` alone changes resource URLs, not the WordPress.com API endpoint.

In DEBUG, `-fake-receipt-printer <scenario>` replaces the Star printer with a scripted fake (scenarios in `FakePrinterScenario`). Other launch arguments are in `WooCommerce/Classes/System/ProcessConfiguration.swift`.

## Drive and check

Read the connected mobile-mcp tool schemas; names vary by server version. Before tapping, capture
`xcrun simctl io <UDID> screenshot <task-image-path>` and compare it with the MCP screenshot to confirm the device,
app and screen. If the MCP result shows another device, stop and report the mismatch. Refresh elements after typing.

For each matched feature, navigate with `.agents/references/screen-identifiers.md`, run its `interactions`
once to reach the screen, confirm the primary identifier, take a screenshot and check its `verifyElements`. A pass means the screen loaded with the
expected elements and no crash or error state.

Report each feature as pass, fail or unverified, with screenshot paths, missing elements and issues found.
Then `xcrun simctl terminate <UDID> com.automattic.woocommerce` and stop only a mock server this task started.

## Device helper problems

A timeout or connection error does not prove the device helper is missing. Check daemon health and client/server
versions, then retry a read-only device query. Install the helper only after a missing-helper response, with the
mobilecli version that matches the running daemon (`mobilecli agent install --help`, or
`npx -y mobilecli@<matching-version> agent install --help` when the CLI is absent). Do not restart a daemon that
other tasks use; report a version conflict instead.
