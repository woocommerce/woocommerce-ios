import Foundation
import WooFoundation
import Yosemite
import struct NetworkingCore.ApplicationPassword
import struct NetworkingCore.ApplicationPasswordOwner
import struct NetworkingCore.ApplicationPasswordStorage
import protocol NetworkingCore.ApplicationPasswordStorageType
import protocol NetworkingCore.ApplicationPasswordUseCase
import class NetworkingCore.OneTimeApplicationPasswordUseCase
import enum NetworkingCore.Credentials
import struct NetworkingCore.Secret

/// Runs the self-hosted post-exchange sequence once the QR
/// `/exchange` call has minted an Application Password:
///
///   1. Build `Credentials.applicationPassword` and authenticate the stores
///      manager. Persists the AP to keychain so subsequent app-target REST
///      calls can use it.
///   2. Fetch the site via `WordPressSiteAction.fetchSiteInfo`. It requests the
///      `wp-json` root endpoint with the new AP, so a store that refuses the AP
///      already answers with an error here.
///   3. If the site does not advertise WooCommerce → deauthenticate the stores
///      manager, revoke the AP server-side (DELETE on the AP endpoint), and
///      surface `.notAWooSite`.
///   4. Run `RoleEligibilityUseCase` with `placeholderStoreID`. On
///      `insufficientRole` → deauthenticate + revoke + `.userNotEligible`. On
///      any other failure → deauthenticate + revoke + `.siteAuthFailure`, or
///      `.applicationPasswordRejected` when the store's own rules refuse the AP.
///   5. On full success: track `.signedIn` and return `.success(())`.
///
/// If the calling task is cancelled (the merchant left the QR screen), the AP is
/// revoked and the merchant is signed out right away, without waiting for the
/// step that was running.
///
/// By the time a sign-in is undone, the merchant may have signed in another way.
/// So only the session that belongs to this AP is ended, which also removes the
/// AP from the keychain, and the revoke itself never touches the keychain.
@MainActor
protocol QRLoginPostExchangeServicing {
    /// - Parameters:
    ///   - response: the `/exchange` response (its `site_url` is server-controlled).
    ///   - scannedSiteURL: the https-validated URL the merchant scanned and
    ///     confirmed on the number-match screen. Used to validate `response.siteURL`.
    func complete(_ response: SelfHostedQRLoginExchangeResponse,
                  scannedSiteURL: URL) async -> Result<Void, QRLoginUserFacingError>
}

@MainActor
final class QRLoginPostExchangeService: QRLoginPostExchangeServicing {

    /// Factory for the use case that revokes the AP, so tests can plug in a mock
    /// that doesn't touch the network.
    typealias ApplicationPasswordUseCaseFactory =
        @MainActor (ApplicationPassword, String) -> ApplicationPasswordUseCase

    private let stores: StoresManager
    private let roleEligibilityUseCase: RoleEligibilityUseCaseProtocol
    private let applicationPasswordStorage: ApplicationPasswordStorageType
    private let applicationPasswordUseCaseFactory: ApplicationPasswordUseCaseFactory
    private let analytics: Analytics

    init(stores: StoresManager = ServiceLocator.stores,
         roleEligibilityUseCase: RoleEligibilityUseCaseProtocol? = nil,
         applicationPasswordStorage: ApplicationPasswordStorageType = ApplicationPasswordStorage(),
         applicationPasswordUseCaseFactory: ApplicationPasswordUseCaseFactory? = nil,
         analytics: Analytics = ServiceLocator.analytics) {
        self.stores = stores
        self.roleEligibilityUseCase = roleEligibilityUseCase ?? RoleEligibilityUseCase(stores: stores)
        self.analytics = analytics
        self.applicationPasswordStorage = applicationPasswordStorage
        self.applicationPasswordUseCaseFactory = applicationPasswordUseCaseFactory ?? Self.defaultApplicationPasswordUseCaseFactory
    }

