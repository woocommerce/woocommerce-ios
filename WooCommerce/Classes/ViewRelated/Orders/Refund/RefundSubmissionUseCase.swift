import Foundation
import Combine
import UIKit
import Yosemite
import WooFoundation
import protocol Storage.StorageManagerType

/// Protocol to abstract the `RefundSubmissionUseCase`.
/// TODO: 5983 - Use this to facilitate unit tests.
///
@MainActor
protocol RefundSubmissionProtocol {
    /// Starts the refund submission flow.
    ///
    /// - Parameter refund: the refund to submit.
    /// - Parameter showInProgressUI: called when the in-progress UI should be shown during refund submission.
    /// - Parameter onCompletion: called when the refund completes.
    func submitRefund(_ refund: Refund,
                      showInProgressUI: @escaping (() -> Void),
                      onCompletion: @escaping (Result<Void, Error>) -> Void)
}

/// Use case to submit a refund for an order.
/// If in-person refund is required for the payment method (e.g. Interac in Canada), orchestrates reader connection, refund, UI alerts,
/// submit refund to the site, and analytics.
/// Otherwise, it submits the refund to the site directly with analytics.
@MainActor
final class RefundSubmissionUseCase<AlertProvider: BluetoothReaderConnnectionAlertsProviding,
                                        AlertPresenter: CardPresentPaymentAlertsPresenting>: NSObject, RefundSubmissionProtocol
