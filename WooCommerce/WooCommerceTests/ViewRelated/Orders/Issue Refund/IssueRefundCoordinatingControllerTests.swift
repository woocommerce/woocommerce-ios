import Testing
import UIKit
@testable import WooCommerce
import Yosemite

@MainActor
struct IssueRefundCoordinatingControllerTests {
    @Test(arguments: [RefundOutcomeError.checkFailed, .notConfirmed])
    func refund_completion_when_the_check_ends_while_progress_is_appearing_then_offers_to_check_again(error: RefundOutcomeError) async throws {
        // Given
        let window = UIWindow(frame: UIScreen.main.bounds)
        let sut = IssueRefundCoordinatingController(order: .fake(), refunds: [])
        window.rootViewController = sut
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let issueRefundViewController = try #require(sut.viewControllers.first as? IssueRefundViewController)
        issueRefundViewController.onNextAction?(RefundConfirmationViewModel(details: .init(order: .fake(),
                                                                                           charge: nil,
                                                                                           amount: "10",
                                                                                           refundsShipping: false,
                                                                                           refundsFees: false,
                                                                                           items: [],
                                                                                           paymentGateway: nil,
                                                                                           paymentGatewayAccount: nil)))
        try await wait { sut.topViewController is RefundConfirmationViewController && sut.transitionCoordinator == nil }
        let confirmation = try #require(sut.topViewController as? RefundConfirmationViewController)

        // When
        confirmation.onRefundCreationAction?()
        confirmation.onRefundCompletion?(error)

        // Then
        try await wait { sut.presentedViewController is UIAlertController }
        let alert = try #require(sut.presentedViewController as? UIAlertController)
        #expect(alert.title == error.title)
        #expect(alert.actions.count == 2)
    }

    private func wait(for condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
