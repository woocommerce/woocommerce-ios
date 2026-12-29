import Testing
import Alamofire
import Foundation
import enum NetworkingCore.WordPressApiError
import enum Yosemite.PaymentsError
import enum Yosemite.ProductUpdateError
import enum Yosemite.ServerSidePaymentCaptureError
@testable import Networking
@testable import WooCommerce

struct ErrorErrorCodeTests {

    // MARK: - errorCode Tests

    @Test func errorCode_when_NetworkError_with_responseCode_then_returns_responseCode() {
        // Given
        let error: Error = NetworkError.unacceptableStatusCode(statusCode: 401, response: nil)

        // Then
        #expect(error.errorCode == 401)
    }

    @Test func errorCode_when_DotcomError_with_status_in_data_then_returns_status() {
        // Given
        let error: Error = DotcomError.unknown(code: "error", message: "message", data: ["status": AnyDecodable(403)])

        // Then
        #expect(error.errorCode == 403)
    }

    @Test func errorCode_when_AFError_with_responseCode_then_returns_responseCode() {
        // Given
        let error: Error = AFError.responseValidationFailed(reason: .unacceptableStatusCode(code: 403))

        // Then
        #expect(error.errorCode == 403)
    }

    @Test func errorCode_when_AFError_with_underlyingError_then_returns_underlyingErrorCode() {
        // Given
        let underlyingError = NSError(domain: "TestDomain", code: 500)
        let error: Error = AFError.sessionTaskFailed(error: underlyingError)

        // Then
        #expect(error.errorCode == 500)
    }

    @Test func errorCode_when_plain_NSError_then_returns_NSError_code() {
        // Given
        let error: Error = NSError(domain: "TestDomain", code: 123)

        // Then
        #expect(error.errorCode == 123)
    }

    // MARK: - errorDomain Tests

    @Test func errorDomain_when_AFError_with_underlyingError_then_returns_underlyingErrorDomain() {
        // Given
        let underlyingError = NSError(domain: "UnderlyingDomain", code: 500)
        let error: Error = AFError.sessionTaskFailed(error: underlyingError)

        // Then
        #expect(error.errorDomain == "UnderlyingDomain")
    }

    @Test func errorDomain_when_plain_NSError_then_returns_NSError_domain() {
        // Given
        let error: Error = NSError(domain: "TestDomain", code: 123)

        // Then
        #expect(error.errorDomain == "TestDomain")
    }

    // MARK: - formattedTechnicalDetails Tests

    @Test func formattedTechnicalDetails_includes_errorCode_and_domain() {
        // Given
        let error: Error = NSError(domain: "TestDomain", code: 404)

        // When
        let details = error.formattedTechnicalDetails

        // Then
        #expect(details.contains("Error Code: 404"))
        #expect(details.contains("Domain: TestDomain"))
    }

    @Test func formattedTechnicalDetails_when_NetworkError_has_response_then_includes_response() {
        // Given
        let response = #"{"code":"rest_error","message":"Failed to load"}"#
        let error: Error = NetworkError.unacceptableStatusCode(statusCode: 500, response: Data(response.utf8))

        // When
        let details = error.formattedTechnicalDetails

        // Then
        #expect(details.contains("Error Code: 500"))
        #expect(details.contains(response))
    }

    @Test func test_formattedTechnicalDetails_when_DotcomError_has_message_then_includes_message() {
        // Given
        let error: Error = DotcomError.unknown(code: "rest_error", message: "Failed for user@example.com", data: nil)

        // When / Then
        #expect(error.formattedTechnicalDetails.contains("Failed for user@example.com"))
        #expect(error.supportTechnicalDetails.contains("Failed for [email]"))
    }

    @Test func test_formattedTechnicalDetails_when_WordPressApiError_has_message_then_includes_message() {
        // Given
        let error: Error = WordPressApiError.unknown(code: "rest_error", message: "Failed for user@example.com")

        // When / Then
        #expect(error.formattedTechnicalDetails.contains("Failed for user@example.com"))
        #expect(error.supportTechnicalDetails.contains("Failed for [email]"))
    }

    @Test func test_supportTechnicalDetails_when_response_has_store_data_then_has_only_the_masked_message() {
        // Given
        let response = #"{"code":"rest_error","message":"Failed for user@example.com","data":{"name":"private-name"}}"#
        let error: Error = NetworkError.unacceptableStatusCode(statusCode: 500, response: Data(response.utf8))

        // When
        let details = error.supportTechnicalDetails

        // Then
        #expect(details.contains("Error Code: 500"))
        #expect(details.contains("rest_error | Failed for [email]"))
        #expect(!details.contains("private-name"))
    }

    // MARK: - analyticsDescription Tests

    @Test func test_analyticsDescription_when_server_returns_error_then_has_error_code_and_omits_the_message() {
        // Given
        let response = Data(#"{"code":"rest_error","message":"Failed for user"}"#.utf8)
        let networkError = NetworkError.unacceptableStatusCode(statusCode: 500, response: response)
        let dotcomError = DotcomError.unknown(code: "rest_error", message: "Failed for user", data: nil)
        let errors: [Error] = [
            networkError,
            dotcomError,
            WordPressApiError.unknown(code: "rest_error", message: "Failed for user"),
            ProductUpdateError.unknown(error: networkError.toAnyError),
            ProductUpdateError.generic(error: dotcomError.toAnyError),
            ServerSidePaymentCaptureError.paymentGateway(error: .otherError(error: networkError.toAnyError)),
            ServerSidePaymentCaptureError.terminalPaymentPreparation(error: .otherError(error: dotcomError.toAnyError))
        ]

        for error in errors {
            // When
            let description = error.analyticsDescription

            // Then
            #expect(description.contains("[rest_error]"))
            #expect(!description.contains("Failed for user"))
        }
    }

    @Test func test_analyticsDescription_when_server_does_not_return_error_then_is_localized_description() {
        // Given
        let connectionError = AFError.sessionTaskFailed(error: URLError(.cannotConnectToHost)).toAnyError
        let errors: [Error] = [
            ProductUpdateError.invalidSKU,
            ProductUpdateError.unknown(error: connectionError),
            ServerSidePaymentCaptureError.paymentIntentNotSuccessful,
            ServerSidePaymentCaptureError.paymentGateway(error: .otherError(error: connectionError))
        ]

        for error in errors {
            // Then
            #expect(error.analyticsDescription == error.localizedDescription)
        }
    }

    // MARK: - SiteCredentialLoginError Tests

    @Test func errorCode_when_SiteCredentialLoginError_invalidCredentials_then_returns_401() {
        // Given
        let error: Error = SiteCredentialLoginError.invalidCredentials

        // Then
        #expect(error.errorCode == 401)
    }

    @Test func errorCode_when_SiteCredentialLoginError_inaccessibleLoginPage_then_returns_404() {
        // Given
        let error: Error = SiteCredentialLoginError.inaccessibleLoginPage

        // Then
        #expect(error.errorCode == 404)
    }

    @Test func errorCode_when_SiteCredentialLoginError_unacceptableStatusCode_then_returns_code() {
        // Given
        let error: Error = SiteCredentialLoginError.unacceptableStatusCode(code: 500)

        // Then
        #expect(error.errorCode == 500)
    }

    @Test func errorCode_when_SiteCredentialLoginError_genericFailure_then_returns_underlyingErrorCode() {
        // Given
        let underlyingError = NSError(domain: "TestDomain", code: 503)
        let error: Error = SiteCredentialLoginError.genericFailure(underlyingError: underlyingError)

        // Then
        #expect(error.errorCode == 503)
    }
}
