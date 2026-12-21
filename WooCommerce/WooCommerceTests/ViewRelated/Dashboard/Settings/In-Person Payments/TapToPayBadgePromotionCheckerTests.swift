import Testing
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct TapToPayBadgePromotionCheckerTests {
    private let siteID: Int64 = 12345
    private let otherSiteID: Int64 = 67890
    private let dismissals = SetupNoticeDismissals()

    @Test func shouldShowTapToPayBadges_when_setup_notice_is_not_dismissed_then_is_true() async {
        // Given
        let sut = makeSut()

        // When
        await waitForBadge(sut, toBeShown: true)

        // Then
        #expect(sut.shouldShowTapToPayBadges)
    }

    @Test func shouldShowTapToPayBadges_when_setup_notice_is_dismissed_for_the_store_then_is_false() async {
        // Given
        let sut = makeSut()
        await waitForBadge(sut, toBeShown: true)

        // When
        dismissals.siteIDs.insert(siteID)
        sut.refreshBadgeVisibility()
        await waitForBadge(sut, toBeShown: false)

        // Then
        #expect(sut.shouldShowTapToPayBadges == false)
    }

    @Test func shouldShowTapToPayBadges_when_setup_notice_is_dismissed_for_another_store_then_is_true() async {
        // Given
        dismissals.siteIDs.insert(otherSiteID)
        let sut = makeSut()

        // When
        await waitForBadge(sut, toBeShown: true)

        // Then
        #expect(sut.shouldShowTapToPayBadges)
    }
}

private extension TapToPayBadgePromotionCheckerTests {
    final class SetupNoticeDismissals {
        var siteIDs: Set<Int64> = []
    }

    func makeSut() -> TapToPayBadgePromotionChecker {
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.sessionManager.setStoreId(siteID)
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { [dismissals] action in
            switch action {
            case let .getInPersonPaymentsSetupNoticeDismissed(siteID, onCompletion):
                onCompletion(dismissals.siteIDs.contains(siteID))
            case let .getFeatureAnnouncementVisibility(_, onCompletion):
                onCompletion(.success(true))
            default:
                break
            }
        }
        let supportDeterminer = MockCardReaderSupportDeterminer()
        supportDeterminer.shouldReturnSiteSupportsTapToPayReader = true
        supportDeterminer.shouldReturnDeviceSupportsTapToPayReader = true
        return TapToPayBadgePromotionChecker(stores: stores, supportDeterminerFactory: { _ in supportDeterminer })
    }

    func waitForBadge(_ sut: TapToPayBadgePromotionChecker, toBeShown isShown: Bool) async {
        for await value in sut.$shouldShowTapToPayBadges.values where value == isShown {
            break
        }
    }
}
