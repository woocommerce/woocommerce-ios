import Foundation
import NetworkingCore
import Testing
@testable import WooCommerce
@testable import WordPressAuthenticator

/// Compares the store name the site credentials screen shows with the host the password is sent to.
///
/// Regression coverage for WOOMOB-5201.
@MainActor
struct SiteCredentialLoginAddressTests {

    @Test(arguments: [
        ("https://store.example", "store.example", true),
        ("https://store.example/shop", "store.example", true),
        ("http://store.example:8080/shop", "store.example", true),
        ("https://attacker.example/://mystore.com", "attacker.example", true),
        ("https://attacker.example/#://mystore.com", "attacker.example", true),
        ("https://attacker.example#://mystore.com", "attacker.example", true),
        ("https://attacker.example//mystore.com/shop", "attacker.example", true),
        ("https://attacker.example/?://mystore.com", "attacker.example", false),
        ("https://mystore.com@attacker.example", "attacker.example", false)
    ])
    func test_shown_host_when_credentials_are_submitted_then_matches_the_host_the_request_goes_to(address: String,
                                                                                                    expectedHost: String,
                                                                                                    sendsRequest: Bool) {
        // Given
        let recorder = EndpointRecorder()
        let manager = AuthenticationManager(siteCredentialLoginUseCaseFactory: { _, endpoints, _ in
            recorder.endpoints = endpoints
            return recorder
        })
        // The form builds its credentials this way in `SiteCredentialsViewController`.
        let credentials = WordPressOrgCredentials(username: "merchant", password: "password", xmlrpc: address + "/xmlrpc.php", options: [:])

        // When
        let shown = WordPressAuthenticator.displaySiteAddress(for: address)
        manager.authenticateSiteCredentials(
            credentials: credentials,
            loginURL: nil,
            adminURL: nil,
            endpointUnderVerification: nil,
            onLoading: { _ in },
            onSuccess: { _ in },
            onRecovery: { _ in true },
            onFailure: { _, _, _, _ in }
        )

        // Then
        let shownHost = String(shown.prefix { $0 != "/" && $0 != ":" })
        #expect(shownHost == expectedHost)
        #expect(recorder.endpoints?.siteURL.host == (sendsRequest ? expectedHost : nil))
        #expect(recorder.endpoints?.loginEntryURL.host == (sendsRequest ? expectedHost : nil))
    }
}

@MainActor
private final class EndpointRecorder: SiteCredentialLoginProtocol {
    var endpoints: CookieNonceAuthenticationEndpoints?
    var onStageSuccess: ((CookieNonceAuthenticationResponseStage) -> Void)?

    func cancel() {}

    func setupHandlers(onLoginSuccess: @escaping (CookieNonceAuthenticationEndpoints) -> Void,
                       onLoginFailure: @escaping (SiteCredentialLoginError, Bool, Bool) -> Void) {}

    func handleLogin(username: String, password: String) {}
}
