import Foundation
import Testing
import struct NetworkingCore.AnyDecodable
import enum NetworkingCore.DotcomError
import enum NetworkingCore.NetworkError
@testable import Yosemite

/// Covers the mapping from refund endpoint rejection codes to `RefundAPIError`.
///
struct RefundAPIErrorTests {

    @Test func init_maps_each_actionable_code_from_dotcom_unknown_error() {
        // Given the `woocommerce_rest_`-prefixed codes the refund endpoints return with 400/422 statuses
        let expectations: [(code: String, rejection: RefundAPIError)] = [
            ("woocommerce_rest_quantity_exceeds_refundable", .quantityExceedsRefundable),
            ("woocommerce_rest_line_item_already_refunded", .lineItemAlreadyRefunded),
            ("woocommerce_rest_order_not_refundable", .orderNotRefundable),
            ("woocommerce_rest_preview_exceeds_max_refundable", .refundExceedsRemaining),
            ("woocommerce_rest_refund_exceeds_remaining", .refundExceedsRemaining),
            ("woocommerce_rest_refund_total_exceeds_remaining", .refundTotalExceedsLine),
            ("woocommerce_rest_refund_total_exceeds_line", .refundTotalExceedsLine),
            ("woocommerce_rest_invalid_refund_amount", .invalidRefundAmount)
        ]

        for (code, rejection) in expectations {
            // When
            let mapped = RefundAPIError(DotcomError.unknown(code: code, message: nil, data: nil))

            // Then
            #expect(mapped == rejection, "Expected \(code) to map to \(rejection)")
        }
    }

    @Test func init_maps_code_from_network_error_response_body() {
        // Given a REST 422 whose body carries the rejection code
        let response = Data(#"{"code":"woocommerce_rest_refund_exceeds_remaining"}"#.utf8)
        let error = NetworkError.unacceptableStatusCode(statusCode: 422, response: response)

        // When
        let mapped = RefundAPIError(error)

        // Then
        #expect(mapped == .refundExceedsRemaining)
    }

    @Test func init_maps_post_payment_error_from_server_error_response_body() {
        // Given the 500 the refund endpoints return when the gateway refunded but a later step failed
        let body = #"{"code":"woocommerce_refund_post_payment_error","message":"Do not refund again.","#
            + #""data":{"status":500,"refund_id":25,"refunded_payment":true}}"#
        let response = Data(body.utf8)
        let error = NetworkError.unacceptableStatusCode(statusCode: 500, response: response)

        // When
        let mapped = RefundAPIError(error)

        // Then
        #expect(mapped == .refundSentOrderUpdateFailed)
    }

    @Test func init_maps_post_payment_error_from_dotcom_unknown_error() {
        // When
        let mapped = RefundAPIError(DotcomError.unknown(code: "woocommerce_refund_post_payment_error", message: nil, data: nil))

        // Then
        #expect(mapped == .refundSentOrderUpdateFailed)
    }

    @Test func title_is_only_set_for_post_payment_error() {
        // Given
        let rejectionsWithoutTitle: [RefundAPIError] = [
            .quantityExceedsRefundable,
            .lineItemAlreadyRefunded,
            .orderNotRefundable,
            .refundExceedsRemaining,
            .refundTotalExceedsLine,
            .invalidRefundAmount
        ]

        // When / Then
        #expect(RefundAPIError.refundSentOrderUpdateFailed.title?.isEmpty == false)
        #expect(rejectionsWithoutTitle.allSatisfy { $0.title == nil })
    }

    @Test func init_returns_nil_for_programming_error_codes() {
        // Given codes that indicate a client bug rather than an actionable order state change
        let programmingErrorCodes = [
            "woocommerce_rest_invalid_line_item",
            "woocommerce_rest_invalid_quantity",
            "woocommerce_rest_invalid_refund_total",
            "woocommerce_rest_missing_quantity_or_refund_total",
            "woocommerce_rest_duplicate_line_item",
            "woocommerce_rest_line_item_not_found",
            "woocommerce_rest_missing_line_items"
        ]

        for code in programmingErrorCodes {
            // When / Then the generic error path is kept
            #expect(RefundAPIError(DotcomError.unknown(code: code, message: nil, data: nil)) == nil,
                    "Expected \(code) to stay unmapped")
        }
    }

    @Test func init_returns_nil_for_rest_no_route_so_availability_fallback_is_preserved() {
        // Given the two shapes the missing-route failure arrives in
        let dotcomError = DotcomError.noRestRoute()
        let networkError = NetworkError.notFound(response: Data(#"{"code":"rest_no_route"}"#.utf8))

        // When / Then
        #expect(RefundAPIError(dotcomError) == nil)
        #expect(RefundAPIError(networkError) == nil)
    }

    @Test func init_returns_nil_for_unrelated_errors() {
        // When / Then
        #expect(RefundAPIError(NSError(domain: "test", code: 1)) == nil)
        #expect(RefundAPIError(NetworkError.timeout()) == nil)
    }

    @Test(arguments: [
        RefundAPIError.orderNotRefundable,
        DotcomError.unknown(code: "woocommerce_rest_cannot_create_order_refund", message: nil, data: ["status": AnyDecodable(500)]),
        NetworkError.unacceptableStatusCode(statusCode: 500, response: Data(#"{"code":"woocommerce_rest_cannot_create_order_refund"}"#.utf8)),
        NetworkError.unacceptableStatusCode(statusCode: 403),
        NetworkError.notFound(),
        NetworkError.invalidURL,
        DotcomError.unknown(code: "rest_forbidden", message: nil, data: ["status": AnyDecodable(403)]),
        DotcomError.unauthorized()
    ] as [any Error])
    func test_isRefusal_when_store_refused_then_is_true(error: any Error) {
        #expect(RefundAPIError.isRefusal(error))
    }

    @Test(arguments: [
        URLError(.timedOut),
        URLError(.networkConnectionLost),
        NetworkError.timeout(),
        NetworkError.unacceptableStatusCode(statusCode: 504),
        NetworkError.unacceptableStatusCode(statusCode: 500, response: Data(#"{"code":"internal_server_error"}"#.utf8)),
        DotcomError.empty(),
        DotcomError.requestFailed(),
        DotcomError.unknown(code: "internal_server_error", message: nil, data: ["status": AnyDecodable(500)]),
        DotcomError.unknown(code: "unexpected", message: nil, data: nil),
        DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: ""))
    ] as [any Error])
    func test_isRefusal_when_outcome_is_unknown_then_is_false(error: any Error) {
        #expect(!RefundAPIError.isRefusal(error))
    }

    @Test func errorDescription_is_non_empty_for_every_rejection() {
        // Given
        let rejections: [RefundAPIError] = [
            .quantityExceedsRefundable,
            .lineItemAlreadyRefunded,
            .orderNotRefundable,
            .refundExceedsRemaining,
            .refundTotalExceedsLine,
            .invalidRefundAmount,
            .refundSentOrderUpdateFailed
        ]

        for rejection in rejections {
            // When / Then
            #expect(rejection.errorDescription?.isEmpty == false)
        }
    }
}
