import Foundation
import enum Alamofire.AFError
import struct Alamofire.HTTPMethod
import KeychainAccess

#if !os(watchOS)
import UIKit
#else
import WatchKit
#endif

public enum ApplicationPasswordUseCaseError: Error {
    case duplicateName
    case applicationPasswordsDisabled
    case failedToConstructLoginOrAdminURLUsingSiteAddress
    case unauthorizedRequest
    /// The site's login page rejected the saved username or password.
    case siteCredentialsRejected
    case unableToFindPasswordUUID
    case notSupported
}

public enum ApplicationPasswordValidationResult {
    case valid
    case invalid(Error)
    /// The store refuses the password with its own error, so the password itself may be fine.
    case rejected(ApplicationPasswordRejection)
}

public protocol ApplicationPasswordUseCase {
    /// Returns the locally saved ApplicationPassword if available
    ///
    var applicationPassword: ApplicationPassword? { get }

    /// Whether the use case is capable of re-generating password
    var canRegenerateApplicationPassword: Bool { get }

    /// Whether the use case is capable of validating the stored password with the site.
    ///
    var canValidateApplicationPassword: Bool { get }

    /// Generates new ApplicationPassword
    ///
    /// - Returns: Generated `ApplicationPassword` instance
    ///
    func generateNewPassword() async throws -> ApplicationPassword

    /// Validates the stored application password with the site.
    ///
    func validateApplicationPassword() async throws -> ApplicationPasswordValidationResult

    /// Deletes the application password
    ///
    /// - Parameter locally: Determines whether to remove the password from the local storage
    /// or only sends an API request to delete it from the site.
    ///
    func deletePassword(locally: Bool) async throws

    /// Deletes the password with `uuid` from the site, or this device's passwords found by name when `uuid` is `nil`.
    /// The saved password is left as is.
    ///
    func deletePassword(uuid: String?) async throws
}

public extension ApplicationPasswordUseCase {
    var canValidateApplicationPassword: Bool { false }

    func deletePassword(uuid: String?) async throws {
        try await deletePassword(locally: false)
    }

    func validateApplicationPassword() async throws -> ApplicationPasswordValidationResult {
        throw ApplicationPasswordUseCaseError.notSupported
    }
}

public final class DefaultApplicationPasswordUseCase: ApplicationPasswordUseCase {
    private let detectUnexpectedResponses: Bool

    /// Authentication type
    ///
    private let authenticationType: AuthenticationType

    /// To generate and delete application password
    ///
    private let network: Network

    /// To store application password
    ///
    private let storage: ApplicationPasswordStorageType

    /// Used to name the password in wpadmin.
    ///
    private let applicationPasswordName: String

    /// Background task that discovers the REST API root URL eagerly on init,
    /// so REST requests made immediately after use the correct base path.
    /// Only used when the network is not `AlamofireNetwork` (which handles discovery internally).
    ///
    private let discoveryTask: Task<Void, Never>?

    /// Checks the saved password with a site authenticated by username and password.
    /// `nil` for stores reached through WordPress.com, where the Jetpack tunnel is the fallback.
    ///
    private let validator: ApplicationPasswordValidator?

    /// Internal initializer
    public init(type: AuthenticationType,
                network: Network,
                passwordName: String? = nil,
                storage: ApplicationPasswordStorageType? = nil,
                rootCache: RESTAPIRootCaching = WordPressRESTAPIRootCache.shared,
                validationSession: URLSessionProtocol = URLSession.shared,
                detectUnexpectedResponses: Bool = false) {
        self.detectUnexpectedResponses = detectUnexpectedResponses
        self.authenticationType = type
        self.validator = Self.makeValidator(for: type, rootCache: rootCache, session: validationSession)
        self.storage = storage ?? ApplicationPasswordStorage(keychain: Keychain(service: WooConstants.keychainServiceName))
        self.network = network
        self.applicationPasswordName = passwordName ?? Self.createPasswordName()

        if case .wporg(_, _, let siteAddress) = type, !(network is AlamofireNetwork) {
            self.discoveryTask = Self.makeDiscoveryTask(for: siteAddress, rootCache: rootCache)
        } else {
            self.discoveryTask = nil
        }
    }