where AlertProvider.AlertDetails == AlertPresenter.AlertDetails {
    /// Refund details.
    private let details: Details

    /// Order of the refund.
    private var order: Order {
        details.order
    }

    /// Currency formatted needed for decimal calculations.
    private let currencyFormatter: CurrencyFormatter

    /// Formatted amount to collect.
    private let formattedAmount: String

    /// Stores manager.
    private let stores: StoresManager

    private let storageManager: StorageManagerType

    /// Async service for the server-calculated refund endpoints. Only required when
    /// `details.serverLineItems` is set.
    private let refundService: RefundServiceProtocol?

    private let outcomeVerifier: RefundOutcomeVerifier

    /// Analytics manager.
    private let analytics: Analytics

    /// View controller presenter used to present alerts.
    private var rootViewController: ViewControllerPresenting

    /// Stores the card reader listener subscription while trying to connect to one.
    private var readerSubscription: AnyCancellable?

    /// Stores the connected card reader for analytics.
    private var connectedReader: CardReader?

    /// Alert manager to inform merchants about reader & card actions.
    private let alerts: OrderDetailsPaymentAlertsProtocol

    /// In-person refund orchestrator.
    private lazy var cardPresentRefundOrchestrator = CardPresentRefundOrchestrator(stores: stores)
    private var refundLockAction: (@MainActor () -> Void)?
    private let preservesRefundResultOnCancel: Bool
    private var isPreparingCardPresentRefund = false
    private var didRequestReaderSearch = false
    private(set) var hasRequestedReaderCancellation = false
    private(set) var wasInterruptedByPOSLock = false

    /// Alert manager to inform merchants about card reader connection actions used in `CardReaderConnectionController`.
    private let cardReaderConnectionAlerts: AlertProvider

    private let alertPresenter: AlertPresenter

    /// Provides any known card reader to be used in `CardReaderConnectionController`.
    private let knownReaderProvider: CardReaderSettingsKnownReaderProvider

    /// Presents the card present onboarding flow, when required.
    /// It is shown before processing a refund which is processed via the card reader.
    private let cardPresentPaymentsOnboardingPresenter: CardPresentPaymentsOnboardingPresenting

    /// Controller to connect a card reader for in-person refund.
    private lazy var cardReaderConnectionController =
    CardReaderConnectionController(forSiteID: order.siteID,
                                   storageManager: storageManager,
                                   stores: stores,
                                   knownReaderProvider: knownReaderProvider,
                                   alertsPresenter: alertPresenter,
                                   alertsProvider: cardReaderConnectionAlerts,
                                   configuration: cardPresentConfiguration,
                                   analyticsTracker: .init(configuration: cardPresentConfiguration,
                                                           siteID: order.siteID,
                                                           connectionType: .userInitiated,
                                                           stores: stores,
                                                           analytics: analytics))

    /// IPP Configuration.
    private let cardPresentConfiguration: CardPresentPaymentsConfiguration

    struct Dependencies {
        let currencyFormatter: CurrencyFormatter
        let currencySettings: CurrencySettings
        let knownReaderProvider: CardReaderSettingsKnownReaderProvider
        let cardPresentPaymentsOnboardingPresenter: CardPresentPaymentsOnboardingPresenting
        let stores: StoresManager
        let storageManager: StorageManagerType
        let analytics: Analytics
        let refundService: RefundServiceProtocol?

        init(currencyFormatter: CurrencyFormatter = CurrencyFormatter(currencySettings: ServiceLocator.currencySettings),
             currencySettings: CurrencySettings = ServiceLocator.currencySettings,
             knownReaderProvider: CardReaderSettingsKnownReaderProvider = CardReaderSettingsKnownReaderStorage(),
             cardPresentPaymentsOnboardingPresenter: CardPresentPaymentsOnboardingPresenting = CardPresentPaymentsOnboardingPresenter(),
             stores: StoresManager = ServiceLocator.stores,
             storageManager: StorageManagerType = ServiceLocator.storageManager,
             analytics: Analytics = ServiceLocator.analytics,
             refundService: RefundServiceProtocol? = nil) {
            self.currencyFormatter = currencyFormatter
            self.currencySettings = currencySettings
            self.knownReaderProvider = knownReaderProvider
            self.cardPresentPaymentsOnboardingPresenter = cardPresentPaymentsOnboardingPresenter
            self.stores = stores
            self.storageManager = storageManager
            self.analytics = analytics
            self.refundService = refundService
        }
    }

    init(details: Details,
         rootViewController: ViewControllerPresenting,
         alerts: OrderDetailsPaymentAlertsProtocol,
         cardPresentConfiguration: CardPresentPaymentsConfiguration,
         cardReaderConnectionAlerts: AlertProvider,
         alertPresenter: AlertPresenter,
         preservesRefundResultOnCancel: Bool = false,
         outcomeVerifier: RefundOutcomeVerifier,
         dependencies: Dependencies = Dependencies()) {
        self.details = details
        self.formattedAmount = {
            let currencyCode = dependencies.currencySettings.currencyCode
            let unit = dependencies.currencySettings.symbol(from: currencyCode)
            return dependencies.currencyFormatter.formatAmount(details.amount, with: unit) ?? ""
        }()
        self.rootViewController = rootViewController
        self.alerts = alerts
        self.cardReaderConnectionAlerts = cardReaderConnectionAlerts
        self.alertPresenter = alertPresenter
        self.currencyFormatter = dependencies.currencyFormatter
        self.cardPresentConfiguration = cardPresentConfiguration
        self.knownReaderProvider = dependencies.knownReaderProvider
        self.cardPresentPaymentsOnboardingPresenter = dependencies.cardPresentPaymentsOnboardingPresenter
        self.stores = dependencies.stores
        self.storageManager = dependencies.storageManager
        self.analytics = dependencies.analytics
        self.refundService = dependencies.refundService
        self.preservesRefundResultOnCancel = preservesRefundResultOnCancel
        self.outcomeVerifier = outcomeVerifier
    }

    /// Starts the refund submission flow.
    ///
    /// If in-person refund is required:
    /// 1. Connect to a reader
    /// 2. Refund with a card reader
    ///   - If successful: submit the refund to the site
    ///   - If failure: allow the customer to retry
    ///
    /// Otherwise, if in-person refund is not required, the refund is submitted directly to the site.
    ///
    /// - Parameters:
    ///   - refund: the refund to submit.
    ///   - showInProgressUI: called when the in-progress UI should be shown during refund submission.
    ///   - onCompletion: called when the refund completes.
    func submitRefund(_ refund: Refund,
                      showInProgressUI: @escaping (() -> Void),
                      onCompletion: @escaping (Result<Void, Error>) -> Void) {
        if let charge = details.charge, charge.requiresCardReaderForRefund, !outcomeVerifier.isCardRefunded {
            isPreparingCardPresentRefund = true
            refundLockAction = { [weak self] in
                self?.cancelReaderPreparation()
                onCompletion(.failure(RefundSubmissionUseCaseSubmissionError.canceledByUser))
            }
            cardPresentPaymentsOnboardingPresenter.showOnboardingIfRequired(
                from: rootViewController) { [weak self] in
                guard let self, self.isPreparingCardPresentRefund else { return }
                guard let refundAmount = self.currencyFormatter.convertToDecimal(self.details.amount) else {
                    DDLogError("Error: attempted to refund an order without a valid amount.")
                    return onCompletion(.failure(RefundSubmissionUseCaseSubmissionError.invalidRefundAmount))
                }

                guard let paymentGatewayAccount = self.details.paymentGatewayAccount else {
                    return onCompletion(.failure(RefundSubmissionUseCaseSubmissionError.unknownPaymentGatewayAccount))
                }

                self.observeConnectedReadersForAnalytics()
                self.connectReader(charge: charge, paymentGatewayAccount: paymentGatewayAccount) { [weak self] result in
                    guard let self, self.isPreparingCardPresentRefund else { return }
                    switch result {
                    case .success:
                        self.attemptCardPresentRefund(refundAmount: refundAmount as Decimal,
                                                      charge: charge,
                                                      paymentGatewayAccount: paymentGatewayAccount) { [weak self] result in
                            guard let self else { return }
                            switch result {
                            case .success:
                                self.recordRefund(refund, onCompletion: onCompletion)
                            case .failure(let error):
                                CardPresentPaymentOnboardingStateCache.shared.invalidate()
                                onCompletion(.failure(error))
                            }
                        }
                    case .failure:
                        onCompletion(result)
                    }
                }
            }
        } else {
            showInProgressUI()
            recordRefund(refund, onCompletion: onCompletion)
        }
    }

    func interruptCardPresentRefundForPOSLock() {
        guard details.charge?.requiresCardReaderForRefund == true, !wasInterruptedByPOSLock else { return }
        wasInterruptedByPOSLock = true
        runRefundInterruption()
    }

    func cancelCardPresentRefundOnboarding() {
        guard isPreparingCardPresentRefund else { return }
        runRefundInterruption()
    }

    private func runRefundInterruption() {
        let action = refundLockAction
        refundLockAction = nil
        action?()
    }
}

