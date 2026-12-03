import Combine
import Fakes
import Storage
import Yosemite
import YosemiteTestHelpers
@testable import WooCommerce

/// Allows mocking for `CardPresentPaymentAction`.
///
final class MockCardPresentPaymentsStoresManager: DefaultStoresManager {
    /// Mock Storage: InMemory
    ///
    private var storageManager: StorageManagerType

    private var connectedReaders: [CardReader]
    private var discoveredReaders: [CardReader]
    var failDiscovery: Bool
    var failDisconnect = false
    private var failUpdate: Bool
    private var failConnection: Bool
    private var selectedPaymentGatewayAccount: Yosemite.PaymentGatewayAccount?
    private var softwareUpdateSubject: CurrentValueSubject<CardReaderSoftwareUpdateState, Never> = .init(.none)
    private var reconnectionSubject: CurrentValueSubject<CardReaderReconnectionState, Never> = .init(.idle)
    private var paymentExtension: CardPresentPaymentsPlugin

    var receivedActions: [CardPresentPaymentAction] = []
    var onStartCardReaderDiscovery: (() -> Void)?
    var shouldHoldDiscovery = false
    private var heldReaderDiscoveredCallback: (([CardReader]) -> Void)?

    init(connectedReaders: [CardReader],
         discoveredReaders: [CardReader],
         sessionManager: SessionManager,
         storageManager: StorageManagerType = MockStorageManager(),
         failDiscovery: Bool = false,
         failUpdate: Bool = false,
         failConnection: Bool = false,
         paymentExtension: CardPresentPaymentsPlugin = .wcPay
    ) {
        self.connectedReaders = connectedReaders
        self.discoveredReaders = discoveredReaders
        self.failDiscovery = failDiscovery
        self.failUpdate = failUpdate
        self.failConnection = failConnection
        self.storageManager = storageManager
        self.paymentExtension = paymentExtension
        super.init(sessionManager: sessionManager)
    }

    override func dispatch(_ action: Action) {
        if let action = action as? CardPresentPaymentAction {
            onCardPresentPaymentAction(action: action)
        } else if let action = action as? AppSettingsAction {
            onAppSettingsAction(action: action)
        } else {
            super.dispatch(action)
        }
    }

    private func onCardPresentPaymentAction(action: CardPresentPaymentAction) {
        receivedActions.append(action)
        switch action {
        case .use(let account):
            selectedPaymentGatewayAccount = account
        case .selectedPaymentGatewayAccount(let onCompletion):
            onCompletion(selectedPaymentGatewayAccount)
        case .checkDeviceSupport(_, _, _, _, let onCompletion):
            onCompletion(true)
        case .observeConnectedReaders(let onCompletion):
            onCompletion(connectedReaders)
        case .startCardReaderDiscovery(_, _, let onReaderDiscovered, let onError):
            onStartCardReaderDiscovery?()
            guard !failDiscovery else {
                onError(MockErrors.discoveryFailure)
                return
            }
            if shouldHoldDiscovery {
                heldReaderDiscoveredCallback = onReaderDiscovered
                return
            }
            guard discoveredReaders.isNotEmpty else {
                return
            }
            onReaderDiscovered(discoveredReaders)
        case .connect(let reader, _, let onCompletion):
            guard !failConnection else {
                onCompletion(Result.failure(MockErrors.connectionFailure))
                return
            }
            guard let batteryLevel = reader.batteryLevel, batteryLevel > 0.1 else {
                return onCompletion(.failure(CardReaderServiceError.connection(underlyingError: .bluetoothConnectionFailedBatteryCriticallyLow)))
            }
            guard !failUpdate else {
                return onCompletion(.failure(CardReaderServiceError.softwareUpdate(underlyingError: .readerSoftwareUpdateFailedBatteryLow, batteryLevel: 0.25)))
            }
            onCompletion(Result.success(reader))
        case .cancelCardReaderDiscovery(let onCompletion):
            onCompletion(Result.success(()))
        case .observeCardReaderUpdateState(onCompletion: let completion):
            completion(softwareUpdateEvents)
        case .startCardReaderUpdate:
            softwareUpdateSubject.send(.started(cancelable: MockFallibleCancelable(onCancel: { [softwareUpdateSubject] in
                softwareUpdateSubject.send(.available)
            })))
            softwareUpdateSubject.send(.installing(progress: 0.5))
            // TODO: send error when we can handle failure state
            softwareUpdateSubject.send(.completed)
            softwareUpdateSubject.send(.none)
        case .loadAccounts(let siteID, _, let onCompletion):
            insertSamplePaymentGateway(forSiteID: siteID)
            onCompletion(Result.success(()))
        case .loadActivePaymentGatewayExtension(let onCompletion):
            onCompletion(paymentExtension)
        case .disconnect(let onCompletion):
            guard !failDisconnect else {
                return onCompletion(.failure(MockErrors.disconnectionFailure))
            }
            onCompletion(Result.success(()))
        case .cancelReconnection(let onCompletion):
            onCompletion(Result.success(()))
        case .observeCardReaderReconnectionState(let onCompletion):
            onCompletion(reconnectionEvents)
        default:
            break
        }
    }

