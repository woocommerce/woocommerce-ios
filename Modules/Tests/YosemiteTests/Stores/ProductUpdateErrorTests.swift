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
        .generic(error: AnyError(DotcomError.unknown(code: "woocommerce_rest_invalid_max_quantity", message: nil, data: nil)))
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

    @Test(arguments: [
        DotcomError.unknown(code: "woocommerce_rest_invalid_max_quantity", message: "Max must be above min.", data: nil),
        NetworkError.unacceptableStatusCode(
            statusCode: 400,
            response: Data(#"{"code":"woocommerce_rest_invalid_max_quantity","message":"Max must be above min.","data":{"status":400}}"#.utf8)
        )
    ] as [Error])
    func test_description_when_quantity_is_rejected_then_has_error_code_and_only_errorDescription_has_the_message(remoteError: Error) {
        // When
        let error = ProductUpdateError(error: remoteError)

        // Then
        #expect(error.errorDescription == "Max must be above min.")
        #expect(String(describing: error).contains("[woocommerce_rest_invalid_max_quantity]"))
        #expect(String(describing: error).contains("Max must be above min.") == false)
    }
}
