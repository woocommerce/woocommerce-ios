import Foundation
import Networking

/// The error `code` and `message` a store sent back with a failed request.
///
/// Jetpack tunnel requests fail with `DotcomError`, direct REST requests (site credentials or
/// application passwords) with `NetworkError`. Reading both here keeps error handling the same on either route.
///
public struct RemoteErrorDetails: Equatable {
    public let code: String
    public let message: String?

    public init?(error: Error) {
        switch error {
        case let dotcomError as DotcomError:
            guard let code = dotcomError.rawCode else {
                return nil
            }
            self.code = code
            switch dotcomError {
            case let .unknown(_, message, _), let .requestFailed(message, _):
                self.message = message
            default:
                self.message = nil
            }
        case let networkError as NetworkError:
            guard let code = networkError.errorCode else {
                return nil
            }
            self.code = code
            self.message = networkError.errorMessage
        default:
            return nil
        }
    }
}
