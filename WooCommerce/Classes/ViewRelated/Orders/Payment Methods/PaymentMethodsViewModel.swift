import Foundation
import Yosemite
import Combine
import UIKit
import WooFoundation
import Experiments

import protocol Storage.StorageManagerType
import struct PointOfSale.CardPaymentOrder

/// ViewModel for the `PaymentsMethodsView`
///
final class PaymentMethodsViewModel: ObservableObject {

    /// Navigation bar title.
    ///
    let title: String

    /// Defines if the view should show a card payment method.
    ///
    @Published private(set) var showPayWithCardRow = false

    @Published private(set) var showTapToPayRow = false
    @Published private(set) var cardPaymentUnavailableMessage: String?

    /// Defines if the card payment rows should be shown as loading while the order is checked for subscriptions.
    ///
    @Published private(set) var isCheckingCardPaymentEligibility = false

    /// Allows the onboarding flow to be presented before a card present payment when required
    ///
    private let cardPresentPaymentsOnboardingPresenter: CardPresentPaymentsOnboardingPresenting

    /// Defines if the view should show a loading indicator.
    /// Currently set while updating the order status
    ///
    @Published private(set) var showLoadingIndicator = false

    /// Shown when the order can't be made payable through its payment link.
    ///
    @Published var onlinePaymentErrorNotice: Notice?

    private var paymentOrderRefresh: Task<Order?, Never>?

    var onPaymentOrderRefreshStarted: ((Task<Order?, Never>) -> Void)?

    /// Stores the payment link for the order.
    ///
    let paymentLink: URL?

    /// Callback invoked when a note is added to the order (ie: Scan to Pay note).
    /// Used to immediately update the UI without requiring a remote fetch.
    ///
    var onNoteAdded: ((OrderNote) -> Void)?

    /// Defines if the view should be disabled to prevent any further action.
    /// Useful to prevent any double tap while a network operation is being performed.
    ///
    var disableViewActions: Bool {
        showLoadingIndicator
    }

    /// Defines if the view should show a payment link payment method.
    ///
    var showPaymentLinkRow: Bool {
        paymentLink != nil
    }

    var showScanToPayRow: Bool {
        paymentLink != nil
    }

    /// Store's ID.
    ///
    private let siteID: Int64

    /// Order's ID to update
    ///
    let orderID: Int64

    /// Formatted total to charge.
    ///
    let formattedTotal: String

    let total: String

    let channel: PaymentChannel

    private let orderReceivedAt: ContinuousClock.Instant?
    private var selectedPaymentMethodsCount = 0

    /// Transmits notice presentation intents.
    ///
    private let presentNoticeSubject: PassthroughSubject<PaymentMethodsNotice, Never>

    var notice: AnyPublisher<PaymentMethodsNotice, Never> {
        presentNoticeSubject.eraseToAnyPublisher()
    }

    /// Store manager to update order.
    ///
    private let stores: StoresManager

    /// Storage manager to fetch the order.
    ///
    private let storage: StorageManagerType

    /// Tracks analytics events.
    ///
    private let analytics: Analytics

    /// Defines the flow to be reported in Analytics
    ///
    private let flow: WooAnalyticsEvent.PaymentsFlow.Flow

    private let orderDurationRecorder: OrderDurationRecorderProtocol

    private let featureFlagService: FeatureFlagService

    private let currencySettings: CurrencySettings

    private var cardPaymentGateway: CardPresentPaymentsPlugin?

    var learnMoreViewModel: LearnMoreViewModel {
        LearnMoreViewModel.inPersonPayments(source: .paymentMethods, paymentGateway: cardPaymentGateway)
    }

    /// Stored orders.
    /// We need to fetch this from our storage layer because we are only provide IDs as dependencies
    /// To keep previews/UIs decoupled from our business logic.
    ///
    private lazy var ordersResultController: ResultsController<StorageOrder> = {
        let predicate = NSPredicate(format: "siteID = %ld AND orderID = %ld", siteID, orderID)
        let controller = ResultsController<StorageOrder>(storageManager: storage, matching: predicate, sortedBy: [])
        try? controller.performFetch()
        return controller
    }()

