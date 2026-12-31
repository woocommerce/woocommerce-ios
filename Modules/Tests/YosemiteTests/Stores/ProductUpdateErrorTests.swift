import Foundation
import Testing
@testable import Yosemite
import Networking

struct ProductUpdateErrorTests {
    @Test(arguments: [
        ProductUpdateError.duplicatedSKU,
        .invalidSKU,
        .invalidGlobalUniqueIdentifier,
        .invalidOrDuplicatedGlobalUniqueID,
        .variationInvalidImageId,
        .generic(message: "Maximum quantity must be greater than minimum quantity.")
    ])
    func test_isRetryable_when_error_is_rejected_data_then_returns_false(error: ProductUpdateError) {
        // When
        let isRetryable = error.isRetryable

        // Then
        #expect(isRetryable == false)
    }

    @Test(arguments: [
        ProductUpdateError.passwordCannotBeUpdated,
        .notFoundInStorage,
        .unexpected,
        .unknown(error: AnyError(URLError(.notConnectedToInternet)))
    ])
    func test_isRetryable_when_error_may_be_transient_then_returns_true(error: ProductUpdateError) {
        // When
        let isRetryable = error.isRetryable

        // Then
        #expect(isRetryable == true)
    }

    @Test func test_isRetryable_when_remote_returns_invalid_sku_then_returns_false() {
        // Given
        let response = Data(#"{"code":"product_invalid_sku","message":"Invalid or duplicated SKU.","data":{"status":400}}"#.utf8)
        let remoteError = NetworkError.unacceptableStatusCode(statusCode: 400, response: response)

        // When
        let error = ProductUpdateError(error: remoteError)

        // Then
        #expect(error == .invalidSKU)
        #expect(error.isRetryable == false)
    }
}