// MARK: Refund Details
extension RefundSubmissionUseCase {
    /// Details about a refund for submission.
    struct Details {
        /// Order to refund.
        let order: Order

        /// Charge of original payment.
        let charge: WCPayCharge?

        /// Total amount to refund.
        let amount: String

        /// Payment Gateway Account for the site (i.e. that can be used to refund).
        let paymentGatewayAccount: PaymentGatewayAccount?

        /// When set, the refund is submitted via the server-computed `compute_totals` create
        /// instead of the classic `RefundAction.createRefund` path.
        let serverLineItems: [ComputedRefundLineItem]?

        let pinsCardReaderRefundAmount: Bool

        init(order: Order,
             charge: WCPayCharge?,
             amount: String,
             paymentGatewayAccount: PaymentGatewayAccount?,
             serverLineItems: [ComputedRefundLineItem]? = nil,
             pinsCardReaderRefundAmount: Bool = false) {
            self.order = order
            self.charge = charge
            self.amount = amount
            self.paymentGatewayAccount = paymentGatewayAccount
            self.serverLineItems = serverLineItems
            self.pinsCardReaderRefundAmount = pinsCardReaderRefundAmount
        }

        var calculationFlow: RefundFlow {
            serverLineItems != nil ? .serverComputed : .localComputed
        }
    }
}

