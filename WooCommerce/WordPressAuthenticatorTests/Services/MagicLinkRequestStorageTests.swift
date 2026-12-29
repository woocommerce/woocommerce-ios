import Foundation
import Testing
@testable import WordPressAuthenticator

/// Tests for `MagicLinkRequestStorage`: persistence of the latest requested account and store address.
struct MagicLinkRequestStorageTests {

    /// A fresh, isolated `UserDefaults` so tests don't pollute each other.
    private func makeEphemeralDefaults() -> UserDefaults {
        let suiteName = "MagicLinkRequestStorageTests.\(UUID().uuidString)"
        // Force-unwrap is safe: `suiteName` is never nil/empty nor the bundle id, the only cases that return nil.
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test func test_current_when_request_saved_then_returns_account_and_site_address() {
        // Given a saved request
        let storage = MagicLinkRequestStorage(userDefaults: makeEphemeralDefaults())
        storage.save(account: "merchant@example.com", siteAddress: "https://yourwoosite.com")

        // When reading the current request
        let request = storage.current

        // Then both the account and the store address are returned
        #expect(request?.account == "merchant@example.com")
        #expect(request?.siteAddress == "https://yourwoosite.com")
    }

    @Test func test_consume_when_called_twice_then_second_call_returns_nil() {
        // Given a saved request
        let storage = MagicLinkRequestStorage(userDefaults: makeEphemeralDefaults())
        storage.save(account: "merchant@example.com", siteAddress: "https://yourwoosite.com")

        // When consuming it once
        _ = storage.consume()

        // Then it is read-once: a second consume finds nothing (prevents a later login reusing it)
        #expect(storage.consume() == nil)
    }

    @Test func test_save_when_called_again_then_latest_request_wins() {
        // Given a saved request
        let storage = MagicLinkRequestStorage(userDefaults: makeEphemeralDefaults())
        storage.save(account: "first@example.com", siteAddress: "https://first.com")

        // When a later request is saved without a store address
        storage.save(account: "second@example.com", siteAddress: nil)

        // Then only the later request is kept
        #expect(storage.current?.account == "second@example.com")
        #expect(storage.current?.siteAddress == nil)
    }

    @Test func test_current_when_entry_older_than_ttl_then_returns_nil() {
        // Given a request saved 61 minutes ago (TTL is 60)
        let defaults = makeEphemeralDefaults()
        let savedAt = Date()
        MagicLinkRequestStorage(userDefaults: defaults, now: { savedAt }).save(account: "merchant@example.com", siteAddress: nil)

        // When reading after the magic link would have expired
        let reader = MagicLinkRequestStorage(userDefaults: defaults, now: { savedAt.addingTimeInterval(61 * 60) })

        // Then the stale request is not used
        #expect(reader.current == nil)
    }

    @Test func test_current_when_stored_in_older_format_then_returns_nil() {
        // Given a value written by the earlier store-address-only format
        let defaults = makeEphemeralDefaults()
        let legacy = #"{"siteAddress":"https://yourwoosite.com","timestamp":0}"#
        defaults.set(Data(legacy.utf8), forKey: "com.wordpress.authenticator.magicLinkSiteAddress")

        // When reading the current request
        let storage = MagicLinkRequestStorage(userDefaults: defaults)

        // Then it counts as no request
        #expect(storage.current == nil)
    }
}