    /// Public initializer for wporg authentication
    public init(username: String,
                password: String,
                siteAddress: String,
                authenticationEndpoints: CookieNonceAuthenticationEndpoints? = nil,
                network: Network? = nil,
                storage: ApplicationPasswordStorageType? = nil,
                rootCache: RESTAPIRootCaching = WordPressRESTAPIRootCache.shared,
                validationSession: URLSessionProtocol = URLSession.shared,
                detectUnexpectedResponses: Bool = false) throws {
        let defaultEndpoints: CookieNonceAuthenticationEndpoints
        do {
            guard let siteURL = URL(string: siteAddress) else {
                throw ApplicationPasswordUseCaseError.failedToConstructLoginOrAdminURLUsingSiteAddress
            }
            defaultEndpoints = try CookieNonceAuthenticationEndpoints(siteURL: siteURL)
        } catch {
            DDLogWarn("⚠️ Cannot construct login URL and admin URL for site \(siteAddress)")
            throw ApplicationPasswordUseCaseError.failedToConstructLoginOrAdminURLUsingSiteAddress
        }

        let resolvedEndpoints = authenticationEndpoints ?? defaultEndpoints
        guard resolvedEndpoints.siteURL == defaultEndpoints.siteURL else {
            DDLogWarn("⚠️ Cookie nonce authentication endpoints do not match site \(siteAddress)")
            throw ApplicationPasswordUseCaseError.failedToConstructLoginOrAdminURLUsingSiteAddress
        }

        self.detectUnexpectedResponses = detectUnexpectedResponses
        self.authenticationType = .wporg(username: username, password: password, siteAddress: siteAddress)
        self.validator = Self.makeValidator(for: authenticationType, rootCache: rootCache, session: validationSession)
        self.storage = storage ?? ApplicationPasswordStorage(keychain: Keychain(service: WooConstants.keychainServiceName))
        self.applicationPasswordName = Self.createPasswordName()

        if let network {
            self.network = network
            self.discoveryTask = network is AlamofireNetwork ? nil : Self.makeDiscoveryTask(for: siteAddress, rootCache: rootCache)
        } else {
            // Prepares the authenticator with username and password
            let config = CookieNonceAuthenticatorConfiguration(username: username,
                                                               password: password,
                                                               endpoints: resolvedEndpoints)
            self.network = WordPressOrgNetwork(configuration: config, siteAddress: siteAddress)
            self.discoveryTask = Self.makeDiscoveryTask(for: siteAddress, rootCache: rootCache)
        }
    }

    /// Eagerly resolves the REST API root URL unless it is already cached.
    ///
    private static func makeDiscoveryTask(for siteAddress: String, rootCache: RESTAPIRootCaching) -> Task<Void, Never>? {
        guard rootCache.root(for: siteAddress) == nil else {
            return nil
        }
        return Task {
            // The root may have been cached between this task being created and started.
            guard rootCache.root(for: siteAddress) == nil else { return }
            _ = await WordPressAPIDiscovery().resolveRESTAPIRootURL(for: siteAddress)
        }
    }

    private static func makeValidator(for type: AuthenticationType,
                                      rootCache: RESTAPIRootCaching,
                                      session: URLSessionProtocol) -> ApplicationPasswordValidator? {
        guard case let .wporg(_, _, siteAddress) = type else {
            return nil
        }
        return ApplicationPasswordValidator(siteAddress: siteAddress, session: session) { _ in
            if let cachedRoot = rootCache.root(for: siteAddress) {
                return cachedRoot
            }
            return await WordPressAPIDiscovery().resolveRESTAPIRootURL(for: siteAddress)
        }
    }

    /// Returns the locally saved ApplicationPassword if available
    ///
    public var applicationPassword: ApplicationPassword? {
        storage.applicationPassword(for: owner)
    }

    /// Whether the use case is capable of re-generating password
    public var canRegenerateApplicationPassword: Bool { true }

    public var canValidateApplicationPassword: Bool {
        validator != nil && applicationPassword != nil
    }

    public func validateApplicationPassword() async throws -> ApplicationPasswordValidationResult {
        guard let validator, let applicationPassword else {
            throw ApplicationPasswordUseCaseError.notSupported
        }
        return try await validator.validate(applicationPassword)
    }

    /// Generates new ApplicationPassword
    ///
    /// When `duplicateName` error occurs this method will delete the password and try generating again.
    /// Once the new password is saved, this device's other passwords are deleted from the site.
    ///
    /// - Returns: Generated `ApplicationPassword` instance
    ///
    public func generateNewPassword() async throws -> ApplicationPassword {
        let applicationPassword = try await {
            do {
                return try await createApplicationPassword()
            } catch ApplicationPasswordUseCaseError.duplicateName {
                do {
                    try await deletePassword(locally: true)
                } catch ApplicationPasswordUseCaseError.unableToFindPasswordUUID {
                    // No password found with the `applicationPasswordName`
                    // We can proceed to the creation step
                }
                return try await createApplicationPassword()
            }
        }()

        // The store may have changed while the password was created, so it's saved for the store it was created for.
        storage.saveApplicationPassword(applicationPassword, for: owner)
        await deletePasswords(otherThan: applicationPassword.uuid)
        return applicationPassword
    }

