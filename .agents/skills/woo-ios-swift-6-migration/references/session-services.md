# Session service boundaries

For changes that connect app coordinators, Yosemite services or actors, and Storage or Networking, including POS eligibility.

## Construction and lifetime

Keep UI-facing entry points and requirements on the main actor, pass only `Sendable` values to and from the catalog actor, and configure the catalog actor before it evaluates eligibility. Check both session restore and sign-in before changing initialization order. A main-actor service that only stores `Sendable` dependencies can use a `nonisolated init` for synchronous session setup. Pass dependencies at setup instead of looking them up through `ServiceLocator`.

A type-erased Combine publisher does not retain its producer. If a service observes an app-owned state object, retain that object for the service lifetime or use a publisher from an object the session already retains; verify with a weak-reference test.

## Request handlers for non-Sendable owners

When a `@Sendable` callback captures a non-`Sendable` store, first try capturing only the `Sendable` dependencies, or a static helper. Choose by the existing lifetime contract:

- Direct dependency captures are simplest but can keep requests and writes alive after the store is released.
- Whole-store actor isolation fits only when the dispatcher requirements and callers support it; its async calls change ordering.
- A private `final` request handler holding immutable `Sendable` dependencies keeps the registration object out of concurrent callbacks without changing the store hierarchy. Use it when the lifetime requirement justifies another object, and name it for its work.
- An unchecked conformance on the store needs a safety argument for every inherited field.

Test release during an in-flight request and before a queued write, and preserve write, completion, error, retry and cancellation behavior. Weak ownership is not session cancellation: a serial write queue still accepts a write submitted after logout or storage reset, so use an explicit session-validity contract when work must stop there. Test logout and storage reset separately, including a late callback that writes after reset.

For delayed polling, inject a scheduler that takes an `@MainActor @Sendable` operation, capture the handler weakly in it, and test release before the first poll and before a queued write.

A remote's concrete `Sendable` conformance does not make its protocol existential `Sendable`. A `Sendable` protocol requires nonisolated mock conformances; for synchronous callback requirements, protect mock state with `Mutex`, snapshot under the lock and call completions after releasing it. Keep delayed delivery explicit in tests. If a response wrapper stays non-`Sendable`, capture its `Sendable` fields before the boundary instead of the envelope.

## Protocol witnesses

An async requirement with a default implementation can hide a missing actor witness, and a forwarding extension with the same name and labels can satisfy it by accident (default arguments do not make signatures differ). Give forwarding helpers a different label, such as `callerIsolation:`, forwarding to the required `isolation:` witness. Confirm that an incomplete conformer fails to compile and that calls through the protocol reach the concrete service.

## Async remote calls

Keep cancellation, discovery and retry when calling a legacy async remote; replacing an async Alamofire path with a callback adapter loses task cancellation.

An `isolation: isolated (any Actor)? = #isolation` parameter can pass caller isolation through Remote and Network APIs without declaring a mutable network object `Sendable`. It only moves warnings when an actor calls a non-`Sendable` service such as a `Remote` subclass: each onward call then warns with `sending`. Fix or report that root cause. `nonisolated(nonsending)` (SE-0461, Swift 6.2, also in Swift 5 mode) is another option, but it moves synchronous setup and decoding onto the caller's actor, so verify the execution change.

## Action completions

Add `@Sendable` to Yosemite Action completions one case at a time; explicit `@Sendable` closures are checked even under `minimal`. Use plain `@Sendable`, because `@MainActor @Sendable` makes nonisolated mock stubs fail. A `@Sendable` closure cannot mutate a captured `var`, so those callers need a lock or async code.

Use `@MainActor @Sendable` when the store already delivers every completion on the main actor to main-actor UI callers; make the tests and mock stubs that call them `@MainActor`. For a storage completion queued `on: .main`, add one private helper that passes `.main` and wraps the completion in `MainActor.assumeIsolated` (`BlazeStore`).

Callback isolation and argument ownership are separate contracts. For an immutable value model returned by a completion, prefer checked `Sendable` on the model and its stored values. Reserve `sending` for APIs that really transfer ownership, and compile every producer and caller first.

In a Swift 5 target, a completion typed only as `@MainActor` can still warn when storage captures it in a `@Sendable` closure. Use both attributes when the callback has main-actor delivery and crosses a sendable boundary. Check the caller that creates the closure too. `MainActor.assumeIsolated` checks the executor at runtime. The compiler can still report a transfer of a non-`Sendable` store or completion captured at a nonisolated dispatcher entry point.

Combine can run `receiveCancel` on the thread that releases the last `AnyCancellable`. A request can finish on the main queue and still cancel from a background thread. Trace both paths before adding `MainActor.assumeIsolated`. Keep a sendable cancellation result on its existing thread. When a consumer updates UI, check the current thread before moving that work to the main actor. Cover cancellation before the queued write and off-main cancellation at the app boundary.

When an existing XCTest passes a promise to a new `@Sendable` Action completion, use TestKit's `waitForCompletion` with a `Sendable` result. Mark async tests that exercise the main-thread dispatcher `@MainActor`. Preserve existing assertions about synchronous delivery or callback order.

## Transitional configuration

Before you add a public eligibility case or error for a missing service, check whether the missing-service branch writes to the eligibility cache and whether production configures the service before evaluation. If it does not cache and evaluation starts after configuration, an unclear diagnostic alone does not justify a new public state; report diagnostic improvements separately.
