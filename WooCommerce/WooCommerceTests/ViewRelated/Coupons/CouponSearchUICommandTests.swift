import Testing
import UIKit
import Yosemite
@testable import WooCommerce

/// Serialized because the tests share the app's key window state for real UIKit presentations.
@Suite(.serialized)
@MainActor
final class CouponSearchUICommandTests {
    private var window: UIWindow?

    @Test
    func test_didSelectSearchResult_when_coupon_selected_then_pushes_details_that_can_present_edit_coupon() async throws {
        // Given
        try await waitUntil {
            UIApplication.shared.connectedScenes.contains { $0 is UIWindowScene && $0.activationState != .unattached }
        }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState != .unattached })
        let previousKeyWindow = scene.keyWindow
        let source = UIViewController()
        let navigationController = UINavigationController(rootViewController: source)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigationController
        window.makeKeyAndVisible()
        self.window = window
        defer {
            navigationController.topViewController?.dismiss(animated: false)
            window.rootViewController = nil
            window.isHidden = true
            self.window = nil
            previousKeyWindow?.makeKey()
        }
        let mockStores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let command = CouponSearchUICommand(siteID: 123)

        // When
        do {
            let originalStores = ServiceLocator.stores
            let originalAnalytics = ServiceLocator.analytics
            ServiceLocator.setStores(mockStores)
            ServiceLocator.setAnalytics(WooAnalytics(analyticsProvider: MockAnalyticsProvider()))
            defer {
                ServiceLocator.setStores(originalStores)
                ServiceLocator.setAnalytics(originalAnalytics)
            }
            command.didSelectSearchResult(model: Coupon.fake(), from: source, reloadData: {}, updateActionButton: {})
        }

        // Then
        let details = try #require(navigationController.topViewController as? CouponDetailsHostingController)
        try await waitUntil { navigationController.transitionCoordinator == nil && details.view.window != nil }
        #expect(details.rootView.noticePresenter.presentingViewController === details)

        // When
        details.rootView.onEditCoupon(AddEditCouponViewModel(existingCoupon: Coupon.fake(), stores: mockStores, onSuccess: { _ in }))

        // Then
        #expect(details.presentedViewController is AddEditCouponHostingController)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }
}