// MARK: Private functions
private extension RefundSubmissionUseCase {
    func cancelReaderPreparation() {
        isPreparingCardPresentRefund = false
        readerSubscription = nil
        if didRequestReaderSearch {
            cardReaderConnectionController.stopSearchAndConnect()
        }
    }

    /// Attempts to connect to a reader.
    /// Finishes with success immediately if a reader is already connected.
    func connectReader(charge: WCPayCharge, paymentGatewayAccount: PaymentGatewayAccount, onCompletion: @escaping (Result<Void, Error>) -> ()) {
        // `checkCardReaderConnected` action will return a publisher that:
        // - Sends one value if there is no reader connected.
        // - Completes when a reader is connected.
        let readerConnected = CardPresentPaymentAction.publishCardReaderConnections { [weak self] connectPublisher in
            guard let self, self.isPreparingCardPresentRefund else { return }
            self.readerSubscription = connectPublisher
                .sink() { [weak self] readers in
                    guard let self, self.isPreparingCardPresentRefund else { return }

                    if readers.isNotEmpty {
                        // Dismisses the current connection alert before notifying the completion.
                        // If no presented controller is found(because the reader was already connected), just notify the completion.
                        if let connectionController = self.rootViewController.presentedViewController {
                            connectionController.dismiss(animated: true) {
                                onCompletion(.success(()))
                            }
                        } else {
                            onCompletion(.success(()))
                        }

                        // Nil the subscription since we are done with the connection.
                        self.readerSubscription = nil
                    } else {
                        // Attempts reader connection
                        self.didRequestReaderSearch = true
                        self.cardReaderConnectionController.searchAndConnect(isSearchAllowed: { [weak self] in
                            self?.isPreparingCardPresentRefund == true
                        }) { [weak self] result in
                            guard let self else { return }
                            switch result {
                            case let .success(connectionResult):
                                switch connectionResult {
                                case .canceled:
                                    self.readerSubscription = nil
                                    self.trackClientSideRefundCanceled(charge: charge, paymentGatewayAccount: paymentGatewayAccount)
                                    onCompletion(.failure(RefundSubmissionUseCaseSubmissionError.cardReaderDisconnected))
                                case .connected:
                                    // Connected case will be handled in `if readers.isNotEmpty`.
                                    break
                                }
                            case .failure(let error):
                                self.readerSubscription = nil
                                onCompletion(.failure(error))
                            }
                        }
                    }
                }
        }
        stores.dispatch(readerConnected)
    }

