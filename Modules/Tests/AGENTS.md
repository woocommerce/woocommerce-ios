# Module test patterns

General test conventions (Swift Testing for new files, naming, Given/When/Then, mocks, `performAndSave`) are in `.agents/rules/testing.md`. This file covers async patterns for Swift Testing.

## Wait for a mock call

```swift
await withCheckedContinuation { continuation in
    cardPresentPaymentService.onCollectPaymentCalled = {
        continuation.resume()
    }

    // When
    cardPresentPaymentService.connectedReader = .init(name: "Reader", batteryLevel: 0.7)
}
```

## Observe intermediate state with `confirmation()`

```swift
await confirmation() { confirmation in
    catalogService.onLoadCatalogCalled = {
        #expect(sut.isLoading == true)
        confirmation()
    }

    // When
    await sut.loadCatalogData()
}
```

## Wait for an `@Observable` property

```swift
// In a @MainActor test. When
sut.load()

// onChange fires once, so observe again after each change; intermediate states would otherwise hang the test.
while sut.observedState != .loaded {
    await withCheckedContinuation { continuation in
        withObservationTracking {
            _ = sut.observedState
        } onChange: {
            // willSet semantics: read the new value on the next main-actor turn.
            Task { @MainActor in continuation.resume() }
        }
    }
}
```

## Mock callback hooks

To assert or mutate state while the SUT awaits a mock, have the mock call a hook inside its body before it returns:

```swift
final class MockRefundsService: RefundsServiceProtocol {
    var resultToReturn: [Refund] = []
    var onLoadCalled: (@MainActor (Order) -> Void)?

    @MainActor
    func load(for order: Order) async throws -> [Refund] {
        onLoadCalled?(order)
        return resultToReturn
    }
}
```

When the SUT is `@MainActor`, mark the hook and the mock method `@MainActor` so the call stays on one actor: no `Task`, no continuation, no race. If the hook needs async work, type it `(@MainActor () async -> Void)?` and `await` it.

Do not build mocks that suspend on one continuation and signal readiness through a second (`awaitX`/`resumeX`). The two are written and read on different actors, so `resumeX` can run before the suspension continuation is stored and the test hangs. Use a hook.

## Time limit

Add `@Suite(.timeLimit(.minutes(5)))` to suites that use continuations, hooks or `withObservationTracking`, so a hang fails one test instead of the CI job. `.timeLimit` accepts only minutes, and one minute is too tight for the slowest legitimate tests such as Core Data migrations.
