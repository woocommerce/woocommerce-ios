import Foundation
import Testing
import Yosemite
@testable import WooCommerce

@MainActor
struct POSPINRecoveryServiceTests {
    private let owner = POSPINRecoveryService.Identity(account: "owner", store: "store")
    private let analytics = TestAnalytics()

    @Test func test_sign_out_when_confirmed_then_records_reminder_before_logout() throws {
        // Given
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        var current: POSPINRecoveryService.Identity? = owner
        var signOutCount = 0
        let service = POSPINRecoveryService(userDefaults: defaults, currentIdentity: { current }, performSignOut: {
            #expect(analytics.lastReceivedEventName == "pos_forgot_pin_sign_out_tapped")
            signOutCount += 1
            current = nil
        }, analytics: analytics)

        // When
        service.signOut()
        current = owner

        // Then
        #expect(signOutCount == 1)
        #expect(service.isPINSetupReminderPending)
    }

    @Test func test_reminder_when_service_recreated_then_survives_for_same_account_and_store() throws {
        // Given
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let first = POSPINRecoveryService(userDefaults: defaults, currentIdentity: { owner }, performSignOut: {}, analytics: analytics)
        first.signOut()

        // When
        let relaunched = POSPINRecoveryService(userDefaults: defaults, currentIdentity: { owner }, performSignOut: {}, analytics: analytics)

        // Then
        #expect(relaunched.isPINSetupReminderPending)
    }

    @Test func test_reminder_when_account_or_store_differs_then_remains_pending_only_for_original_identity() throws {
        // Given
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        var current = owner
        let service = POSPINRecoveryService(userDefaults: defaults, currentIdentity: { current }, performSignOut: {}, analytics: analytics)
        service.signOut()

        // When
        current = .init(account: "other", store: owner.store)
        let shownForOtherAccount = service.isPINSetupReminderPending
        service.acknowledgePINSetupReminder()
        current = .init(account: owner.account, store: "other-store")
        let shownForOtherStore = service.isPINSetupReminderPending
        service.acknowledgePINSetupReminder()
        current = owner

        // Then
        #expect(!shownForOtherAccount)
        #expect(!shownForOtherStore)
        #expect(service.isPINSetupReminderPending)
    }

    @Test func test_acknowledge_when_original_account_returns_then_reminder_is_removed_durably() throws {
        // Given
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let service = POSPINRecoveryService(userDefaults: defaults, currentIdentity: { owner }, performSignOut: {}, analytics: analytics)
        service.signOut()

        // When
        service.acknowledgePINSetupReminder()
        let relaunched = POSPINRecoveryService(userDefaults: defaults, currentIdentity: { owner }, performSignOut: {}, analytics: analytics)

        // Then
        #expect(!relaunched.isPINSetupReminderPending)
    }

    @Test func test_reminder_when_no_forgot_pin_sign_out_then_not_pending() throws {
        // Given
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))

        // When
        let service = POSPINRecoveryService(userDefaults: defaults, currentIdentity: { owner }, performSignOut: {}, analytics: analytics)

        // Then
        #expect(!service.isPINSetupReminderPending)
    }

    @Test func test_sign_out_when_identity_missing_then_logout_still_runs_without_reminder() throws {
        // Given
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        var didSignOut = false
        let service = POSPINRecoveryService(userDefaults: defaults, currentIdentity: { nil },
                                            performSignOut: { didSignOut = true }, analytics: analytics)

        // When
        service.signOut()

        // Then
        #expect(didSignOut)
        #expect(!service.isPINSetupReminderPending)
    }

    @Test func test_identity_when_wpcom_token_and_username_change_then_matches_account_and_store_ids() {
        // Given
        let first = Credentials.wpcom(username: "owner", authToken: "fixture-one", siteAddress: "https://example.com")
        let replacement = Credentials.wpcom(username: "owner@example.com", authToken: "fixture-two", siteAddress: "https://example.com")

        // When
        let original = POSPINRecoveryService.identity(credentials: first, accountID: 1, siteID: 2, siteURL: "https://example.com")
        let returned = POSPINRecoveryService.identity(credentials: replacement, accountID: 1, siteID: 2, siteURL: "https://example.com")
        let other = POSPINRecoveryService.identity(credentials: replacement, accountID: 3, siteID: 2, siteURL: "https://example.com")

        // Then
        #expect(original == returned)
        #expect(original != other)
    }

    @Test func test_identity_when_wpcom_site_metadata_missing_then_uses_persisted_ids() {
        // Given
        let credentials = Credentials.wpcom(username: "owner", authToken: "fixture", siteAddress: "")

        // When
        let identity = POSPINRecoveryService.identity(credentials: credentials, accountID: 1, siteID: 2, siteURL: nil)

        // Then
        #expect(identity == .init(account: "wpcom:1", store: "wpcom:2"))
    }

    @Test func test_identity_when_url_contains_credentials_then_does_not_store_them() {
        // Given
        let credentials = Credentials.wporg(username: "owner", password: "fixture", siteAddress: "https://example.com")

        // When
        let identity = POSPINRecoveryService.identity(credentials: credentials, accountID: nil, siteID: -1,
                                                       siteURL: "https://name:secret@example.com/shop/?key=value#fragment")

        // Then
        #expect(identity?.store == "https://example.com/shop")
    }

    @Test func test_acknowledge_when_two_accounts_pending_then_preserves_other_account_reminder() throws {
        // Given
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        var current = owner
        let service = POSPINRecoveryService(userDefaults: defaults, currentIdentity: { current }, performSignOut: {}, analytics: analytics)
        service.signOut()
        current = .init(account: "other", store: owner.store)
        service.signOut()

        // When
        service.acknowledgePINSetupReminder()
        let otherPending = service.isPINSetupReminderPending
        current = owner

        // Then
        #expect(!otherPending)
        #expect(service.isPINSetupReminderPending)
    }

    @Test func test_identity_when_site_credentials_change_type_then_matches_normalized_username_and_site() {
        // Given
        let original = Credentials.wporg(username: "Owner", password: "fixture-one", siteAddress: "https://example.com")
        let replacement = Credentials.applicationPassword(username: "owner", password: "fixture-two", siteAddress: "https://example.com/")

        // When
        let first = POSPINRecoveryService.identity(credentials: original, accountID: nil, siteID: nil, siteURL: "https://EXAMPLE.com/")
        let returned = POSPINRecoveryService.identity(credentials: replacement, accountID: nil, siteID: -1, siteURL: "https://example.com")
        let other = POSPINRecoveryService.identity(credentials: replacement, accountID: nil, siteID: -1, siteURL: "https://other.example.com")

        // Then
        #expect(first != nil)
        #expect(first == returned)
        #expect(first != other)
    }
}
