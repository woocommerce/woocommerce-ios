import Foundation
import KeychainAccess
import Synchronization
import Testing
import Networking

/// Uses the app-hosted test target, because the keychain needs the app's entitlements.
final class ApplicationPasswordStorageTests {
    private let keychainService = "com.automattic.woocommerce.tests.\(UUID().uuidString)"
    private var keychain: Keychain {
        Keychain(service: keychainService)
    }
    private let storeA: ApplicationPasswordOwner = .wpcomSite(address: "https://store-a.com")
    private let storeB: ApplicationPasswordOwner = .wpcomSite(address: "https://store-b.com")
    private let storeAPassword = ApplicationPasswordStorageTests.password(for: "store-a")
    private let storeBPassword = ApplicationPasswordStorageTests.password(for: "store-b")

    deinit {
        try? keychain.removeAll()
    }

    @Test func test_applicationPassword_when_saved_for_same_owner_then_returns_password() {
        // Given
        let sut = ApplicationPasswordStorage(keychain: keychain)
        sut.saveApplicationPassword(storeAPassword, for: storeA)

        // When
        let password = sut.applicationPassword(for: storeA)

        // Then
        #expect(password == storeAPassword)
    }

    @Test func test_applicationPassword_when_saved_for_another_store_then_returns_nil() {
        // Given
        let sut = ApplicationPasswordStorage(keychain: keychain)
        sut.saveApplicationPassword(storeAPassword, for: storeA)

        // When
        let password = sut.applicationPassword(for: storeB)

        // Then
        #expect(password == nil)
    }

    @Test func test_applicationPassword_when_saved_for_another_user_on_same_site_then_returns_nil() {
        // Given
        let sut = ApplicationPasswordStorage(keychain: keychain)
        sut.saveApplicationPassword(storeAPassword, for: .site(address: "https://store-a.com", username: "first"))

        // When
        let password = sut.applicationPassword(for: .site(address: "https://store-a.com", username: "second"))

        // Then
        #expect(password == nil)
    }

    @Test func test_applicationPassword_when_site_address_differs_only_in_scheme_case_or_trailing_slash_then_returns_password() {
        // Given
        let sut = ApplicationPasswordStorage(keychain: keychain)
        sut.saveApplicationPassword(storeAPassword, for: .site(address: "http://Store-A.com/", username: "admin"))

        // When
        let password = sut.applicationPassword(for: .site(address: "https://store-a.com", username: "admin"))

        // Then
        #expect(password == storeAPassword)
    }

    @Test func test_applicationPassword_when_saved_before_owners_were_recorded_then_returns_nil_and_keeps_it_unclaimed() {
        // Given
        saveLegacyPassword(storeAPassword)
        let sut = ApplicationPasswordStorage(keychain: keychain)

        // When
        let password = sut.applicationPassword(for: storeA)

        // Then
        #expect(password == nil)
        #expect(keychain["ApplicationPasswordOwner"] == nil)
    }

    @Test func test_claimApplicationPassword_when_saved_before_owners_were_recorded_then_records_owner() {
        // Given
        saveLegacyPassword(storeAPassword)
        let sut = ApplicationPasswordStorage(keychain: keychain)
        let storeAUser: ApplicationPasswordOwner = .site(address: "https://store-a.com", username: storeAPassword.wpOrgUsername)

        // When
        let claimedPassword = sut.claimApplicationPassword(for: storeAUser)

        // Then
        #expect(claimedPassword == storeAPassword)
        #expect(sut.applicationPassword(for: storeAUser) == storeAPassword)
        #expect(sut.claimApplicationPassword(for: storeB) == nil)
    }

    @Test func test_claimApplicationPassword_when_saved_before_owners_for_another_user_then_returns_nil_and_keeps_it_unclaimed() {
        // Given
        saveLegacyPassword(storeAPassword)
        let sut = ApplicationPasswordStorage(keychain: keychain)

        // When
        let claimedPassword = sut.claimApplicationPassword(for: .site(address: "https://store-a.com", username: "another-user"))

        // Then
        #expect(claimedPassword == nil)
        #expect(keychain["ApplicationPasswordOwner"] == nil)
    }