    /// Retains the use-case so it can perform all of its async tasks.
    ///
    private var collectPaymentsUseCase: CollectOrderPaymentProtocol?

    private var cardPresentPaymentsConfiguration: CardPresentPaymentsConfiguration
    let countryRecovery: CardPresentPaymentCountryRecovery
    private var countrySubscriptions = Set<AnyCancellable>()

    struct Dependencies {
        let presentNoticeSubject: PassthroughSubject<PaymentMethodsNotice, Never>
        let cardPresentPaymentsOnboardingPresenter: CardPresentPaymentsOnboardingPresenting
        let stores: StoresManager
        let storage: StorageManagerType
        let analytics: Analytics
        let cardPresentPaymentsConfiguration: CardPresentPaymentsConfiguration
        let orderDurationRecorder: OrderDurationRecorderProtocol
        let featureFlagService: FeatureFlagService
        let currencySettings: CurrencySettings
        let siteSettings: SelectedSiteSettingsProtocol

        init(presentNoticeSubject: PassthroughSubject<PaymentMethodsNotice, Never> = PassthroughSubject(),
             cardPresentPaymentsOnboardingPresenter: CardPresentPaymentsOnboardingPresenting = CardPresentPaymentsOnboardingPresenter(),
             stores: StoresManager = ServiceLocator.stores,
             storage: StorageManagerType = ServiceLocator.storageManager,
             analytics: Analytics = ServiceLocator.analytics,
             cardPresentPaymentsConfiguration: CardPresentPaymentsConfiguration? = nil,
             orderDurationRecorder: OrderDurationRecorderProtocol = OrderDurationRecorder.shared,
             featureFlagService: FeatureFlagService = ServiceLocator.featureFlagService,
             currencySettings: CurrencySettings = ServiceLocator.currencySettings,
             siteSettings: SelectedSiteSettingsProtocol = ServiceLocator.selectedSiteSettings) {
            self.presentNoticeSubject = presentNoticeSubject
            self.cardPresentPaymentsOnboardingPresenter = cardPresentPaymentsOnboardingPresenter
            self.stores = stores
            self.storage = storage
            self.analytics = analytics
            let configuration = cardPresentPaymentsConfiguration ?? CardPresentConfigurationLoader().configuration
            self.cardPresentPaymentsConfiguration = configuration
            self.orderDurationRecorder = orderDurationRecorder
            self.featureFlagService = featureFlagService
            self.currencySettings = currencySettings
            self.siteSettings = siteSettings
        }
    }

