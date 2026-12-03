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
        while gate.joinedCallers < 1 {
            await Task.yield()
        }
        gate.finish(key: "site", with: .success(()))

        // Then
        let result = try #require(await joined)
        #expect((try? result.get()) != nil)
    }

    @Test func test_join_when_the_running_creation_fails_then_gets_the_error() async throws {
        // Given
        let gate = ApplicationPasswordCreationGate()
        _ = await gate.join(key: "site")

        // When
        async let joined = gate.join(key: "site")
        while gate.joinedCallers < 1 {
            await Task.yield()
        }
        gate.finish(key: "site", with: .failure(CreationError()))

        // Then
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
}
