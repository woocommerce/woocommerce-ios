import Testing
@testable import NetworkingCore

@Suite("ApplicationPasswordCreationGate", .timeLimit(.minutes(5)))
struct ApplicationPasswordCreationGateTests {
    private struct CreationError: Error {}

    @Test func test_join_when_no_creation_is_running_then_returns_nil_so_the_caller_creates() async {
        // Given
        let gate = ApplicationPasswordCreationGate()

        // When
        let result = await gate.join(key: "site")

        // Then
        #expect(result == nil)
    }

    @Test func test_join_when_a_creation_is_running_then_waits_for_it_and_gets_its_success() async throws {
        // Given
        let gate = ApplicationPasswordCreationGate()
        _ = await gate.join(key: "site")

        // When
        async let joined = gate.join(key: "site")
        let didJoin = await gate.waitForJoinedCallers()
        gate.finish(key: "site", with: .success(()))

        // Then
        #expect(didJoin)
        let result = try #require(await joined)
        #expect((try? result.get()) != nil)
    }

    @Test func test_join_when_the_running_creation_fails_then_gets_the_error() async throws {
        // Given
        let gate = ApplicationPasswordCreationGate()
        _ = await gate.join(key: "site")

        // When
        async let joined = gate.join(key: "site")
        let didJoin = await gate.waitForJoinedCallers()
        gate.finish(key: "site", with: .failure(CreationError()))

        // Then
        #expect(didJoin)
        let result = try #require(await joined)
        #expect(throws: CreationError.self) { try result.get() }
    }

    @Test func test_join_when_a_creation_for_another_key_is_running_then_returns_nil() async {
        // Given
        let gate = ApplicationPasswordCreationGate()
        _ = await gate.join(key: "site-1")

        // When
        let result = await gate.join(key: "site-2")

        // Then
        #expect(result == nil)
    }

    @Test func test_join_when_the_previous_creation_finished_then_returns_nil_again() async {
        // Given
        let gate = ApplicationPasswordCreationGate()
        _ = await gate.join(key: "site")
        gate.finish(key: "site", with: .success(()))

        // When
        let result = await gate.join(key: "site")

        // Then
        #expect(result == nil)
        #expect(gate.joinedCallers == 0)
    }

    @Test func test_hasSucceeded_when_a_creation_for_the_key_succeeded_after_the_instant_then_returns_true() async {
        // Given
        let gate = ApplicationPasswordCreationGate()
        let instant = ContinuousClock.now
        _ = await gate.join(key: "site")

        // When
        gate.finish(key: "site", with: .success(()))

        // Then
        #expect(gate.hasSucceeded(key: "site", since: instant))
        #expect(gate.hasSucceeded(key: "other-site", since: instant) == false)
    }

    @Test func test_hasSucceeded_when_the_creation_failed_or_finished_before_the_instant_then_returns_false() async {
        // Given
        let gate = ApplicationPasswordCreationGate()
        _ = await gate.join(key: "site")
        gate.finish(key: "site", with: .success(()))
        let instant = ContinuousClock.now
        _ = await gate.join(key: "site")

        // When
        gate.finish(key: "site", with: .failure(CreationError()))

        // Then
        #expect(gate.hasSucceeded(key: "site", since: instant) == false)
    }
}

extension ApplicationPasswordCreationGate {
    /// Waits until `count` callers have joined a running creation.
    /// Returns `false` after `timeout`, so a test that expects a caller to join fails instead of waiting forever.
    func waitForJoinedCallers(_ count: Int = 1, timeout: Duration = .seconds(1)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while joinedCallers < count {
            guard ContinuousClock.now < deadline else {
                return false
            }
            await Task.yield()
        }
        return true
    }
}
