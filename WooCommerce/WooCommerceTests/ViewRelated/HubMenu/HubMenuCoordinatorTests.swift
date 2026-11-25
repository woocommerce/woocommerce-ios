import Fakes
import XCTest
import TestKit

import Yosemite

@testable import WooCommerce

/// Test cases for `HubMenuCoordinator`.
///
@MainActor
final class HubMenuCoordinatorTests: XCTestCase {
    private var pushNotificationsManager: MockPushNotificationsManager!
    private var storesManager: MockStoresManager!
    private var sessionManager: SessionManager!
    private var noticePresenter: MockNoticePresenter!

    private let siteID: Int64 = 1

    override func setUp() {
        super.setUp()

        pushNotificationsManager = MockPushNotificationsManager()
        sessionManager = SessionManager.testingInstance

        storesManager = MockStoresManager(sessionManager: sessionManager)
        // Reset `receivedActions`
        storesManager.reset()

        noticePresenter = MockNoticePresenter()
    }

    override func tearDown() {
        noticePresenter = nil
        storesManager = nil
        sessionManager = nil
        pushNotificationsManager = nil

        super.tearDown()
    }

    func test_when_receiving_a_non_review_notification_then_it_will_not_do_anything() throws {
        // Given
        let coordinator = makeHubMenuCoordinator()
        let pushNotification = WooCommerce.PushNotification(
            noteID: 1_234,
            siteID: 1,
            kind: .storeOrder,
            title: "",
            subtitle: "",
            message: "",
            note: nil,
            meta: nil
        )

        coordinator.activate(siteID: siteID)

        let navigationController = try XCTUnwrap(coordinator.tabContainerController.wrappedController as? UINavigationController)
        XCTAssertEqual(navigationController.viewControllers.count, 1)

        // When
        pushNotificationsManager.sendInactiveNotification(pushNotification)

        // Then
        assertEmpty(storesManager.receivedActions)

        // Only the HubMenu is shown
        XCTAssertEqual(navigationController.viewControllers.count, 1)
        assertThat(navigationController.topViewController, isAnInstanceOf: HubMenuViewController.self)
    }

    func test_when_receiving_a_notification_while_in_foreground_then_it_will_not_do_anything() throws {
        // Given
        let coordinator = makeHubMenuCoordinator()
        let pushNotification = WooCommerce.PushNotification(noteID: 1_234, siteID: 1, kind: .comment, title: "", subtitle: "", message: "", note: nil, meta: nil)

        coordinator.activate(siteID: siteID)

        // When
        pushNotificationsManager.sendForegroundNotification(pushNotification)

        // Then
        assertEmpty(storesManager.receivedActions)

        let navigationController = try XCTUnwrap(coordinator.tabContainerController.wrappedController as? UINavigationController)
        // Only the HubMenu is shown
        XCTAssertEqual(navigationController.viewControllers.count, 1)
        assertThat(navigationController.topViewController, isAnInstanceOf: HubMenuViewController.self)
    }

    func test_when_navigation_is_blocked_then_review_tap_does_not_start_lookup() {
        let coordinator = makeHubMenuCoordinator(beginNavigation: { nil })
        coordinator.activate(siteID: siteID)

        pushNotificationsManager.sendInactiveNotification(
            .init(noteID: 1, siteID: 1, kind: .comment, title: "", subtitle: "", message: "", note: nil, meta: nil))

        assertEmpty(storesManager.receivedActions)
    }

    func test_when_session_changes_during_review_lookup_then_result_is_dropped() throws {
        var isCurrent = true
        let coordinator = makeHubMenuCoordinator(beginNavigation: { { isCurrent } })
        coordinator.activate(siteID: siteID)
        pushNotificationsManager.sendInactiveNotification(
            .init(noteID: 1, siteID: 1, kind: .comment, title: "", subtitle: "", message: "", note: nil, meta: nil))
        let action = try XCTUnwrap(storesManager.receivedActions.first as? ProductReviewAction)
        guard case let .retrieveProductReviewFromNote(_, completion) = action else {
            return XCTFail("Expected review lookup")
        }

        isCurrent = false
        completion(.failure(NSError(domain: "test", code: 0)))

        assertEmpty(noticePresenter.queuedNotices)
    }

