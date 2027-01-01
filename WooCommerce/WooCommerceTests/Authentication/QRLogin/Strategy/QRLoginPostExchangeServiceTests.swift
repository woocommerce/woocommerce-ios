import Foundation
import Networking
import Testing
import Yosemite
import struct NetworkingCore.ApplicationPassword
import struct NetworkingCore.ApplicationPasswordOwner
import protocol NetworkingCore.ApplicationPasswordStorageType
import protocol NetworkingCore.ApplicationPasswordUseCase
import enum NetworkingCore.ApplicationPasswordUseCaseError
import struct NetworkingCore.Secret
@testable import WooCommerce

@Suite(.timeLimit(.minutes(1)))
@MainActor
struct QRLoginPostExchangeServiceTests {

    private let response = SelfHostedQRLoginExchangeResponse(userLogin: "shopkeeper",
                                                             siteURL: "https://shop.example",
                                                             applicationPassword: "ap-secret")

    // MARK: - Happy path

    @Test func complete_when_site_is_woo_and_user_is_eligible_then_returns_success_and_tracks_signedIn() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let analytics = MockAnalyticsProvider()
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        let storage = SpyApplicationPasswordStorage()
        stubFetchSiteInfo(stores: stores, result: .success(makeWooSite()))
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase,
                                  storage: storage,
                                  analytics: analytics)

        // When
        let result = try await complete(service, response: response)

        // Then
        guard case .success = result else {
            Issue.record("Expected .success, got \(result)")
            return
        }
        #expect(storage.savedPasswords == ["ap-secret"])
        #expect(storage.savedOwners == [.site(address: "https://shop.example", username: "shopkeeper")])
        #expect(analytics.receivedEvents.contains(WooAnalyticsStat.signedIn.rawValue))
        #expect(appPasswordUseCase.deletePasswordCallCount == 0)
    }

    // MARK: - Server-controlled site_url validation

    @Test func complete_when_response_siteURL_host_differs_from_scanned_then_revokes_ap_and_returns_siteAuthFailure() async throws {
        // Given — a malicious/compromised server returns a different host than the
        // one the merchant scanned and confirmed.
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let analytics = MockAnalyticsProvider()
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase,
                                  analytics: analytics)
        let mismatchedResponse = makeResponse(siteURL: "https://evil.example")

        // When
        let result = try await complete(service, response: mismatchedResponse, scanned: "https://shop.example")

        // Then — never authenticate against the server's claimed host; revoke the
        // already-minted AP and surface a sign-in failure.
        guard case let .failure(error) = result else {
            Issue.record("Expected .failure, got \(result)")
            return
        }
        #expect(error.kind == .siteAuthFailure)
        #expect(error.phase == .postExchange)
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
        #expect(analytics.receivedEvents.contains(WooAnalyticsStat.signedIn.rawValue) == false)
    }

    @Test func complete_when_response_siteURL_downgrades_scheme_to_http_then_revokes_ap_and_returns_siteAuthFailure() async throws {
        // Given — scanned URL was https (release rule), server tries to bind the
        // credentials to a cleartext http endpoint.
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase)
        let downgradedResponse = makeResponse(siteURL: "http://shop.example")

        // When
        let result = try await complete(service, response: downgradedResponse, scanned: "https://shop.example")

        // Then
        guard case let .failure(error) = result else {
            Issue.record("Expected .failure, got \(result)")
            return
        }
        #expect(error.kind == .siteAuthFailure)
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
    }

    @Test func complete_when_response_siteURL_has_another_port_then_revokes_ap_and_does_not_sign_in() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase)

        // When
        let result = try await complete(service, response: makeResponse(siteURL: "https://shop.example"), scanned: "https://shop.example:8443")

        // Then
        #expect(result.failure?.kind == .siteAuthFailure)
        #expect(stores.authenticatedCredentials == nil)
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
    }

    @Test func complete_when_response_siteURL_matches_host_and_scheme_then_authenticates_against_response_url() async throws {
        // Given — same host and scheme but a canonical subdirectory path; the
        // response value should be used verbatim so the install path is preserved.
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        stubFetchSiteInfo(stores: stores, result: .success(makeWooSite()))
        var capturedSiteAddress: String?
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase,
                                  onSiteAddress: { capturedSiteAddress = $0 })
        let canonicalResponse = makeResponse(siteURL: "https://shop.example/blog")

        // When
        let result = try await complete(service, response: canonicalResponse, scanned: "https://shop.example")

        // Then
        guard case .success = result else {
            Issue.record("Expected .success, got \(result)")
            return
        }
        #expect(capturedSiteAddress == "https://shop.example/blog")
    }

    // MARK: - Cancellation

    @Test func complete_when_cancelled_before_authenticating_then_revokes_ap_and_does_not_sign_in() async throws {
        // Given
        let storage = SpyApplicationPasswordStorage()
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase,
                                  storage: storage)

        // When
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try? await complete(service, response: response)
        }.value

        // Then
        #expect(stores.authenticatedCredentials == nil)
        #expect(storage.savedPasswords.isEmpty)
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
        #expect(appPasswordUseCase.wasCancelledDuringDelete == false)
    }

    @Test func complete_when_cancelled_after_authenticating_then_revokes_ap_and_signs_out() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let analytics = MockAnalyticsProvider()
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        stubFetchSiteInfo(stores: stores, result: .success(makeWooSite()), beforeCompletion: {
            withUnsafeCurrentTask { $0?.cancel() }
        })
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase,
                                  analytics: analytics)

        // When
        await Task { _ = try? await complete(service, response: response) }.value

        // Then
        #expect(stores.authenticatedCredentials != nil)
        #expect(stores.isAuthenticated == false)
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
        #expect(appPasswordUseCase.wasCancelledDuringDelete == false)
        #expect(analytics.receivedEvents.contains(WooAnalyticsStat.signedIn.rawValue) == false)
    }

    @Test func complete_when_cancelled_and_merchant_signed_in_another_way_then_keeps_the_newer_session() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let newerCredentials = Credentials.wporg(username: "merchant", password: "secret", siteAddress: "https://other.example")
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        stubFetchSiteInfo(stores: stores, result: .success(makeWooSite()), beforeCompletion: {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = stores.authenticate(credentials: newerCredentials)
        })
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase)

        // When
        await Task { _ = try? await complete(service, response: response) }.value

        // Then
        #expect(stores.isAuthenticated)
        #expect(stores.sessionManager.defaultCredentials == newerCredentials)
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
    }

    @Test func complete_when_cancelled_while_a_request_is_pending_then_signs_out_without_waiting_for_it() async throws {
        // Given — the site info request never completes.
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase)
        var signIn: Task<Void, Never>?
        await withCheckedContinuation { continuation in
            stores.whenReceivingAction(ofType: WordPressSiteAction.self) { _ in
                continuation.resume()
            }
            signIn = Task { _ = try? await complete(service, response: response) }
        }
        #expect(stores.isAuthenticated)

        // When
        signIn?.cancel()
        await signIn?.value

        // Then
        #expect(stores.isAuthenticated == false)
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
    }

    // MARK: - Failure paths

    @Test func complete_when_it_fails_and_merchant_signs_in_another_way_during_the_revoke_then_keeps_the_newer_session() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let newerCredentials = Credentials.wporg(username: "merchant", password: "secret", siteAddress: "https://other.example")
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        appPasswordUseCase.onDeletePassword = { _ = stores.authenticate(credentials: newerCredentials) }
        stubFetchSiteInfo(stores: stores, result: .success(makeNonWooSite()))
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase)

        // When
        let result = try await complete(service, response: response)

        // Then
        #expect(result.failure?.kind == .notAWooSite)
        #expect(stores.isAuthenticated)
        #expect(stores.sessionManager.defaultCredentials == newerCredentials)
    }

    @Test func complete_when_fetchSiteInfo_fails_then_revokes_ap_and_returns_siteAuthFailure() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let analytics = MockAnalyticsProvider()
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        stubFetchSiteInfo(stores: stores, result: .failure(NSError(domain: "test", code: 0)))
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase,
                                  analytics: analytics)

        // When
        let result = try await complete(service, response: response)

        // Then
        guard case let .failure(error) = result else {
            Issue.record("Expected .failure, got \(result)")
            return
        }
        #expect(error.kind == .siteAuthFailure)
        #expect(error.phase == .postExchange)
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
        #expect(appPasswordUseCase.deletePasswordLocally == true)
        #expect(analytics.receivedEvents.contains(WooAnalyticsStat.signedIn.rawValue) == false)
    }

    @Test(arguments: [true, false])
    func complete_when_the_store_rejects_the_ap_then_revokes_it_and_returns_applicationPasswordRejected(atSiteInfo: Bool) async throws {
        // Given
        let body = #"{"code":"invalid_application_credentials","message":"Error: API login for user disabled."}"#
        let rejection = NetworkRequestError.unacceptableStatusCode(statusCode: 401, response: Data(body.utf8))
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        stubFetchSiteInfo(stores: stores, result: atSiteInfo ? .failure(rejection) : .success(makeWooSite()))
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .failure(.unknown(error: rejection))),
                                  appPasswordUseCase: appPasswordUseCase)

        // When
        let result = try await complete(service, response: response)

        // Then
        #expect(result.failure == .init(kind: .applicationPasswordRejected, phase: .postExchange, primaryAction: .scanAgain))
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
        #expect(stores.isAuthenticated == false)
    }

    @Test func complete_when_site_is_not_woo_then_revokes_ap_and_returns_notAWooSite() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        stubFetchSiteInfo(stores: stores, result: .success(makeNonWooSite()))
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase)

        // When
        let result = try await complete(service, response: response)

        // Then
        guard case let .failure(error) = result else {
            Issue.record("Expected .failure, got \(result)")
            return
        }
        #expect(error.kind == .notAWooSite)
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
    }

    @Test func complete_when_user_role_insufficient_then_revokes_ap_and_returns_userNotEligible() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        stubFetchSiteInfo(stores: stores, result: .success(makeWooSite()))
        let info = StorageEligibilityErrorInfo(name: "shopkeeper", roles: ["author"])
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .failure(.insufficientRole(info: info))),
                                  appPasswordUseCase: appPasswordUseCase)

        // When
        let result = try await complete(service, response: response)

        // Then
        guard case let .failure(error) = result else {
            Issue.record("Expected .failure, got \(result)")
            return
        }
        #expect(error.kind == .userNotEligible)
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
    }

    @Test func complete_when_role_check_errors_then_returns_siteAuthFailure() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        stubFetchSiteInfo(stores: stores, result: .success(makeWooSite()))
        let underlying = NSError(domain: "test", code: 42)
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .failure(.unknown(error: underlying))),
                                  appPasswordUseCase: appPasswordUseCase)

        // When
        let result = try await complete(service, response: response)

        // Then
        guard case let .failure(error) = result else {
            Issue.record("Expected .failure, got \(result)")
            return
        }
        #expect(error.kind == .siteAuthFailure)
        #expect(appPasswordUseCase.deletePasswordCallCount == 1)
    }

    @Test func complete_when_revoke_itself_fails_then_still_surfaces_original_error() async throws {
        // Given — revoke throws, we should still bubble up the original failure.
        let stores = MockStoresManager(sessionManager: try makeIsolatedSessionManager())
        stubFetchSiteInfo(stores: stores, result: .success(makeNonWooSite()))
        let appPasswordUseCase = MockApplicationPasswordUseCase()
        appPasswordUseCase.deletePasswordError = ApplicationPasswordUseCaseError.applicationPasswordsDisabled
        let service = makeService(stores: stores,
                                  roleEligibility: StubRoleEligibilityUseCase(result: .success(())),
                                  appPasswordUseCase: appPasswordUseCase)

        // When
        let result = try await complete(service, response: response)

        // Then
        guard case let .failure(error) = result else {
            Issue.record("Expected .failure, got \(result)")
            return
        }
        #expect(error.kind == .notAWooSite) // original error preserved
        #expect(appPasswordUseCase.deletePasswordCallCount == 1) // revoke was attempted
    }
}