    /// Deletes the application password
    ///
    ///  Deletes locally and also sends an API request to delete it from the site
    ///
    public func deletePassword(locally: Bool) async throws {
        // Removing returns the removed password, so its uuid is the one deleted from the site.
        try await deletePassword(uuid: locally ? storage.removeApplicationPassword(for: owner)?.uuid : nil)
    }

    public func deletePassword(uuid: String?) async throws {
        if let uuid {
            return try await deleteApplicationPassword(uuid)
        }
        let uuids = try await fetchUUIDsForApplicationPassword(applicationPasswordName)
        guard !uuids.isEmpty else {
            throw ApplicationPasswordUseCaseError.unableToFindPasswordUUID
        }
        try await deleteApplicationPasswords(uuids)
    }
}

private extension DefaultApplicationPasswordUseCase {
    var owner: ApplicationPasswordOwner {
        switch authenticationType {
        case let .wporg(username, _, siteAddress):
            return .site(address: siteAddress, username: username)
        case let .wpcom(_, siteAddress):
            return .wpcomSite(address: siteAddress)
        }
    }

    /// Awaits REST API discovery before making REST requests when the network is not `AlamofireNetwork`.
    /// No-op when the discovery task is nil (e.g. for wpcom auth or when `AlamofireNetwork` handles it).
    ///
    func awaitDiscoveryIfNeeded() async {
        await discoveryTask?.value
    }

    /// Helper method to create password name from device
    static func createPasswordName() -> String {
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "Unknown"
        #if !os(watchOS)
        let model = UIDevice.current.model
        let identifierForVendor = UIDevice.current.identifierForVendor?.uuidString ?? ""
        return "\(bundleIdentifier).ios-app-client.\(model).\(identifierForVendor)"
        #else
        let model = WKInterfaceDevice.current().model
        let identifierForVendor =
        WKInterfaceDevice.current().identifierForVendor?.uuidString ?? ""
        return "\(bundleIdentifier).watch-app-client.\(model).\(identifierForVendor)"
        #endif
    }

    /// Helper method to construct network requests either directly with the remote site
    /// or through Jetpack proxy.
    func constructRequest(method: HTTPMethod, path: String, parameters: RequestParameterDictionary? = nil) -> Request {
        constructRequest(method: method, path: path, requestParameters: parameters)
    }

    func constructRequest<Value: RequestParameterValueConvertible>(method: HTTPMethod, path: String, parameters: [String: Value]) -> Request {
        constructRequest(method: method, path: path, requestParameters: parameters.requestParameterDictionary)
    }

    private func constructRequest(method: HTTPMethod, path: String, requestParameters: RequestParameterDictionary?) -> Request {
        let request: Request = switch authenticationType {
        case .wpcom(let siteID, _):
            JetpackRequest(wooApiVersion: .none,
                           method: method,
                           siteID: siteID,
                           path: path,
                           parameters: requestParameters)
        case .wporg(_, _, let siteAddress):
            RESTRequest(siteURL: siteAddress,
                        method: method,
                        path: path,
                        parameters: requestParameters)
        }
        return UnexpectedResponseRequest.wrap(request, enabled: detectUnexpectedResponses)
    }

