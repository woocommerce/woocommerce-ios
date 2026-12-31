---
name: woo-ios-swift-6-migration
description: Diagnose and fix Swift strict-concurrency warnings in WooCommerce iOS. Use for Swift 6 migration, actor-isolation changes, and Sendable diagnostics in this repository.
user-invocable: true
allowed-tools: "Bash, Read, Write, Edit, Grep, Glob"
---

# WooCommerce iOS Swift 6 migration

Make small changes in the requested scope. For diagnosis or review requests, read the code without changing it. Change the Swift language mode or target scope only when requested.

## Measure

Before you analyze warnings, check the Xcode and Swift versions, language mode, strict-concurrency level, default actor isolation and upcoming features of the affected targets.

- The strict-concurrency level comes from the `xcodebuild` command line, then target settings, then project settings. Swift package targets ignore Xcode settings and read only the command line or `swiftSettings` in `Modules/Package.swift`, so pass `SWIFT_STRICT_CONCURRENCY=complete` on the command line or package targets are not measured.
- The command-line value also overrides target fences. `WordPressAuthenticator` keeps a trailing `-strict-concurrency=minimal` in `OTHER_SWIFT_FLAGS` for this reason; do not change it. It is fenced on purpose, and the CI compiler crashes while formatting one of its diagnostics under complete checking.
- Do not set `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` on a whole target. On the pinned toolchain it crashes the compiler, Release-Alpha archive optimization and XCTest (`swift_task_deinitOnExecutorMainActorBackDeploy`), and its counts are not comparable. Use explicit `@MainActor`, `nonisolated` and `Sendable`.
- The toolchain in `.xcode-version` is authoritative. Another local Xcode gives a different warning set; label local counts as local.

Read the script before changing its settings. For workspace measurements, leave `STRICT_CONCURRENCY_DERIVED_DATA` unset so the script creates fresh DerivedData and removes it on exit. The script prints the build log path at startup. Copy that log into `"$task_dir"` alongside the JSON.

```bash
mkdir -p .agent-artifacts
task_dir=$(mktemp -d .agent-artifacts/swift6.XXXXXX)
Scripts/StrictConcurrency/count-warnings.sh "$task_dir/before.json"
```

For a smaller scope, select the affected scheme and an available simulator. Check disk space before large builds. Run `build-for-testing` with `SWIFT_STRICT_CONCURRENCY=complete` from the checkout root. Pass `-derivedDataPath "$PWD/DerivedData/strict-before"` for the before build and `-derivedDataPath "$PWD/DerivedData/strict-after"` for the after build. Reuse these folders within the task. Each worktree has its own folders, which are removed with the worktree.

To iterate on one package target in seconds:

```bash
PLATFORM=$(xcrun --sdk iphonesimulator --show-sdk-platform-path)
swift build --package-path Modules --target UITestsFoundation \
  --scratch-path "$PWD/DerivedData/strict-spm" --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
  --triple arm64-apple-ios18.0-simulator -Xswiftc -F -Xswiftc "$PLATFORM/Developer/Library/Frameworks" \
  -Xswiftc -strict-concurrency=complete
```

This does not compile the Xcode targets that consume the module, so finish with a scheme build before you report. Keep `--scratch-path` under `DerivedData/`, which `.swiftlint.yml` excludes. Avoid other repository paths, including `.agent-artifacts/`. The app's SwiftLint build phase scans package checkouts outside excluded folders, and their violations can fail the build.

Compare before and after with the same scope and settings, by target, repository-relative file and diagnostic text, without line numbers but with occurrence counts. First remove repeated output for the same line and column. An incremental log omits unchanged files, so use a clean build or confirm every measured file compiled. Never use a partial build to measure the workspace or update its baseline. The baseline guard is advisory and counts every Swift warning, including ones already on trunk; check the base result before you blame the change.

The app's SwiftLint build phase also lints Swift files under `.agent-artifacts/` and `Modules/build/` (compiler probes, generated resource accessors). `compare-baseline.sh` reports their warnings as regressions, but they do not exist on CI and are not part of the change. Do not merge the logs of several incremental builds: an earlier log keeps diagnostics for sources you have changed since, with old line numbers.

For a standalone compiler probe of a region-isolation diagnostic, use `swiftc -emit-sil -o /dev/null` with the same SDK, target, language mode and concurrency flags; on Xcode 27.2, `-typecheck` misses some of these warnings. The workspace build is still the measurement.

## Choose isolation

Start at the warning and decide which actor owns each value or operation:

| Ownership | Approach |
|---|---|
| UI, navigation or main-thread state | `@MainActor` on the owner or the requirement |
| Shared mutable state | An actor, or an existing owner that serializes access |
| Values passed between actors | `Sendable`, with safe stored values |
| Legacy dependency outside the scope | A narrow compatibility annotation with safety evidence |