    init(siteID: Int64 = 0,
         orderID: Int64 = 0,
         paymentLink: URL? = nil,
         total: String,
         formattedTotal: String,
         flow: WooAnalyticsEvent.PaymentsFlow.Flow,
         channel: PaymentChannel,
         orderReceivedAt: ContinuousClock.Instant? = nil,
         dependencies: Dependencies = Dependencies()) {
        self.siteID = siteID
        self.orderID = orderID
        self.paymentLink = paymentLink
        self.total = total
        self.formattedTotal = formattedTotal
        self.flow = flow
        self.channel = channel
        self.orderReceivedAt = orderReceivedAt
        self.orderDurationRecorder = dependencies.orderDurationRecorder
        presentNoticeSubject = dependencies.presentNoticeSubject
        cardPresentPaymentsOnboardingPresenter = dependencies.cardPresentPaymentsOnboardingPresenter
        stores = dependencies.stores
        storage = dependencies.storage
        analytics = dependencies.analytics
        countryRecovery = CardPresentPaymentCountryRecovery(siteID: siteID,
                                                            configuration: dependencies.cardPresentPaymentsConfiguration,
                                                            stores: dependencies.stores,
                                                            settings: dependencies.siteSettings)
        cardPresentPaymentsConfiguration = countryRecovery.configuration
        featureFlagService = dependencies.featureFlagService
        currencySettings = dependencies.currencySettings
        title = String(format: Localization.title, formattedTotal)
        cardPaymentGateway = nil

        countryRecovery.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }.store(in: &countrySubscriptions)
        countryRecovery.$configuration.dropFirst().sink { [weak self] configuration in
            self?.cardPresentPaymentsConfiguration = configuration
            self?.updateCardPaymentVisibility()
        }.store(in: &countrySubscriptions)
        bindStoreCPPState()
        updateCardPaymentVisibility()
        logOrderAndStoreCurrencyMismatch()
    }

    @MainActor
    func markOrderAsPaidByCash(with info: OrderPaidByCashInfo?) async {
        showLoadingIndicator = true
        do {
            try await markOrderCompletedWithCashOnDelivery()
            updateOrderAsynchronously()
            if let info, info.addNoteWithChangeData {
                await addPaidByCashNoteToOrder(with: info)
            }
            finishOrderPaidByCashFlow()
        } catch {
            presentNoticeSubject.send(.error(Localization.markAsPaidError))
            trackFlowFailed()
        }
    }

    /// Starts the collect payment flow in the provided `rootViewController`
    /// - parameter useCase: Assign a custom useCase object for testing purposes. If not provided `CollectOrderPaymentUseCase` will be used.
    ///
    @MainActor
    func collectPayment(using discoveryMethod: CardReaderDiscoveryMethod,
                        on rootViewController: UIViewController?,
                        useCase: CollectOrderPaymentProtocol? = nil,
                        onSuccess: @escaping () -> Void,
                        onFailure: @escaping () -> Void) {
        trackCollectIntention(method: .card, cardReaderType: discoveryMethod.analyticsCardReaderType)
        orderDurationRecorder.recordCardPaymentStarted()

        guard let rootViewController else {
            DDLogError("⛔️ Root ViewController is nil, can't present payment alerts.")
            return presentNoticeSubject.send(.error(Localization.genericCollectError))
        }

        guard let order = ordersResultController.fetchedObjects.first else {
            DDLogError("⛔️ Order not found, can't collect payment.")
            return presentNoticeSubject.send(.error(Localization.genericCollectError))
        }
        resetFailedOrderToPending(order)

        let alertsPresenter = CardPresentPaymentAlertsPresenter(rootViewController: rootViewController)
        let merchantEducationPresenter = TapToPayCardReaderMerchantEducationPresenter(rootViewController: rootViewController)
        let analyticsTracker = CardReaderConnectionAnalyticsTracker(
            configuration: cardPresentPaymentsConfiguration,
            siteID: siteID,
            connectionType: .userInitiated,
            stores: stores,
            analytics: analytics)
        let externalReaderConnectionController = CardReaderConnectionController(
            forSiteID: siteID,
            knownReaderProvider: CardReaderSettingsKnownReaderStorage(),
            alertsPresenter: alertsPresenter,
            alertsProvider: BluetoothReaderConnectionAlertsProvider(),
            configuration: cardPresentPaymentsConfiguration,
            analyticsTracker: analyticsTracker)
        let tapToPayAlertsProvider = TapToPayReaderConnectionAlertsProvider()
        let tapToPayConnectionController = TapToPayCardReaderConnectionController(
            forSiteID: siteID,
            alertsPresenter: alertsPresenter,
            alertsProvider: tapToPayAlertsProvider,
            merchantEducationPresenter: merchantEducationPresenter,
            configuration: cardPresentPaymentsConfiguration,
            analyticsTracker: analyticsTracker)

        collectPaymentsUseCase = useCase ?? CollectOrderPaymentUseCase<TapToPayCardReaderPaymentAlertsProvider,
                                                                        BluetoothCardReaderPaymentAlertsProvider,
                                                                        CardPresentPaymentAlertsPresenter>(
            siteID: self.siteID,
            order: cardPaymentOrder(for: order),
            formattedAmount: self.formattedTotal,
            rootViewController: rootViewController,
            configuration: cardPresentPaymentsConfiguration,
            alertsPresenter: alertsPresenter,
            tapToPayAlertsProvider: TapToPayCardReaderPaymentAlertsProvider(),
            bluetoothAlertsProvider: BluetoothCardReaderPaymentAlertsProvider(transactionType: .collectPayment),
            preflightController: CardPresentPaymentPreflightController(siteID: siteID,
                                                                       configuration: cardPresentPaymentsConfiguration,
                                                                       rootViewController: rootViewController,
                                                                       alertsPresenter: alertsPresenter,
                                                                       onboardingPresenter: self.cardPresentPaymentsOnboardingPresenter,
                                                                       tapToPayAlertProvider: tapToPayAlertsProvider,
                                                                       externalReaderConnectionController: externalReaderConnectionController,
                                                                       tapToPayConnectionController: tapToPayConnectionController,
                                                                       tapToPayReconnectionController: ServiceLocator.tapToPayReconnectionController,
                                                                       analyticsTracker: analyticsTracker))

        collectPaymentsUseCase?.collectPayment(
            using: discoveryMethod,
            channel: channel,
            onFailure: { [weak self] error in
                guard let self else { return }

                trackFlowFailed()
                if shouldReturnToOrderDetails(for: discoveryMethod, error: error) {
                    onFailure()
                    return
                }
            },
            onCancel: {
                // No tracking required because the flow remains on screen to choose other payment methods.
            },
            onPaymentCompletion: { [weak self] _ in
                self?.startPaymentOrderRefresh()
            },
            onCompleted: { [weak self] in
                self?.startPaymentOrderRefresh()

                // Inform success to consumer
                onSuccess()

                // Sent notice request
                self?.presentNoticeSubject.send(.completed)

                // Make sure we free all the resources
                self?.collectPaymentsUseCase = nil

                // Tracks completion
                self?.trackFlowCompleted(method: .card, cardReaderType: discoveryMethod.analyticsCardReaderType)
            })
    }

    @MainActor
    func cardPaymentOrder(for order: Order) -> CardPaymentOrder {
        let receivedAt = order.total == total ? orderReceivedAt : nil
        return CardPaymentOrder(order: order, receivedAt: receivedAt, isFirstAttempt: { [weak self] in
            self?.selectedPaymentMethodsCount == 1
        })
    }

    /// Tracks the collect by cash intention.
    ///
    func trackCollectByCash() {
        trackCollectIntention(method: .cash, cardReaderType: .none)
    }

    func trackCollectByPaymentLink() {
        trackCollectIntention(method: .paymentLink, cardReaderType: .none)
    }

    func trackCollectByScanToPay() {
        trackCollectIntention(method: .scanToPay, cardReaderType: .none)
    }

    /// Perform the necessary tasks after a link is shared.
    /// - Returns: Whether the customer can pay with the link.
    ///
    @MainActor
    func performLinkSharedTasks() async -> Bool {
        guard await makeOrderPayableOnline() else {
            return false
        }
        presentNoticeSubject.send(.created)
        trackFlowCompleted(method: .paymentLink, cardReaderType: .none)
        return true
    }

    /// - Returns: Whether the customer can pay after scanning the QR code.
    ///
    @MainActor
    func prepareOrderForScanToPay() async -> Bool {
        await makeOrderPayableOnline()
    }

    @MainActor
    func performScanToPayFinishedTasks() async {
        await addScanToPayNoteToOrder()
        presentNoticeSubject.send(.created)
        trackFlowCompleted(method: .scanToPay, cardReaderType: .none)
    }

    /// Track the flow cancel scenario.
    ///
    func userDidCancelFlow() {
        trackFlowCanceled()
    }

    /// Logs an error when `PaymentMethodsView.rootViewController` is missing.
    func logNoRootViewControllerError() {
        let logProperties: [String: Any] = ["flow": flow.rawValue]
        ServiceLocator.crashLogging.logMessage(
            "Missing `rootViewController` in `PaymentMethodsView` can result in a broken IPP experience",
            properties: logProperties,
            level: .error
        )
        assertionFailure("Missing `rootViewController` in `PaymentMethodsView` can result in a broken IPP experience in flow: \(flow.rawValue)")
    }

    /// Defines if the swipe-to-dismiss gesture on the payment flow should be enabled
    ///
    var shouldEnableSwipeToDismiss: Bool {
        true
    }
}

