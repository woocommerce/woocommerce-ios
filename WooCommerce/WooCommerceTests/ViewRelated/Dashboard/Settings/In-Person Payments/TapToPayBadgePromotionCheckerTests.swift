import Combine
import Foundation
import Testing
import Yosemite
import YosemiteTestHelpers
import Fakes
@testable import WooCommerce

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct TapToPayBadgePromotionCheckerTests {
    private let siteID: Int64 = 12345
    private let otherSiteID: Int64 = 67890
    private let notificationCenter = NotificationCenter()
    private let settings = AppSettingsStub()
    private let storage = MockStorageManager()
    private let siteSettings = MockSelectedSiteSettings()
    private let supportDeterminer = MockCardReaderSupportDeterminer()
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
                let visible = !settings.campaignDismissed
                settings.respond(isHeld: settings.holdsVisibilityResponses) {
                    onCompletion(.success(visible))
                }
            case .loadFirstInPersonPaymentsTransactionDate(_, _, let onCompletion):
                onCompletion(nil)
            case .setFeatureAnnouncementDismissed(.tapToPayHubMenuBadge, _, _):
                settings.campaignDismissed = true
            default:
                break
            }
        }
        self.sessionManager = sessionManager
        self.stores = stores
        storage.setPaymentTestPlugins(siteID: siteID)
        storage.setPaymentTestPlugins(siteID: otherSiteID)
    }

    @Test(arguments: CardPresentPaymentsPlugin.allCases, [false, true])
    func test_badges_when_plugin_is_installed_then_restores_eligibility_until_uninstalled(plugin: CardPresentPaymentsPlugin, active: Bool) async {
        // Given
        settings.dismissedSiteIDs.insert(siteID)
        let sut = makeSut()
        let recorder = BadgeRecorder(sut)
        await recorder.waitForValues(count: 2)
        #expect(!sut.shouldShowTapToPayBadges)
        #expect(!settings.campaignDismissed)

        // When
        storage.setPaymentTestPlugins(siteID: siteID, paymentPlugin: plugin, active: active)
        await waitForBadge(sut, toBeShown: true)

        // Then
        #expect(sut.shouldShowTapToPayBadges)
        storage.setPaymentTestPlugins(siteID: siteID)
        await waitForBadge(sut, toBeShown: false)
        #expect(settings.dismissedSiteIDs.contains(siteID))
        #expect(!settings.campaignDismissed)
    }

    @Test func test_badges_when_plugin_list_is_unknown_then_applies_dismissal_only_after_sync() async {
        // Given
        storage.setPaymentTestPlugins(siteID: siteID, synced: false)
        settings.dismissedSiteIDs.insert(siteID)
        let sut = makeSut()
        await waitForBadge(sut, toBeShown: true)

        // When
        storage.setPaymentTestPlugins(siteID: siteID)
        await waitForBadge(sut, toBeShown: false)

        // Then
        #expect(sut.paymentPlugins == .absent(siteID))
    }

    @Test func test_setup_when_dots_hidden_locally_then_dismisses_campaign_for_other_stores() async {
        // Given
        settings.dismissedSiteIDs.insert(siteID)
        let sut = makeSut()
        let recorder = BadgeRecorder(sut)
        await recorder.waitForValues(count: 2)
        #expect(!sut.shouldShowTapToPayBadges)
        #expect(!settings.campaignDismissed)

        // When
        sut.hideTapToPayBadge()
        #expect(settings.campaignDismissed)
        let count = recorder.values.count
        sessionManager.defaultStoreID = otherSiteID
        await recorder.waitForValues(count: count + 2)

        // Then
        #expect(!sut.shouldShowTapToPayBadges)
        #expect(!settings.dismissedSiteIDs.contains(otherSiteID))
    }

    @Test func test_badges_when_first_tap_to_pay_transaction_is_recorded_then_hide_without_dismissing_campaign() async {
        // Given
        storage.setPaymentTestPlugins(siteID: siteID, paymentPlugin: .wcPay, active: true)
        let sut = makeSut()
        await waitForBadge(sut, toBeShown: true)

        // When
        supportDeterminer.shouldReturnHasPreviousTapToPayUsage = true
        notificationCenter.post(name: .firstInPersonPaymentsTransactionsWereUpdated, object: nil)

        // Then
        await waitForBadge(sut, toBeShown: false)
        #expect(!sut.shouldShowTapToPayBadges)
        sut.hideTapToPayBadge()
        #expect(!settings.campaignDismissed)
    }

    @Test func test_setup_when_plugin_installed_but_tap_to_pay_already_used_then_keeps_campaign_for_other_stores() async {
        // Given
        settings.dismissedSiteIDs.insert(siteID)
        storage.setPaymentTestPlugins(siteID: siteID, paymentPlugin: .stripe)
        supportDeterminer.shouldReturnHasPreviousTapToPayUsage = true
        let sut = makeSut()
        let recorder = BadgeRecorder(sut)
        await recorder.waitForValues(count: 2)

        // When
        sut.hideTapToPayBadge()

        // Then
        #expect(!sut.shouldShowTapToPayBadges)
        #expect(!settings.campaignDismissed)
    }

    @Test func test_setup_when_eligibility_check_is_pending_then_ignores_late_campaign_response() async {
        // Given
        let sut = makeSut()
        await waitForBadge(sut, toBeShown: true)
        settings.holdsVisibilityResponses = true
        await settings.waitForHeldResponse { sut.refreshBadgeVisibility() }

        // When
        sut.hideTapToPayBadge()
        settings.releaseHeldResponse()
        settings.holdsVisibilityResponses = false
        let recorder = BadgeRecorder(sut)
        sut.refreshBadgeVisibility()
        await recorder.waitForValues(count: 2)

        // Then
        #expect(recorder.values.allSatisfy { !$0 })
    }

    @Test func test_badges_when_previous_store_rows_arrive_under_new_site_id_then_accepts_same_country_refresh() async {
        // Given
        let updates = PassthroughSubject<MockSelectedSiteSettings.SettingsUpdate, Never>()
        siteSettings.mockSettingsStream = updates.eraseToAnyPublisher()
        let country = SiteSetting.fake().copy(siteID: siteID, settingID: "woocommerce_default_country", value: "US")
        siteSettings.siteSettings = [country]
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            if case .checkDeviceSupport(_, _, _, _, let onCompletion) = action {
                onCompletion(true)
            }
        }
        let sut = TapToPayBadgePromotionChecker(stores: stores, plugins: .init(storageManager: storage, sortedBy: []), siteSettings: siteSettings)
        await waitForBadge(sut, toBeShown: true)

        // When
        sessionManager.defaultStoreID = otherSiteID
        updates.send((otherSiteID, [country], .storageChange))
        let recorder = BadgeRecorder(sut)
        await recorder.waitForValues(count: 2)
        #expect(!sut.shouldShowTapToPayBadges)
        siteSettings.siteSettings = [country.copy(siteID: otherSiteID)]
        updates.send((otherSiteID, siteSettings.siteSettings, .refresh))

        // Then
        await waitForBadge(sut, toBeShown: true)
        #expect(sut.shouldShowTapToPayBadges)
    }

    @Test func test_badges_when_country_changes_during_check_then_rechecks_support_on_same_checker() async {
        // Given
        let updates = PassthroughSubject<MockSelectedSiteSettings.SettingsUpdate, Never>()
        siteSettings.mockSettingsStream = updates.eraseToAnyPublisher()
        let sut = makeSut()
        await waitForBadge(sut, toBeShown: true)
        settings.holdsVisibilityResponses = true
        await settings.waitForHeldResponse { sut.refreshBadgeVisibility() }
        settings.holdsVisibilityResponses = false

        // When
        supportDeterminer.shouldReturnSiteSupportsTapToPayReader = false
        let country = SiteSetting.fake().copy(siteID: siteID, settingID: "woocommerce_default_country", value: "LT")
        updates.send((siteID, [country], .storageChange))
        let recorder = BadgeRecorder(sut)
        settings.releaseHeldResponse()
        await recorder.waitForValues(count: 2)

        // Then
        #expect(recorder.values.allSatisfy { !$0 })
        sut.hideTapToPayBadge()
        #expect(!settings.campaignDismissed)
        supportDeterminer.shouldReturnSiteSupportsTapToPayReader = true
        updates.send((siteID, [country.copy(value: "US")], .storageChange))
        await waitForBadge(sut, toBeShown: true)
    }

    @Test func test_shouldShowTapToPayBadges_when_setup_notice_is_not_dismissed_then_is_true() async {
        // Given
        let sut = makeSut()

        // When
        await waitForBadge(sut, toBeShown: true)

        // Then
        #expect(sut.shouldShowTapToPayBadges)
    }

    @Test func test_shouldShowTapToPayBadges_when_setup_notice_is_dismissed_for_the_store_then_is_false() async {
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

    @Test func test_shouldShowTapToPayBadges_when_setup_notice_is_dismissed_for_another_store_then_is_true() async {
        // Given
        settings.dismissedSiteIDs.insert(otherSiteID)
        let sut = makeSut()

        // When
        await waitForBadge(sut, toBeShown: true)

        // Then
        #expect(sut.shouldShowTapToPayBadges)
    }

    @Test func test_shouldShowTapToPayBadges_when_switching_from_a_dismissed_store_then_is_true_for_the_other_store() async {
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

    @Test func test_shouldShowTapToPayBadges_when_switching_back_to_a_dismissed_store_then_ignores_the_result_of_the_previous_store() async {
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

    @Test func test_shouldShowTapToPayBadges_when_setup_notice_is_dismissed_during_a_check_then_ignores_the_result_of_that_check() async {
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
        var campaignDismissed = false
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
        supportDeterminer.shouldReturnSiteSupportsTapToPayReader = true
        supportDeterminer.shouldReturnDeviceSupportsTapToPayReader = true
        supportDeterminer.onDeviceSupportsTapToPayReaderCalled = { [settings] in
            await withCheckedContinuation { continuation in
                settings.respond(isHeld: settings.holdsDeviceSupportResponses) {
                    continuation.resume()
                }
            }
        }
        return TapToPayBadgePromotionChecker(stores: stores,
                                              plugins: .init(storageManager: storage, sortedBy: []),
                                              siteSettings: siteSettings,
                                              notificationCenter: notificationCenter,
                                              supportDeterminerFactory: { [supportDeterminer] _ in supportDeterminer })
    }

    func waitForBadge(_ sut: TapToPayBadgePromotionChecker, toBeShown isShown: Bool) async {
        let changes = sut.$shouldShowTapToPayBadges.filter { $0 == isShown }.timeout(.seconds(2), scheduler: DispatchQueue.main)
        for await _ in changes.values {
            return
        }
        Issue.record("Timed out waiting for badge visibility to become \(isShown)")
    }
}

extension MockStorageManager {
    func setPaymentTestPlugins(siteID: Int64, paymentPlugin: CardPresentPaymentsPlugin? = nil, active: Bool = false, synced: Bool = true) {
        performAndSave({ storage in
            let wooCommerce = "woocommerce/woocommerce.php"
            storage.deleteStaleSystemPlugins(siteID: siteID, currentSystemPluginPaths: synced ? [wooCommerce] : [])
            if synced, storage.loadSystemPlugin(siteID: siteID, fileNameWithoutExtension: "woocommerce") == nil {
                storage.insertNewObject(ofType: StorageSystemPlugin.self).update(with: .fake().copy(siteID: siteID, plugin: wooCommerce, active: true))
            }
            if let paymentPlugin {
                let path = paymentPlugin.fileNameWithPathExtension + ".php"
                let plugin = SystemPlugin.fake().copy(siteID: siteID, plugin: path, version: "10.0.0", active: active)
                storage.insertNewObject(ofType: StorageSystemPlugin.self).update(with: plugin)
            }
        }, completion: {}, on: .main)
    }
}
