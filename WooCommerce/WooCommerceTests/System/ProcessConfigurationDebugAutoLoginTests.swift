import Foundation
import KeychainAccess
import Testing
import Networking
@testable import WooCommerce

final class ProcessConfigurationDebugAutoLoginTests {
    private let keychain = Keychain(service: "com.automattic.woocommerce.tests.\(UUID().uuidString)")
    private let siteAddress = "https://store.example"

    deinit {
        try? keychain.removeAll()
    }

    @Test func test_saveDebugAutoLoginApplicationPassword_when_applicationPassword_credentials_then_saves_password_for_site_user() {
        // Given
        let storage = ApplicationPasswordStorage(keychain: keychain)
        let credentials = Credentials.applicationPassword(username: "demo", password: "abcd efgh", siteAddress: siteAddress)

        // When
        ProcessConfiguration.saveDebugAutoLoginApplicationPassword(for: credentials, storage: storage)

        // Then
        let saved = storage.applicationPassword(for: .site(address: siteAddress, username: "demo"))
        #expect(saved?.wpOrgUsername == "demo")
        #expect(saved?.password.secretValue == "abcd efgh")
    }

    @Test func test_saveDebugAutoLoginApplicationPassword_when_wporg_credentials_then_saves_nothing() {
        // Given
        let storage = ApplicationPasswordStorage(keychain: keychain)
        let credentials = Credentials.wporg(username: "demo", password: "secret", siteAddress: siteAddress)

        // When
        ProcessConfiguration.saveDebugAutoLoginApplicationPassword(for: credentials, storage: storage)

        // Then
        #expect(storage.applicationPassword(for: .site(address: siteAddress, username: "demo")) == nil)
    }
}
