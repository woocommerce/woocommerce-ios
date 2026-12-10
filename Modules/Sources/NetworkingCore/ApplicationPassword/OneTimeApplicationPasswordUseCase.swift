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

    private let siteAddress: String
    private let owner: ApplicationPasswordOwner
    private let session: URLSessionProtocol
    private let storage: ApplicationPasswordStorageType
    private let discovery: (_ siteURL: String) async -> String?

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
        self.siteAddress = siteAddress.normalizedToHTTPS()
        self.session = session
        if let discovery {
            self.discovery = discovery
        } else {
            let wordpressDiscovery = WordPressAPIDiscovery()
            self.discovery = { siteURL in await wordpressDiscovery.resolveRESTAPIRootURL(for: siteURL) }
        }
    }

    public func generateNewPassword() async throws -> ApplicationPassword {
        /// We don't support generating new password for this use case.
        throw ApplicationPasswordUseCaseError.notSupported
    }

    public func validateApplicationPassword() async throws -> ApplicationPasswordValidationResult {
        guard applicationPassword != nil else {
            throw ApplicationPasswordUseCaseError.notSupported
        }

        let discoveredRoot = await discovery(siteAddress)
        let (data, response) = try await fetchIntrospectionResponse(discoveredRoot: discoveredRoot)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkError.invalidURL
        }

        if !Constants.successStatusCodes.contains(httpResponse.statusCode) {
            let error = networkError(statusCode: httpResponse.statusCode, response: data)
            if isCredentialInvalid(error) {
                return .invalid(error)
            }
            throw error
        }

        return .valid
    }

    public func deletePassword(locally: Bool) async throws {
        /// Always fetch UUID because the one in storage was generated locally only.
        /// Check `ApplicationPasswordAuthorizationWebViewController` for more details.
        let discoveredRoot = await discovery(siteAddress)
        guard let uuid = try await fetchApplicationPasswordUUID(discoveredRoot: discoveredRoot),
              let url = restAPIURL(for: Path.applicationPasswords + uuid, discoveredRoot: discoveredRoot) else {
            return
        }

        if locally {
            // Remove password from storage
            storage.removeApplicationPassword(for: owner)
        }

        let request = try URLRequest(url: url, method: .delete)
        let authenticatedRequest = authenticateRequest(request: request)
        _ = try await session.data(for: authenticatedRequest)
    }
}

private extension OneTimeApplicationPasswordUseCase {
    func fetchApplicationPasswordUUID(discoveredRoot: String?) async throws -> String? {
        guard restAPIURL(for: Path.introspect, discoveredRoot: discoveredRoot) != nil else {
            return nil
        }
        let (data, _) = try await fetchIntrospectionResponse(discoveredRoot: discoveredRoot)

        let decoder = JSONDecoder()
        if let username = applicationPassword?.wpOrgUsername {
            decoder.userInfo = [
                .wpOrgUsername: username
            ]
        }

        let password = try decoder.decode(ApplicationPassword.self, from: data)
        return password.uuid
    }

    func fetchIntrospectionResponse(discoveredRoot: String?) async throws -> (Data, URLResponse) {
        guard let url = restAPIURL(for: Path.introspect, discoveredRoot: discoveredRoot) else {
            throw NetworkError.invalidURL
        }

        let request = try URLRequest(url: url, method: .get)
        let authenticatedRequest = authenticateRequest(request: request)
        return try await session.data(for: authenticatedRequest)
    }

    func restAPIURL(for path: String, discoveredRoot: String?) -> URL? {
        let root = (discoveredRoot ?? WordPressAPIDiscovery.defaultRESTAPIRootURL(for: siteAddress)).normalizedToHTTPS()
        return URL(string: root + path)
    }

    enum Path {
        static let introspect = "wp/v2/users/me/application-passwords/introspect"
        static let applicationPasswords = "wp/v2/users/me/application-passwords/"
    }

    func authenticateRequest(request: URLRequest) -> URLRequest {
        guard let applicationPassword else {
            return request
        }
        var authenticatedRequest = request
        authenticatedRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        authenticatedRequest.setValue(UserAgent.defaultUserAgent, forHTTPHeaderField: "User-Agent")

        if let base64LoginString = ApplicationPasswordEncoder(passwordEnvelope: applicationPassword).encodedPassword() {
            authenticatedRequest.setValue("Basic \(base64LoginString)", forHTTPHeaderField: "Authorization")
        }

        // Cookies from `CookieNonceAuthenticator` should be skipped
        authenticatedRequest.httpShouldHandleCookies = false

        return authenticatedRequest
    }

    func networkError(statusCode: Int, response: Data?) -> NetworkError {
        NetworkError(responseData: response, statusCode: statusCode) ?? .unacceptableStatusCode(statusCode: statusCode, response: response)
    }

    func isCredentialInvalid(_ error: NetworkError) -> Bool {
        if let responseCode = error.responseCode,
           Constants.credentialInvalidStatusCodes.contains(responseCode) {
            return true
        }

        if let errorCode = error.errorCode,
           Constants.credentialInvalidErrorCodes.contains(errorCode) {
            return true
        }
        return false
    }

    enum Constants {
        static let successStatusCodes = 200..<300
        static let credentialInvalidStatusCodes = [401, 403]
        static let credentialInvalidErrorCodes = ["incorrect_password"]
    }
}
