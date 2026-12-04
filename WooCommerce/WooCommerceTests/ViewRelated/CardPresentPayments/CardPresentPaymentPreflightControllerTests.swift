import XCTest
import Fakes
import Storage
import Yosemite
import YosemiteTestHelpers
@testable import WooCommerce

@MainActor
final class CardPresentPaymentPreflightControllerTests: XCTestCase {
    private let sampleSiteID: Int64 = 1234

    private var storageManager: MockStorageManager!
    private var stores: MockCardPresentPaymentsStoresManager!
    private var analyticsProvider: MockAnalyticsProvider!
    private var analytics: WooAnalytics!
    private var onboardingPresenter: DelayedCardPresentPaymentsOnboardingPresenter!
    private var alertsPresenter: MockCardPresentPaymentAlertsPresenter!
    private var locationService: MockLocationService!
    private lazy var sut: CardPresentPaymentPreflightController<
        TapToPayReaderConnectionAlertsProvider,
        MockCardReaderSettingsAlerts,
        MockCardPresentPaymentAlertsPresenter
    > = makeSUT()

    override func setUp() {
        super.setUp()

        storageManager = MockStorageManager()
        analyticsProvider = MockAnalyticsProvider()
        analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        ServiceLocator.setAnalytics(analytics)

        stores = MockCardPresentPaymentsStoresManager(
            connectedReaders: [],
            discoveredReaders: [],
            sessionManager: SessionManager.testingInstance,
            storageManager: storageManager
        )

        let paymentGatewayAccount = PaymentGatewayAccount.fake().copy(
            siteID: sampleSiteID,
            gatewayID: "woocommerce-payments",
            isCardPresentEligible: true
        )
        stores.dispatch(CardPresentPaymentAction.use(paymentGatewayAccount: paymentGatewayAccount))

        let storagePaymentGateway = storageManager.viewStorage.insertNewObject(ofType: StoragePaymentGatewayAccount.self)
        storagePaymentGateway.update(with: paymentGatewayAccount)

        onboardingPresenter = DelayedCardPresentPaymentsOnboardingPresenter()
        alertsPresenter = MockCardPresentPaymentAlertsPresenter()
        locationService = MockLocationService(status: .authorized)
    }

    func test_start_when_onboarding_completion_runs_after_cancellation_then_does_not_start_reader_discovery() async {
        let didStartDiscovery = expectation(description: "discovery started")
        didStartDiscovery.isInverted = true
        stores.onStartCardReaderDiscovery = {
            didStartDiscovery.fulfill()
        }

        await sut.start(discoveryMethod: .bluetoothScan)
        XCTAssertTrue(onboardingPresenter.spyShowOnboardingWasCalled)

        sut.cancelConnectionAttempt()
        onboardingPresenter.completeOnboarding()

        await fulfillment(of: [didStartDiscovery], timeout: 0.2)
    }

    func test_start_when_onboarding_completion_runs_without_cancellation_then_starts_reader_discovery() async {
        let didStartDiscovery = expectation(description: "discovery started")
        stores.onStartCardReaderDiscovery = {
            didStartDiscovery.fulfill()
        }

        await sut.start(discoveryMethod: .bluetoothScan)
        XCTAssertTrue(onboardingPresenter.spyShowOnboardingWasCalled)

        onboardingPresenter.completeOnboarding()

        await fulfillment(of: [didStartDiscovery], timeout: 1.0)
    }

    func test_start_when_discovery_completes_after_cancellation_then_does_not_emit_result() async {
        // Given - hold discovery so we can cancel before it completes
        stores.shouldHoldDiscovery = true

        let didStartDiscovery = expectation(description: "discovery started")
        stores.onStartCardReaderDiscovery = {
            didStartDiscovery.fulfill()
        }

        await sut.start(discoveryMethod: .bluetoothScan)
        onboardingPresenter.completeOnboarding()
        await fulfillment(of: [didStartDiscovery], timeout: 1.0)

        // When - cancel, then trigger a stale discovery result
        sut.cancelConnectionAttempt()

        let didNotEmitResult = expectation(description: "no result emitted")
        didNotEmitResult.isInverted = true
        let cancellable = sut.readerConnection
            .compactMap { $0 }
            .sink { _ in
                didNotEmitResult.fulfill()
            }

        stores.completeHeldDiscovery(with: [
            MockCardReader.bbposChipper2XBT()
        ])

        // Then - readerConnection should not emit
        await fulfillment(of: [didNotEmitResult], timeout: 0.2)
        cancellable.cancel()
    }

