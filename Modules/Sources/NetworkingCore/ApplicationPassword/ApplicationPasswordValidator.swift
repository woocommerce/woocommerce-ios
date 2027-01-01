import Foundation

/// Asks a store whether it accepts an application password, through WordPress's introspection endpoint.
struct ApplicationPasswordValidator {
    private let siteAddress: String
    private let session: URLSessionProtocol
    private let discovery: (_ siteURL: String) async -> String?

    init(siteAddress: String,
         session: URLSessionProtocol,
         discovery: @escaping (_ siteURL: String) async -> String?) {
        self.siteAddress = siteAddress.normalizedToHTTPS()
        self.session = session
        self.discovery = discovery
    }

    func validate(_ password: ApplicationPassword) async throws -> ApplicationPasswordValidationResult {
        let (data, response) = try await fetchIntrospectionResponse(for: password, discoveredRoot: await discoveredRoot())

        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkError.invalidURL
        }

        guard let error = NetworkError(responseData: data, statusCode: httpResponse.statusCode) else {
            return .valid
        }
        FailedResponseLogger().logIfNeeded(error: error,
                                           contentType: httpResponse.value(forHTTPHeaderField: "Content-Type"),
                                           request: httpResponse.url.map { URLRequest(url: $0) })
        if let errorCode = error.errorCode, Constants.disabledErrorCodes.contains(errorCode) {
            return .invalid(ApplicationPasswordUseCaseError.applicationPasswordsDisabled)
        }
        if let rejection = error.applicationPasswordRejection {
            return .rejected(rejection)
        }
        if isCredentialInvalid(error) {
            return .invalid(error)
        }
        throw error
    }

    func discoveredRoot() async -> String? {
        await discovery(siteAddress)
    }

    func fetchIntrospectionResponse(for password: ApplicationPassword?, discoveredRoot: String?) async throws -> (Data, URLResponse) {
        guard let url = restAPIURL(for: Path.introspect, discoveredRoot: discoveredRoot) else {
            throw NetworkError.invalidURL
        }

        let request = try URLRequest(url: url, method: .get)
        return try await session.data(for: authenticate(request, with: password))
    }

    func restAPIURL(for path: String, discoveredRoot: String?) -> URL? {
        let root = (discoveredRoot ?? WordPressAPIDiscovery.defaultRESTAPIRootURL(for: siteAddress)).normalizedToHTTPS()
        return URL(string: root + path)
    }

    func authenticate(_ request: URLRequest, with password: ApplicationPassword?) -> URLRequest {
        guard let password else {
            return request
        }
        var authenticatedRequest = request
        authenticatedRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        authenticatedRequest.setValue(UserAgent.defaultUserAgent, forHTTPHeaderField: "User-Agent")

        if let base64LoginString = ApplicationPasswordEncoder(passwordEnvelope: password).encodedPassword() {
            authenticatedRequest.setValue("Basic \(base64LoginString)", forHTTPHeaderField: "Authorization")
        }

        // Cookies from `CookieNonceAuthenticator` should be skipped
        authenticatedRequest.httpShouldHandleCookies = false

        return authenticatedRequest
    }
}

private extension ApplicationPasswordValidator {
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

    enum Path {
        static let introspect = "wp/v2/users/me/application-passwords/introspect"
    }

    enum Constants {
        static let credentialInvalidStatusCodes = [401, 403]
        static let credentialInvalidErrorCodes = ["incorrect_password"]
        static let disabledErrorCodes = ["application_passwords_disabled", "application_passwords_disabled_for_user"]
    }
}
