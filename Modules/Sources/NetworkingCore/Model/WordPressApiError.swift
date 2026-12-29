import Foundation

/// WordPress API Request Error
///
public enum WordPressApiError: Error, Decodable, Equatable {

    /// Unknown: Represents an unmapped remote error.
    ///
    case unknown(code: String, message: String)

    /// An order already exists for this IAP receipt
    ///
    case productPurchased

    /// The transaction type for this IAP receipt is expected to be processed
    /// via the server-to-server notification method, not sent from the app
    case transactionReasonInvalid(message: String)

    /// Decodable Initializer.
    ///
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let code = try container.decode(String.self, forKey: .code)
        let message = try container.decode(String.self, forKey: .message)

        switch code {
        case Constants.productPurchased:
            self = .productPurchased
        case Constants.transactionReasonInvalid:
            self = .transactionReasonInvalid(message: message)
        default:
            self = .unknown(code: code, message: message)
        }
    }

    /// The message from the server, for the technical details on the merchant's own screen.
    ///
    public var message: String? {
        switch self {
        case .unknown(_, let message), .transactionReasonInvalid(let message):
            return message
        case .productPurchased:
            return nil
        }
    }

    /// Short, masked excerpt of `message`, for support.
    ///
    public var messageExcerpt: String? {
        message.flatMap(UnexpectedResponseExcerpt.maskAndShorten)
    }

    /// Constants for Possible Error Identifiers
    ///
    private enum Constants {
        static let productPurchased = "product_purchased"
        static let transactionReasonInvalid = "transaction_reason_invalid"
    }

    /// Coding Keys
    ///
    private enum CodingKeys: String, CodingKey {
        case code
        case message
    }

    /// Possible Error Messages
    ///
    private enum ErrorMessages {
        static let statsModuleDisabled = "This blog does not have the Stats module enabled"
        static let noStatsPermission = "user cannot view stats"
        static let resourceDoesNotExist = "Resource does not exist."
    }
}


// MARK: - CustomStringConvertible Conformance
//
extension WordPressApiError: CustomStringConvertible {

    /// Does not include the message, because analytics events send this description. `errorDescription` has the message.
    ///
    public var description: String {
        switch self {
        case .productPurchased:
            return NSLocalizedString(
                "An order already exists for this receipt",
                comment: "Error message when an order already exists in the backend for a given receipt")
        case .transactionReasonInvalid:
            return description(code: Constants.transactionReasonInvalid)
        case .unknown(let code, _):
            return description(code: code)
        }
    }

    private func description(code: String) -> String {
        let messageFormat = NSLocalizedString(
            "wordPressApiError.unknown.description",
            value: "WordPress API Error: [%1$@]",
            comment: "WordPress API (unmapped!) error. %1$@ is the error code."
        )
        return String.localizedStringWithFormat(messageFormat, code)
    }
}

// MARK: - LocalizedError Conformance
//
extension WordPressApiError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .productPurchased:
            return description

        case .transactionReasonInvalid(let message):
            let messageFormat = NSLocalizedString(
                "This receipt's transaction type is not expected from the app [%1$@]",
                comment: "Error message when an unsupported receipt type is sent - [%1$@] will be replaced with details")
            return String.localizedStringWithFormat(messageFormat, message)

        case .unknown(let code, let message):
            let messageFormat = NSLocalizedString(
                "WordPress API Error: [%1$@] %2$@",
                comment: "WordPress API (unmapped!) error. Parameters: %1$@ - code, %2$@ - message"
            )
            return String.localizedStringWithFormat(messageFormat, code, message)
        }
    }
}