    /// Attempts to refund with a card reader when it is connected.
    ///
    /// - Parameters:
    ///   - refundAmount: the amount to refund.
    ///   - charge: the charge of the order for the refund to match the payment method.
    ///   - paymentGatewayAccount: the payment gateway account for the site to refund (e.g. WCPay or Stripe extension).
    ///   - onCompletion: called when the in-person refund completes.
    private func attemptCardPresentRefund(refundAmount: Decimal,
                                  charge: WCPayCharge,
                                  paymentGatewayAccount: PaymentGatewayAccount,
                                  onCompletion: @escaping (Result<Void, Error>) -> ()) {
        guard !wasInterruptedByPOSLock else { return }
        isPreparingCardPresentRefund = true
        let cancelCheck: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, self.isPreparingCardPresentRefund else { return }
            self.isPreparingCardPresentRefund = false
            self.refundLockAction = nil
            self.trackClientSideRefundCanceled(charge: charge, paymentGatewayAccount: paymentGatewayAccount)
            onCompletion(.failure(RefundSubmissionUseCaseSubmissionError.canceledByUser))
        }
        refundLockAction = cancelCheck
        alerts.preparingReader(onCancel: cancelCheck)
        Task {
            let check: Result<Set<Int64>, Error>
            do {
                check = .success(try await outcomeVerifier.checkBeforeCardRefund(of: order, charge: charge))
            } catch {
                check = .failure(error)
            }
            guard isPreparingCardPresentRefund else { return }
            isPreparingCardPresentRefund = false
            refundLockAction = nil
            switch check {
            case .success(let knownRefundIDs):
                collectCardPresentRefund(refundAmount: refundAmount,
                                         charge: charge,
                                         paymentGatewayAccount: paymentGatewayAccount) { [weak self] result in
                    if case .success = result {
                        self?.outcomeVerifier.cardWasRefunded(knownRefundIDs: knownRefundIDs)
                    }
                    onCompletion(result)
                }
            case .failure(let error):
                onCompletion(.failure(error))
            }
        }
    }

    private func collectCardPresentRefund(refundAmount: Decimal,
                                          charge: WCPayCharge,
                                          paymentGatewayAccount: PaymentGatewayAccount,
                                          onCompletion: @escaping (Result<Void, Error>) -> ()) {
        hasRequestedReaderCancellation = false
        var awaitsReaderResult = true
        let cancelCollection: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, awaitsReaderResult, !self.hasRequestedReaderCancellation else { return }
            self.hasRequestedReaderCancellation = true
            self.cardPresentRefundOrchestrator.cancelRefund(preserveResult: true) { [weak self] result in
                guard case .success = result, awaitsReaderResult else { return }
                awaitsReaderResult = false
                self?.trackClientSideRefundCanceled(charge: charge, paymentGatewayAccount: paymentGatewayAccount)
                onCompletion(.failure(RefundSubmissionUseCaseSubmissionError.canceledByUser))
            }
        }
        refundLockAction = cancelCollection
        // Shows reader ready alert.
        let onCancel: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, !self.wasInterruptedByPOSLock else { return }
            if self.preservesRefundResultOnCancel {
                cancelCollection()
            } else {
                self.cancelRefund(charge: charge, paymentGatewayAccount: paymentGatewayAccount, onCompletion: onCompletion)
            }
        }
        alerts.preparingReader(onCancel: onCancel)

        // Starts refund process.
        cardPresentRefundOrchestrator.refund(amount: refundAmount,
                                             charge: charge,
                                             paymentGatewayAccount: paymentGatewayAccount,
                                             onWaitingForInput: { [weak self] inputMethods in
            // Requests card input.
            guard let self, !self.wasInterruptedByPOSLock, awaitsReaderResult else { return }
            self.alerts.tapOrInsertCard(title: RefundSubmissionUseCaseDefinitions.Localization.refundPaymentTitle(username: self.order.billingAddress?.firstName),
                                        amount: self.formattedAmount,
                                        inputMethods: inputMethods,
                                        onCancel: onCancel)
        }, onCardInserted: { [weak self] in
            guard let self, !self.wasInterruptedByPOSLock, awaitsReaderResult else { return }
            self.alerts.cardInserted(title: RefundSubmissionUseCaseDefinitions.Localization.refundPaymentTitle(username: self.order.billingAddress?.firstName),
                                     amount: self.formattedAmount,
                                     onCancel: onCancel)
        }, onProcessingMessage: { [weak self] in
            // Shows waiting message.
            guard let self, awaitsReaderResult else { return }
            self.refundLockAction = nil
            guard !self.wasInterruptedByPOSLock else { return }
            self.alerts.processingPayment(
                title: RefundSubmissionUseCaseDefinitions.Localization.refundPaymentTitle(
                    username: self.order.billingAddress?.firstName))
        }, onDisplayMessage: { [weak self] message in
            // Shows reader messages (e.g. Remove Card).
            guard let self, !self.wasInterruptedByPOSLock, awaitsReaderResult else { return }
            self.alerts.displayReaderMessage(message: message)
        }, onCompletion: { [weak self] result in
            guard let self, awaitsReaderResult else { return }
            awaitsReaderResult = false
            self.refundLockAction = nil
            switch result {
            case .success:
                self.trackClientSideRefundRequestSuccess(charge: charge, paymentGatewayAccount: paymentGatewayAccount)
                onCompletion(.success(()))
            case .failure(let error):
                self.trackClientSideRefundRequestFailed(charge: charge, paymentGatewayAccount: paymentGatewayAccount, error: error)
                self.handleRefundFailureAndRetryRefund(error,
                                                       refundAmount: refundAmount,
                                                       charge: charge,
                                                       paymentGatewayAccount: paymentGatewayAccount,
                                                       onCompletion: onCompletion)
            }
        })
    }

    /// Logs the failure reason, cancels the current refund, and offers retry if possible.
    private func handleRefundFailureAndRetryRefund(_ error: Error,
                                           refundAmount: Decimal,
                                           charge: WCPayCharge,
                                           paymentGatewayAccount: PaymentGatewayAccount,
                                           onCompletion: @escaping (Result<Void, Error>) -> ()) {
        // TODO: 5984 - tracks in-person refund error
        DDLogError("Failed to refund: \(error.localizedDescription)")
        if wasInterruptedByPOSLock || hasRequestedReaderCancellation {
            if case .refundPayment(.commandCancelled, _) = error as? CardReaderServiceError {
                onCompletion(.failure(RefundSubmissionUseCaseSubmissionError.canceledByUser))
            } else {
                onCompletion(.failure(error))
            }
            return
        }
        // A locked POS cannot dismiss the reader error alert that normally completes this attempt.
        refundLockAction = { onCompletion(.failure(error)) }
        // Informs about the error.
        if let cardReaderError = error as? CardReaderServiceError,
           case .refundPayment(_, let shouldRetry) = cardReaderError,
           shouldRetry == false {
            alerts.nonRetryableError(from: rootViewController as? UIViewController, error: error) {
                onCompletion(.failure(error))
            }
        } else {
            alerts.error(error: error, tryAgain: { [weak self] in
                // Cancels current refund, if possible.
                guard let self, !self.wasInterruptedByPOSLock else { return }
                self.cardPresentRefundOrchestrator.cancelRefund { [weak self] _ in
                    // Regardless of whether the refund could be cancelled (e.g. it completed but failed), retry the refund.
                    self?.attemptCardPresentRefund(refundAmount: refundAmount,
                                                                 charge: charge,
                                                                 paymentGatewayAccount: paymentGatewayAccount,
                                                                 onCompletion: onCompletion)
                }
            }, dismissCompletion: {
                onCompletion(.failure(error))
            })
        }
    }

    /// Cancels refund and records analytics.
    func cancelRefund(charge: WCPayCharge, paymentGatewayAccount: PaymentGatewayAccount, onCompletion: @escaping (Result<Void, Error>) -> ()) {
        refundLockAction = nil
        trackClientSideRefundCanceled(charge: charge, paymentGatewayAccount: paymentGatewayAccount)
        cardPresentRefundOrchestrator.cancelRefund { [weak self] result in
            if self?.wasInterruptedByPOSLock == true, case .failure(let error) = result {
                onCompletion(.failure(error))
            } else {
                onCompletion(.failure(RefundSubmissionUseCaseSubmissionError.canceledByUser))
            }
        }
    }

    func recordRefund(_ refund: Refund, onCompletion: @escaping (Result<Void, Error>) -> Void) {
        Task {
            do {
                try await submitVerifiedRefundToSite(refund: refund)
                onCompletion(.success(()))
            } catch {
                onCompletion(.failure(error))
            }
        }
    }

    func submitVerifiedRefundToSite(refund: Refund) async throws {
        let confirmation = try await outcomeVerifier.submit(refund, for: order) {
            try await withCheckedThrowingContinuation { continuation in
                submitRefundToSite(refund: refund) { continuation.resume(with: $0) }
            }
        }
        if confirmation == .foundOnStore {
            trackCreateRefundRequestSuccess()
        }
    }

    /// Submits the refund to the site.
    /// - Parameters:
    ///   - refund: the refund to submit.
    ///   - onCompletion: called when the submission completes.
    func submitRefundToSite(refund: Refund, onCompletion: @escaping (Result<Void, Error>) -> Void) {
        if let serverLineItems = details.serverLineItems, let refundService {
            Task {
                await submitComputedRefundToSite(refund: refund, lineItems: serverLineItems, refundService: refundService, onCompletion: onCompletion)
            }
            return
        }
        if details.serverLineItems != nil {
            // Refuse rather than fall through. `details.amount` is the server preview total while
            // the refund's line items carry locally computed totals, so submitting here would
            // record a refund whose total need not equal the sum of its lines. A misconfigured
            // caller must fail loudly instead of booking money against inconsistent figures.
            DDLogError("⛔️ Server refund line items provided without a RefundService — refusing to submit")
            return onCompletion(.failure(RefundSubmissionUseCaseSubmissionError.missingRefundService))
        }

        let action = RefundAction.createRefund(siteID: details.order.siteID, orderID: details.order.orderID, refund: refund) { [weak self]
            refundData, error  in

            guard let self else { return }

            if let error {
                DDLogError("Error creating refund: \(refund)\nWith Error: \(error)")
                self.trackCreateRefundRequestFailed(error: error)
                // Surfaces server rejections with actionable codes (e.g. `refund_exceeds_remaining`)
                // as typed errors carrying user-facing copy; other errors stay unchanged.
                if let rejection = RefundAPIError(error) {
                    return onCompletion(.failure(rejection))
                }
                return onCompletion(.failure(error))
            }

            guard refundData != nil else {
                DDLogError("Error creating refund: \(refund)\nWith Error: missing created refund response")
                self.trackCreateRefundRequestFailed(error: RefundSubmissionUseCaseSubmissionError.missingCreatedRefund)
                return onCompletion(.failure(RefundSubmissionUseCaseSubmissionError.missingCreatedRefund))
            }

            onCompletion(.success(()))
            self.trackCreateRefundRequestSuccess()
        }
        stores.dispatch(action)
        trackCreateRefundRequest()
    }

    private func submitComputedRefundToSite(refund: Refund,
                                            lineItems: [ComputedRefundLineItem],
                                            refundService: RefundServiceProtocol,
                                            onCompletion: @escaping (Result<Void, Error>) -> Void) async {
        trackCreateRefundRequest()
        let pinsAmount = details.pinsCardReaderRefundAmount && details.charge?.requiresCardReaderForRefund == true
        do {
            _ = try await refundService.createRefund(siteID: details.order.siteID,
                                                     orderID: details.order.orderID,
                                                     reason: refund.reason,
                                                     automaticRefund: refund.createAutomated ?? false,
                                                     restockItems: true,
                                                     amountOverride: pinsAmount ? details.amount : nil,
                                                     lineItems: lineItems)
            onCompletion(.success(()))
            trackCreateRefundRequestSuccess()
        } catch {
            DDLogError("Error creating server-computed refund: \(refund)\nWith Error: \(error)")
            trackCreateRefundRequestFailed(error: error)
            // Surfaces server rejections with actionable codes (e.g. `refund_exceeds_remaining`)
            // as typed errors carrying user-facing copy; other errors stay unchanged.
            if let rejection = RefundAPIError(error) {
                return onCompletion(.failure(rejection))
            }
            onCompletion(.failure(error))
        }
    }
}

