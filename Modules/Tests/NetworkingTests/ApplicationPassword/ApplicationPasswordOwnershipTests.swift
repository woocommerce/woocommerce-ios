import Foundation
import Testing
@testable import Networking
@testable import NetworkingCore

struct ApplicationPasswordOwnershipTests {
    private let storeA: ApplicationPasswordOwner = .wpcomSite(address: Constants.storeAAddress)
    private let storeB: ApplicationPasswordOwner = .wpcomSite(address: Constants.storeBAddress)
    private let storeAPassword = ApplicationPassword(wpOrgUsername: "store-a-user", password: .init("store-a-secret"), uuid: "store-a-uuid")
    private let storeBPassword = ApplicationPassword(wpOrgUsername: "store-b-user", password: .init("store-b-secret"), uuid: "store-b-uuid")

    // MARK: - Owner

    @Test func test_owner_init_when_wpcom_credentials_then_uses_store_domain_only() {
        // Given
        let placeholderCredentials = Credentials(authToken: "token")
        let realCredentials: Credentials = .wpcom(username: "merchant", authToken: "token", siteAddress: "https://wordpress.com")

        // When
        let placeholderOwner = ApplicationPasswordOwner(credentials: placeholderCredentials, siteAddress: Constants.storeAAddress)
        let realOwner = ApplicationPasswordOwner(credentials: realCredentials, siteAddress: Constants.storeAAddress)

        // Then
        #expect(placeholderOwner == storeA)
        #expect(realOwner == storeA)
        #expect(ApplicationPasswordOwner(credentials: realCredentials, siteAddress: nil) == nil)
    }

    @Test func test_owner_init_when_site_credentials_then_uses_credentials_domain_and_username() {
        // Given
        let wporgCredentials: Credentials = .wporg(username: "admin", password: "secret", siteAddress: "https://store-a.com/")
        let appPasswordCredentials: Credentials = .applicationPassword(username: "admin", password: "secret", siteAddress: "https://store-a.com")

        // When
        let wporgOwner = ApplicationPasswordOwner(credentials: wporgCredentials, siteAddress: nil)
        let appPasswordOwner = ApplicationPasswordOwner(credentials: appPasswordCredentials, siteAddress: Constants.storeBAddress)

        // Then
        #expect(wporgOwner == .site(address: Constants.storeAAddress, username: "admin"))
        #expect(appPasswordOwner == .site(address: Constants.storeAAddress, username: "admin"))
    }

    @Test func test_owner_when_addresses_differ_only_in_scheme_case_or_slashes_then_matches() {
        // When
        let wpcomOwner = ApplicationPasswordOwner.wpcomSite(address: "http://Store-A.com/")
        let siteOwner = ApplicationPasswordOwner.site(address: "Store-A.com/", username: "admin")

        // Then
        #expect(wpcomOwner == storeA)
        #expect(siteOwner == .site(address: Constants.storeAAddress, username: "admin"))
    }

    @Test func test_owner_when_subdirectories_differ_then_does_not_match() {
        // When
        let shopOwner = ApplicationPasswordOwner.wpcomSite(address: "https://example.com/shop")
        let blogOwner = ApplicationPasswordOwner.wpcomSite(address: "https://example.com/blog")

        // Then
        #expect(shopOwner != blogOwner)
    }

    @Test func test_owner_when_subdirectories_differ_only_in_case_then_does_not_match() {
        // When
        let upperCaseOwner = ApplicationPasswordOwner.wpcomSite(address: "https://Example.com/Shop")
        let lowerCaseOwner = ApplicationPasswordOwner.wpcomSite(address: "https://example.com/shop")

        // Then
        #expect(upperCaseOwner != lowerCaseOwner)
        #expect(upperCaseOwner == .wpcomSite(address: "https://EXAMPLE.com/Shop/"))
    }

