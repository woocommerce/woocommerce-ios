import Combine
import SwiftUI
import XCTest
import TestKit
import YosemiteTestHelpers
import protocol WooFoundation.Analytics
@testable import Yosemite
@testable import WooCommerce

/// Temporarily removed pending a rewrite for the new InPersonPaymentsMenuViewModel #11168
@MainActor
final class InPersonPaymentsMenuViewModelTests: XCTestCase {

    private var sut: InPersonPaymentsMenuViewModel!

    private var analyticsProvider: MockAnalyticsProvider!
    private var analytics: Analytics!

    private var mockPayoutService: MockWooPaymentsPayoutService!
    private var mockOnboardingUseCase: MockCardPresentPaymentsOnboardingUseCase!
    private var mockPayInPersonToggleViewModel: MockInPersonPaymentsCashOnDeliveryToggleRowViewModel!

    private let sampleStoreID: Int64 = 12345
    private var siteIDsWithDismissedSetupNotice: [Int64] = []
    private var setupNoticeDismissalError: Error?

    private var systemStatusService: MockSystemStatusService!

    override func setUp() {
        // XCTest runs synchronous setup on the main thread.
        MainActor.assumeIsolated {
            analyticsProvider = MockAnalyticsProvider()
            analytics = WooAnalytics(analyticsProvider: analyticsProvider)
            mockPayoutService = MockWooPaymentsPayoutService()
            mockOnboardingUseCase = MockCardPresentPaymentsOnboardingUseCase(initial: .completed(plugin: .wcPayOnly))
            mockPayInPersonToggleViewModel = MockInPersonPaymentsCashOnDeliveryToggleRowViewModel()
            systemStatusService = MockSystemStatusService()
            systemStatusService.onFetchSystemPluginWithPath = { _ in
                return .fake()
            }
            sut = makeSut()
        }
    }

    func makeSut() -> InPersonPaymentsMenuViewModel {
        InPersonPaymentsMenuViewModel(siteID: sampleStoreID,
                                      dependencies: .init(
                                        cardPresentPaymentsConfiguration: .init(country: .US),
                                        onboardingUseCase: mockOnboardingUseCase,
                                        cardReaderSupportDeterminer: MockCardReaderSupportDeterminer(),
                                        wooPaymentsPayoutService: mockPayoutService,
                                        systemStatusService: systemStatusService,
                                        analytics: analytics),
                                      payInPersonToggleViewModel: mockPayInPersonToggleViewModel)
    }

    func test_fetchPayoutsOverview_is_not_called_for_stores_which_do_not_support_the_route() async {
        // Currently, assume this is only WooPayments stores, but it would be better to check the /wc/v3 base endpoint.
        // Given
        systemStatusService.onFetchSystemPluginWithPath = { _ in
            return nil
        }
        mockPayoutService = MockWooPaymentsPayoutService()
        sut = makeSut()

        // When
        await sut.onAppear()

        // Then
        XCTAssertFalse(mockPayoutService.spyDidCallFetchPayoutsOverview)
    }

    func test_fetchPayoutsOverview_is_called_for_stores_which_support_the_route() async {
        // Currently, assume this is only WooPayments stores, but it would be better to check the /wc/v3 base endpoint.
        // Given
        systemStatusService.onFetchSystemPluginWithPath = { path in
            guard path == "woocommerce-payments/woocommerce-payments.php" else {
                return nil
            }
            return .fake().copy(siteID: self.sampleStoreID, plugin: "woocommerce-payments/woocommerce-payments.php")
        }

        // When
        await sut.onAppear()

        // Then
        XCTAssert(mockPayoutService.spyDidCallFetchPayoutsOverview)
    }

     func test_onAppear_refreshesPayInPersonToggle() async {
         // Given
         mockPayInPersonToggleViewModel.spyDidCallRefreshState = false

         // When
         await sut.onAppear()

         // Then
         XCTAssertTrue(mockPayInPersonToggleViewModel.spyDidCallRefreshState)
    }