// MARK: - Order Status

private extension PaymentMethodsViewModel {
    /// The store's payment page rejects orders in statuses such as processing, so the order has to be pending before the customer opens it.
    ///
    @MainActor
    func makeOrderPayableOnline() async -> Bool {
        guard let order = ordersResultController.fetchedObjects.first, order.status != .pending else {
            return true
        }

        showLoadingIndicator = true
        defer { showLoadingIndicator = false }

        let error: Error? = await withCheckedContinuation { continuation in
            stores.dispatch(OrderAction.updateOrderStatus(siteID: siteID, orderID: orderID, status: .pending) { error in
                continuation.resume(returning: error)
            })
        }

        if let error {
            DDLogError("⛔️ Error setting order \(orderID) to pending for an online payment: \(error)")
            onlinePaymentErrorNotice = Notice(title: Localization.onlinePaymentError, feedbackType: .error)
            trackFlowFailed()
            return false
        }
        return true
    }

    /// The store emails the customer about a declined payment only when the order changes to failed, so an already failed order is reset first.
    /// Other statuses are kept, because the merchant can still cancel the card payment.
    ///
    func resetFailedOrderToPending(_ order: Order) {
        guard order.status == .failed else {
            return
        }

        stores.dispatch(OrderAction.updateOrderStatus(siteID: siteID, orderID: orderID, status: .pending) { error in
            if let error {
                DDLogError("⛔️ Error resetting failed order to pending before a card payment: \(error)")
            }
        })
    }
}

