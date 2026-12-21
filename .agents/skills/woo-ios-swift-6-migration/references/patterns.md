# Recurring migration patterns

Check each pattern against the active compiler, SDK, deployment target and callers; toolchains change API isolation and feature availability. Named types are working examples in this repository.

## Timers and delayed work

For a repeating UI timer scheduled from main-actor code on the main run loop, document that guarantee and consider `MainActor.assumeIsolated` around its `@Sendable` callback body. An extra `Task { @MainActor in ... }` changes order: queued work can run after the timer stops.

For a one-shot timeout, store the task and inject the sleep function so tests control cancellation:

```swift
// On a @MainActor owner; sleep is an injected @Sendable async closure.
func startTimer() {
    timeoutTask?.cancel()
    timeoutTask = Task { [weak self, sleep] in
        do { try await sleep(.seconds(10)) } catch { return }
        guard !Task.isCancelled else { return }
        self?.onTimeout()
    }
}
```

Test timeout, cancellation after sleep returns, and restart by awaiting the task, not a fixed wait. For repeating async work, consider `AsyncTimerSequence` if the target already links swift-async-algorithms.

## Waiting for one Combine value

On Xcode 27.3, `publisher.values.first(where: { _ in true })` in a main-actor method produced transfer warnings for both the async publisher and the predicate. In `PushNotificationsManager.waitForDeviceToken()`, a `for await` loop that returns the first result kept iteration on the caller's actor. Keep the existing timeout operator and handle an empty sequence after the loop. Test a value delivered after registration starts as well as a value already available.

## Defaults

A shared `static let` of a non-`Sendable` type is global mutable state. For a stateless default, use a computed `static var` or an immutable value type. Before you replace a default that reads `UIScreen.main.bounds`, check every reader and presentation path: a zero or estimated size changes sheets, full-screen covers and root views. Prefer the measured container size passed to the presented view.

## Deinitialization

Check whether the compiler and deployment target support `isolated deinit` (SE-0371); a nonisolated deinit cannot touch actor-owned non-`Sendable` state.

- A token written once in init and read only in cleanup can take a temporary unsafe annotation, after checking aliases and removal behavior.
- To compare and clear shared state synchronously, consider `Synchronization.Mutex`; an async cleanup task changes when cleanup takes effect.
- For a UI change with only `Sendable` inputs, a main-actor task works if delay is acceptable; test ordering when a new instance replaces the old one.
- If an observer only needs release, stored-property destruction may be enough; confirm cancellation before removing explicit cleanup. A `deinit` that only cancels a `Set<AnyCancellable>` can go, because each `AnyCancellable` cancels on release; this also removes the "add '@preconcurrency'" warning for `Combine`.

## Isolation placement

- Isolate individual protocol requirements when only they need the main actor. Isolating the whole protocol changes conformer initialization and unrelated callers.
- A conformance in the primary declaration to a main-actor protocol infers main-actor isolation for the type; a conformance in an extension does not, and does not isolate its initializers. Rely on inference only when the protocol deliberately isolates every conformer; otherwise declare isolation on the owner.
- Helpers that inherit UIKit isolation but only read type metadata (for example reuse identifiers) can be `nonisolated` instead of changing callers.
- A function declared inside a closure does not inherit the closure's isolation. Mark nested functions that call main-actor API `@MainActor`, as in `JetpackSetupCoordinator.authenticateUserAndRefreshSite`.
- When an owner becomes main actor, remove only hops that crossed isolation. Inside `withCheckedThrowingContinuation` the body runs in the caller's isolation, so `Task { @MainActor in stores.dispatch(action) }` can become a direct call. Keep a `Task` that starts async work from a synchronous method; drop only its redundant `@MainActor`.
- A main-actor type conforming to a nonisolated protocol warns on the conformance. To isolate one conformer, use an isolated conformance (`extension WordPressMediaLibraryPickerDataSource: @MainActor WPMediaCollectionDataSource`). Objective-C requirements are nonisolated, so this is correct only if the framework calls on the main thread, as for `OrderEmailComposer` with `MFMailComposeViewControllerDelegate`. Otherwise keep methods nonisolated and hop inside. Types from the fenced `WordPressAuthenticator` target need wrappers, not new conformances.
- An isolated conformance does not isolate its witnesses for direct calls; add explicit isolation to each witness that touches actor state.
- A witness that also satisfies a nonisolated requirement of an app-owned protocol stays nonisolated while that protocol has nonisolated callers. Move the UI work into a `@MainActor static` helper that takes only `Sendable` values, entered through `Thread.isMainThread` plus `MainActor.assumeIsolated` with a `Task { @MainActor in }` fallback, as in `AuthenticationManager.presentSupport`.
- In a file you change that has `import WordPressAuthenticator`, replace it with targeted imports of the symbols used (`import struct WordPressAuthenticator.NavigateToRoot`), or remove it. This keeps the fenced dependency's remaining use visible.