    func complete(_ response: SelfHostedQRLoginExchangeResponse,
                  scannedSiteURL: URL) async -> Result<Void, QRLoginUserFacingError> {
        let applicationPassword = ApplicationPassword(
            wpOrgUsername: response.userLogin,
            password: Secret(response.applicationPassword),
            // The exchange response doesn't carry the AP UUID. OneTimeApplicationPasswordUseCase
            // looks up the real one on delete via /wp/v2/users/me/application-passwords/introspect,
            // so a placeholder is fine here.
            uuid: UUID().uuidString
        )

        // The exchange response's `site_url` is server-controlled. Trusting it
        // blindly would let a malicious/compromised server bind the minted
        // credentials to a different host or downgrade the scheme to http,
        // bypassing both the scan-time https rule and the host the merchant
        // confirmed on the number-match screen. Require it to match the scanned
        // URL (exact host, same scheme and port) before authenticating against it.
        guard let siteURL = Self.validatedSiteURL(from: response, scannedSiteURL: scannedSiteURL) else {
            // The `/exchange` call already minted an AP on the scanned site, so
            // revoke it (using the trusted scanned URL — the response URL is what
            // we're rejecting) rather than leaving an orphan, then surface a
            // sign-in failure. No credentials were authenticated yet.
            let useCase = applicationPasswordUseCaseFactory(applicationPassword, scannedSiteURL.absoluteString)
            await revoke(useCase)
            return failure(.siteAuthFailure)
        }

        let useCase = applicationPasswordUseCaseFactory(applicationPassword, siteURL)

        let credentials = Credentials.applicationPassword(username: response.userLogin,
                                                          password: response.applicationPassword,
                                                          siteAddress: siteURL)
        guard Task.isCancelled == false else {
            return await undo(credentials, useCase: useCase, reason: .siteAuthFailure)
        }
        applicationPasswordStorage.saveApplicationPassword(applicationPassword,
                                                           for: .site(address: siteURL, username: response.userLogin))
        _ = stores.authenticate(credentials: credentials)

        guard let siteResult = await fetchSiteInfo(siteURL: siteURL) else {
            return await undo(credentials, useCase: useCase, reason: .siteAuthFailure)
        }
        let site: Site
        switch siteResult {
        case .success(let value):
            site = value
        case .failure(let error):
            return await undo(credentials, useCase: useCase, reason: Self.authenticationFailureKind(for: error))
        }

        guard site.isWooCommerceActive else {
            return await undo(credentials, useCase: useCase, reason: .notAWooSite)
        }

        guard let eligibility = await checkRoleEligibility() else {
            return await undo(credentials, useCase: useCase, reason: .siteAuthFailure)
        }
        switch eligibility {
        case .success:
            analytics.track(.signedIn)
            return .success(())
        case .failure(.insufficientRole):
            return await undo(credentials, useCase: useCase, reason: .userNotEligible)
        case .failure(let error):
            return await undo(credentials, useCase: useCase, reason: Self.authenticationFailureKind(for: error.underlyingError))
        }
    }
}

// MARK: - Helpers

private extension QRLoginPostExchangeService {

    func fetchSiteInfo(siteURL: String) async -> Result<Site, Error>? {
        await resultUnlessCancelled { completion in
            stores.dispatch(WordPressSiteAction.fetchSiteInfo(siteURL: siteURL, completion: completion))
        }
    }

    func checkRoleEligibility() async -> Result<Void, RoleEligibilityError>? {
        await resultUnlessCancelled { completion in
            roleEligibilityUseCase.checkEligibility(for: WooConstants.placeholderStoreID, completion: completion)
        }
    }