    private func onAppSettingsAction(action: AppSettingsAction) {
        switch action {
        case .loadFirstInPersonPaymentsTransactionDate(_, _, let onCompletion):
            onCompletion(nil)
        default:
            super.dispatch(action)
        }
    }

    /// Emits discovered readers without releasing the held callback, so a test can simulate the
    /// repeated callbacks that happen during a real scan.
    ///
    func emitHeldDiscovery(with readers: [CardReader]) {
        heldReaderDiscoveredCallback?(readers)
    }

    func completeHeldDiscovery(with readers: [CardReader]) {
        heldReaderDiscoveredCallback?(readers)
        heldReaderDiscoveredCallback = nil
    }

    var softwareUpdateEvents: AnyPublisher<CardReaderSoftwareUpdateState, Never> {
        softwareUpdateSubject.eraseToAnyPublisher()
    }

    var reconnectionEvents: AnyPublisher<CardReaderReconnectionState, Never> {
        reconnectionSubject.eraseToAnyPublisher()
    }
}

extension MockCardPresentPaymentsStoresManager {
    enum MockErrors: Error {
        case discoveryFailure
        case readerUpdateFailure
        case connectionFailure
        case disconnectionFailure
    }
}

extension MockCardPresentPaymentsStoresManager {
    func simulateSuccessfulUpdate() {
        softwareUpdateSubject.send(.completed)
    }

    func simulateFailedUpdate(error: Error) {
        softwareUpdateSubject.send(.failed(error: error))
    }

    func simulateCancelableUpdate(onCancel: @escaping () -> Void) {
        softwareUpdateSubject.send(.started(cancelable: MockFallibleCancelable(onCancel: {
            onCancel()
            self.softwareUpdateSubject.send(
                .failed(error: CardReaderServiceError.softwareUpdate(
                    underlyingError: .readerSoftwareUpdateFailedInterrupted,
                    batteryLevel: 0.86
                ))
            )
        })))
    }

    func simulateUpdateStarted() {
        softwareUpdateSubject.send(.started(cancelable: nil))
    }

    func simulateUpdateProgress(_ progress: Float) {
        softwareUpdateSubject.send(.installing(progress: progress))
    }

    func simulateOptionalUpdateAvailable() {
        softwareUpdateSubject.send(.available)
    }

    func simulateReconnecting(reader: CardReader) {
        reconnectionSubject.send(.reconnecting(reader: reader))
    }

    func simulateReconnectionSucceeded(reader: CardReader) {
        reconnectionSubject.send(.succeeded(reader: reader))
    }

    func simulateReconnectionFailed(reader: CardReader) {
        reconnectionSubject.send(.failed(reader: reader))
    }

    func simulateReconnectionIdle() {
        reconnectionSubject.send(.idle)
    }

    func insertSamplePaymentGateway(forSiteID siteID: Int64) {
        let paymentGatewayAccount = Yosemite.PaymentGatewayAccount
            .fake()
            .copy(
                siteID: siteID,
                gatewayID: "MOCKGATEWAY",
                status: "complete",
                hasPendingRequirements: false,
                hasOverdueRequirements: false,
                isCardPresentEligible: true,
                isLive: true,
                isInTestMode: false
            )
        storageManager.reset()
        let newAccount = storageManager.viewStorage.insertNewObject(ofType: StoragePaymentGatewayAccount.self)
        newAccount.update(with: paymentGatewayAccount)
    }
}