## Closures

- When a UI wrapper stores callbacks supplied from a main-actor owner, type them `@MainActor @Sendable`. Pass a closure literal that calls the isolated method; a direct method reference is a non-`Sendable` function value and warns on conversion.
- When replacing a method reference with a literal, keep its strong `self` capture (`{ email in self.showPasswordUI(email: email) }`). `[weak self]` changes owner lifetime, for example when the owner's own lazy view model stores the closure.
- For a completion passed through a `@Sendable` Action completion from a main-actor owner, type it `@escaping @MainActor @Sendable () -> Void`. It can still capture main-actor state such as a navigation controller. Pass it along; do not store it (`PostSiteCredentialLoginChecker`).
- UI button actions typed `@MainActor @Sendable () -> Void` can capture non-`Sendable` values from a main-actor literal. A plain `() -> Void` local or parameter passed on still warns, as does a closure returned from `Optional.map` unless its return type is written out (`map { x -> @MainActor @Sendable () -> Void in ... }`). Code that unpacks these into a plain `() -> Void` must be main actor.
- If a `@Sendable` closure captures a generic SwiftUI view, capture only the `Sendable` dependencies. For Combine callbacks, check the scheduler.
- When a remote strengthens a completion to `@MainActor @Sendable`, propagate `@Sendable` through action cases and forwarding helpers; declaration-level `@preconcurrency` does not suppress the warning when a Swift 5 caller forwards a non-`Sendable` closure. Keep main-actor isolation at the delivery boundary only.

- Isolation spreads from a view model to its owners, not to the types it creates. A nonisolated owner that creates a main-actor view model in a lazy property or factory, or calls its members, fails to compile. Before the first build, find the owners of each type you isolate and isolate them in the same change; then remove member-level `@MainActor` that the type-level attribute makes redundant.
- A main-actor view calling an async requirement on a generic view model (`try await viewModel.confirmAcceptance()` in `CarrierTermsView`) warns `sending 'self.viewModel' risks causing data races`. If only views use the protocol, isolate it and mark its conformers `@MainActor`. For a feature-local delegate protocol (`ShippingLabelPackageSelectionDelegate`), isolate the protocol and its caller. Use an isolated conformance only when the protocol is shared outside the change.
- Do not pass a main-actor method reference through a ternary into an optional plain closure (`onTap: flag ? learnMore : nil`). The default build accepts it, but under complete checking Xcode 27.2 stops with `failed to produce diagnostic for expression`, which fails the Strict Concurrency Baseline Guard measurement for every branch containing it. Write `flag ? { learnMore() } : nil` (`ItemListView`, `POSOnboardingGuideView`).

## Initializers and default arguments

- A view model constructed by nonisolated coordinators cannot be `@MainActor` at the type, because a synchronous call to its isolated init is an error. Isolate the members views call. Type factory closures `@MainActor @Sendable` so the default stays a `static let` (`AuthenticationManager.SiteCredentialLoginUseCaseFactory`).
- Explicit initializers of a main-actor type are main actor in every build. The implicit `init()` is main actor in the default Swift 5 build, but under complete checking and Swift 6 mode it stays nonisolated when every stored property initializer is nonisolated, so the guard misses those callers and the default build fails.
- If an actor-isolated default argument fails in a supported configuration, default to `nil` and construct inside the isolated body. Complete checking accepts isolated default arguments that the default Swift 5 build rejects. When a type or mock becomes main actor, search for default arguments that construct it (`= MockJetpackConnectionService()`).
- Do not use a `nonisolated init` on a global-actor class to avoid changing callers: each assignment of a non-`Sendable` stored property warns.
- A stateless implementation can provide a `nonisolated` async witness for an isolated requirement if its dependencies control concurrent access. Check direct calls to the concrete type separately.
- Do not use `DispatchQueue.main.sync` from an initializer that can run inside a lazy static service initializer: a background caller holding the static init lock deadlocks with a main thread waiting for the same value. Initialize with a safe fallback and queue an async main-actor refresh; test construction off-main while main waits synchronously.

