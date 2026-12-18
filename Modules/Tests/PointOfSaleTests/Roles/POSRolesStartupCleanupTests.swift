import Foundation
import Synchronization
import Testing
@testable import PointOfSale

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct POSRolesStartupCleanupTests {
    @Test func test_cleanup_when_logged_out_then_clears_all_sites_and_preserves_recovery_reminder() async throws {
        // Given
        let storage = InMemoryPOSSecureStorage()
        for siteID in [Int64(123), 456] {
            try POSLocalPINStore(siteID: siteID, storage: storage, iterations: 1).setPIN("1111", for: .admin)
        }
        let suiteName = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: POSLockStateKey.key(for: 123))
        POSLockSettings(siteID: 123, userDefaults: defaults).update { $0.inactivityTimeout = .never }
        let reminderKey = "pos.pinRecovery.pendingSetupReminders"
        defaults.set(Data("reminder".utf8), forKey: reminderKey)
        let cleanup = POSRolesStartupCleanup(deletePINs: { try storage.removeAll(if: $0) })

        // When
        await cleanup.start(userDefaults: defaults) { _ in Issue.record("Deletion should succeed") }.value

        // Then
        for siteID in [Int64(123), 456] {
            #expect(try POSLocalPINStore(siteID: siteID, storage: storage.reopened()).configuredRoles().isEmpty)
        }
        #expect(!defaults.bool(forKey: POSLockStateKey.key(for: 123)))
        #expect(POSLockSettings(siteID: 123, userDefaults: defaults).preferences.inactivityTimeout == .fiveMinutes)
        #expect(defaults.data(forKey: reminderKey) == Data("reminder".utf8))
    }

    @Test func test_cleanup_when_sign_in_wins_then_preserves_new_pins_and_settings() async throws {
        // Given a deletion queued before it acquires the storage fence
        let storage = InMemoryPOSSecureStorage()
        let suiteName = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let (entered, continuation) = AsyncStream<Void>.makeStream()
        let proceed = DispatchSemaphore(value: 0)
        let cleanup = POSRolesStartupCleanup(deletePINs: { shouldClear in
            continuation.yield(())
            #expect(proceed.wait(timeout: .now() + 5) == .success)
            try storage.removeAll(if: shouldClear)
        })
        let work = cleanup.start(userDefaults: defaults) { _ in Issue.record("Deletion should be skipped") }
        var events = entered.makeAsyncIterator()
        await events.next()

        // When sign-in cancels the queued cleanup and the new session saves state
        cleanup.cancel()
        try POSLocalPINStore(siteID: 123, storage: storage, iterations: 1).setPIN("1111", for: .admin)
        defaults.set(true, forKey: POSLockStateKey.key(for: 123))
        let settings = POSLockSettings(siteID: 123, userDefaults: defaults)
        settings.update { $0.inactivityTimeout = .never }
        proceed.signal()
        await work.value

        // Then
        #expect(try POSLocalPINStore(siteID: 123, storage: storage.reopened()).configuredRoles() == [.admin])
        #expect(defaults.bool(forKey: POSLockStateKey.key(for: 123)))
        #expect(POSLockSettings(siteID: 123, userDefaults: defaults).preferences.inactivityTimeout == .never)
    }

    @Test func test_cleanup_when_native_delete_has_started_then_later_writes_survive() async throws {
        // Given deletion already holds the existing storage fence
        let storage = InMemoryPOSSecureStorage()
        let suiteName = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let entered = DispatchSemaphore(value: 0)
        let writerStarted = DispatchSemaphore(value: 0)
        let proceed = DispatchSemaphore(value: 0)
        let (written, writerFinished) = AsyncStream<Result<Void, Error>>.makeStream()
        let cleanup = POSRolesStartupCleanup(deletePINs: {
            try storage.removeAll(if: $0, beforeDeleting: {
                entered.signal()
                #expect(proceed.wait(timeout: .now() + 5) == .success)
            })
        })
        let work = cleanup.start(userDefaults: defaults) { _ in Issue.record("Deletion should succeed") }
        defaults.set(true, forKey: POSLockStateKey.key(for: 123))
        let settings = POSLockSettings(siteID: 123, userDefaults: defaults)
        settings.update { $0.inactivityTimeout = .never }

        // When a writer starts while deletion holds the fence
        // Release off-main and outside the cooperative pool: other tests may block either executor on this fence.
        DispatchQueue.global().async {
            defer { proceed.signal() }
            do {
                try #require(entered.wait(timeout: .now() + 5) == .success)
                cleanup.cancel()
                DispatchQueue.global().async {
                    writerStarted.signal()
                    let result = Result {
                        try POSLocalPINStore(siteID: 123, storage: storage.reopened(), iterations: 1).setPIN("1111", for: .admin)
                    }
                    writerFinished.yield(result)
                    writerFinished.finish()
                }
                try #require(writerStarted.wait(timeout: .now() + 5) == .success)
            } catch {
                writerFinished.yield(.failure(error))
                writerFinished.finish()
            }
        }
        await work.value
        var results = written.makeAsyncIterator()
        try #require(await results.next()).get()

        // Then existing serialization puts the new PIN after deletion, without a login gate
        #expect(try POSLocalPINStore(siteID: 123, storage: storage.reopened()).configuredRoles() == [.admin])
        #expect(defaults.bool(forKey: POSLockStateKey.key(for: 123)))
        #expect(POSLockSettings(siteID: 123, userDefaults: defaults).preferences.inactivityTimeout == .never)
    }

    @Test func test_cleanup_when_delete_fails_then_reports_failure_and_keeps_protection() async throws {
        // Given
        let storage = InMemoryPOSSecureStorage()
        try POSLocalPINStore(siteID: 123, storage: storage, iterations: 1).setPIN("1111", for: .admin)
        storage.shouldFail = true
        let errors = Mutex(0)
        let cleanup = POSRolesStartupCleanup(deletePINs: { try storage.removeAll(if: $0) })
        let suiteName = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let reminderKey = "pos.pinRecovery.pendingSetupReminders"
        defaults.set(Data("reminder".utf8), forKey: reminderKey)

        // When
        await cleanup.start(userDefaults: defaults) { _ in errors.withLock { $0 += 1 } }.value

        // Then failed cleanup is not treated as an empty PIN store
        #expect(errors.withLock { $0 } == 1)
        #expect(throws: POSPINStoreError.self) {
            try POSLocalPINStore(siteID: 123, storage: storage.reopened()).configuredRoles()
        }
        storage.shouldFail = false
        #expect(try POSLocalPINStore(siteID: 123, storage: storage.reopened()).configuredRoles() == [.admin])
        #expect(defaults.data(forKey: reminderKey) == Data("reminder".utf8))
    }
}