// MARK: - Analytics
private extension RefundSubmissionUseCase {
    /// Tracks when the create refund request is made.
    func trackCreateRefundRequest() {
        analytics.track(event: WooAnalyticsEvent.IssueRefund.createRefund(orderID: details.order.orderID,
                                                                          fullyRefunded: details.amount == details.order.total,
                                                                          method: .items,
                                                                          gateway: details.order.paymentMethodID,
                                                                          amount: details.amount,
                                                                          flow: details.calculationFlow))
    }

    /// Tracks when the create refund request succeeds.
    func trackCreateRefundRequestSuccess() {
        analytics.track(event: WooAnalyticsEvent.IssueRefund.createRefundSuccess(orderID: details.order.orderID, flow: details.calculationFlow))
    }

    /// Tracks when the create refund request fails.
    func trackCreateRefundRequestFailed(error: Error) {
        analytics.track(event: WooAnalyticsEvent.IssueRefund.createRefundFailed(orderID: details.order.orderID,
                                                                                error: error,
                                                                                flow: details.calculationFlow))
    }

    /// Tracks when the refund request succeeds on the client-side before submitting to the site.
    func trackClientSideRefundRequestSuccess(charge: WCPayCharge, paymentGatewayAccount: PaymentGatewayAccount) {
        switch charge.paymentMethodDetails {
        case .interacPresent:
            analytics.track(event: WooAnalyticsEvent.InPersonPayments
                .interacRefundSuccess(gatewayID: paymentGatewayAccount.gatewayID,
                                      countryCode: cardPresentConfiguration.countryCode,
                                      cardReaderModel: connectedReader?.readerType.model ?? "",
                                      siteID: order.siteID))
        default:
            // Tracks refund success events with other payment methods if needed.
            return
        }
    }