## Framework callbacks and payloads

- For a camera delegate, submit frames and delayed samples on the same serial queue. Cancel pending submissions when the camera changes or the view disappears. A Vision request can already be running, so check the capture generation again before delivering its result on the main actor (`CodeScannerViewController`).
- Check each UIKit lifecycle or Objective-C callback separately. Use `MainActor.assumeIsolated` only if the framework guarantees main delivery, such as a documented main-queue notification. For app-owned protocols, declare compiler-checked isolation. `assumeIsolated` reached from a nonisolated requirement adds a `sending` warning per captured value.
- If a nonisolated requirement on the main thread must call main-actor methods on its non-`Sendable` owner before the owner can be isolated, alias it in a local `nonisolated(unsafe) let manager = self` and capture the alias in the `assumeIsolated` closure (`weak let` only where the code captured `[weak self]`). Comment on the missing contract and the issue that removes it. Do not add a wrapper type that holds the owner: it still needs unsafe storage, adds an initialization-order rule and hides each unchecked use (`StatsStoreV4`, `DefaultStoresManager`).
- Inside a callback, extract the `Sendable` IDs, values or validated `Data` before crossing actors or creating child tasks. Keep non-`Sendable` models and type-erased containers where they are. Use `RequestParameterValue` for network parameters; `[String: Any]` is not safe to send.

## Test isolation