// MARK: - Cash Payment

private extension PaymentMethodsViewModel {
    /// Mark an order as Completed with Cash on Delivery payment method
    ///
    @MainActor
    func markOrderCompletedWithCashOnDelivery() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            guard let order = ordersResultController.fetchedObjects.first else {
                DDLogError("⛔️ Order \(orderID) not found, can't mark order as paid.")
                continuation.resume(throwing: PaymentMethodsError.orderNotFound)
                return
            }

            let cashOnDeliveryID = PaymentGateway.Constants.cashOnDeliveryGatewayID
            let cashOnDeliveryPaymentGateway = storage.viewStorage.loadPaymentGateway(siteID: siteID, gatewayID: cashOnDeliveryID)
            let cashOnDeliveryTitle = cashOnDeliveryPaymentGateway?.title ?? Localization.cashOnDeliveryPaymentMethodTitle

            let modifiedOrder = order.copy(status: .completed,
                                           paymentMethodID: cashOnDeliveryID,
                                           paymentMethodTitle: cashOnDeliveryTitle)
            let fieldsToUpdate: [OrderUpdateField] = [.status, .paymentMethodID, .paymentMethodTitle]
            stores.dispatch(OrderAction.updateOrder(siteID: siteID,
                                                    order: modifiedOrder,
                                                    giftCard: nil,
                                                    fields: fieldsToUpdate,
                                                    onCompletion: { result in
                switch result {
                case .success:
                    continuation.resume(returning: ())
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }))
        }
    }

    @MainActor
    func addPaidByCashNoteToOrder(with info: OrderPaidByCashInfo) async {
        await withCheckedContinuation { continuation in
            let noteText = String.localizedStringWithFormat(Localization.orderPaidByCashNoteText, info.customerPaidAmount, info.changeGivenAmount)
            stores.dispatch(OrderNoteAction.addOrderNote(siteID: siteID,
                                                      orderID: orderID,
                                                      isCustomerNote: false,
                                                      note: noteText) { _, _ in
                continuation.resume(returning: ())
            })
        }
    }

    func finishOrderPaidByCashFlow() {
        showLoadingIndicator = false
        presentNoticeSubject.send(.completed)
        trackFlowCompleted(method: .cash, cardReaderType: .none)
    }
}

