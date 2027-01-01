# Runtime boundaries

## Switching a target to Swift 6

Switch a target only when requested, and only when the module and its test target have zero warnings under complete checking. Swift 6 mode is still stricter than `SWIFT_STRICT_CONCURRENCY=complete` (for example it rejects a `#file` default passed to a `#filePath` parameter), so build in Swift 6 mode and fix what appears before you report the target ready.

For a package target, set `swiftLanguageMode(.v6)` in `Modules/Package.swift`; for an Xcode target, `SWIFT_VERSION = 6`. Keep the package tools version at 6.0: 6.2 broke explicitly built module dependencies on CI.

Zero warnings do not prove safe execution. A closure can inherit actor isolation that a legacy producer does not honor; ExPlat once called a main-actor-inherited completion on a URLSession queue and crashed login. Check third-party, Objective-C, delegate and notification callbacks, verify the actual callback path in the app, and add a test that invokes the completion from a supported background context. If the producer can call from another executor, declare the closure `@Sendable`, pass only safe values through a continuation and update actor state after the `await`. `@Sendable` does not choose a delivery queue.

## Compiler and runtime coverage

The CI compiler can crash where a local one does not, a crash prints no source diagnostic, and the build stops at the first one. Some crashes happen only in optimized archives, so Debug and the guard can pass. Validate isolation changes on the `.xcode-version` toolchain with a Debug build, an optimized archive and the full test run, and read the full archive log. If the compiler crashes emitting an async Objective-C delegate method, implement the completion-handler form; `nonisolated` alone does not help.

Test new concurrency runtime features on the oldest supported runtime, the CI runtime and a current OS. `isolated deinit` crashed on iOS 18.4–18.6 but worked on iOS 26; recheck on the active toolchain rather than banning the feature.

For shared source files, find every target that compiles them (app, widgets, Watch, tests), check each conditional-compilation branch, build each with its own platform and language settings, and explain isolation that differs by target.

## Callback-to-async changes

Keep synchronous paths, immediate return values, retry counts and capture lifetime unchanged. A new task can start later than the original code, so prevent duplicate requests at the entry point. Changing a strong capture to weak can stop completion UI from appearing, and an async instance method retains its owner until it returns.

Replacing `@Published` with a subject can change what subscribers read during a callback; test delivery order.

Cancellation handlers can run outside the owner's actor. Keep cancellation entry points callable from there, and stop old attempts from affecting new work, also after the owner moves to the main actor.
