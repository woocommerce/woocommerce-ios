import Testing
import Synchronization
@testable import NetworkingCore

@Suite("ApplicationPasswordCreationGate", .timeLimit(.minutes(5)))
struct ApplicationPasswordCreationGateTests {
    private struct CreationError: Error {}

    @Test func test_run_when_two_callers_need_the_same_key_then_creates_once_and_shares_the_result() async {
        // Given
        let gate = ApplicationPasswordCreationGate()
        let createCount = Mutex(0)
        // Whichever caller creates waits until the other has joined, so the two calls overlap.
        let create: @Sendable () async throws -> Void = {
            createCount.withLock { $0 += 1 }
            while await gate.joinedCallers < 1 {
                await Task.yield()
            }
        }

        // When
        async let first = gate.run(key: "site", create: create)
        async let second = gate.run(key: "site", create: create)
        let results = await [first, second]

        // Then
        #expect(createCount.withLock { $0 } == 1)
        #expect(results.filter { $0.created }.count == 1)
        #expect(results.allSatisfy { (try? $0.result.get()) != nil })
    }

    @Test func test_run_when_the_shared_creation_fails_then_both_callers_get_the_error() async {
        // Given
        let gate = ApplicationPasswordCreationGate()
        let create: @Sendable () async throws -> Void = {
            while await gate.joinedCallers < 1 {
                await Task.yield()
            }
            throw CreationError()
        }

        // When
        async let first = gate.run(key: "site", create: create)
        async let second = gate.run(key: "site", create: create)
        let results = await [first, second]

        // Then
        #expect(results.allSatisfy { (try? $0.result.get()) == nil })
    }

    @Test func test_run_when_a_creation_for_another_key_is_running_then_creates_separately() async {
        // Given
        let gate = ApplicationPasswordCreationGate()
        let otherKeyCreated = Mutex(false)

        // When
        let outcome = await gate.run(key: "site-1") {
            let otherOutcome = await gate.run(key: "site-2") {}
            otherKeyCreated.withLock { $0 = otherOutcome.created }
        }

        // Then
        #expect(outcome.created)
        #expect(otherKeyCreated.withLock { $0 })
    }

    @Test func test_run_when_the_previous_creation_finished_then_creates_again() async {
        // Given
        let gate = ApplicationPasswordCreationGate()
        let createCount = Mutex(0)
        let create: @Sendable () async throws -> Void = {
            createCount.withLock { $0 += 1 }
        }
        _ = await gate.run(key: "site", create: create)

        // When
        let outcome = await gate.run(key: "site", create: create)

        // Then
        #expect(outcome.created)
        #expect(createCount.withLock { $0 } == 2)
    }
}
