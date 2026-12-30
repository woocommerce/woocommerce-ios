import Foundation
import Testing
@testable import WooCommerce

struct PendingAuthFlowStorageTests {

    private let storageKey = "pendingMagicLinkFlow"

    private func makeUserDefaults() -> UserDefaults {
        let suiteName = UUID().uuidString
        return UserDefaults(suiteName: suiteName)!
    }

    /// Helper to store a flow with a specific timestamp directly in UserDefaults
    /// This mirrors the internal StoredFlow structure used by PendingAuthFlowStorage
    private func storeFlow(_ flow: PendingAuthFlow, timestamp: Date, in userDefaults: UserDefaults) {
        let stored = PendingAuthFlowStorage.StoredFlow(flow: flow, timestamp: timestamp)
        userDefaults.set(try? JSONEncoder().encode(stored), forKey: storageKey)
    }

    /// Helper to read the stored flow data from UserDefaults
    private func readStoredFlow(from userDefaults: UserDefaults) -> (flow: PendingAuthFlow, timestamp: Date)? {
        guard let data = userDefaults.data(forKey: storageKey),
              let stored = try? JSONDecoder().decode(PendingAuthFlowStorage.StoredFlow.self, from: data) else {
            return nil
        }
        return (stored.flow, stored.timestamp)
    }

    // MARK: - current

    @Test func current_returns_nil_when_nothing_is_stored() {
        // Given
        let userDefaults = makeUserDefaults()
        let storage = PendingAuthFlowStorage(userDefaults: userDefaults)

        // When
        let result = storage.current

        // Then
        #expect(result == nil)
    }

    @Test func current_returns_jetpackSetup_when_stored() {
        // Given
        let userDefaults = makeUserDefaults()
        let storage = PendingAuthFlowStorage(userDefaults: userDefaults)
        storage.updateCurrentFlow(.jetpackSetup(requestedAccount: "test@example.com"))

        // When
        let result = storage.current

        // Then
        #expect(result == .jetpackSetup(requestedAccount: "test@example.com"))
    }

    @Test func current_returns_nil_when_flow_is_expired() {
        // Given
        let userDefaults = makeUserDefaults()
        let storage = PendingAuthFlowStorage(userDefaults: userDefaults)

        // Store an expired flow (16 minutes ago, expiration is 15 minutes)
        let expiredDate = Date().addingTimeInterval(-16 * 60)
        storeFlow(.jetpackSetup(requestedAccount: "test@example.com"), timestamp: expiredDate, in: userDefaults)

        // When
        let result = storage.current

        // Then
        #expect(result == nil)
    }

    @Test func current_returns_flow_when_not_expired() {
        // Given
        let userDefaults = makeUserDefaults()
        let storage = PendingAuthFlowStorage(userDefaults: userDefaults)

        // Store a flow that is not expired (5 minutes ago)
        let recentDate = Date().addingTimeInterval(-5 * 60)
        storeFlow(.jetpackSetup(requestedAccount: "test@example.com"), timestamp: recentDate, in: userDefaults)

        // When
        let result = storage.current

        // Then
        #expect(result == .jetpackSetup(requestedAccount: "test@example.com"))
    }

    @Test func current_clears_storage_when_expired() {
        // Given
        let userDefaults = makeUserDefaults()
        let storage = PendingAuthFlowStorage(userDefaults: userDefaults)

        // Store an expired flow
        let expiredDate = Date().addingTimeInterval(-16 * 60)
        storeFlow(.jetpackSetup(requestedAccount: "test@example.com"), timestamp: expiredDate, in: userDefaults)

        // When
        _ = storage.current

        // Then
        #expect(userDefaults.data(forKey: storageKey) == nil)
    }

    @Test func test_current_when_saved_by_a_previous_app_version_without_an_account_then_returns_nil() throws {
        // Given
        struct PreviousStoredFlow: Encodable {
            let flow = "jetpackSetup"
            let timestamp = Date()
        }
        let userDefaults = makeUserDefaults()
        let storage = PendingAuthFlowStorage(userDefaults: userDefaults)
        userDefaults.set(try JSONEncoder().encode(PreviousStoredFlow()), forKey: storageKey)

        // When
        let result = storage.current

        // Then
        #expect(result == nil)
    }

    // MARK: - updateCurrentFlow

    @Test func updateCurrentFlow_stores_flow_with_current_timestamp() {
        // Given
        let userDefaults = makeUserDefaults()
        let storage = PendingAuthFlowStorage(userDefaults: userDefaults)
        let beforeUpdate = Date()

        // When
        storage.updateCurrentFlow(.jetpackSetup(requestedAccount: "test@example.com"))

        // Then
        let afterUpdate = Date()
        let storedFlow = readStoredFlow(from: userDefaults)
        #expect(storedFlow != nil)
        #expect(storedFlow?.flow == .jetpackSetup(requestedAccount: "test@example.com"))
        #expect(storedFlow!.timestamp >= beforeUpdate)
        #expect(storedFlow!.timestamp <= afterUpdate)
    }

    @Test func updateCurrentFlow_overwrites_previous_flow() {
        // Given
        let userDefaults = makeUserDefaults()
        let storage = PendingAuthFlowStorage(userDefaults: userDefaults)
        storage.updateCurrentFlow(.jetpackSetup(requestedAccount: "previous@example.com"))

        // When
        storage.updateCurrentFlow(.jetpackSetup(requestedAccount: "test@example.com"))

        // Then
        let result = storage.current
        #expect(result == .jetpackSetup(requestedAccount: "test@example.com"))
    }

    // MARK: - clear

    @Test func clear_removes_stored_flow() {
        // Given
        let userDefaults = makeUserDefaults()
        let storage = PendingAuthFlowStorage(userDefaults: userDefaults)
        storage.updateCurrentFlow(.jetpackSetup(requestedAccount: "test@example.com"))

        // When
        storage.clear()

        // Then
        #expect(storage.current == nil)
        #expect(userDefaults.data(forKey: storageKey) == nil)
    }

    @Test func clear_succeeds_when_nothing_is_stored() {
        // Given
        let userDefaults = makeUserDefaults()
        let storage = PendingAuthFlowStorage(userDefaults: userDefaults)

        // When/Then - should not throw
        storage.clear()

        #expect(storage.current == nil)
    }
}