    /// Tracks when the refund request fails on the client-side before submitting to the site.
    func trackClientSideRefundRequestFailed(charge: WCPayCharge, paymentGatewayAccount: PaymentGatewayAccount, error: Error) {
        switch charge.paymentMethodDetails {
        case .interacPresent:
            analytics.track(event: WooAnalyticsEvent.InPersonPayments
                .interacRefundFailed(error: error,
                                     gatewayID: paymentGatewayAccount.gatewayID,
                                     countryCode: cardPresentConfiguration.countryCode,
                                     cardReaderModel: connectedReader?.readerType.model ?? "",
                                     siteID: order.siteID))
        default:
            // Tracks refund failure events with other payment methods if needed.
            return
        }
    }

    /// Tracks when the refund request is canceled on the client-side.
    func trackClientSideRefundCanceled(charge: WCPayCharge, paymentGatewayAccount: PaymentGatewayAccount) {
        switch charge.paymentMethodDetails {
        case .interacPresent:
            analytics.track(event: .InPersonPayments.interacRefundCanceled(gatewayID: paymentGatewayAccount.gatewayID,
                                                                           countryCode: cardPresentConfiguration.countryCode,
                                                                           cardReaderModel: connectedReader?.readerType.model ?? "",
                                                                           siteID: order.siteID))
        default:
            // Tracks refund cancellation events with other payment methods if needed.
            return
        }
    }
}