- XCTest's `setUp() async throws` and `tearDown() async throws` overrides take the class's isolation, so in a `@MainActor` class they can call main-actor API directly (`CardPresentPaymentStoreTests`).
- The synchronous `setUp()`, `setUpWithError()`, `tearDown()` and `tearDownWithError()` stay nonisolated in a `@MainActor` class; main-actor calls there warn under complete checking. Swift 6 mode rejects `@MainActor` on these overrides. If setup must stay synchronous (for example XCUI typing), wrap it in `MainActor.assumeIsolated` using only local values and return the fixture: `navigationController = MainActor.assumeIsolated { ...; return navigationController }` (`JetpackSetupCoordinatorTests`).
- Synchronous overrides that assign the suite's stored properties warn once per assignment. Replace implicitly unwrapped properties with `private lazy var` fixtures and remove the overrides (`WPComConnectionSetupHandlerTests`). Prefer lazy over a stored initializer when construction has side effects, such as `SessionManager.makeForTesting()` writing shared defaults, because XCTest creates every test instance before the first test runs.
- A class-level `@MainActor` subclass of a nonisolated Swift superclass compiles in Swift 6 mode if it overrides nothing; the UI test screen objects use this with `ScreenObject`. Their callers in Swift 5 targets must become `@MainActor` in the same change.
- When the type under test is an actor, do not make the suite `@MainActor`; make its mocks actors.
- Keep tests that run work in parallel on purpose (`concurrentPerform`, `async let`, `TaskGroup`) nonisolated and protect shared state with a lock.
- TestKit's `await until { }` is nonisolated, so passing it a closure over main-actor state warns twice. Use `waitUntil` in synchronous tests and `waitOnMainActor(until:)` from `WooCommerceTests/Testing` in async tests.
- If a test waits for main-queue work with `DispatchQueue.main.async` and an expectation, and the code updates synchronously on the main thread, make the test `@MainActor` and read the state directly.
- Construct UI fixtures inside a main-actor test or factory. Use computed fixtures for per-test mutable values; keep immutable `Sendable` fixtures shared when identity or timestamps must stay constant.
- A `static let` fixture of a non-`Sendable` type (Hardware's `Charge`) warns and adds an "add '@preconcurrency'" warning; a computed `static var` removes both.
- `#expect(throws: Never.self) { #expect(try result.get() == expected) }` does not compile; bind `let value = try result.get()` first.
- "cannot use struct 'Site' in a property declaration ... 'NetworkingCore' was not imported by this file" is fixed with `import struct NetworkingCore.Site`.

## Mocks

- When a protocol becomes `@MainActor`, its mocks infer main-actor isolation; add `@MainActor` to the mock class and to synchronous XCTest methods that set mock properties, and remove now-unneeded `@preconcurrency` on mock conformances.
- When a protocol gains `Sendable` or a generic gains a constraint (`func f<T: Sendable>`), update every production and test conformer in the same change. A conformer that keeps `func f<T>` still compiles and then warns in its body.
- A mock of a nonisolated protocol that defers completions with `DispatchQueue.main.async` warns per capture. If every caller is on main, make the mock `@MainActor` with an isolated conformance (`: @MainActor CardReaderService`), replace dispatch with `Task { @MainActor in }` and `try? await Task.sleep(for:)`, and make suites that use it `@MainActor` (`MockCardReaderService`, `MockNotificationsRemote`). Trace how the store calls the mock first: Combine sinks and `flatMap` run on the emitting thread.
- For a mutable mock of a `Sendable` protocol, use the first that fits:
  1. A `@MainActor` class, when every requirement is `async` with `Sendable` arguments and results. Make its suites `@MainActor` unless they test an actor or run parallel work.
  2. An `actor`, when tests can `await` reads; tests set stubs through methods.
  3. A `Mutex<State>`, for synchronous requirements, non-`Sendable` arguments or results (`POSCart`, `OrderNote` warn as `NonSendableInAsyncConformanceOrOverride` on isolated witnesses), or suites that must stay nonisolated.
- With a lock, protect whole operations (a locked getter plus setter does not make a dictionary update atomic), return snapshots, and invoke copied callbacks after releasing the lock. A spy can keep state in `Mutex<State>` behind `@dynamicMemberLookup` constrained to `T: Sendable`; recorded arguments must be `Sendable` (`MockPOSOrderService`, `MockPOSOrdersRemote`; main-actor examples `MockPOSPINAuthenticator`, `MockReceiptService`, `MockPOSReceiptsRemote`).
- To check intermediate state of a main-actor `@Observable` property, use the mock callback hook from `Modules/Tests/AGENTS.md`, and assert the hook ran. Do not use `withObservationTracking` with `assumeIsolated` or a `@Sendable` helper; a `Task`-based recorder misses states (`PointOfSaleOrderControllerTests`).
- When you replace test coordination, keep operations overlapping so duplicate requests, progress and cancellation are still tested. A main-actor annotation alone does not prove a concurrent mock is safe.
- `StorageManagerType` refines `Sendable`, so `any StorageManagerType & Sendable` is the same type. A `Store` subclass init with either spelling overrides `Store.init` and needs `override` (`StatsStoreV4`). When a slice strengthens a widely used protocol, search for compositions such as `& Sendable` and rebuild on latest trunk before merging.

## Open base classes and locks

- Swift checks `Sendable` only on a `final` class whose superclass is `NSObject` or nothing. An `open` base such as `Remote` can only be `@unchecked Sendable`, and subclasses inherit it unchecked. List every subclass's stored properties and fix each `var` or non-`Sendable` value in the same change. Make the base's own properties `Sendable` `let`s and replace `var` test seams with an internal initializer.
- For new locked state, use `Mutex` from `Synchronization` (iOS 18 target); its `withLock` moves `sending` values, so the compiler checks what enters the lock (`OrderDurationRecorder`).
- `NetworkingCore` and `WooFoundationCore` also build for watchOS 9, where `Mutex` (watchOS 11) is unavailable; use `OSAllocatedUnfairLock`, with `uncheckedState:` and `withLockUnchecked` for non-`Sendable` state such as `AnyCancellable`. Create a Combine subscription outside the lock, because a publisher can emit synchronously on subscribe. For non-`Sendable` closures, use an `NSLock` with a private `var`, `@unchecked Sendable` and a comment.
- If a checked `Sendable` provider serializes a third-party service without annotations, keep the unchecked part smaller than the provider: only the immutable service reference and queued operation go in documented `@unchecked Sendable` containers. Route every access through the serial executor, and make completions it invokes `@Sendable`.

## Module flips and public constants

- A public struct or enum gets no implicit `Sendable`; each `static let` of it warns. Declare `Sendable` on the type (`ColorStudio`, `CurrencySettings.CurrencyPosition`).
- The copied `Logging.swift` files read `CocoaLumberjackSwift.dynamicLogLevel`, a global `var` that Swift 6 mode cannot reference. Make `defaultDebugLevel` a `let` set to `.all` and remove unused `resetDefaultDebugLevel`. A module that logs at debug or verbose level needs a threshold decision before the flip.
- A `static let` Combine subject shared by all instances warns. If isolating it would move public API to the main actor, post a private `Notification.Name`, map `NotificationCenter.default.publisher(for:)` to `Void` and use `.merge(with: Just(()))` for the initial value. `.prepend(())` subscribes after the initial delivery and misses a save triggered during it (`GeneralAppSettingsStorage`).
- Before you protect a debug-only static test seam, search for callers including `@testable` imports; a seam with no callers is removed, not locked.