// MARK: - Scan to Pay

private extension PaymentMethodsViewModel {
    @MainActor
    func addScanToPayNoteToOrder() async {
        await withCheckedContinuation { continuation in
            stores.dispatch(OrderNoteAction.addOrderNote(
                siteID: siteID,
                orderID: orderID,
                isCustomerNote: false,
                note: Localization.scanToPayNoteText) { [weak self] orderNote, _ in
                    if let orderNote {
                        self?.onNoteAdded?(orderNote)
                    }
                    continuation.resume(returning: ())
                })
        }
    }
}

private extension PaymentMethodsViewModel {
    /// Observes the store CPP state and update publish variables accordingly.
    ///
    func bindStoreCPPState() {
        ordersResultController.onDidChangeContent = { [weak self] in
            self?.updateCardPaymentVisibility()
        }
        try? ordersResultController.performFetch()
    }

    func updateCardPaymentVisibility() {
        cardPaymentUnavailableMessage = nil
        guard cardPresentPaymentsConfiguration.isSupportedCountry else {
            showPayWithCardRow = false
            showTapToPayRow = false

            return
        }

        tapToPayReaderSupported { [weak self] tapToPaySupportedByDevice in
            let tapToPaySupportedByStore = self?.cardPresentPaymentsConfiguration.supportedReaders.contains(.tapToPay) ?? false
            let updateCardPaymentRows: (Bool) -> Void = { [weak self] isEligible in
                self?.showPayWithCardRow = isEligible
                self?.showTapToPayRow = isEligible && tapToPaySupportedByDevice && tapToPaySupportedByStore
            }
            self?.orderIsEligibleForCardPresentPayment { [weak self] orderIsEligible in
                updateCardPaymentRows(orderIsEligible)
                guard orderIsEligible else {
                    return
                }
                self?.orderIsFreeOfSubscriptions(onCompletion: updateCardPaymentRows)
            }
        }
    }

    private func tapToPayReaderSupported(onCompletion: @escaping ((Bool) -> Void)) {
        let action = CardPresentPaymentAction.checkDeviceSupport(
            siteID: siteID,
            cardReaderType: .tapToPay,
            discoveryMethod: .tapToPay,
            minimumOperatingSystemVersionOverride: cardPresentPaymentsConfiguration.minimumOperatingSystemVersionForTapToPay,
            onCompletion: onCompletion)
        stores.dispatch(action)
    }

    private func orderIsEligibleForCardPresentPayment(onCompletion: @escaping (Bool) -> Void) {
        let action = OrderCardPresentPaymentEligibilityAction
            .checkEligibility(orderID: orderID,
                              siteID: siteID,
                              cardPresentPaymentsConfiguration: cardPresentPaymentsConfiguration) { [weak self] result in
                switch result {
                case .success(let eligibility):
                    if case let .unsupportedCurrency(currency) = eligibility {
                        self?.cardPaymentUnavailableMessage = String(format: Localization.unsupportedOrderCurrency, currency)
                    }
                    onCompletion(eligibility == .eligible)
                case .failure:
                    onCompletion(false)
                }
            }

        stores.dispatch(action)
    }

    /// Checks that the order wasn't sold as a subscription. Shows the card payment rows as loading meanwhile, and hides them
    /// with an explanation when the check fails.
    ///
    private func orderIsFreeOfSubscriptions(onCompletion: @escaping (Bool) -> Void) {
        isCheckingCardPaymentEligibility = true
        let action = OrderCardPresentPaymentEligibilityAction
            .checkOrderContainsSubscription(orderID: orderID, siteID: siteID) { [weak self] result in
                self?.isCheckingCardPaymentEligibility = false
                switch result {
                case .success(let containsSubscription):
                    onCompletion(!containsSubscription)
                case .failure:
                    self?.cardPaymentUnavailableMessage = Localization.subscriptionCheckFailed
                    onCompletion(false)
                }
            }

        stores.dispatch(action)
    }