    @Test func test_claimApplicationPassword_when_saved_for_another_store_then_returns_nil() {
        // Given
        let sut = ApplicationPasswordStorage(keychain: keychain)
        sut.saveApplicationPassword(storeAPassword, for: storeA)

        // When
        let password = sut.claimApplicationPassword(for: storeB)

        // Then
        #expect(password == nil)
        #expect(sut.applicationPassword(for: storeA) == storeAPassword)
    }

    @Test func test_applicationPassword_when_password_is_being_written_then_returns_nil() {
        // Given
        saveLegacyPassword(storeAPassword)
        keychain["ApplicationPasswordOwner"] = "being-written"
        let sut = ApplicationPasswordStorage(keychain: keychain)

        // When
        let password = sut.applicationPassword(for: storeA)

        // Then
        #expect(password == nil)
    }

    @Test func test_removeApplicationPassword_when_owned_by_another_store_then_keeps_password() {
        // Given
        let sut = ApplicationPasswordStorage(keychain: keychain)
        sut.saveApplicationPassword(storeBPassword, for: storeB)

        // When
        sut.removeApplicationPassword(for: storeA)

        // Then
        #expect(sut.applicationPassword(for: storeB) == storeBPassword)
    }

    @Test func test_removeApplicationPassword_when_owned_by_same_store_then_removes_password() {
        // Given
        let sut = ApplicationPasswordStorage(keychain: keychain)
        sut.saveApplicationPassword(storeAPassword, for: storeA)

        // When
        let removedPassword = sut.removeApplicationPassword(for: storeA)

        // Then
        #expect(removedPassword == storeAPassword)
        #expect(sut.applicationPassword(for: storeA) == nil)
        #expect(keychain["ApplicationPassword"] == nil)
    }

    @Test func test_removeApplicationPassword_when_saved_before_owners_were_recorded_then_removes_without_returning_it() {
        // Given
        saveLegacyPassword(storeAPassword)
        let sut = ApplicationPasswordStorage(keychain: keychain)

        // When
        let removedPassword = sut.removeApplicationPassword(for: storeB)

        // Then
        #expect(removedPassword == nil)
        #expect(keychain["ApplicationPassword"] == nil)
    }

    @Test func test_applicationPassword_when_stores_save_concurrently_then_never_returns_another_stores_password() {
        // Given
        // Each iteration makes its own storage, as the app does, so they only share the keychain and the lock.
        let keychainService = keychainService
        let storeA = storeA
        let storeB = storeB
        let unexpectedReads = Mutex(0)

        // When
        DispatchQueue.concurrentPerform(iterations: 300) { index in
            let sut = ApplicationPasswordStorage(keychain: Keychain(service: keychainService))
            switch index % 3 {
            case 0:
                sut.saveApplicationPassword(Self.password(for: "store-a"), for: storeA)
            case 1:
                sut.saveApplicationPassword(Self.password(for: "store-b"), for: storeB)
            default:
                if let password = sut.applicationPassword(for: storeA), password != Self.password(for: "store-a") {
                    unexpectedReads.withLock { $0 += 1 }
                }
            }
        }

        // Then
        #expect(unexpectedReads.withLock { $0 } == 0)
    }

    @Test func test_removeApplicationPassword_without_owner_then_removes_any_password() {
        // Given
        let sut = ApplicationPasswordStorage(keychain: keychain)
        sut.saveApplicationPassword(storeAPassword, for: storeA)

        // When
        sut.removeApplicationPassword()

        // Then
        #expect(sut.applicationPassword(for: storeA) == nil)
    }
}

private extension ApplicationPasswordStorageTests {
    static func password(for store: String) -> ApplicationPassword {
        ApplicationPassword(wpOrgUsername: "\(store)-user", password: .init("\(store)-secret"), uuid: "\(store)-uuid")
    }

    func saveLegacyPassword(_ password: ApplicationPassword) {
        keychain["ApplicationPassword"] = password.password.secretValue
        keychain["ApplicationPasswordUsername"] = password.wpOrgUsername
        keychain["ApplicationPasswordUUID"] = password.uuid
    }
}