    func test_when_viewing_a_review_notification_then_opens_the_hub_menu_for_the_review_store() throws {
        // Given
        let reviewSiteID: Int64 = 2
        let parcel = ProductReviewFromNoteParcel(note: nil, review: .fake().copy(siteID: reviewSiteID), product: .fake())
        var openedSiteID: Int64?
        let coordinator = makeHubMenuCoordinator(openHubMenu: { siteID, _ in openedSiteID = siteID })
        coordinator.activate(siteID: siteID)

        // When
        pushNotificationsManager.sendForegroundNotificationToView(
            .init(noteID: 1, siteID: siteID, kind: .comment, title: "", subtitle: "", message: "", note: nil, meta: nil))
        let action = try XCTUnwrap(storesManager.receivedActions.first as? ProductReviewAction)
        guard case let .retrieveProductReviewFromNote(_, completion) = action else {
            return XCTFail("Expected review lookup")
        }
        completion(.success(parcel))

        // Then
        XCTAssertEqual(openedSiteID, reviewSiteID)
    }

    func test_when_failing_to_retrieve_ProductReview_details_then_it_will_present_a_notice() throws {
        // Given
        let coordinator = makeHubMenuCoordinator()
        let pushNotification = WooCommerce.PushNotification(noteID: 1_234, siteID: 1, kind: .comment, title: "", subtitle: "", message: "", note: nil, meta: nil)

        coordinator.activate(siteID: siteID)

        assertEmpty(noticePresenter.queuedNotices)

        // When
        pushNotificationsManager.sendInactiveNotification(pushNotification)

        // Simulate that the network call returns a parcel
        let receivedAction = try XCTUnwrap(storesManager.receivedActions.first as? ProductReviewAction)
        guard case .retrieveProductReviewFromNote(_, let completion) = receivedAction else {
            return XCTFail("Expected retrieveProductReviewFromNote action.")
        }
        completion(.failure(NSError(domain: "domain", code: 0)))

        // Then
        waitUntil {
            self.noticePresenter.queuedNotices.count == 1
        }

        // A Notice should have been presented
        XCTAssertEqual(noticePresenter.queuedNotices.count, 1)

        let notice = try XCTUnwrap(noticePresenter.queuedNotices.first)
        XCTAssertEqual(notice.title, HubMenuCoordinator.Localization.failedToRetrieveReviewNotificationDetails)

        let navigationController = try XCTUnwrap(coordinator.tabContainerController.wrappedController as? UINavigationController)
        // Only the HubMenu should still be visible
        XCTAssertEqual(navigationController.viewControllers.count, 1)
        assertThat(navigationController.topViewController, isAnInstanceOf: HubMenuViewController.self)
    }
}

// MARK: - Utils
private extension HubMenuCoordinatorTests {
    @MainActor
    func makeHubMenuCoordinator(beginNavigation: @escaping () -> (() -> Bool)? = { { true } },
                                openHubMenu: @escaping @MainActor (Int64, @escaping () -> Void) -> Void = { _, _ in }) -> HubMenuCoordinator {
        HubMenuCoordinator(tabContainerController: TabContainerController(),
                           pushNotificationsManager: pushNotificationsManager,
                           storesManager: storesManager,
                           noticePresenter: noticePresenter,
                           httpsConfigurationWarningViewModel: HTTPSConfigurationWarningViewModel(stores: storesManager),
                           tapToPayBadgePromotionChecker: TapToPayBadgePromotionChecker(),
                           beginNavigation: beginNavigation,
                           openHubMenu: openHubMenu)
    }
}
