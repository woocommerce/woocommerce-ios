import Testing
import enum Yosemite.RefundAPIError
import enum Yosemite.RefundOutcomeError
@testable import PointOfSale

struct POSRefundRecoveryTests {
    @Test func refund_rejections_a_reload_can_fix_offer_the_item_refresh() {
        let expected: [(RefundAPIError, POSRefundRecovery)] = [
            (.quantityExceedsRefundable, .refreshItems),
            (.lineItemAlreadyRefunded, .refreshItems),
            (.refundExceedsRemaining, .refreshItems),
            (.refundTotalExceedsLine, .refreshItems),
            (.orderNotRefundable, .dismiss),
            (.invalidRefundAmount, .dismiss),
            (.refundSentOrderUpdateFailed, .dismiss)
        ]

        for (rejection, recovery) in expected {
            #expect(rejection.recovery == recovery, "recovery for \(rejection)")
        }
    }

    @Test(arguments: [
        (RefundOutcomeError.refundsNotLoaded, POSRefundRecovery.retry),
        (.orderOutdated, .refreshItems),
        (.notRecorded, .retry),
        (.checkFailed, .checkAgain),
        (.notConfirmed, .checkAgain),
        (.cardRefundedOrderNotUpdated, .updateOrder),
        (.cardRefundNotOnOrder, .dismiss)
    ])
    func test_recovery_when_outcome_is_not_confirmed_then_retry_is_offered_only_when_safe(error: RefundOutcomeError, recovery: POSRefundRecovery) {
        #expect(error.recovery == recovery)
    }

    @Test func no_refund_rejection_offers_a_retry() {
        // Every mapped code is a deterministic validation rejection: the same request always gets
        // the same answer, so a retry cannot be the way out.
        let rejections: [RefundAPIError] = [
            .quantityExceedsRefundable,
            .lineItemAlreadyRefunded,
            .orderNotRefundable,
            .refundExceedsRemaining,
            .refundTotalExceedsLine,
            .invalidRefundAmount,
            .refundSentOrderUpdateFailed
        ]

        #expect(rejections.allSatisfy { $0.recovery != .retry })
    }
}