// MARK: - Helpers

@MainActor
private extension QRLoginPostExchangeServiceTests {

    /// Calls `complete` with a scanned URL, defaulting to one that matches the
    /// default `response.siteURL` so the validation step passes for the existing
    /// cases. Uses `#require` rather than force-unwrap per project conventions.
    func complete(_ service: QRLoginPostExchangeService,
                  response: SelfHostedQRLoginExchangeResponse,
                  scanned: String = "https://shop.example") async throws -> Result<Void, QRLoginUserFacingError> {
        let scannedURL = try #require(URL(string: scanned))
        return await service.complete(response, scannedSiteURL: scannedURL)
    }

    func makeService(stores: MockStoresManager,
                     roleEligibility: RoleEligibilityUseCaseProtocol,
                     appPasswordUseCase: MockApplicationPasswordUseCase,
                     storage: SpyApplicationPasswordStorage = SpyApplicationPasswordStorage(),
                     analytics: MockAnalyticsProvider = MockAnalyticsProvider(),
                     onSiteAddress: ((String) -> Void)? = nil) -> QRLoginPostExchangeService {
        QRLoginPostExchangeService(
            stores: stores,
            roleEligibilityUseCase: roleEligibility,
            applicationPasswordStorage: storage,
            applicationPasswordUseCaseFactory: { _, siteAddress in
                onSiteAddress?(siteAddress)
                return appPasswordUseCase
            },
            analytics: WooAnalytics(analyticsProvider: analytics)
        )
    }

