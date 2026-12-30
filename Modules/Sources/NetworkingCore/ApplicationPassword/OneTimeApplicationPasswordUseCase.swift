import Foundation
import KeychainAccess

public protocol URLSessionProtocol: AnyObject, Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: URLSessionProtocol {}

/// Use case to save application password generated from web view;
/// The password will not be re-generated because no cookie authentication is available.
///
public final class OneTimeApplicationPasswordUseCase: ApplicationPasswordUseCase {
    public let applicationPassword: ApplicationPassword?

    /// Whether the use case is capable of re-generating password
    public var canRegenerateApplicationPassword: Bool { false }

    /// Whether the use case is capable of validating the stored password with the site.
    public var canValidateApplicationPassword: Bool {
        applicationPassword != nil
    }

    private let owner: ApplicationPasswordOwner
    private let session: URLSessionProtocol
    private let storage: ApplicationPasswordStorageType
    private let validator: ApplicationPasswordValidator

    /// Saves `applicationPassword` for its user on `siteAddress`.
    public convenience init(applicationPassword: ApplicationPassword,
                            siteAddress: String,
                            injectedStorage: ApplicationPasswordStorageType? = nil,
                            session: URLSessionProtocol = URLSession(configuration: .default),
                            discovery: ((_ siteURL: String) async -> String?)? = nil) {
        let storage = injectedStorage ?? ApplicationPasswordStorage(keychain: Keychain(service: WooConstants.keychainServiceName))
        storage.saveApplicationPassword(applicationPassword,
                                        for: .site(address: siteAddress, username: applicationPassword.wpOrgUsername))
        self.init(username: applicationPassword.wpOrgUsername,
                  siteAddress: siteAddress,
                  injectedStorage: storage,
                  session: session,
                  discovery: discovery)
    }

    /// Uses the password saved for `username` on `siteAddress`, if any.
    public init(username: String,
                siteAddress: String,
                injectedStorage: ApplicationPasswordStorageType? = nil,
                session: URLSessionProtocol = URLSession(configuration: .default),
                discovery: ((_ siteURL: String) async -> String?)? = nil) {
        self.storage = injectedStorage ?? ApplicationPasswordStorage(keychain: Keychain(service: WooConstants.keychainServiceName))
        self.owner = .site(address: siteAddress, username: username)
        // This login can't create a new password and is tied to one site, so a password saved before owners
        // were recorded is its own.
        self.applicationPassword = storage.claimApplicationPassword(for: owner)
        self.session = session
        let wordpressDiscovery = WordPressAPIDiscovery()
        self.validator = ApplicationPasswordValidator(siteAddress: siteAddress,
                                                      session: session,
                                                      discovery: discovery ?? { await wordpressDiscovery.resolveRESTAPIRootURL(for: $0) })
    }

    public func generateNewPassword() async throws -> ApplicationPassword {
        /// We don't support generating new password for this use case.
        throw ApplicationPasswordUseCaseError.notSupported
    }

    public func validateApplicationPassword() async throws -> ApplicationPasswordValidationResult {
        guard let applicationPassword else {
            throw ApplicationPasswordUseCaseError.notSupported
        }
        return try await validator.validate(applicationPassword)
    }

    public func deletePassword(locally: Bool) async throws {
        /// Always fetch UUID because the one in storage was generated locally only.
        /// Check `ApplicationPasswordAuthorizationWebViewController` for more details.
        let discoveredRoot = await validator.discoveredRoot()
        let uuid = try await fetchApplicationPasswordUUID(discoveredRoot: discoveredRoot)
        guard let url = validator.restAPIURL(for: Path.applicationPasswords + uuid, discoveredRoot: discoveredRoot) else {
            return
        }

        if locally {
            // Remove password from storage
            storage.removeApplicationPassword(for: owner)
        }

        let request = try URLRequest(url: url, method: .delete)
        _ = try await session.data(for: validator.authenticate(request, with: applicationPassword))
    }
}

private extension OneTimeApplicationPasswordUseCase {
    func fetchApplicationPasswordUUID(discoveredRoot: String?) async throws -> String {
        let (data, _) = try await validator.fetchIntrospectionResponse(for: applicationPassword, discoveredRoot: discoveredRoot)

        let decoder = JSONDecoder()
        if let username = applicationPassword?.wpOrgUsername {
            decoder.userInfo = [
                .wpOrgUsername: username
            ]
        }

        let password = try decoder.decode(ApplicationPassword.self, from: data)
        return password.uuid
    }

    enum Path {
        static let applicationPasswords = "wp/v2/users/me/application-passwords/"
    }
}
