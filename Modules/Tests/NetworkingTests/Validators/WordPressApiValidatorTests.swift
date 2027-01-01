import XCTest
@testable import Networking
@testable import NetworkingCore


/// WordPressApiValidator Unit Tests
///
class WordPressApiValidatorTests: XCTestCase {

    /// Verifies that the DotcomValidator successfully extracts the Dotcom Error contained within a `Data` instance.
    ///
    func testForbiddenErrorIsProperlyExtractedFromData() {
        guard let payloadAsData = Loader.contentsOf("error-wp-rest-forbidden", extension: "json")
            else {
            return XCTFail()
        }

        XCTAssertThrowsError(try WordPressApiValidator().validate(data: payloadAsData)) { error in
            guard let wpApiError = error as? WordPressApiError else {
                return XCTFail()
            }
            XCTAssertEqual(wpApiError, .unknown(code: "rest_forbidden", message: "Sorry, you are not allowed to do that."))
        }
    }

    func test_description_when_error_has_message_then_has_error_code_and_only_errorDescription_has_the_message() {
        // Given
        let unknown = WordPressApiError.unknown(code: "rest_upload_unknown_error", message: "File too large")
        let transactionReasonInvalid = WordPressApiError.transactionReasonInvalid(message: "File too large")

        // Then
        XCTAssertEqual(String(describing: unknown), "WordPress API Error: [rest_upload_unknown_error]")
        XCTAssertEqual(unknown.localizedDescription, "WordPress API Error: [rest_upload_unknown_error] File too large")
        XCTAssertEqual(String(describing: transactionReasonInvalid), "WordPress API Error: [transaction_reason_invalid]")
        XCTAssertEqual(transactionReasonInvalid.localizedDescription, "This receipt's transaction type is not expected from the app [File too large]")
    }
}