// MARK: Connected Card Readers
private extension RefundSubmissionUseCase {
    func observeConnectedReadersForAnalytics() {
        let action = CardPresentPaymentAction.observeConnectedReaders() { [weak self] readers in
            self?.connectedReader = readers.first
        }
        stores.dispatch(action)
    }
}

// MARK: Definitions
/// Mailing a receipt failed but the SDK didn't return a more specific error
///
enum RefundSubmissionUseCaseSubmissionError: Error, Equatable {
    case cardReaderDisconnected
    case invalidRefundAmount
    case unknownPaymentGatewayAccount
    case canceledByUser
    case missingCreatedRefund
    /// Server-computed line items were supplied without the service needed to submit them, so the
    /// refund cannot be sent through the path its amount was calculated for.
    case missingRefundService
}

private enum RefundSubmissionUseCaseDefinitions {
    enum Localization {
        private static let refundPaymentWithoutName = NSLocalizedString("Refund payment",
                                                                        comment: "Alert title when starting the in-person refund flow without a user name.")
        private static let refundPaymentWithName = NSLocalizedString("Refund payment from %1$@",
                                                                     comment: "Alert title when starting the in-person refund flow with a user name.")
        static func refundPaymentTitle(username: String?) -> String {
            guard let username, username.isNotEmpty else {
                return refundPaymentWithoutName
            }
            return .localizedStringWithFormat(refundPaymentWithName, username)
        }
    }
}

extension WCPayCharge {
    var requiresCardReaderForRefund: Bool {
        if case .interacPresent = paymentMethodDetails {
            return true
        }
        return false
    }
}