    /// Waits for the value `start` completes with, or returns `nil` as soon as the calling task is cancelled.
    /// The requests behind `start` can't be cancelled and may take until their timeout.
    func resultUnlessCancelled<Value: Sendable>(_ start: (@escaping @Sendable (Value) -> Void) -> Void) async -> Value? {
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self)
        start { value in
            continuation.yield(value)
            continuation.finish()
        }
        for await value in stream {
            return Task.isCancelled ? nil : value
        }
        return nil
    }

    func failure(_ kind: QRLoginUserFacingError.Kind) -> Result<Void, QRLoginUserFacingError> {
        .failure(.init(kind: kind, phase: .postExchange, primaryAction: .scanAgain))
    }

    /// Undoes a sign-in that failed or that the merchant left. The session goes first, as the revoke may take long
    /// and the merchant can sign in another way meanwhile.
    func undo(_ credentials: Credentials,
              useCase: ApplicationPasswordUseCase,
              reason: QRLoginUserFacingError.Kind) async -> Result<Void, QRLoginUserFacingError> {
        if stores.sessionManager.defaultCredentials == credentials {
            _ = stores.deauthenticate()
        }
        await revoke(useCase)
        return failure(reason)
    }

    /// Best-effort revoke. Errors are only logged: if the revoke fails we still need to surface the
    /// original user-facing error rather than masking it with a network failure on revoke.
    /// Runs in its own task, so cancelling the sign-in doesn't cancel the request.
    func revoke(_ useCase: ApplicationPasswordUseCase) async {
        await Task {
            do {
                try await useCase.deletePassword(locally: true)
            } catch {
                DDLogError("⛔️ QR login: failed to revoke the application password: \(error)")
            }
        }.value
    }

    static func authenticationFailureKind(for error: Error?) -> QRLoginUserFacingError.Kind {
        (error as? NetworkRequestError)?.applicationPasswordRejection == nil ? .siteAuthFailure : .applicationPasswordRejected
    }

    static let defaultApplicationPasswordUseCaseFactory: ApplicationPasswordUseCaseFactory = { ap, siteAddress in
        OneTimeApplicationPasswordUseCase(applicationPassword: ap,
                                          siteAddress: siteAddress,
                                          injectedStorage: InMemoryApplicationPasswordStorage())
    }

    /// Returns the server-returned `site_url` only when it matches the scanned,
    /// confirmed URL — exact host (case-insensitive) and the same scheme and port. Matching
    /// the scanned scheme inherits the parser's policy (https-only in release,
    /// http allowed in DEBUG), so no separate scheme list is duplicated here.
    /// Returns `nil` when the response URL is malformed or doesn't match, which the
    /// caller treats as a sign-in failure. On match the response value is used
    /// verbatim so a legitimate canonical path (e.g. a subdirectory install) is
    /// preserved.
    static func validatedSiteURL(from response: SelfHostedQRLoginExchangeResponse,
                                 scannedSiteURL: URL) -> String? {
        guard let responseURL = URL(string: response.siteURL),
              let responseHost = responseURL.host?.lowercased(),
              let scannedHost = scannedSiteURL.host?.lowercased(),
              responseHost == scannedHost,
              responseURL.scheme?.lowercased() == scannedSiteURL.scheme?.lowercased(),
              effectivePort(of: responseURL) == effectivePort(of: scannedSiteURL) else {
            return nil
        }
        return response.siteURL
    }

    static func effectivePort(of url: URL) -> Int {
        url.port ?? (url.scheme?.lowercased() == "http" ? 80 : 443)
    }
}

/// Holds the password being revoked, so the revoke can't replace or remove the one saved in the keychain.
private final class InMemoryApplicationPasswordStorage: ApplicationPasswordStorageType {
    private var saved: (password: ApplicationPassword, owner: ApplicationPasswordOwner)?

    func applicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? {
        saved?.owner == owner ? saved?.password : nil
    }

    func claimApplicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? {
        applicationPassword(for: owner)
    }

    func saveApplicationPassword(_ password: ApplicationPassword, for owner: ApplicationPasswordOwner) {
        saved = (password, owner)
    }

    func removeApplicationPassword(for owner: ApplicationPasswordOwner) -> ApplicationPassword? {
        guard let password = applicationPassword(for: owner) else {
            return nil
        }
        saved = nil
        return password
    }
}