    @Test func test_owner_when_wpcom_and_site_owner_share_domain_then_does_not_match() {
        // When
        let wpcomOwner = ApplicationPasswordOwner.wpcomSite(address: Constants.storeAAddress)
        let siteOwner = ApplicationPasswordOwner.site(address: Constants.storeAAddress, username: "admin")

        // Then
        #expect(wpcomOwner != siteOwner)
    }

    // MARK: - Requests

    @Test func test_authenticate_when_slot_holds_another_stores_password_then_does_not_send_it() throws {
        // Given
        let storage = MockApplicationPasswordStorage()
        let authenticator = makeWPCOMAuthenticator(siteID: 2, siteAddress: Constants.storeBAddress, storage: storage)
        storage.saveApplicationPassword(storeAPassword, for: storeA)
        let request = try RESTRequest(siteURL: Constants.storeBAddress, method: .get, path: "test").asURLRequest()

        // When
        let error = #expect(throws: RequestAuthenticatorError.self) {
            try authenticator.authenticate(request)
        }

        // Then
        #expect(error == .applicationPasswordNotAvailable)
    }

    @Test func test_generateNewPassword_when_store_changes_during_creation_then_new_store_does_not_use_it() async throws {
        // Given
        let storage = MockApplicationPasswordStorage()
        let network = MockNetwork()
        network.simulateResponse(requestUrlSuffix: "users/me/application-passwords",
                                 filename: "generate-application-password-using-wporg-creds-success")
        network.simulateResponse(requestUrlSuffix: "wp/v2/users/me", filename: "user-complete")
        let previousStoreUseCase = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 1, siteAddress: Constants.storeAAddress),
                                                                     network: network,
                                                                     storage: storage)
        let newStoreAuthenticator = makeWPCOMAuthenticator(siteID: 2, siteAddress: Constants.storeBAddress, storage: storage)
        storage.saveApplicationPassword(storeBPassword, for: storeB)

        // When
        let previousStorePassword = try await previousStoreUseCase.generateNewPassword()
        let request = try RESTRequest(siteURL: Constants.storeBAddress, method: .get, path: "test").asURLRequest()

        // Then
        #expect(previousStoreUseCase.applicationPassword == previousStorePassword)
        #expect(throws: RequestAuthenticatorError.applicationPasswordNotAvailable) {
            try newStoreAuthenticator.authenticate(request)
        }
    }

    @Test func test_authenticate_when_slot_holds_only_password_saved_before_owners_then_does_not_send_it() throws {
        // Given
        let storage = MockApplicationPasswordStorage()
        let authenticator = makeWPCOMAuthenticator(siteID: 2, siteAddress: Constants.storeBAddress, storage: storage)
        storage.saveLegacyApplicationPassword(storeAPassword)
        let request = try RESTRequest(siteURL: Constants.storeBAddress, method: .get, path: "test").asURLRequest()

        // When
        let error = #expect(throws: RequestAuthenticatorError.self) {
            try authenticator.authenticate(request)
        }

        // Then
        #expect(error == .applicationPasswordNotAvailable)
        #expect(storage.owner == nil)
    }

    @Test func test_deletePassword_when_slot_holds_only_password_saved_before_owners_then_deletes_password_found_by_name() async throws {
        // Given
        let storage = MockApplicationPasswordStorage()
        let network = MockNetwork()
        let passwordFoundByNameUUID = "8ffe00cb-f903-49f9-a3e7-7674fb90fd1b"
        network.simulateResponse(requestUrlSuffix: "users/me/application-passwords",
                                 filename: "get-application-passwords-success-with-data")
        network.simulateResponse(requestUrlSuffix: "users/me/application-passwords/" + passwordFoundByNameUUID,
                                 filename: "delete-application-password-success")
        let sut = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 2, siteAddress: Constants.storeBAddress),
                                                    network: network,
                                                    passwordName: "test-name",
                                                    storage: storage)
        storage.saveLegacyApplicationPassword(storeAPassword)

        // When
        try await sut.deletePassword(locally: true)

        // Then
        // The Jetpack tunnel sends the path in the body, so it's read from the request itself.
        let requestedPaths = network.requestsForResponseData.compactMap { ($0 as? JetpackRequest)?.path }
        #expect(storage.applicationPassword == nil)
        #expect(requestedPaths.contains { $0.hasSuffix(passwordFoundByNameUUID) })
        #expect(!requestedPaths.contains { $0.contains(storeAPassword.uuid) })
    }

    @Test func test_oneTimeUseCase_when_slot_holds_password_saved_before_owners_then_claims_it() {
        // Given
        let storage = MockApplicationPasswordStorage()
        storage.saveLegacyApplicationPassword(storeAPassword)

        // When
        let sut = OneTimeApplicationPasswordUseCase(username: storeAPassword.wpOrgUsername,
                                                    siteAddress: Constants.storeAAddress,
                                                    injectedStorage: storage)

        // Then
        #expect(sut.applicationPassword == storeAPassword)
        #expect(storage.owner == .site(address: Constants.storeAAddress, username: storeAPassword.wpOrgUsername))
    }

    @Test func test_oneTimeUseCase_when_password_saved_before_owners_belongs_to_another_user_then_does_not_claim_it() {
        // Given
        let storage = MockApplicationPasswordStorage()
        storage.saveLegacyApplicationPassword(storeAPassword)

        // When
        let sut = OneTimeApplicationPasswordUseCase(username: "another-user", siteAddress: Constants.storeAAddress, injectedStorage: storage)

        // Then
        #expect(sut.applicationPassword == nil)
        #expect(storage.owner == nil)
    }

    @Test func test_deletePassword_with_uuid_then_deletes_it_from_site_and_keeps_saved_password() async throws {
        // Given
        let storage = MockApplicationPasswordStorage()
        let network = MockNetwork()
        network.simulateResponse(requestUrlSuffix: "users/me/application-passwords/" + storeAPassword.uuid,
                                 filename: "delete-application-password-success")
        let sut = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 1, siteAddress: Constants.storeAAddress),
                                                    network: network,
                                                    storage: storage)
        storage.saveApplicationPassword(storeBPassword, for: storeB)

        // When
        try await sut.deletePassword(uuid: storeAPassword.uuid)

        // Then
        let requestedPaths = network.requestsForResponseData.compactMap { ($0 as? JetpackRequest)?.path }
        #expect(requestedPaths.count == 1)
        #expect(requestedPaths.allSatisfy { $0.hasSuffix("users/me/application-passwords/" + storeAPassword.uuid) })
        #expect(storage.applicationPassword(for: storeB) == storeBPassword)
    }

    @Test func test_oneTimeUseCase_when_slot_holds_another_sites_password_then_has_no_password() {
        // Given
        let storage = MockApplicationPasswordStorage()
        storage.saveApplicationPassword(storeAPassword, for: .site(address: Constants.storeAAddress, username: "admin"))

        // When
        let sut = OneTimeApplicationPasswordUseCase(username: "admin", siteAddress: Constants.storeBAddress, injectedStorage: storage)

        // Then
        #expect(sut.applicationPassword == nil)
    }
}

private extension ApplicationPasswordOwnershipTests {
    enum Constants {
        static let storeAAddress = "https://store-a.com"
        static let storeBAddress = "https://store-b.com"
    }

    func makeWPCOMAuthenticator(siteID: Int64, siteAddress: String, storage: ApplicationPasswordStorageType) -> DefaultRequestAuthenticator {
        let credentials: Credentials = .wpcom(username: "merchant", authToken: "token", siteAddress: "https://wordpress.com")
        let useCase = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: siteID, siteAddress: siteAddress),
                                                        network: MockNetwork(),
                                                        storage: storage)
        return DefaultRequestAuthenticator(credentials: credentials,
                                           selectedSite: JetpackSite(siteID: siteID,
                                                                     siteAddress: siteAddress,
                                                                     applicationPasswordAvailable: true),
                                           applicationPasswordUseCase: useCase)
    }
}
