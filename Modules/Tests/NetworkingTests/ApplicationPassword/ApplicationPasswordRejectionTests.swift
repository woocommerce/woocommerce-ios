import Foundation
import Testing
@testable import NetworkingCore

struct ApplicationPasswordRejectionTests {
    @Test(arguments: [
        (401, #"{"code":"incorrect_password","message":"The provided password is an invalid application password."}"#),
        (401, #"{"code":"invalid_username","message":"Unknown username."}"#),
        (401, #"{"code":"invalid_email","message":"Unknown email address."}"#),
        (401, "<html>Unauthorized</html>"),
        (404, #"{"code":"rest_no_route","message":"No route was found."}"#)
    ])
    func test_applicationPasswordRejection_when_the_error_is_not_the_stores_own_refusal_then_returns_nil(statusCode: Int, body: String) {
        #expect(makeError(statusCode: statusCode, body: body).applicationPasswordRejection == nil)
    }

    @Test(arguments: [
        ("<strong>Error:</strong>  Blocked\\n by&nbsp;the plugin&#8217;s rules ", "Error: Blocked by the plugin’s rules"),
        ("<p>&nbsp;</p>", nil),
        (String(repeating: "a", count: 239) + " bcd", String(repeating: "a", count: 239) + "…")
    ])
    func test_applicationPasswordRejection_then_the_message_is_short_plain_text(message: String, expected: String?) throws {
        // Given
        let error = makeError(body: #"{"code":"blocked_by_plugin","message":"\#(message)"}"#)

        // When
        let rejection = try #require(error.applicationPasswordRejection)

        // Then
        #expect(rejection.message == expected)
    }
}

private extension ApplicationPasswordRejectionTests {
    func makeError(statusCode: Int = 401, body: String) -> NetworkError {
        .unacceptableStatusCode(statusCode: statusCode, response: Data(body.utf8))
    }
}