    func stubFetchSiteInfo(stores: MockStoresManager,
                           result: Result<Site, Error>,
                           beforeCompletion: @escaping () -> Void = {}) {
        stores.whenReceivingAction(ofType: WordPressSiteAction.self) { action in
            if case let .fetchSiteInfo(_, _, completion) = action {
                beforeCompletion()
                completion(result)
            }
        }
    }

    /// `SessionManager.makeForTesting()` shares its storage with the tests running in parallel, which may change the saved credentials.
    func makeIsolatedSessionManager() throws -> SessionManager {
        let name = "QRLoginPostExchangeServiceTests.\(UUID().uuidString)"
        return SessionManager(defaults: try #require(UserDefaults(suiteName: name)), keychainServiceName: name)
    }

    func makeResponse(siteURL: String) -> SelfHostedQRLoginExchangeResponse {
        SelfHostedQRLoginExchangeResponse(userLogin: "shopkeeper",
                                          siteURL: siteURL,
                                          applicationPassword: "ap-secret")
    }

    func makeWooSite() -> Site {
        Site.fake().copy(siteID: 99, name: "Shop", isWooCommerceActive: true)
    }

    func makeNonWooSite() -> Site {
        Site.fake().copy(siteID: 99, name: "Plain WP", isWooCommerceActive: false)
    }
}

// MARK: - Mocks

@MainActor
private final class MockApplicationPasswordUseCase: ApplicationPasswordUseCase {
    let applicationPassword: ApplicationPassword? = ApplicationPassword(
        wpOrgUsername: "u",
        password: Secret("p"),
        uuid: "uuid"
    )
    let canRegenerateApplicationPassword: Bool = false

