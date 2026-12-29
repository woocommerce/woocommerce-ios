import Foundation
import Testing
import Networking

@testable import Yosemite

struct RemoteErrorDetailsTests {
    @Test
    func test_init_when_error_is_unknown_DotcomError_then_returns_its_code_and_message() {
        // Given
        let error = DotcomError.unknown(code: "woocommerce_rest_invalid_coupon", message: "Coupon is not valid.", data: nil)

        // When
        let details = RemoteErrorDetails(error: error)

        // Then
        #expect(details?.code == "woocommerce_rest_invalid_coupon")
        #expect(details?.message == "Coupon is not valid.")
    }

    @Test
    func test_init_when_error_is_noRestRoute_DotcomError_then_returns_its_raw_code() {
        // Given
        let error = DotcomError.noRestRoute()

        // When
        let details = RemoteErrorDetails(error: error)

        // Then
        #expect(details?.code == "rest_no_route")
        #expect(details?.message == nil)
    }

    @Test
    func test_init_when_error_is_requestFailed_DotcomError_then_returns_its_message() {
        // Given
        let error = DotcomError.requestFailed(message: "cURL error 28")

        // When
        let details = RemoteErrorDetails(error: error)

        // Then
        #expect(details?.code == "http_request_failed")
        #expect(details?.message == "cURL error 28")
    }

    @Test
    func test_init_when_error_is_empty_DotcomError_then_returns_nil() {
        // Given
        let error = DotcomError.empty()

        // When
        let details = RemoteErrorDetails(error: error)

        // Then
        #expect(details == nil)
    }

    @Test
    func test_init_when_error_is_NetworkError_with_a_REST_error_body_then_returns_its_code_and_message() {
        // Given
        let body = #"{"code":"rest_invalid_param","message":"Invalid parameter(s): billing","data":{"status":400}}"#
        let error = NetworkError.unacceptableStatusCode(statusCode: 400, response: Data(body.utf8))

        // When
        let details = RemoteErrorDetails(error: error)

        // Then
        #expect(details?.code == "rest_invalid_param")
        #expect(details?.message == "Invalid parameter(s): billing")
    }

    @Test
    func test_init_when_error_is_notFound_NetworkError_with_a_REST_error_body_then_returns_its_code() {
        // Given
        let body = #"{"code":"rest_no_route","message":"No route was found matching the URL and request method.","data":{"status":404}}"#
        let error = NetworkError.notFound(response: Data(body.utf8))

        // When
        let details = RemoteErrorDetails(error: error)

        // Then
        #expect(details?.code == "rest_no_route")
    }

    @Test(arguments: [nil, Data("<html>Bad Gateway</html>".utf8)])
    func test_init_when_error_is_NetworkError_without_a_REST_error_body_then_returns_nil(response: Data?) {
        // Given
        let error = NetworkError.unacceptableStatusCode(statusCode: 502, response: response)

        // When
        let details = RemoteErrorDetails(error: error)

        // Then
        #expect(details == nil)
    }

    @Test
    func test_init_when_error_is_not_a_remote_error_then_returns_nil() {
        // Given
        let error = NSError(domain: "Error", code: 0)

        // When
        let details = RemoteErrorDetails(error: error)

        // Then
        #expect(details == nil)
    }
}