    func updateOrderAsynchronously() {
        let action = OrderAction.refreshOrderIfModified(siteID: siteID, orderID: orderID) { _, _  in }
        stores.dispatch(action)
    }

    @MainActor
    func startPaymentOrderRefresh() {
        guard paymentOrderRefresh == nil else { return }
        let (refreshedOrder, finishRefresh) = AsyncStream<Order>.makeStream()
        let action = OrderAction.retrieveOrderRemotely(siteID: siteID, orderID: orderID) { result in
            switch result {
            case .success(let order):
                finishRefresh.yield(order)
            case .failure(let error):
                DDLogError("⛔️ Error refreshing order after payment: \(error)")
            }
            finishRefresh.finish()
        }
        stores.dispatch(action)
        let refresh = Task<Order?, Never> {
            for await order in refreshedOrder {
                return order
            }
            return nil
        }
        paymentOrderRefresh = refresh
        onPaymentOrderRefreshStarted?(refresh)
    }

    /// Tracks the `paymentsFlowCompleted` event.
    ///
    func trackFlowCompleted(method: WooAnalyticsEvent.PaymentsFlow.PaymentMethod,
                            cardReaderType: WooAnalyticsEvent.PaymentsFlow.CardReaderType?) {
        let currencyFormatter = CurrencyFormatter(currencySettings: currencySettings)
        let amountNormalized = currencyFormatter.convertToDecimal(total) ?? 0

        let amountInSmallestUnit = amountNormalized
            .multiplying(by: NSDecimalNumber(value: currencySettings.currencyCode.smallestCurrencyUnitMultiplier))
            .intValue

        analytics.track(event: WooAnalyticsEvent.PaymentsFlow.paymentsFlowCompleted(flow: flow,
                                                                                    amount: formattedTotal,
                                                                                    amountNormalized: amountInSmallestUnit,
                                                                                    country: cardPresentPaymentsConfiguration.countryCode,
                                                                                    currency: currencySettings.currencyCode.rawValue,
                                                                                    method: method,
                                                                                    orderID: orderID,
                                                                                    cardReaderType: cardReaderType))
    }

    /// Tracks the `paymentsFlowFailed` event.
    ///
    func trackFlowFailed() {
        analytics.track(event: WooAnalyticsEvent.PaymentsFlow.paymentsFlowFailed(flow: flow,
                                                                                 source: .paymentMethod,
                                                                                 country: cardPresentPaymentsConfiguration.countryCode,
                                                                                 currency: currencySettings.currencyCode.rawValue))
    }

    /// Tracks the `paymentsFlowCanceled` event.
    ///
    func trackFlowCanceled() {
        analytics.track(event: WooAnalyticsEvent.PaymentsFlow.paymentsFlowCanceled(flow: flow,
                                                                                   country: cardPresentPaymentsConfiguration.countryCode,
                                                                                   currency: currencySettings.currencyCode.rawValue))
    }

    /// Tracks `paymentsFlowCollect` event.
    ///
    func trackCollectIntention(method: WooAnalyticsEvent.PaymentsFlow.PaymentMethod,
                               cardReaderType: WooAnalyticsEvent.PaymentsFlow.CardReaderType?) {
        selectedPaymentMethodsCount += 1

        analytics.track(event: WooAnalyticsEvent.PaymentsFlow.paymentsFlowCollect(flow: flow,
                                                                                  method: method,
                                                                                  orderID: orderID,
                                                                                  cardReaderType: cardReaderType,
                                                                                  millisecondsSinceOrderAddNew:
                                                                                    try? orderDurationRecorder.millisecondsSinceOrderAddNew(),
                                                                                  country: cardPresentPaymentsConfiguration.countryCode,
                                                                                  currency: currencySettings.currencyCode.rawValue))
    }
}