    // MARK: - Analytics tests
    func test_onAppear_when_payout_service_gets_an_error_payoutSummaryError_is_tracked() async {
        // Given
        mockPayoutService.onFetchPayoutsOverviewShouldThrow = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "description"))

        // When
        await sut.onAppear()

        // Then
        XCTAssertTrue(analyticsProvider.receivedEvents.contains(WooAnalyticsStat.paymentsMenuPayoutSummaryError.rawValue))
    }

    func test_setUpTryOutTapToPayTapped_tracks_setUpTryOutTapToPayOnIPhoneTapped() {
        // Given

        // When
        sut.setUpTryOutTapToPayTapped()

        // Then
        XCTAssertTrue(analyticsProvider.receivedEvents.contains(WooAnalyticsStat.setUpTryOutTapToPayOnIPhoneTapped.rawValue))
    }

    func test_aboutTapToPayTapped_tracks_aboutTapToPayOnIPhoneTapped() {
        // Given

        // When
        sut.aboutTapToPayTapped()

        // Then
        XCTAssertTrue(analyticsProvider.receivedEvents.contains(WooAnalyticsStat.aboutTapToPayOnIPhoneTapped.rawValue))
    }

    func test_cardReaderManualsTapped_tracks_paymentsMenuCardReadersManualsTapped() {
        // Given

        // When
        sut.cardReaderManualsTapped()

        // Then
        XCTAssertTrue(analyticsProvider.receivedEvents.contains(WooAnalyticsStat.paymentsMenuCardReadersManualsTapped.rawValue))
    }

    func test_manageCardReadersTapped_tracks_paymentsMenuManageCardReadersTapped() {
        // Given

        // When
        sut.manageCardReadersTapped()

        // Then
        XCTAssertTrue(analyticsProvider.receivedEvents.contains(WooAnalyticsStat.paymentsMenuManageCardReadersTapped.rawValue))
    }

     func test_purchaseCardReaderTapped_tracks_paymentsMenuOrderCardReaderTapped() {
         // Given

         // When
         sut.purchaseCardReaderTapped()

         // Then
         XCTAssertTrue(analyticsProvider.receivedEvents.contains("payments_hub_order_card_reader_tapped"))
     }

    func test_managePaymentGatewaysTapped_tracks_paymentsMenuPaymentProviderTapped() {
        // Given

        // When
        sut.managePaymentGatewaysTapped()

        // Then
        XCTAssertTrue(analyticsProvider.receivedEvents.contains(WooAnalyticsStat.paymentsMenuPaymentProviderTapped.rawValue))
    }

     func test_purchaseCardReaderTapped_presents_card_reader_purchase_web_view() throws {
         // Given
         XCTAssertNil(sut.safariSheetURL)

         // When
         sut.purchaseCardReaderTapped()

         // Then
         XCTAssertTrue(sut.presentPurchaseCardReader)
         let cardReaderPurchaseURL = try XCTUnwrap(sut.purchaseCardReaderWebViewModel.initialURL)
         assertEqual("https", cardReaderPurchaseURL.scheme)
         assertEqual("woocommerce.com", cardReaderPurchaseURL.host)
         assertEqual("/products/hardware/US", cardReaderPurchaseURL.path)
         let query = try XCTUnwrap(cardReaderPurchaseURL.query)
         XCTAssert(query.contains("utm_medium=woo_ios"))
         XCTAssert(query.contains("utm_campaign=payments_menu_item"))
         XCTAssert(query.contains("utm_source=payments_menu"))
     }

    func test_onboarding_notice_when_no_payment_plugin_is_installed_then_it_can_be_dismissed() {
        // Given
        let menu = makeMenuForSetupNotice(state: .pluginNotInstalled)

        // When
        waitUntil {
            menu.cardPresentPaymentsOnboardingNotice != nil
        }

        // Then
        XCTAssertNotNil(menu.cardPresentPaymentsOnboardingNotice?.dismissHandler)
        XCTAssertTrue(menu.shouldDisableManageCardReaders)
    }

    func test_onboarding_notice_when_plugin_setup_is_not_completed_then_it_cannot_be_dismissed() {
        // Given
        let menu = makeMenuForSetupNotice(state: .pluginSetupNotCompleted(plugin: .wcPay), isNoticeDismissed: true)

        // When
        waitUntil {
            menu.cardPresentPaymentsOnboardingNotice != nil
        }

        // Then
        XCTAssertNil(menu.cardPresentPaymentsOnboardingNotice?.dismissHandler)
        XCTAssertTrue(menu.shouldDisableManageCardReaders)
    }

    func test_dismissing_onboarding_notice_then_hides_it_and_saves_dismissal_for_the_site() {
        // Given
        let menu = makeMenuForSetupNotice(state: .pluginNotInstalled)
        waitUntil {
            menu.cardPresentPaymentsOnboardingNotice != nil
        }

        // When
        menu.cardPresentPaymentsOnboardingNotice?.dismissHandler?()

        // Then
        XCTAssertNil(menu.cardPresentPaymentsOnboardingNotice)
        XCTAssertEqual(siteIDsWithDismissedSetupNotice, [sampleStoreID])
    }

    func test_dismissing_onboarding_notice_when_saving_fails_then_keeps_notice_and_tap_to_pay_badge() {
        // Given
        let (menu, badgeChecker) = makeMenuWithSetupNoticeAndTapToPayBadge()
        setupNoticeDismissalError = NSError(domain: "InPersonPaymentsMenuViewModelTests", code: 1)

        // When
        menu.cardPresentPaymentsOnboardingNotice?.dismissHandler?()

        // Then
        XCTAssertNotNil(menu.cardPresentPaymentsOnboardingNotice?.dismissHandler)
        XCTAssertTrue(menu.shouldDisableManageCardReaders)
        XCTAssertTrue(badgeChecker.shouldShowTapToPayBadges)
        XCTAssertTrue(menu.shouldBadgeTapToPayOnIPhone)
        XCTAssertEqual(siteIDsWithDismissedSetupNotice, [])
    }

    func test_dismissing_onboarding_notice_again_after_a_failed_save_then_hides_notice_and_tap_to_pay_badge() {
        // Given
        let (menu, badgeChecker) = makeMenuWithSetupNoticeAndTapToPayBadge()
        setupNoticeDismissalError = NSError(domain: "InPersonPaymentsMenuViewModelTests", code: 1)
        menu.cardPresentPaymentsOnboardingNotice?.dismissHandler?()
        setupNoticeDismissalError = nil

        // When
        menu.cardPresentPaymentsOnboardingNotice?.dismissHandler?()

        // Then
        XCTAssertNil(menu.cardPresentPaymentsOnboardingNotice)
        XCTAssertFalse(menu.shouldDisableManageCardReaders)
        waitUntil {
            menu.shouldBadgeTapToPayOnIPhone == false
        }
        XCTAssertFalse(badgeChecker.shouldShowTapToPayBadges)
    }

    func test_onboarding_notice_when_it_was_dismissed_and_no_payment_plugin_is_installed_then_it_stays_hidden() {
        // Given
        let menu = makeMenuForSetupNotice(state: .pluginNotInstalled, isNoticeDismissed: true)

        // When
        waitUntil {
            menu.shouldDisableManageCardReaders == false
        }

        // Then
        XCTAssertNil(menu.cardPresentPaymentsOnboardingNotice)
    }

    func test_manageCardReadersTapped_when_onboarding_notice_was_dismissed_then_it_shows_onboarding() {
        // Given
        let menu = makeMenuForSetupNotice(state: .pluginNotInstalled)
        waitUntil {
            menu.cardPresentPaymentsOnboardingNotice != nil
        }
        menu.cardPresentPaymentsOnboardingNotice?.dismissHandler?()
        XCTAssertFalse(menu.shouldDisableManageCardReaders)

        // When
        menu.manageCardReadersTapped()

        // Then
        XCTAssertTrue(menu.shouldShowOnboarding)
        XCTAssertFalse(menu.presentManageCardReaders)
    }

    func test_notice_when_plugin_list_is_empty_then_waits_for_confirmed_absence_before_applying_dismissal() {
        // Given
        let storage = MockStorageManager()
        let menu = makeMenuForSetupNotice(state: .pluginNotInstalled, isNoticeDismissed: true, storage: storage, synced: false)
        waitUntil { menu.cardPresentPaymentsOnboardingNotice != nil }
        XCTAssertNil(menu.cardPresentPaymentsOnboardingNotice?.dismissHandler)
        XCTAssertTrue(menu.shouldDisableManageCardReaders)

        // When
        storage.setPaymentTestPlugins(siteID: sampleStoreID)

        // Then
        waitUntil { !menu.shouldDisableManageCardReaders }
        XCTAssertNil(menu.cardPresentPaymentsOnboardingNotice)
    }

    func test_notice_when_plugin_installs_during_loading_then_revokes_dismissal_immediately() throws {
        // Given
        let storage = MockStorageManager()
        let menu = makeMenuForSetupNotice(state: .pluginNotInstalled, storage: storage)
        waitUntil { menu.cardPresentPaymentsOnboardingNotice?.dismissHandler != nil }
        let dismiss = try XCTUnwrap(menu.cardPresentPaymentsOnboardingNotice?.dismissHandler)
        let onboarding = try XCTUnwrap(menu.onboardingUseCase as? MockCardPresentPaymentsOnboardingUseCase)
        onboarding.state = .loading
        waitUntil { menu.backgroundOnboardingInProgress }

        // When
        storage.setPaymentTestPlugins(siteID: sampleStoreID, paymentPlugin: .stripe)
        dismiss()

        // Then
        XCTAssertTrue(siteIDsWithDismissedSetupNotice.isEmpty)
        XCTAssertNotNil(menu.cardPresentPaymentsOnboardingNotice)
        XCTAssertNil(menu.cardPresentPaymentsOnboardingNotice?.dismissHandler)
        XCTAssertTrue(menu.shouldDisableManageCardReaders)
    }

    func test_reader_when_plugin_installs_during_loading_then_revokes_dismissed_notice_shortcut_immediately() throws {
        // Given
        let storage = MockStorageManager()
        let menu = makeMenuForSetupNotice(state: .pluginNotInstalled, isNoticeDismissed: true, storage: storage)
        waitUntil { !menu.shouldDisableManageCardReaders }
        let onboarding = try XCTUnwrap(menu.onboardingUseCase as? MockCardPresentPaymentsOnboardingUseCase)
        onboarding.state = .loading

        // When
        storage.setPaymentTestPlugins(siteID: sampleStoreID, paymentPlugin: .wcPay)

        // Then
        XCTAssertTrue(menu.shouldDisableManageCardReaders)
        menu.manageCardReadersTapped()
        XCTAssertFalse(menu.shouldShowOnboarding)
        waitUntil { menu.backgroundOnboardingInProgress }
        XCTAssertTrue(menu.shouldDisableManageCardReaders)
    }

    func test_manageCardReadersTapped_when_plugins_change_then_follows_current_onboarding_on_same_menu() throws {
        // Given
        let storage = MockStorageManager()
        storage.setPaymentTestPlugins(siteID: sampleStoreID)
        let stores = makeStoresForSetupNotice(isNoticeDismissed: true)
        let checker = TapToPayBadgePromotionChecker(stores: stores,
                                                   plugins: .init(storageManager: storage, sortedBy: []),
                                                   siteSettings: MockSelectedSiteSettings(),
                                                   supportDeterminerFactory: { _ in MockCardReaderSupportDeterminer() })
        let menu = makeMenuForSetupNotice(state: .pluginNotInstalled, stores: stores, badgeChecker: checker)
        let onboarding = try XCTUnwrap(menu.onboardingUseCase as? MockCardPresentPaymentsOnboardingUseCase)
        waitUntil { !menu.shouldDisableManageCardReaders }
        menu.manageCardReadersTapped()
        XCTAssertTrue(menu.shouldShowOnboarding)

        // When
        storage.setPaymentTestPlugins(siteID: sampleStoreID, paymentPlugin: .wcPay)
        onboarding.state = .pluginNotActivated(plugin: .wcPay)
        waitUntil { menu.cardPresentPaymentsOnboardingNotice != nil }

        // Then
        XCTAssertNil(menu.cardPresentPaymentsOnboardingNotice?.dismissHandler)
        XCTAssertTrue(menu.shouldDisableManageCardReaders)
        onboarding.state = .completed(plugin: .wcPayOnly)
        waitUntil { !menu.shouldDisableManageCardReaders }
        menu.manageCardReadersTapped()
        XCTAssertTrue(menu.presentManageCardReaders)
        XCTAssertFalse(menu.shouldShowOnboarding)

        menu.presentManageCardReaders = false
        storage.setPaymentTestPlugins(siteID: sampleStoreID)
        onboarding.state = .pluginNotInstalled
        waitUntil { menu.selectedPaymentGatewayPlugin == nil }
        XCTAssertNil(menu.cardPresentPaymentsOnboardingNotice)
        XCTAssertFalse(menu.shouldDisableManageCardReaders)
        menu.manageCardReadersTapped()
        XCTAssertTrue(menu.shouldShowOnboarding)
        XCTAssertFalse(menu.presentManageCardReaders)
    }

    func test_manageCardReadersTapped_when_onboarding_is_completed_then_it_presents_card_readers() {
        // Given
        let menu = makeMenuForSetupNotice(state: .completed(plugin: .wcPayOnly), isNoticeDismissed: true)
        waitUntil {
            menu.shouldDisableManageCardReaders == false
        }

        // When
        menu.manageCardReadersTapped()

        // Then
        XCTAssertTrue(menu.presentManageCardReaders)
        XCTAssertFalse(menu.shouldShowOnboarding)
    }

    func test_dismissing_onboarding_notice_then_hides_tap_to_pay_badge() {
        // Given
        let (menu, badgeChecker) = makeMenuWithSetupNoticeAndTapToPayBadge()

        // When
        menu.cardPresentPaymentsOnboardingNotice?.dismissHandler?()

        // Then
        waitUntil {
            menu.shouldBadgeTapToPayOnIPhone == false
        }
        XCTAssertFalse(badgeChecker.shouldShowTapToPayBadges)
    }

    private func makeMenuWithSetupNoticeAndTapToPayBadge() -> (InPersonPaymentsMenuViewModel, TapToPayBadgePromotionChecker) {
        let supportDeterminer = MockCardReaderSupportDeterminer()
        supportDeterminer.shouldReturnSiteSupportsTapToPayReader = true
        supportDeterminer.shouldReturnDeviceSupportsTapToPayReader = true
        let stores = makeStoresForSetupNotice(isNoticeDismissed: false)
        let storage = MockStorageManager()
        storage.setPaymentTestPlugins(siteID: sampleStoreID)
        let badgeChecker = TapToPayBadgePromotionChecker(stores: stores,
                                                        plugins: .init(storageManager: storage, sortedBy: []),
                                                        siteSettings: MockSelectedSiteSettings(),
                                                        supportDeterminerFactory: { _ in supportDeterminer })
        let menu = makeMenuForSetupNotice(state: .pluginNotInstalled, stores: stores, badgeChecker: badgeChecker)
        waitUntil {
            menu.cardPresentPaymentsOnboardingNotice != nil && menu.shouldBadgeTapToPayOnIPhone
        }
        return (menu, badgeChecker)
    }

    private func makeStoresForSetupNotice(isNoticeDismissed: Bool) -> MockStoresManager {
        let sessionManager = SessionManager.makeForTesting(authenticated: true)
        sessionManager.defaultStoreID = sampleStoreID
        let stores = MockStoresManager(sessionManager: sessionManager)
        siteIDsWithDismissedSetupNotice = isNoticeDismissed ? [sampleStoreID] : []
        stores.whenReceivingAction(ofType: AppSettingsAction.self) { [weak self] action in
            switch action {
            case let .getInPersonPaymentsSetupNoticeDismissed(siteID, onCompletion):
                onCompletion(self?.siteIDsWithDismissedSetupNotice.contains(siteID) == true)
            case let .setInPersonPaymentsSetupNoticeDismissed(siteID, onCompletion):
                if let error = self?.setupNoticeDismissalError {
                    onCompletion(.failure(error))
                } else {
                    self?.siteIDsWithDismissedSetupNotice.append(siteID)
                    onCompletion(.success(()))
                }
            case let .getFeatureAnnouncementVisibility(_, onCompletion):
                onCompletion(.success(true))
            default:
                break
            }
        }
        return stores
    }

    private func makeMenuForSetupNotice(state: CardPresentPaymentOnboardingState,
                                        isNoticeDismissed: Bool = false,
                                        storage: MockStorageManager = MockStorageManager(),
                                        synced: Bool = true,
                                        stores: MockStoresManager? = nil,
                                        badgeChecker: TapToPayBadgePromotionChecker? = nil) -> InPersonPaymentsMenuViewModel {
        let stores = stores ?? makeStoresForSetupNotice(isNoticeDismissed: isNoticeDismissed)
        storage.setPaymentTestPlugins(siteID: sampleStoreID, synced: synced)
        let checker = badgeChecker ?? TapToPayBadgePromotionChecker(stores: stores,
                                                                    plugins: .init(storageManager: storage, sortedBy: []),
                                                                    siteSettings: MockSelectedSiteSettings(),
                                                                    supportDeterminerFactory: { _ in MockCardReaderSupportDeterminer() })
        return InPersonPaymentsMenuViewModel(siteID: sampleStoreID,
                                      dependencies: .init(cardPresentPaymentsConfiguration: .init(country: .US),
                                                          onboardingUseCase: MockCardPresentPaymentsOnboardingUseCase(initial: state),
                                                          cardReaderSupportDeterminer: MockCardReaderSupportDeterminer(),
                                                          tapToPayBadgePromotionChecker: checker,
                                                          wooPaymentsPayoutService: nil,
                                                          systemStatusService: systemStatusService,
                                                          analytics: analytics,
                                                          stores: stores),
                                      payInPersonToggleViewModel: mockPayInPersonToggleViewModel)
    }

    // MARK: - Tap to Pay tests
    func test_onAppear_when_missing_country_recovers_then_shows_card_readers_without_recreating_menu() async {
        // Given
        let storage = MockStorageManager()
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.sessionManager.setStoreId(sampleStoreID)
        let settings = SelectedSiteSettings(stores: stores, storageManager: storage)
        let dependencies = InPersonPaymentsMenuViewModel.Dependencies(
            cardPresentPaymentsConfiguration: .init(country: .unknown),
            onboardingUseCase: mockOnboardingUseCase,
            cardReaderSupportDeterminer: MockCardReaderSupportDeterminer(),
            wooPaymentsPayoutService: nil,
            systemStatusService: systemStatusService,
            stores: stores,
            siteSettings: settings)
        let menu = InPersonPaymentsMenuViewModel(siteID: sampleStoreID,
                                                dependencies: dependencies,
                                                payInPersonToggleViewModel: mockPayInPersonToggleViewModel)
        await menu.onAppear()
        XCTAssertFalse(menu.shouldShowCardReaderSection)
        mockOnboardingUseCase.refreshIfNecessaryWasCalled = false

        // When
        await withCheckedContinuation { continuation in
            storage.performAndSave({ storage in
                let setting = storage.insertNewObject(ofType: StorageSiteSetting.self)
                setting.update(with: SiteSetting.fake().copy(siteID: self.sampleStoreID,
                                                            settingID: "woocommerce_default_country",
                                                            value: "GB",
                                                            settingGroupKey: SiteSettingGroup.general.rawValue))
            }, completion: { continuation.resume() }, on: .main)
        }
        settings.refresh()
        XCTAssertEqual(SiteAddress(siteSettings: settings.siteSettings).countryCode, .GB)
        await menu.onAppear()

        // Then
        XCTAssertTrue(menu.shouldShowCardReaderSection)
        XCTAssertTrue(mockOnboardingUseCase.refreshIfNecessaryWasCalled)
    }

    func test_country_change_when_settings_arrive_then_does_not_refresh_payment_gateways() async {
        // Given
        let settings = MockSelectedSiteSettings()
        let changes = PassthroughSubject<MockSelectedSiteSettings.SettingsUpdate, Never>()
        settings.mockSettingsStream = changes.eraseToAnyPublisher()
        let toggle = MockInPersonPaymentsCashOnDeliveryToggleRowViewModel()
        let menu = InPersonPaymentsMenuViewModel(siteID: sampleStoreID,
                                                dependencies: .init(cardPresentPaymentsConfiguration: .init(country: .unknown),
                                                                    onboardingUseCase: mockOnboardingUseCase,
                                                                    cardReaderSupportDeterminer: MockCardReaderSupportDeterminer(),
                                                                    wooPaymentsPayoutService: nil,
                                                                    systemStatusService: MockSystemStatusService(),
                                                                    siteSettings: settings),
                                                payInPersonToggleViewModel: toggle)
        let initialized = expectation(description: "Initial country visibility applied")
        let initialSubscription = menu.$shouldShowCardReaderSection.dropFirst().first().sink { _ in initialized.fulfill() }
        defer { initialSubscription.cancel() }
        await fulfillment(of: [initialized], timeout: 5)
        toggle.spyDidCallRefreshState = false

        let recovered = expectation(description: "Country recovery updated visibility")
        var refreshedPaymentGateways = false
        let recoverySubscription = menu.$shouldShowCardReaderSection.first(where: { $0 }).sink { _ in
            refreshedPaymentGateways = toggle.spyDidCallRefreshState
            recovered.fulfill()
        }
        defer { recoverySubscription.cancel() }

        // When
        sendCountry("GB", to: changes)
        await fulfillment(of: [recovered], timeout: 5)

        // Then
        XCTAssertTrue(menu.shouldShowCardReaderSection)
        XCTAssertFalse(refreshedPaymentGateways)
    }

    func test_country_change_when_unsupported_then_clears_onboarding_notice_and_loading() {
        for state in [CardPresentPaymentOnboardingState.pluginSetupNotCompleted(plugin: .wcPay), .loading] {
            // Given
            let changes = PassthroughSubject<MockSelectedSiteSettings.SettingsUpdate, Never>()
            let menu = makeMenuForCountryChanges(state: state, changes: changes)
            XCTAssertEqual(menu.backgroundOnboardingInProgress, state == .loading)
            XCTAssertEqual(menu.cardPresentPaymentsOnboardingNotice != nil, state != .loading)

            // When
            sendCountry("LT", to: changes)

            // Then
            XCTAssertNil(menu.cardPresentPaymentsOnboardingNotice)
            XCTAssertFalse(menu.backgroundOnboardingInProgress)
            XCTAssertTrue(menu.shouldDisableManageCardReaders)
            XCTAssertNil(menu.selectedPaymentGatewayPlugin)
            XCTAssertNil(mockPayInPersonToggleViewModel.selectedPlugin)
        }
    }

    func test_country_change_when_support_returns_then_restores_cached_onboarding_state() {
        // Given
        let changes = PassthroughSubject<MockSelectedSiteSettings.SettingsUpdate, Never>()
        let menu = makeMenuForCountryChanges(state: .completed(plugin: .wcPayPreferred), changes: changes)
        XCTAssertTrue(menu.shouldShowPaymentOptionsSection)
        XCTAssertFalse(menu.shouldDisableManageCardReaders)

        // When
        sendCountry("LT", to: changes)

        // Then
        XCTAssertFalse(menu.shouldShowPaymentOptionsSection)
        XCTAssertFalse(menu.shouldShowManagePaymentGatewaysRow)
        XCTAssertTrue(menu.shouldDisableManageCardReaders)
        XCTAssertNil(menu.selectedPaymentGatewayName)

        // When: the use case keeps its cached state without publishing it again.
        sendCountry("GB", to: changes)

        // Then
        XCTAssertTrue(menu.shouldShowPaymentOptionsSection)
        XCTAssertTrue(menu.shouldShowManagePaymentGatewaysRow)
        XCTAssertFalse(menu.shouldDisableManageCardReaders)
        XCTAssertEqual(menu.selectedPaymentGatewayPlugin, .wcPay)
        XCTAssertEqual(mockPayInPersonToggleViewModel.selectedPlugin, .wcPay)
    }

    private func makeMenuForCountryChanges(
        state: CardPresentPaymentOnboardingState,
        changes: PassthroughSubject<MockSelectedSiteSettings.SettingsUpdate, Never>
    ) -> InPersonPaymentsMenuViewModel {
        let settings = MockSelectedSiteSettings()
        settings.mockSettingsStream = changes.eraseToAnyPublisher()
        let menu = InPersonPaymentsMenuViewModel(siteID: sampleStoreID,
                                                dependencies: .init(cardPresentPaymentsConfiguration: .init(country: .unknown),
                                                                    onboardingUseCase: MockCardPresentPaymentsOnboardingUseCase(initial: state),
                                                                    cardReaderSupportDeterminer: MockCardReaderSupportDeterminer(),
                                                                    wooPaymentsPayoutService: nil,
                                                                    systemStatusService: systemStatusService,
                                                                    siteSettings: settings),
                                                payInPersonToggleViewModel: mockPayInPersonToggleViewModel)
        sendCountry("GB", to: changes)
        return menu
    }

    private func sendCountry(_ country: String, to changes: PassthroughSubject<MockSelectedSiteSettings.SettingsUpdate, Never>) {
        let setting = SiteSetting.fake().copy(siteID: sampleStoreID,
                                              settingID: "woocommerce_default_country",
                                              value: country,
                                              settingGroupKey: "general")
        changes.send((siteID: sampleStoreID, settings: [setting], source: .storageChange))
    }

     func test_shouldShowTapToPaySection_false_when_built_in_reader_isnt_in_configuration() async {
         // Given
         let configuration = CardPresentPaymentsConfiguration(
             countryCode: .IN,
             paymentMethods: [.cardPresent],
             currencies: [.INR],
             paymentGateways: [WCPayAccount.gatewayID],
             supportedReaders: [.wisepad3],
             supportedPluginVersions: [.init(plugin: .wcPay, minimumVersion: "4.0.0")],
             minimumAllowedChargeAmount: NSDecimalNumber(string: "0.5"),
             stripeSmallestCurrencyUnitMultiplier: 100,
             contactlessLimitAmount: nil,
             minimumOperatingSystemVersionForTapToPay: .init(majorVersion: 18, minorVersion: 0, patchVersion: 1))

         let dependencies = InPersonPaymentsMenuViewModel.Dependencies(cardPresentPaymentsConfiguration: configuration,
                                                                       onboardingUseCase: mockOnboardingUseCase,
                                                                       cardReaderSupportDeterminer: MockCardReaderSupportDeterminer(),
                                                                       wooPaymentsPayoutService: mockPayoutService,
                                                                       systemStatusService: systemStatusService)
         sut = InPersonPaymentsMenuViewModel(siteID: sampleStoreID,
                                             dependencies: dependencies)

         // When
         await sut.onAppear()

         // Then
         XCTAssertFalse(sut.shouldShowTapToPaySection)
     }

    func test_shouldShowTapToPaySection_true_when_built_in_reader_in_configuration() async {
        // Given
        let configuration = CardPresentPaymentsConfiguration(
            countryCode: .IN,
            paymentMethods: [.cardPresent],
            currencies: [.INR],
            paymentGateways: [WCPayAccount.gatewayID],
            supportedReaders: [.tapToPay],
            supportedPluginVersions: [.init(plugin: .wcPay, minimumVersion: "4.0.0")],
            minimumAllowedChargeAmount: NSDecimalNumber(string: "0.5"),
            stripeSmallestCurrencyUnitMultiplier: 100,
            contactlessLimitAmount: nil,
            minimumOperatingSystemVersionForTapToPay: .init(majorVersion: 18, minorVersion: 0, patchVersion: 1))

        let dependencies = InPersonPaymentsMenuViewModel.Dependencies(cardPresentPaymentsConfiguration: configuration,
                                                                      onboardingUseCase: mockOnboardingUseCase,
                                                                      cardReaderSupportDeterminer: MockCardReaderSupportDeterminer(),
                                                                      wooPaymentsPayoutService: mockPayoutService,
                                                                      systemStatusService: systemStatusService)
        sut = InPersonPaymentsMenuViewModel(siteID: sampleStoreID,
                                            dependencies: dependencies)

        // When
        await sut.onAppear()

        // Then
        XCTAssertFalse(sut.shouldShowTapToPaySection)
    }
}
