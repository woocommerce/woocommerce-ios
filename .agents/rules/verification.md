# Agent Verification

- `/snapshot` renders SwiftUI states to PNG for fast visual iteration.
- `/verify` builds, launches and drives the app on a simulator for flow-level evidence. It covers mobile-mcp setup, device-helper problems, mock launch arguments and the feature map.
- `/auto-login` logs a simulator into a live test store or WireMock fixtures.

## Local output paths

Run agent commands from the task's checkout root. Pass `-derivedDataPath "$PWD/DerivedData"` to direct
`xcodebuild` builds, tests and matching `-showBuildSettings` queries; Fastlane already uses this folder.
Keep one build writer per output folder and separate folders between worktrees.
At the end of the task, list each build output folder you created and its size. Offer to remove these folders and wait for approval before deleting them.

Save logs, screenshots, traces and test results in a unique directory under `.agent-artifacts/` (gitignored)
and keep them until the task's retention requirements are met. Tool-owned paths such as `fastlane/logs`,
`fastlane/test_output` and package `.build` folders stay valid. Explicit task or CI output paths take precedence.

## Simulator app dependencies

Install and launch the app and its runtime frameworks from the same successful build. If launch reports a
missing framework, pass that build's products and `PackageFrameworks` directories as
`SIMCTL_CHILD_DYLD_FRAMEWORK_PATH` on every launch, including relaunches. If matching products are missing,
build again instead of mixing artifacts from different builds.