Keep construction order, service lifetime, cancellation, retry, cached state and UI presentation unchanged.

- Isolation violations are errors at every strictness level: a synchronous call from nonisolated code to a same-module `@MainActor` member fails under `minimal` and Swift 5 too. Only `Sendable` diagnostics, calls to Objective-C main-actor API such as XCUI, and calls in synchronous XCTest `setUp`/`tearDown` are warnings. Change every nonisolated caller, tests included, in the same commit. Emit-module stops at the first error, so change the obvious callers together before you build.
- To change a shared contract, such as a widely used protocol or closure type, change it in place. Swift cannot overload on `@Sendable` alone, and the guard counts deprecation warnings, so do not add a parallel or deprecated API. Raise the affected baseline entries in the same PR with a reason.
- Some diagnostics mark an architectural boundary, for example "non-Sendable parameter type cannot be sent from caller of protocol requirement into main actor-isolated implementation". Stop and report the isolation decision to the user.
- If complete isolation needs a larger migration, use a narrow adapter whose isolation the compiler checks, and say when to remove it. Expand `ServiceLocator` or `StoresManager` only when the ownership change requires it.

References, read the one that applies:

- [Recurring patterns](references/patterns.md): timers, defaults, deinit, isolated conformances, closures, initializers, default arguments, framework callbacks, test isolation, fixtures, mocks, locks, module flips.
- [Session service boundaries](references/session-services.md): POS eligibility, session construction, publishers, request handlers, protocol witnesses, async remotes, Action completions.
- [Runtime boundaries](references/runtime-boundaries.md): language-mode switches, mixed Swift 5/6 callbacks, compiler crashes, OS runtimes, shared sources, callback-to-async changes.
- [UI regression evidence](references/ui-regression-proof.md): changes to geometry, presentation or visible timing.

For general concurrency guidance use the `swift-concurrency` skill if available, checked against the active toolchain.

## Compatibility annotations

`@preconcurrency`, `@unchecked Sendable` and `nonisolated(unsafe)` need evidence that every access path is safe; a `let` reference does not make the object thread-safe. Prefer an annotation on a declaration or conformance. Use `@preconcurrency import` only for third-party modules that have no usable concurrency contract, when a narrower annotation is not enough; never for this repository's modules. Do not add `@unchecked Sendable` to silence a diagnostic. Add a nearby comment naming the missing contract and when to remove the annotation, and state the remaining risk in the PR.

`@preconcurrency` on a conformance does not move execution to an actor: a synchronous protocol call can compile and then fail a runtime isolation check (SE-0423). Test the real protocol or callback path. `MainActor.assumeIsolated` checks the executor and does not move work; use it only where a documented contract guarantees main-actor execution.

## Done

- Zero warnings in the requested scope, and no new warning occurrences in files built under comparable conditions. Compare diagnostic text, not only counts: a lower total can hide new warnings in the same file or in callers. A new file must have zero warnings. Check the PR's "New build warnings detected" comment, which compares the default build with the merge base of the PR's base branch. In a stack, separate the parent PR's warnings.
- Build and test with default settings too: complete checking accepts code that the default Swift 5 build rejects, such as isolated default arguments.
- Lint, run affected module tests, and verify user flows when scheduling, navigation, lifecycle or visible timing changed, including flows outside the named feature that the isolation change touched.
- For a new race or cancellation test, remove the protecting code temporarily, confirm the test fails, then restore it.
- Before you report that no compatibility annotations or `assumeIsolated` were added, search the whole branch diff against the base.

Report the root cause, per-file warning counts before and after, new warnings, passed, failed and inconclusive checks, and each compatibility annotation with its removal condition.

## Baseline

- Update `Scripts/StrictConcurrency/baseline.json` from a clean local `count-warnings.sh` run, changing only entries for files the PR touches: lower or remove them, raise them only with a stated reason. Applying the whole local result would change unrelated entries, because the local toolchain differs from CI.
- When the CI guard reports, correct entries with `update-baseline.sh` and the guard's artifact, then check with `compare-baseline.sh`. The script treats missing files as zero, so input from a smaller scope removes unrelated entries.
- After a rebase conflict in `baseline.json`, take one side and rerun `update-baseline.sh` with a new artifact; do not merge counts by hand.
- `update-baseline.sh` only lowers counts. To reset inherited increases, copy a trunk artifact (or the reset PR's own) over `baseline.json` and expect equal totals from `compare-baseline.sh`.
- `.buildkite/commands/should-skip-job.sh` skips the guard for `.md`, `.txt` and `docs/`-only changes, so a commit meant to trigger CI must touch something else.

Update baselines, issues, PRs or remote branches only when the user asks.
