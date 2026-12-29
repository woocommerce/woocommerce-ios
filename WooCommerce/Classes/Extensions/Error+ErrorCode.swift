import Foundation
import Alamofire
import enum Networking.NetworkError
import enum Networking.DotcomError
import enum NetworkingCore.WordPressApiError
import enum Yosemite.PaymentsError
import enum Yosemite.ProductUpdateError
import enum Yosemite.ServerSidePaymentCaptureError

extension Error {
    /// Extracts the most relevant error code from the error hierarchy.
    /// Handles NetworkError, AFError, DotcomError, SiteCredentialLoginError, and falls back to NSError.code.
    var errorCode: Int {
        if let networkError = self as? NetworkError, let code = networkError.responseCode {
            return code
        } else if let afError = self as? AFError {
            if let responseCode = afError.responseCode {
                return responseCode
            } else if let underlyingError = afError.underlyingError as? NSError {
                return underlyingError.code
            }
        } else if case let .unknown(_, _, data) = self as? DotcomError,
                  let status = data?["status"]?.description,
                  let statusCode = Int(status) {
            return statusCode
        } else if let loginError = self as? SiteCredentialLoginError {
            return loginError.underlyingError.code
        }
        return (self as NSError).code
    }

    /// Extracts the error domain, handling AFError's underlying error.
    var errorDomain: String {
        if let afError = self as? AFError,
           let underlyingError = afError.underlyingError as? NSError {
            return underlyingError.domain
        }
        return (self as NSError).domain
    }

    /// Text for analytics events: the status and error code for a response from the server, otherwise the localized description.
    var analyticsDescription: String {
        isFromServer ? "\(self)" : localizedDescription
    }

    /// Technical details for the merchant's own screen, with the whole response if available.
    /// For details that leave the device, use `supportTechnicalDetails`.
    var formattedTechnicalDetails: String {
        technicalDetails(response: networkError?.responseText ?? (self as? DotcomError)?.message ?? (self as? WordPressApiError)?.message)
    }

    /// Technical details to send to support, with only a short, masked excerpt of the response if available.
    var supportTechnicalDetails: String {
        technicalDetails(response: networkError?.responseExcerpt
                         ?? (self as? DotcomError)?.messageExcerpt
                         ?? (self as? WordPressApiError)?.messageExcerpt)
    }
}

private extension Error {
    /// Whether the error is a response from the server, directly or inside another error.
    var isFromServer: Bool {
        switch self as Error {
        case let PaymentsError.otherError(error), let ProductUpdateError.generic(error), let ProductUpdateError.unknown(error):
            return error.error.isFromServer
        case let ServerSidePaymentCaptureError.paymentGateway(error), let ServerSidePaymentCaptureError.terminalPaymentPreparation(error):
            return error.isFromServer
        case is NetworkError, is DotcomError, is WordPressApiError, is PaymentsError:
            return true
        default:
            return false
        }
    }

    var networkError: NetworkError? {
        self as? NetworkError ?? (self as? AFError)?.underlyingError as? NetworkError
    }

    func technicalDetails(response: String?) -> String {
        let details = "Error Code: \(errorCode.description), Domain: \(errorDomain)\n\(self)"
        guard let response else {
            return details
        }
        return "\(details)\nResponse: \(response)"
    }
}
