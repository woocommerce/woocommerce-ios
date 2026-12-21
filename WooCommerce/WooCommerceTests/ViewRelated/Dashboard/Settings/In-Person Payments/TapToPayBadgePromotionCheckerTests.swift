import Combine
import Foundation
import Testing
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct TapToPayBadgePromotionCheckerTests {
    private let siteID: Int64 = 12345
    private let otherSiteID: Int64 = 67890
    private let settings = AppSettingsStub()
    private let sessionManager: SessionManager
    private let stores: MockStoresManager

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let sessionManager = SessionManager(defaults: defaults, keychainServiceName: "com.automattic.woocommerce.tests.\(UUID().uuidString)")
        sessionManager.defaultStoreID = siteID
        let stores = MockStoresManager(sessionManager: sessionManager)
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { [settings] action in
            switch action {
            case let .getInPersonPaymentsSetupNoticeDismissed(siteID, onCompletion):
                let isDismissed = settings.dismissedSiteIDs.contains(siteID)
                settings.respond(isHeld: settings.holdsDismissalResponses) {
                    onCompletion(isDismissed)
                }
            case let .getFeatureAnnouncementVisibility(_, onCompletion):
                settings.respond(isHeld: settings.holdsVisibilityResponses) {
                    onCompletion(.success(true))
                }
            default:
                break
            }
        }
        self.sessionManager = sessionManager
        self.stores = stores
    }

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
        settings.dismissedSiteIDs.insert(siteID)
        sut.refreshBadgeVisibility()
        await waitForBadge(sut, toBeShown: false)

        // Then
        #expect(sut.shouldShowTapToPayBadges == false)
    }

    @Test func shouldShowTapToPayBadges_when_setup_notice_is_dismissed_for_another_store_then_is_true() async {
        // Given
        settings.dismissedSiteIDs.insert(otherSiteID)
        let sut = makeSut()

        // When
        await waitForBadge(sut, toBeShown: true)

        // Then
        #expect(sut.shouldShowTapToPayBadges)
    }

    @Test func shouldShowTapToPayBadges_when_switching_from_a_dismissed_store_then_is_true_for_the_other_store() async {
        // Given
        settings.dismissedSiteIDs.insert(siteID)
        let sut = makeSut()
        let recorder = BadgeRecorder(sut)
        await recorder.waitForValues(count: 2)
        #expect(sut.shouldShowTapToPayBadges == false)

        // When
        sessionManager.defaultStoreID = otherSiteID
        await waitForBadge(sut, toBeShown: true)

        // Then
        #expect(sut.shouldShowTapToPayBadges)
    }

    @Test func shouldShowTapToPayBadges_when_switching_back_to_a_dismissed_store_then_ignores_the_result_of_the_previous_store() async {
        // Given
        settings.dismissedSiteIDs.insert(siteID)
        let sut = makeSut()
        let recorder = BadgeRecorder(sut)
        await recorder.waitForValues(count: 2)
        sessionManager.defaultStoreID = otherSiteID
        await waitForBadge(sut, toBeShown: true)

        settings.holdsVisibilityResponses = true
        await settings.waitForHeldResponse {
            sut.refreshBadgeVisibility()
        }
        settings.holdsVisibilityResponses = false

        // When
        settings.holdsDismissalResponses = true
        let valuesBeforeSwitch = recorder.values.count
        await settings.waitForHeldResponse {
            sessionManager.defaultStoreID = siteID
        }
        settings.holdsDismissalResponses = false
        #expect(sut.shouldShowTapToPayBadges == false)

        let valuesBeforeResponses = recorder.values.count
        settings.releaseHeldResponse()
        settings.releaseHeldResponse()
        await recorder.waitForValues(count: valuesBeforeResponses + 1)

        // Then
        #expect(recorder.values.dropFirst(valuesBeforeSwitch).allSatisfy { $0 == false })
        #expect(sut.shouldShowTapToPayBadges == false)
    }

    @Test func shouldShowTapToPayBadges_when_setup_notice_is_dismissed_during_a_check_then_ignores_the_result_of_that_check() async {
        // Given
        let sut = makeSut()
        let recorder = BadgeRecorder(sut)
        await waitForBadge(sut, toBeShown: true)
        settings.holdsDeviceSupportResponses = true
        await settings.waitForHeldResponse {
            sut.refreshBadgeVisibility()
        }
        settings.holdsDeviceSupportResponses = false

        // When
        settings.dismissedSiteIDs.insert(siteID)
        sut.refreshBadgeVisibility()
        await waitForBadge(sut, toBeShown: false)

        let valuesBeforeStaleResult = recorder.values.count
        settings.releaseHeldResponse()
        sut.refreshBadgeVisibility()
        await recorder.waitForValues(count: valuesBeforeStaleResult + 1)

        // Then
        #expect(recorder.values.dropFirst(valuesBeforeStaleResult).allSatisfy { $0 == false })
        #expect(sut.shouldShowTapToPayBadges == false)
    }
}

private extension TapToPayBadgePromotionCheckerTests {
    final class AppSettingsStub {
        var dismissedSiteIDs: Set<Int64> = []
        var holdsDismissalResponses = false
        var holdsVisibilityResponses = false
        var holdsDeviceSupportResponses = false
        private var heldResponses: [() -> Void] = []
        private var onResponseHeld: (() -> Void)?

        func respond(isHeld: Bool, _ response: @escaping () -> Void) {
            guard isHeld else {
                return response()
            }
            heldResponses.append(response)
            onResponseHeld?()
        }

        func releaseHeldResponse() {
            heldResponses.removeFirst()()
        }

        @MainActor
        func waitForHeldResponse(after trigger: () -> Void) async {
            await withCheckedContinuation { continuation in
                onResponseHeld = { [weak self] in
                    self?.onResponseHeld = nil
                    continuation.resume()
                }
                trigger()
            }
        }
    }

    @MainActor
    final class BadgeRecorder {
        private(set) var values: [Bool] = []
        private var onValue: (() -> Void)?
        private var cancellable: AnyCancellable?

        init(_ checker: TapToPayBadgePromotionChecker) {
            cancellable = checker.$shouldShowTapToPayBadges.sink { [weak self] value in
                self?.values.append(value)
                self?.onValue?()
            }
        }

        func waitForValues(count: Int) async {
            while values.count < count {
                await withCheckedContinuation { continuation in
                    onValue = { [weak self] in
                        self?.onValue = nil
                        continuation.resume()
                    }
                }
            }
        }
    }

    func makeSut() -> TapToPayBadgePromotionChecker {
        let supportDeterminer = MockCardReaderSupportDeterminer()
        supportDeterminer.shouldReturnSiteSupportsTapToPayReader = true
        supportDeterminer.shouldReturnDeviceSupportsTapToPayReader = true
        supportDeterminer.onDeviceSupportsTapToPayReaderCalled = { [settings] in
            await withCheckedContinuation { continuation in
                settings.respond(isHeld: settings.holdsDeviceSupportResponses) {
                    continuation.resume()
                }
            }
        }
        return TapToPayBadgePromotionChecker(stores: stores, supportDeterminerFactory: { _ in supportDeterminer })
    }

    func waitForBadge(_ sut: TapToPayBadgePromotionChecker, toBeShown isShown: Bool) async {
        for await value in sut.$shouldShowTapToPayBadges.values where value == isShown {
            break
        }
    }
}
