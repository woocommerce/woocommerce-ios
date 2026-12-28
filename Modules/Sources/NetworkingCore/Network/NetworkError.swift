import Foundation


/// Networking Errors
///
public enum NetworkError: Error, Equatable {

    /// Resource Not Found (statusCode = 404)
    ///
    case notFound(response: Data? = nil)

    /// Request Timeout (statusCode = 408)
    ///
    case timeout(response: Data? = nil)

    /// Any statusCode that's not in the [200, 300) range!
    ///
    case unacceptableStatusCode(statusCode: Int, response: Data? = nil)

    case invalidURL

    /// Error for REST API requests with invalid cookie nonce
    case invalidCookieNonce

    /// The HTTP response code of the network error, for cases that are deducted from the status code.
    public var responseCode: Int? {
        switch self {
            case .notFound:
                return StatusCode.notFound
            case .timeout:
                return StatusCode.timeout
            case let .unacceptableStatusCode(statusCode, _):
                return statusCode
            default:
                return nil
        }
    }

    /// Response data accompanied the error if available
    var response: Data? {
        switch self {
        case .notFound(let response):
            return response
        case .timeout(let response):
            return response
        case .unacceptableStatusCode(_, let response):
            return response
        case .invalidURL, .invalidCookieNonce:
            return nil
        }
    }

    /// The whole response as text if available
    public var responseText: String? {
        response.flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Short, masked excerpt of the response if available. Has no store data other than the error message or the page text.
    public var responseExcerpt: String? {
        responseText.flatMap(UnexpectedResponseExcerpt.make)
    }

    /// Content of the `code` field in the response if available
    public var errorCode: String? {
        decodedResponse?.code
    }

    /// Content of the `message` field in the response if available
    public var errorMessage: String? {
        decodedResponse?.message
    }

    /// Content of the `data` field in the response if available
    public var errorData: [String: AnyDecodable]? {
        decodedResponse?.data
    }

    private var decodedResponse: NetworkErrorResponse? {
        guard let response else { return nil }
        return try? JSONDecoder().decode(NetworkErrorResponse.self, from: response)
    }
}


// MARK: - Public Methods
//
extension NetworkError {

    /// Designated Initializer
    ///
    init?(responseData: Data?,
          statusCode: Int) {
        guard StatusCode.success.contains(statusCode) == false else {
            return nil
        }

        switch statusCode {
        case StatusCode.notFound:
            self = .notFound(response: responseData)
        case StatusCode.timeout:
            self = .timeout(response: responseData)
        default:
            self = .unacceptableStatusCode(statusCode: statusCode, response: responseData)
        }
    }

    /// Constants
    ///
    private enum StatusCode {
        static let success  = 200..<300
        static let notFound = 404
        static let timeout  = 408
    }
}

extension NetworkError: CustomStringConvertible {
    /// Includes the error code from the response if available, but no other text from it, because analytics events send this description.
    /// `FailedResponseLogger` logs the error message.
    public var description: String {
        [localizedMessage, errorCode.map { "[\($0)]" }].compactMap { $0 }.joined(separator: " ")
    }

    private var localizedMessage: String {
        switch self {
        case .notFound:
            return NSLocalizedString(
                "networkError.notFound.message",
                value: "Sorry, we couldn't find what you were looking for. Please try again.",
                comment: "Error message when we receive not found error")
        case .timeout:
            return NSLocalizedString(
                "networkError.timeout.message",
                value: "Sorry, the request took too long to process. Please try again later.",
                comment: "Error message when a request times out.")
        case let .unacceptableStatusCode(statusCode, _):
            let format = NSLocalizedString(
                "networkError.unacceptableStatusCode.message",
                value: "Sorry, there was an issue with the server. Please try again later. (Error code: %1$d)",
                comment: "Error message when the a network call fails with unacceptable status code. " +
                "%1$d is the status code like 500.")
            return String.localizedStringWithFormat(format, statusCode)
        case .invalidURL:
            return NSLocalizedString(
                "NetworkError.invalidURL",
                value: "Sorry, the URL is not valid. Please try again.",
                comment: "Error message when the URL is invalid.")
        case .invalidCookieNonce:
            return NSLocalizedString(
                "NetworkError.invalidCookieNonce",
                value: "Sorry, your session has expired. Please log in again.",
                comment: "Error message when session cookie has expired.")
        }
    }
}

struct NetworkErrorResponse: Decodable {
    let code: String?
    let message: String?
    let data: [String: AnyDecodable]?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A field with an unexpected type, such as an empty array in `data`, must not cost callers the other fields.
        self.code = (try? container.decodeIfPresent(String.self, forKey: .error)) ?? (try? container.decodeIfPresent(String.self, forKey: .code))
        self.message = try? container.decodeIfPresent(String.self, forKey: .message)
        self.data = try? container.decodeIfPresent([String: AnyDecodable].self, forKey: .data)
    }

    /// Coding Keys
    ///
    private enum CodingKeys: String, CodingKey {
        case error
        case code
        case message
        case data
    }
}
