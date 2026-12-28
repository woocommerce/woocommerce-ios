import Testing
import UIKit
@testable import WooCommerce
import Yosemite

@MainActor
struct IssueRefundCoordinatingControllerTests {
    @Test(arguments: [(RefundOutcomeError.checkFailed, "Check again"), (.notConfirmed, "Check again"), (.cardRefundedOrderNotUpdated, "Update order")])
    func refund_completion_when_the_check_ends_while_progress_is_appearing_then_offers_a_safe_next_step(error: RefundOutcomeError, action: String) async throws {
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
        #expect(alert.actions.map(\.title) == ["Back to order", action])
    }

    @Test(arguments: [RefundOutcomeError.orderOutdated, .cardRefundNotOnOrder])
    func refund_completion_when_the_refund_is_blocked_then_leaves_the_flow_and_shows_the_reason(error: RefundOutcomeError) async throws {
        // Given
        let window = UIWindow(frame: UIScreen.main.bounds)
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let sut = IssueRefundCoordinatingController(order: .fake(), refunds: [])
        host.present(sut, animated: false)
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
        try await wait { host.presentedViewController is UIAlertController }
        let alert = try #require(host.presentedViewController as? UIAlertController)
        #expect(alert.title == error.title)
        #expect(alert.message == error.errorDescription)
        #expect(alert.actions.count == 1)
    }

    private func wait(for condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