    func test_start_when_discovery_fails_and_alert_is_closed_then_emits_failed_result() async {
        // Given
        stores.failDiscovery = true
        let sut = makeSUT(bluetoothAlertsMode: .closeScanFailure)

        let didEmitFailure = expectation(description: "failed result emitted")
        let cancellable = sut.readerConnection
            .compactMap { $0 }
            .sink { result in
                if case .failed = result {
                    didEmitFailure.fulfill()
                }
            }

        // When
        await sut.start(discoveryMethod: .bluetoothScan)
        onboardingPresenter.completeOnboarding()

        // Then
        await fulfillment(of: [didEmitFailure], timeout: 1.0)
        cancellable.cancel()
    }

    func test_start_bluetooth_when_adopted_reconnection_finishes_and_disconnect_fails_then_emits_failed_result() async {
        // Given a Tap to Pay reconnection in progress, and a disconnect that fails
        stores.failDisconnect = true
        let connectionControllerFactory = AlertingTapToPayConnectionControllerFactory()
        let didStartReconnection = expectation(description: "reconnection started")
        connectionControllerFactory.onSearchAndConnectCalled = {
            didStartReconnection.fulfill()
        }
        let onboardingCache = CardPresentPaymentOnboardingStateCache()
        onboardingCache.update(.completed(plugin: .wcPayPreferred))
        let reconnectionController = TapToPayReconnectionController<TapToPayReaderConnectionAlertsProvider, MockCardPresentPaymentAlertsPresenter>(
            stores: stores,
            connectionControllerFactory: connectionControllerFactory,
            onboardingCache: onboardingCache
        )
        reconnectionController.reconnectIfNeeded(supportDeterminer: makeTapToPaySupportDeterminer())
        await fulfillment(of: [didStartReconnection], timeout: 1.0)

        let sut = makeSUT(tapToPayReconnectionController: reconnectionController)
        let didAdoptReconnection = expectation(description: "reconnection alerts shown")
        alertsPresenter.onPresentCalled = { _ in
            didAdoptReconnection.fulfill()
        }
        let didEmitFailure = expectation(description: "failed result emitted")
        let cancellable = sut.readerConnection
            .compactMap { $0 }
            .sink { result in
                if case .failed = result {
                    didEmitFailure.fulfill()
                }
            }

        // When
        await sut.start(discoveryMethod: .bluetoothScan)
        onboardingPresenter.completeOnboarding()
        await fulfillment(of: [didAdoptReconnection], timeout: 1.0)
        connectionControllerFactory.connectionController?.complete(with: .success(.connected(MockCardReader.bbposChipper2XBT())))

        // Then
        await fulfillment(of: [didEmitFailure], timeout: 1.0)
        cancellable.cancel()
    }
}

private extension CardPresentPaymentPreflightControllerTests {
    func makeTapToPaySupportDeterminer() -> MockCardReaderSupportDeterminer {
        let supportDeterminer = MockCardReaderSupportDeterminer()
        supportDeterminer.shouldReturnLocationIsAuthorized = true
        supportDeterminer.shouldReturnSiteSupportsTapToPayReader = true
        supportDeterminer.shouldReturnDeviceSupportsTapToPayReader = true
        supportDeterminer.shouldReturnHasPreviousTapToPayUsage = true
        return supportDeterminer
    }

