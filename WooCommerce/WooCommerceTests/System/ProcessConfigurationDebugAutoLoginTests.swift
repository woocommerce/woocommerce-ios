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

    @Test(arguments: [
        Credentials.wporg(username: "demo", password: "secret", siteAddress: "https://store.example"),
        Credentials.wpcom(username: "demo", authToken: "token", siteAddress: "https://store.example")
    ])
    func test_saveDebugAutoLoginApplicationPassword_when_not_applicationPassword_credentials_then_keeps_saved_password(
        credentials: Credentials
    ) {
        // Given
        let storage = ApplicationPasswordStorage(keychain: keychain)
        let owner = ApplicationPasswordOwner.site(address: siteAddress, username: "demo")
        let saved = ApplicationPassword(wpOrgUsername: "demo", password: .init("existing"), uuid: "existing-uuid")
        storage.saveApplicationPassword(saved, for: owner)

        // When
        ProcessConfiguration.saveDebugAutoLoginApplicationPassword(for: credentials, storage: storage)

        // Then
        #expect(storage.applicationPassword(for: owner) == saved)
    }
}
