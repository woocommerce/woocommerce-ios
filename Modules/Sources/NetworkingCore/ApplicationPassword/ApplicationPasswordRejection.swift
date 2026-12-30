import Foundation

/// A store's own refusal of an application password, such as a two-factor plugin that blocks API logins.
///
/// Neither retrying nor creating another password gets past it: the store's settings have to change.
public struct ApplicationPasswordRejection: Equatable, Sendable {
    /// The store's error code, such as `invalid_application_credentials`.
    public let code: String

    /// The store's message as plain text short enough to show, or `nil` when it sent nothing readable.
    public let message: String?

    public init(code: String, message: String?) {
        self.code = code
        self.message = message
    }
}

public extension NetworkError {
    /// The refusal this error describes, or `nil` when it isn't one.
    ///
    /// WordPress answers a wrong application password with one of a few codes of its own. Any other code on a 401 comes
    /// from the store's rules, so the password itself may be fine.
    var applicationPasswordRejection: ApplicationPasswordRejection? {
        guard responseCode == 401,
              let code = errorCode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !code.isEmpty,
              !ApplicationPasswordRejection.wrongCredentialCodes.contains(code) else {
            return nil
        }
        return ApplicationPasswordRejection(code: code, message: ApplicationPasswordRejection.displayableText(from: errorMessage))
    }
}

private extension ApplicationPasswordRejection {
    static let wrongCredentialCodes = ["incorrect_password", "invalid_username", "invalid_email"]

    static let maximumMessageLength = 240

    static func displayableText(from message: String?) -> String? {
        guard let message else {
            return nil
        }
        let text = message.strippedHTML
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !text.isEmpty else {
            return nil
        }
        guard text.count > maximumMessageLength else {
            return text
        }
        return text.prefix(maximumMessageLength).trimmingCharacters(in: .whitespaces) + "…"
    }
}
