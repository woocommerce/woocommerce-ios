import Alamofire
import Foundation

/// Logs a short, masked excerpt of a failed response: the error message, or the text of a page from a firewall.
struct FailedResponseLogger: Sendable {
    /// Responses arrive on the main thread, and reading a large page there would block it.
    private static let queue = DispatchQueue(label: "com.automattic.woocommerce.failed-response-logger", qos: .utility)

    private let warningSink: @Sendable (String) -> Void

    init(warningSink: @escaping @Sendable (String) -> Void = { DDLogWarn($0) }) {
        self.warningSink = warningSink
    }

    func logIfNeeded(error: NetworkError, contentType: String?, request: URLRequest?) {
        Self.queue.async {
            let failure = UnexpectedStoreResponseError(kind: .unacceptableStatusCode,
                                                       statusCode: error.responseCode,
                                                       data: error.response,
                                                       contentType: contentType,
                                                       request: request)
            // A page without readable text is still logged, because its content type shows that the store did not answer.
            guard failure.diagnostics?.excerpt != nil || hasPage(error.response) else {
                return
            }
            warningSink(failure.logMessage)
        }
    }

    private func hasPage(_ response: Data?) -> Bool {
        guard let response, !response.isEmpty else {
            return false
        }
        return (try? JSONSerialization.jsonObject(with: response, options: .fragmentsAllowed)) == nil
    }
}

extension Alamofire.DataResponse {
    func logFailureIfNeeded() {
        guard let error = networkingError as? NetworkError else {
            return
        }
        FailedResponseLogger().logIfNeeded(error: error, contentType: response?.value(forHTTPHeaderField: "Content-Type"), request: request)
    }
}