    var deletePasswordCallCount = 0
    var deletePasswordLocally = false
    var wasCancelledDuringDelete = false
    var deletePasswordError: Error?
    var onDeletePassword: () -> Void = {}

    func generateNewPassword() async throws -> ApplicationPassword {
        throw ApplicationPasswordUseCaseError.notSupported
    }

    func deletePassword(locally: Bool) async throws {
        deletePasswordCallCount += 1
        deletePasswordLocally = locally
        wasCancelledDuringDelete = Task.isCancelled
        onDeletePassword()
        if let deletePasswordError {
            throw deletePasswordError
        }
    }
}

private final class SpyApplicationPasswordStorage: ApplicationPasswordStorageType {
    private(set) var savedPasswords: [String] = []
    private(set) var savedOwners: [ApplicationPasswordOwner] = []

    func applicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? { nil }

    func claimApplicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? { nil }

    func saveApplicationPassword(_ password: ApplicationPassword, for owner: ApplicationPasswordOwner) {
        savedPasswords.append(password.password.secretValue)
        savedOwners.append(owner)
    }

    func removeApplicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? { nil }
}

private final class StubRoleEligibilityUseCase: RoleEligibilityUseCaseProtocol {
    private let result: Result<Void, RoleEligibilityError>

    init(result: Result<Void, RoleEligibilityError>) {
        self.result = result
    }

    func checkEligibility(for storeID: Int64, completion: @escaping (Result<Void, RoleEligibilityError>) -> Void) {
        completion(result)
    }
}
