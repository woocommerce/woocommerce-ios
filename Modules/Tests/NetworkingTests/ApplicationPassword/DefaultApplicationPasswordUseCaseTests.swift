import XCTest
@testable import Networking
@testable import NetworkingCore
import Alamofire
import KeychainAccess

/// DefaultApplicationPasswordUseCase Unit Tests
///
final class DefaultApplicationPasswordUseCaseTests: XCTestCase {
    /// Mock Network: Allows us to inject predefined responses!
    ///
    private var network: MockNetwork!

    /// URL suffixes
    ///
    private enum URLSuffix {
        static let applicationPassword = "users/me/application-passwords"
        static let userDetails = "wp/v2/users/me"
    }

    private static let keychainServiceName = "com.automattic.woocommerce.tests"

    override func setUp() {
        super.setUp()
        network = MockNetwork(useResponseQueue: true)
    }

    override func tearDown() {
        network = nil
        super.tearDown()
    }

    @MainActor
    func test_generation_when_opted_in_and_payload_is_malformed_then_returns_typed_failure() async throws {
        // Given
        network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword, filename: "order")
        let useCase = try DefaultApplicationPasswordUseCase(username: "demo", password: "secret", siteAddress: "https://test.com",
                                                            network: network,
                                                            rootCache: MockRESTAPIRootCache(stubbedRoot: "https://test.com/wp-json/"),
                                                            detectUnexpectedResponses: true)
        // When
        do {
            _ = try await useCase.generateNewPassword()
            XCTFail("Expected malformed response")
        } catch {
            // Then
            XCTAssertEqual((error as? UnexpectedStoreResponseError)?.kind, .unexpectedContent)
        }
    }

    @MainActor
    func test_generation_when_opted_in_and_endpoint_is_unavailable_then_returns_application_passwords_disabled() async throws {
        for statusCode in [404, 501] {
            // Given: errors remaining after the network policy has classified unexpected responses.
            let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: statusCode))
            network.simulateError(requestUrlSuffix: URLSuffix.applicationPassword, error: error)
            let useCase = try DefaultApplicationPasswordUseCase(username: "demo", password: "secret", siteAddress: "https://test.com",
                                                                network: network,
                                                                rootCache: MockRESTAPIRootCache(stubbedRoot: "https://test.com/wp-json/"),
                                                                detectUnexpectedResponses: true)

            // When
            do {
                _ = try await useCase.generateNewPassword()
                XCTFail("Expected unavailable endpoint failure for status \(statusCode)")
            } catch {
                // Then
                XCTAssertEqual(error as? ApplicationPasswordUseCaseError, .applicationPasswordsDisabled)
            }
        }
    }

    @MainActor
    func test_generation_when_opted_in_and_network_classifies_unexpected_response_then_preserves_typed_failure() async throws {
        for statusCode in [404, 501] {
            // Given
            let failure = UnexpectedStoreResponseError(kind: .unacceptableStatusCode, statusCode: statusCode)
            network.simulateError(requestUrlSuffix: URLSuffix.applicationPassword, error: failure)
            let useCase = try DefaultApplicationPasswordUseCase(username: "demo", password: "secret", siteAddress: "https://test.com",
                                                                network: network,
                                                                rootCache: MockRESTAPIRootCache(stubbedRoot: "https://test.com/wp-json/"),
                                                                detectUnexpectedResponses: true)

            // When
            do {
                _ = try await useCase.generateNewPassword()
                XCTFail("Expected unexpected response failure for status \(statusCode)")
            } catch {
                // Then
                XCTAssertEqual(error as? UnexpectedStoreResponseError, failure)
            }
        }
    }

    func test_password_is_generated_with_correct_values_upon_success_response() async throws {
        // Given
        network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword,
                                 filename: "generate-application-password-using-wporg-creds-success")
        let username = "demo"
        let siteAddress = "https://test.com"
        let sut = try DefaultApplicationPasswordUseCase(username: username,
                                                        password: "qeWOhQ5RUV8W",
                                                        siteAddress: siteAddress,
                                                        network: network,
                                                        rootCache: MockRESTAPIRootCache(stubbedRoot: "https://test.com/wp-json/"))

        // When
        let password = try await sut.generateNewPassword()

        // Then
        XCTAssertEqual(password.password.secretValue, "passwordvalue")
        XCTAssertEqual(password.wpOrgUsername, username)
    }

    func test_applicationPasswordsDisabled_error_is_thrown_if_generating_password_fails_with_501_error() async throws {
        // Given
        let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 501))
        network.simulateError(requestUrlSuffix: URLSuffix.applicationPassword, error: error)
        let username = "demo"
        let siteAddress = "https://test.com"
        let sut = try DefaultApplicationPasswordUseCase(username: username,
                                                        password: "qeWOhQ5RUV8W",
                                                        siteAddress: siteAddress,
                                                        network: network,
                                                        rootCache: MockRESTAPIRootCache(stubbedRoot: "https://test.com/wp-json/"))

        // When
        var failure: ApplicationPasswordUseCaseError?
        do {
            let _ = try await sut.generateNewPassword()
        } catch {
            failure = error as? ApplicationPasswordUseCaseError
        }

        // Then
        XCTAssertTrue(failure == .applicationPasswordsDisabled)
    }

    func test_unauthorizedRequest_error_is_thrown_if_generating_password_fails_with_401_error() async throws {
        // Given
        let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
        network.simulateError(requestUrlSuffix: URLSuffix.applicationPassword, error: error)
        let username = "demo"
        let siteAddress = "https://test.com"
        let sut = try DefaultApplicationPasswordUseCase(username: username,
                                                        password: "qeWOhQ5RUV8W",
                                                        siteAddress: siteAddress,
                                                        network: network,
                                                        rootCache: MockRESTAPIRootCache(stubbedRoot: "https://test.com/wp-json/"))

        // When
        var failure: ApplicationPasswordUseCaseError?
        do {
            let _ = try await sut.generateNewPassword()
        } catch {
            failure = error as? ApplicationPasswordUseCaseError
        }

        // Then
        XCTAssertTrue(failure == .unauthorizedRequest)
    }

    @MainActor
    func test_generateNewPassword_when_site_rejects_saved_credentials_then_throws_siteCredentialsRejected() async throws {
        // Given
        let originalError = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
        let error = AFError.requestRetryFailed(
            retryError: CookieNonceAuthenticator.Error.authenticationFailed(.invalidCredentials),
            originalError: originalError
        )
        network.simulateError(requestUrlSuffix: URLSuffix.applicationPassword, error: error)
        let sut = try DefaultApplicationPasswordUseCase(username: "demo",
                                                        password: "qeWOhQ5RUV8W",
                                                        siteAddress: "https://test.com",
                                                        network: network,
                                                        rootCache: MockRESTAPIRootCache(stubbedRoot: "https://test.com/wp-json/"))

        // When
        var failure: ApplicationPasswordUseCaseError?
        do {
            _ = try await sut.generateNewPassword()
        } catch {
            failure = error as? ApplicationPasswordUseCaseError
        }

        // Then
        XCTAssertTrue(failure == .siteCredentialsRejected)
    }

    func test_password_is_generated_with_correct_values_upon_success_response_when_authenticated_with_wpcom() async throws {
        // Given
        network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword,
                                 filename: "generate-application-password-using-wporg-creds-success")
        network.simulateResponse(requestUrlSuffix: URLSuffix.userDetails, filename: "user-complete")
        let sut = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 123, siteAddress: "https://test.com"), network: network)

        // When
        let password = try await sut.generateNewPassword()

        // Then
        XCTAssertEqual(password.password.secretValue, "passwordvalue")
        XCTAssertEqual(password.wpOrgUsername, "test-username")
    }

    func test_applicationPasswordsDisabled_error_is_thrown_if_generating_password_fails_with_501_error_when_authenticated_with_wpcom() async throws {
        // Given
        let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 501))
        network.simulateError(requestUrlSuffix: URLSuffix.applicationPassword, error: error)
        network.simulateResponse(requestUrlSuffix: URLSuffix.userDetails, filename: "user-complete")
        let sut = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 123, siteAddress: "https://test.com"), network: network)

        // When
        var failure: ApplicationPasswordUseCaseError?
        do {
            let _ = try await sut.generateNewPassword()
        } catch {
            failure = error as? ApplicationPasswordUseCaseError
        }

        // Then
        XCTAssertTrue(failure == .applicationPasswordsDisabled)
    }

    func test_unauthorizedRequest_error_is_thrown_if_generating_password_fails_with_401_error_when_authenticated_with_wpcom() async throws {
        // Given
        let error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 401))
        network.simulateError(requestUrlSuffix: URLSuffix.applicationPassword, error: error)
        network.simulateResponse(requestUrlSuffix: URLSuffix.userDetails, filename: "user-complete")
        let sut = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 123, siteAddress: "https://test.com"), network: network)

        // When
        var failure: ApplicationPasswordUseCaseError?
        do {
            let _ = try await sut.generateNewPassword()
        } catch {
            failure = error as? ApplicationPasswordUseCaseError
        }

        // Then
        XCTAssertTrue(failure == .unauthorizedRequest)
    }

    func test_delete_application_password_with_locally_false_does_not_clear_storage() async throws {
        // Given
        let storage = MockApplicationPasswordStorage()
        let sut = DefaultApplicationPasswordUseCase(
            type: .wpcom(siteID: 123, siteAddress: "https://test.com"),
            network: network,
            passwordName: "test-name",
            storage: storage
        )

        let uuid = "8ffe00cb-f903-49f9-a3e7-7674fb90fd1b"
        let password = ApplicationPassword(wpOrgUsername: "test", password: .init("secret"), uuid: uuid)
        storage.saveApplicationPassword(password, for: .wpcomSite(address: "https://test.com"))

        network.simulateResponse(
            requestUrlSuffix: URLSuffix.applicationPassword,
            filename: "get-application-passwords-success-with-data"
        )
        network.simulateResponse(
            requestUrlSuffix: URLSuffix.applicationPassword + "/" + uuid,
            filename: "delete-application-password-success"
        )

        // When
        try await sut.deletePassword(locally: false)

        // Then
        XCTAssertEqual(storage.applicationPassword, password)
    }

    func test_delete_application_password_with_locally_true_clears_storage() async throws {
        // Given
        let storage = MockApplicationPasswordStorage()
        let sut = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 123, siteAddress: "https://test.com"), network: network, storage: storage)

        let uuid = "4567-8901-2345-6789"
        storage.saveApplicationPassword(ApplicationPassword(wpOrgUsername: "testuser", password: .init("password123"), uuid: uuid),
                                        for: .wpcomSite(address: "https://test.com"))

        network.simulateResponse(
            requestUrlSuffix: "users/me/application-passwords/\(uuid)",
            filename: "delete-application-password-success"
        )

        // When
        try await sut.deletePassword(locally: true)

        // Then
        XCTAssertNil(storage.applicationPassword)
    }

    // MARK: - Replaced passwords

    @MainActor
    func test_generateNewPassword_when_site_has_this_devices_earlier_passwords_then_deletes_them_and_keeps_new_one() async throws {
        // Given
        let storage = MockApplicationPasswordStorage()
        network.simulateResponse(requestUrlSuffix: URLSuffix.userDetails, filename: "user-complete")
        network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword,
                                 filename: "generate-application-password-using-wporg-creds-success")
        network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword,
                                 filename: "get-application-passwords-with-replaced-passwords")
        for uuid in ReplacedPasswords.staleUUIDs {
            network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword + "/" + uuid,
                                     filename: "delete-application-password-success")
        }
        let sut = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 123, siteAddress: "https://test.com"),
                                                    network: network,
                                                    passwordName: "test-name",
                                                    storage: storage)

        // When
        let password = try await sut.generateNewPassword()

        // Then
        XCTAssertEqual(password.uuid, ReplacedPasswords.newUUID)
        XCTAssertEqual(storage.applicationPassword, password)
        XCTAssertEqual(deletedUUIDs(), ReplacedPasswords.staleUUIDs)
    }

    @MainActor
    func test_generateNewPassword_when_listing_passwords_fails_then_returns_saved_new_password() async throws {
        // Given
        let storage = MockApplicationPasswordStorage()
        network.simulateResponse(requestUrlSuffix: URLSuffix.userDetails, filename: "user-complete")
        // Only the creation has a response, so listing the passwords afterwards fails.
        network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword,
                                 filename: "generate-application-password-using-wporg-creds-success")
        let sut = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 123, siteAddress: "https://test.com"),
                                                    network: network,
                                                    passwordName: "test-name",
                                                    storage: storage)

        // When
        let password = try await sut.generateNewPassword()

        // Then
        XCTAssertEqual(password.uuid, ReplacedPasswords.newUUID)
        XCTAssertEqual(storage.applicationPassword, password)
        XCTAssertEqual(deletedUUIDs(), [])
    }

    @MainActor
    func test_generateNewPassword_when_deleting_earlier_password_fails_then_deletes_the_rest_and_returns_new_password() async throws {
        // Given
        let storage = MockApplicationPasswordStorage()
        network.simulateResponse(requestUrlSuffix: URLSuffix.userDetails, filename: "user-complete")
        network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword,
                                 filename: "generate-application-password-using-wporg-creds-success")
        network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword,
                                 filename: "get-application-passwords-with-replaced-passwords")
        network.simulateError(requestUrlSuffix: URLSuffix.applicationPassword + "/" + ReplacedPasswords.staleUUIDs[0],
                              error: AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 500)))
        network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword + "/" + ReplacedPasswords.staleUUIDs[1],
                                 filename: "delete-application-password-success")
        let sut = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 123, siteAddress: "https://test.com"),
                                                    network: network,
                                                    passwordName: "test-name",
                                                    storage: storage)

        // When
        let password = try await sut.generateNewPassword()

        // Then
        XCTAssertEqual(storage.applicationPassword, password)
        XCTAssertEqual(deletedUUIDs(), ReplacedPasswords.staleUUIDs)
    }

    @MainActor
    func test_deletePassword_without_uuid_when_site_has_several_passwords_with_this_name_then_deletes_all() async throws {
        // Given
        network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword,
                                 filename: "get-application-passwords-with-replaced-passwords")
        let namedUUIDs = ReplacedPasswords.staleUUIDs + [ReplacedPasswords.newUUID]
        for uuid in namedUUIDs {
            network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword + "/" + uuid,
                                     filename: "delete-application-password-success")
        }
        let sut = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 123, siteAddress: "https://test.com"),
                                                    network: network,
                                                    passwordName: "test-name",
                                                    storage: MockApplicationPasswordStorage())

        // When
        try await sut.deletePassword(uuid: nil)

        // Then
        XCTAssertEqual(deletedUUIDs(), namedUUIDs)
    }

    @MainActor
    func test_deletePassword_without_uuid_when_one_deletion_fails_then_deletes_the_rest_and_throws() async throws {
        // Given
        network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword,
                                 filename: "get-application-passwords-with-replaced-passwords")
        network.simulateError(requestUrlSuffix: URLSuffix.applicationPassword + "/" + ReplacedPasswords.staleUUIDs[0],
                              error: AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 500)))
        for uuid in [ReplacedPasswords.staleUUIDs[1], ReplacedPasswords.newUUID] {
            network.simulateResponse(requestUrlSuffix: URLSuffix.applicationPassword + "/" + uuid,
                                     filename: "delete-application-password-success")
        }
        let sut = DefaultApplicationPasswordUseCase(type: .wpcom(siteID: 123, siteAddress: "https://test.com"),
                                                    network: network,
                                                    passwordName: "test-name",
                                                    storage: MockApplicationPasswordStorage())

        // When
        var failure: Error?
        do {
            try await sut.deletePassword(uuid: nil)
        } catch {
            failure = error
        }

        // Then
        XCTAssertNotNil(failure)
        XCTAssertEqual(deletedUUIDs(), ReplacedPasswords.staleUUIDs + [ReplacedPasswords.newUUID])
    }

    // MARK: - Validation

    @MainActor
    func test_validateApplicationPassword_when_signed_in_with_site_credentials_then_asks_the_site_with_the_saved_password() async throws {
        // Given
        let root = "https://test.com/wp-json/"
        let session = MockURLSession()
        session.simulateResponse(for: root + "wp/v2/users/me/application-passwords/introspect",
                                 data: Data(#"{"code":"blocked_by_plugin","message":"Blocked"}"#.utf8),
                                 statusCode: 401)
        let storage = MockApplicationPasswordStorage()
        storage.saveApplicationPassword(.init(wpOrgUsername: "demo", password: Secret("app-password"), uuid: "uuid"),
                                        for: .site(address: "https://test.com", username: "demo"))
        let sut = DefaultApplicationPasswordUseCase(type: .wporg(username: "demo", password: "site-password", siteAddress: "https://test.com"),
                                                    network: network,
                                                    storage: storage,
                                                    rootCache: MockRESTAPIRootCache(stubbedRoot: root),
                                                    validationSession: session)

        // When
        let result = try await sut.validateApplicationPassword()

        // Then
        guard case .rejected(let rejection) = result else {
            return XCTFail("Expected a rejection, got \(result)")
        }
        XCTAssertEqual(rejection, .init(code: "blocked_by_plugin", message: "Blocked"))
        let request = try XCTUnwrap(session.lastRequest)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic " + Data("demo:app-password".utf8).base64EncodedString())
        XCTAssertFalse(request.httpShouldHandleCookies)
    }

    func test_wporg_initializer_with_mismatched_endpoint_site_throws() throws {
        // Given
        let endpoints = try CookieNonceAuthenticationEndpoints(
            siteURL: XCTUnwrap(URL(string: "https://other.example"))
        )

        // When / Then
        XCTAssertThrowsError(
            try DefaultApplicationPasswordUseCase(
                username: "demo",
                password: "password",
                siteAddress: "https://test.com",
                authenticationEndpoints: endpoints,
                network: network
            )
        ) { error in
            guard case ApplicationPasswordUseCaseError.failedToConstructLoginOrAdminURLUsingSiteAddress = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }
}

private extension DefaultApplicationPasswordUseCaseTests {
    /// UUIDs in `get-application-passwords-with-replaced-passwords`, which names them all `test-name`.
    enum ReplacedPasswords {
        static let staleUUIDs = ["1d3f6b0a-0b9e-4a7e-9a35-2c8f0c6f1a01", "6c2e9d4b-7f1a-4c3e-8b52-9e0d1a2b3c02"]
        /// The UUID in `generate-application-password-using-wporg-creds-success`.
        static let newUUID = "8ef68e6b-4670-4cfd-8ca0-456e616bcd5e"
    }

    func deletedUUIDs() -> [String] {
        network.requestsForResponseData
            .compactMap { $0 as? JetpackRequest }
            .filter { $0.method == .delete }
            .compactMap { $0.path.components(separatedBy: "/").last }
    }
}