    func makeSUT(bluetoothAlertsMode: MockCardReaderSettingsAlertsMode = .connectFoundReader,
                 tapToPayReconnectionController: TapToPayReconnectionController<
                    TapToPayReaderConnectionAlertsProvider,
                    MockCardPresentPaymentAlertsPresenter
                 >? = nil) -> CardPresentPaymentPreflightController<
        TapToPayReaderConnectionAlertsProvider,
        MockCardReaderSettingsAlerts,
        MockCardPresentPaymentAlertsPresenter
    > {
        let analyticsTracker = CardReaderConnectionAnalyticsTracker(
            configuration: Mocks.configuration,
            siteID: sampleSiteID,
            connectionType: .userInitiated,
            stores: stores,
            analytics: analytics
        )

        let bluetoothConnectionController = CardReaderConnectionController(
            forSiteID: sampleSiteID,
            storageManager: storageManager,
            stores: stores,
            knownReaderProvider: MockKnownReaderProvider(knownReader: nil),
            alertsPresenter: alertsPresenter,
            alertsProvider: MockCardReaderSettingsAlerts(mode: bluetoothAlertsMode),
            configuration: Mocks.configuration,
            analyticsTracker: analyticsTracker,
            locationService: locationService
        )

        let tapToPayConnectionController = TapToPayCardReaderConnectionController(
            forSiteID: sampleSiteID,
            storageManager: storageManager,
            stores: stores,
            alertsPresenter: alertsPresenter,
            alertsProvider: TapToPayReaderConnectionAlertsProvider(),
            configuration: Mocks.configuration,
            analyticsTracker: analyticsTracker,
            locationService: locationService
        )

        return CardPresentPaymentPreflightController(
            siteID: sampleSiteID,
            configuration: Mocks.configuration,
            rootViewController: NullViewControllerPresenting(),
            alertsPresenter: alertsPresenter,
            onboardingPresenter: onboardingPresenter,
            tapToPayAlertProvider: TapToPayReaderConnectionAlertsProvider(),
            externalReaderConnectionController: bluetoothConnectionController,
            tapToPayConnectionController: tapToPayConnectionController,
            tapToPayReconnectionController: tapToPayReconnectionController ?? TapToPayReconnectionController(
                stores: stores,
                connectionControllerFactory: TapToPayCardReaderConnectionControllerFactory(
                    alertProvider: TapToPayReaderConnectionAlertsProvider()
                ),
                onboardingCache: CardPresentPaymentOnboardingStateCache()
            ),
            analyticsTracker: analyticsTracker,
            stores: stores,
            analytics: analytics
        )
    }
}

private final class DelayedCardPresentPaymentsOnboardingPresenter: CardPresentPaymentsOnboardingPresenting {
    private(set) var spyShowOnboardingWasCalled = false
    private var completion: (() -> Void)?

    func showOnboardingIfRequired(from viewController: ViewControllerPresenting,
                                  readyToCollectPayment completion: @escaping () -> Void) {
        spyShowOnboardingWasCalled = true
        self.completion = completion
    }

    func showOnboardingIfRequired(from: UIViewController) async {
        spyShowOnboardingWasCalled = true
    }

    func refresh() {
    }

    func completeOnboarding() {
        completion?()
        completion = nil
    }
}

/// Presents a scanning alert while connecting, like the real Tap to Pay controller, so a test can tell when
/// the preflight controller adopts the reconnection and starts showing its alerts.
@MainActor
private final class AlertingTapToPayConnectionControllerFactory: TapToPayCardReaderConnectionControllerBuilding {
    typealias AlertProvider = TapToPayReaderConnectionAlertsProvider
    typealias AlertPresenter = SilenceablePassthroughCardPresentPaymentAlertsPresenter<MockCardPresentPaymentAlertsPresenter>

    var onSearchAndConnectCalled: (() -> Void)?
    private(set) var connectionController: AlertingTapToPayConnectionController?

    func createConnectionController(forSiteID siteID: Int64,
                                    alertPresenter: AlertPresenter,
                                    configuration: CardPresentPaymentsConfiguration,
                                    analyticsTracker: CardReaderConnectionAnalyticsTracker,
                                    allowTermsOfServiceAcceptance: Bool) -> TapToPayCardReaderConnectionControlling {
        let connectionController = AlertingTapToPayConnectionController(alertPresenter: alertPresenter,
                                                                        onSearchAndConnectCalled: onSearchAndConnectCalled)
        self.connectionController = connectionController
        return connectionController
    }
}

@MainActor
private final class AlertingTapToPayConnectionController: @MainActor TapToPayCardReaderConnectionControlling {
    private let alertPresenter: AlertingTapToPayConnectionControllerFactory.AlertPresenter
    private let onSearchAndConnectCalled: (() -> Void)?
    private var completion: ((Result<CardReaderConnectionResult, Error>) -> Void)?

    init(alertPresenter: AlertingTapToPayConnectionControllerFactory.AlertPresenter, onSearchAndConnectCalled: (() -> Void)?) {
        self.alertPresenter = alertPresenter
        self.onSearchAndConnectCalled = onSearchAndConnectCalled
    }

    func searchAndConnect(onCompletion: @escaping (Result<CardReaderConnectionResult, Error>) -> Void) {
        completion = onCompletion
        alertPresenter.present(viewModel: TapToPayReaderConnectionAlertsProvider().scanningForReader(cancel: {}))
        onSearchAndConnectCalled?()
    }

    func complete(with result: Result<CardReaderConnectionResult, Error>) {
        completion?(result)
    }
}

private extension CardPresentPaymentPreflightControllerTests {
    enum Mocks {
        static let configuration = CardPresentPaymentsConfiguration(country: .US)
    }
}