private extension PaymentMethodsViewModel {
    /// If the store supports multi-currency
    /// and an account has a different default currency set in store's settings
    /// then some payment methods may be unavailable
    ///
    /// Logging this case for easier debugging
    /// #13580
    private func logOrderAndStoreCurrencyMismatch() {
        guard let order = ordersResultController.fetchedObjects.first else {
            return
        }

        if order.currency != currencySettings.currencyCode.rawValue {
            // swiftlint:disable:next line_length
            DDLogWarn("⚠️ Order currency \(order.currency) differs from store's currency \(currencySettings.currencyCode.rawValue) which can lead to payment methods being unavailable")
        }
    }
}

private extension PaymentMethodsViewModel {
    /// Determines if the flow should return to the order details screen after a failed payment attempt.
    /// For some specific errors that require the user to select a different payment method, we should not return to the order details screen.
    ///
    func shouldReturnToOrderDetails(for discoveryMethod: CardReaderDiscoveryMethod, error: Error) -> Bool {
        switch (discoveryMethod, error) {
        case (.tapToPay, let error as CardPaymentErrorProtocol) where error.requiresFallbackPaymentMethod:
            return false
        default:
            return true
        }
    }
}

private extension PaymentMethodsViewModel {
    enum Localization {
        static let unsupportedOrderCurrency = NSLocalizedString(
            "paymentMethods.cardPaymentsUnavailableForOrderCurrency",
            value: "Card payments aren’t available for this order’s currency (%1$@).",
            comment: "Explains why card payment methods are hidden. The placeholder is the order currency code, such as USD.")
        static let subscriptionCheckFailed = NSLocalizedString(
            "paymentMethods.cardPaymentsSubscriptionCheckFailed",
            value: "Couldn’t check whether this order can be paid by card. Please try again.",
            comment: "Explains why card payment methods are hidden when checking whether the order contains a subscription failed.")

        static let markAsPaidError = NSLocalizedString("There was an error while marking the order as paid.",
                                                       comment: "Text when there is an error while marking the order as paid for during payment.")

        static let onlinePaymentError = NSLocalizedString(
            "paymentMethods.onlinePaymentError",
            value: "The customer can’t pay online yet because the order status couldn’t be updated. Please try again.",
            comment: "Error shown when the order could not be set to pending payment, which the payment link and Scan to Pay need.")

        static let genericCollectError = NSLocalizedString("There was an error while trying to collect the payment.",
                                                       comment: "Text when there is an unknown error while trying to collect payments")

        static let title = NSLocalizedString("Take Payment (%1$@)",
                                             comment: "Navigation bar title for the Payment Methods screens. " +
                                             "%1$@ is a placeholder for the total amount to collect")

        static let orderPaidByCashNoteText = NSLocalizedString("paymentMethods.orderPaidByCashNoteText.note",
                                                               value: "The order was paid by cash. Customer paid %1$@. The change due was %2$@.",
                                                               comment: "Note from the cash tender view.")
        static let cashOnDeliveryPaymentMethodTitle = NSLocalizedString("paymentMethods.cashOnDelivery.title",
                                                                        value: "Pay in Person",
                                                                        comment: "A title for a payment method where customer pays by cash in person")
        static let scanToPayNoteText = NSLocalizedString(
            "paymentMethods.scanToPayNoteText.note",
            value: "Payment link shared via Scan to Pay. Please verify payment before fulfilling order.",
            comment: "Note added to order when Scan to Pay is used.")
    }
}

/// Representation of possible notices that can be displayed from the payment methods flow
///
enum PaymentMethodsNotice: Equatable {
    case created
    case completed
    case error(String)
}

enum PaymentMethodsError: Error {
    case orderNotFound
}

private extension CardReaderDiscoveryMethod {
    var analyticsCardReaderType: WooAnalyticsEvent.PaymentsFlow.CardReaderType {
        switch self {
        case .tapToPay:
            return .tapToPay
        case .bluetoothScan:
            return .external
        }
    }
}
