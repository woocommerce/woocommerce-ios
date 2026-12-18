---
name: build
description: Build the WooCommerce iOS project
user-invocable: true
allowed-tools: "Bash, Read, Grep"
---

Pick a device with `/simulator`, then build with the Fastlane lane, which uses the checkout's `DerivedData`:
```bash
bundle exec fastlane build_for_testing device:"<simulator-name>"
```

To keep a console log, write it to a task directory and keep `pipefail`, because a successful `tee` hides a failed build:
```bash
set -o pipefail
mkdir -p .agent-artifacts
TASK_ARTIFACTS="$(mktemp -d "$PWD/.agent-artifacts/build.XXXXXX")"
bundle exec fastlane build_for_testing device:"<simulator-name>" 2>&1 | tee "$TASK_ARTIFACTS/build.log"
```

Report success only when the command exits 0. Install and launch from the same build's products; if launch reports a missing framework, follow `.agents/rules/verification.md`.

- `Cannot find type` after adding a `GeneratedCopiable`/`GeneratedFakeable` conformance: run `bundle exec rake generate`.
- `Unable to find a device matching`: pick another device with `/simulator` and retry.