    /// Creates application password using WordPress.com authentication token
    ///
    /// - Returns: Generated `ApplicationPassword`
    ///
    func createApplicationPassword() async throws -> ApplicationPassword {
        let passwordName = applicationPasswordName

        let parameters = [ParameterKey.name: passwordName]
        let request = constructRequest(method: .post,
                                       path: Path.applicationPasswords,
                                       parameters: parameters)
        let wpOrgUsername = try await {
            switch authenticationType {
            case .wporg(let username, _, _):
                return username
            case .wpcom(let siteID, _):
                return try await fetchWPOrgUsername(siteID: siteID)
            }
        }()

        await awaitDiscoveryIfNeeded()
        return try await withCheckedThrowingContinuation { continuation in
            network.responseData(for: request) { result in
                switch result {
                case .success(let data):
                    do {
                        let mapper = ApplicationPasswordMapper(wpOrgUsername: wpOrgUsername)
                        let password = try mapper.map(response: data)
                        continuation.resume(returning: password)
                    } catch {
                        if self.detectUnexpectedResponses, error is DecodingError, let policy = request as? UnexpectedResponseRequest {
                            continuation.resume(throwing: policy.makeError(kind: .unexpectedContent))
                        } else {
                            continuation.resume(throwing: error)
                        }
                    }
                case .failure(let error):
                    guard let error = error as? AFError else {
                        continuation.resume(throwing: error)
                        return
                    }

                    switch error {
                    case .requestRetryFailed(CookieNonceAuthenticator.Error.authenticationFailed(.invalidCredentials), _):
                        continuation.resume(throwing: ApplicationPasswordUseCaseError.siteCredentialsRejected)
                    case .responseValidationFailed(reason: .unacceptableStatusCode(code: ErrorCode.notFound)):
                        continuation.resume(throwing: ApplicationPasswordUseCaseError.applicationPasswordsDisabled)
                    case .responseValidationFailed(reason: .unacceptableStatusCode(code: ErrorCode.applicationPasswordsDisabledErrorCode)):
                        continuation.resume(throwing: ApplicationPasswordUseCaseError.applicationPasswordsDisabled)
                    case .responseValidationFailed(reason: .unacceptableStatusCode(code: ErrorCode.duplicateNameErrorCode)):
                        continuation.resume(throwing: ApplicationPasswordUseCaseError.duplicateName)
                    case .responseValidationFailed(reason: .unacceptableStatusCode(code: ErrorCode.unauthorized)):
                        continuation.resume(throwing: ApplicationPasswordUseCaseError.unauthorizedRequest)
                    default:
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    /// Deletes this device's passwords other than `uuid` from the site.
    ///
    /// Since WordPress 6.7, creating a password with a name in use succeeds instead of failing with `duplicateName`,
    /// so the password it replaces stays on the site unless it's deleted here.
    /// Failures are only logged, as the new password works either way.
    ///
    func deletePasswords(otherThan uuid: String) async {
        do {
            let staleUUIDs = try await fetchUUIDsForApplicationPassword(applicationPasswordName).filter { $0 != uuid }
            try await deleteApplicationPasswords(staleUUIDs)
        } catch {
            DDLogWarn("⚠️ Could not delete replaced application passwords: \(error)")
        }
    }

    /// Deletes every password in `uuids` from the site, then throws the first failure.
    /// One failure doesn't stop the others from being deleted.
    ///
    func deleteApplicationPasswords(_ uuids: [String]) async throws {
        var firstError: Error?
        for uuid in uuids {
            do {
                try await deleteApplicationPassword(uuid)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError {
            throw firstError
        }
    }

    /// Returns the UUIDs of the site's application passwords named `passwordName`.
    ///
    func fetchUUIDsForApplicationPassword(_ passwordName: String) async throws -> [String] {
        let request = constructRequest(method: .get, path: Path.applicationPasswords)

        await awaitDiscoveryIfNeeded()
        return try await withCheckedThrowingContinuation { continuation in
            network.responseData(for: request) { result in
                switch result {
                case .success(let data):
                    do {
                        let mapper = ApplicationPasswordNameAndUUIDMapper()
                        let list = try mapper.map(response: data)
                        continuation.resume(returning: list.filter { $0.name == passwordName }.map(\.uuid))
                    } catch {
                        if self.detectUnexpectedResponses, error is DecodingError, let policy = request as? UnexpectedResponseRequest {
                            continuation.resume(throwing: policy.makeError(kind: .unexpectedContent))
                        } else {
                            continuation.resume(throwing: error)
                        }
                    }
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Deletes application password using UUID
    ///
    func deleteApplicationPassword(_ uuid: String) async throws {
        let request = constructRequest(method: .delete, path: Path.applicationPasswords + "/" + uuid)

        await awaitDiscoveryIfNeeded()
        try await withCheckedThrowingContinuation { continuation in
            network.responseData(for: request) { result in
                switch result {
                case .success:
                    continuation.resume()
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func fetchWPOrgUsername(siteID: Int64) async throws -> String {
        let parameters = [
            ParameterKey.context: Constants.editValue
        ]
        let request = JetpackRequest(wooApiVersion: .none,
                                     method: .get,
                                     siteID: siteID,
                                     path: Path.userDetails,
                                     parameters: parameters)
        return try await withCheckedThrowingContinuation { continuation in
            network.responseData(for: request) { result in
                switch result {
                case .success(let data):
                    let mapper = UserMapper(siteID: siteID)
                    do {
                        let user = try mapper.map(response: data)
                        continuation.resume(returning: user.username)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

extension DefaultApplicationPasswordUseCase {
    public enum AuthenticationType {
        case wporg(username: String, password: String, siteAddress: String)
        case wpcom(siteID: Int64, siteAddress: String)
    }
}

// MARK: - Constants
//
private extension DefaultApplicationPasswordUseCase {
    enum Path {
        static let applicationPasswords = "wp/v2/users/me/application-passwords"
        static let userDetails = "wp/v2/users/me"
    }

    enum ParameterKey {
        static let name = "name"
        static let context = "context"
    }

    enum ErrorCode {
        static let notFound = 404
        static let applicationPasswordsDisabledErrorCode = 501
        static let duplicateNameErrorCode = 409
        static let unauthorized = 401
    }

    enum Constants {
        static let editValue = "edit"
    }
}
