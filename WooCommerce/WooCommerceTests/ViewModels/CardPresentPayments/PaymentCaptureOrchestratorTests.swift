import XCTest
import Yosemite
import WooFoundation
@testable import WooCommerce

final class PaymentCaptureOrchestratorTests: XCTestCase {

    private var stores: MockStoresManager!
    private var sessionManager: SessionManager!
    private var sut: PaymentCaptureOrchestrator!
    private var pushNotesManager: MockPushNotificationsManager!
    private let sampleSiteID: Int64 = 1234

    @MainActor
    override func setUp() async throws {
        try await super.setUp()
        sessionManager = SessionManager.makeForTesting(defaultSite: .fake().copy(
            siteID: sampleSiteID,
            name: "AwesomeStore"))
        stores = MockStoresManager(sessionManager: sessionManager)
        pushNotesManager = MockPushNotificationsManager()
        sut = PaymentCaptureOrchestrator(stores: stores,
                                         paymentReceiptEmailParameterDeterminer: MockReceiptEmailParameterDeterminer(),
                                         celebration: MockPaymentCaptureCelebration(),
                                         pushNotesManager: pushNotesManager)
    }

    override func tearDown() {
        super.tearDown()
        stores = nil
        sut = nil
        pushNotesManager = nil
    }

    @MainActor
    func test_collect_payment_starts_payment_for_correct_site() {
        // Given
        let order = Order.fake().copy(siteID: 12391)
        let orderTotal: NSDecimalNumber = 150

        // When
        let paymentSiteID = waitFor { promise in
            self.stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
                if case let .collectPayment(siteID, _, _, _, _, _, _, _, _) = action {
                    promise(siteID)
                }
            }

            self.sut.collectPayment(
                for: order,
                orderTotal: orderTotal,
                paymentGatewayAccount: PaymentGatewayAccount.fake(),
                readerType: .stripeM2,
                paymentMethodTypes: [.cardPresent],
                stripeSmallestCurrencyUnitMultiplier: 100,
                countryCode: .US,
                terminalPaymentPreparationEnabled: false,
                channel: .storeManagement,
                onPreparingReader: {},
                onWaitingForInput: { _ in },
                onCardInserted: {},
                onProcessingMessage: {},
                onDisplayMessage: { _ in },
                onProcessingCompletion: { _ in },
                onCompletion: { _ in })
        }

        // Then
        assertEqual(12391, paymentSiteID)
    }

    @MainActor
    func test_collect_payment_starts_payment_for_correct_order() {
        // Given
        let order = Order.fake().copy(orderID: 9283)
        let orderTotal: NSDecimalNumber = 150

        // When
        let paymentOrderID = waitFor { promise in
            self.stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
                if case let .collectPayment(_, orderID, _, _, _, _, _, _, _) = action {
                    promise(orderID)
                }
            }

            self.sut.collectPayment(
                for: order,
                orderTotal: orderTotal,
                paymentGatewayAccount: PaymentGatewayAccount.fake(),
                readerType: .stripeM2,
                paymentMethodTypes: [.cardPresent],
                stripeSmallestCurrencyUnitMultiplier: 100,
                countryCode: .US,
                terminalPaymentPreparationEnabled: false,
                channel: .storeManagement,
                onPreparingReader: {},
                onWaitingForInput: { _ in },
                onCardInserted: {},
                onProcessingMessage: {},
                onDisplayMessage: { _ in },
                onProcessingCompletion: { _ in },
                onCompletion: { _ in })
        }

        // Then
        assertEqual(9283, paymentOrderID)
    }

    @MainActor
    func test_collect_payment_passes_configured_country_to_payment_action() {
        // Given
        let order = Order.fake()
        let orderTotal: NSDecimalNumber = 150

        // When
        let countryCode = waitFor { promise in
            self.stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
                if case let .collectPayment(_, _, _, countryCode, _, _, _, _, _) = action {
                    promise(countryCode)
                }
            }

            self.sut.collectPayment(
                for: order,
                orderTotal: orderTotal,
                paymentGatewayAccount: PaymentGatewayAccount.fake(),
                readerType: .stripeM2,
                paymentMethodTypes: [.cardPresent],
                stripeSmallestCurrencyUnitMultiplier: 100,
                countryCode: .AU,
                terminalPaymentPreparationEnabled: false,
                channel: .storeManagement,
                onPreparingReader: {},
                onWaitingForInput: { _ in },
                onCardInserted: {},
                onProcessingMessage: {},
                onDisplayMessage: { _ in },
                onProcessingCompletion: { _ in },
                onCompletion: { _ in })
        }

        // Then
        assertEqual(.AU, countryCode)
    }

    @MainActor
    func test_collect_payment_passes_terminal_payment_preparation_setting_to_payment_action() {
        // Given
        let order = Order.fake()
        let orderTotal: NSDecimalNumber = 150

        // When
        let terminalPaymentPreparationEnabled = waitFor { promise in
            self.stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
                if case let .collectPayment(_, _, _, _, terminalPaymentPreparationEnabled, _, _, _, _) = action {
                    promise(terminalPaymentPreparationEnabled)
                }
            }

            self.sut.collectPayment(
                for: order,
                orderTotal: orderTotal,
                paymentGatewayAccount: PaymentGatewayAccount.fake(),
                readerType: .stripeM2,
                paymentMethodTypes: [.cardPresent],
                stripeSmallestCurrencyUnitMultiplier: 100,
                countryCode: .AU,
                terminalPaymentPreparationEnabled: true,
                channel: .storeManagement,
                onPreparingReader: {},
                onWaitingForInput: { _ in },
                onCardInserted: {},
                onProcessingMessage: {},
                onDisplayMessage: { _ in },
                onProcessingCompletion: { _ in },
                onCompletion: { _ in })
        }

        // Then
        XCTAssertTrue(terminalPaymentPreparationEnabled)
    }

    @MainActor
    func test_collect_payment_for_AU_sets_manual_preferred_card_present_capture_method() {
        // Given
        let order = Order.fake()
        let orderTotal: NSDecimalNumber = 150

        // When
        let paymentParameters = waitFor { promise in
            self.stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
                if case let .collectPayment(_, _, parameters, _, _, _, _, _, _) = action {
                    promise(parameters)
                }
            }

            self.sut.collectPayment(
                for: order,
                orderTotal: orderTotal,
                paymentGatewayAccount: PaymentGatewayAccount.fake(),
                readerType: .stripeM2,
                paymentMethodTypes: [.cardPresent],
                stripeSmallestCurrencyUnitMultiplier: 100,
                countryCode: .AU,
                terminalPaymentPreparationEnabled: false,
                channel: .storeManagement,
                onPreparingReader: {},
                onWaitingForInput: { _ in },
                onCardInserted: {},
                onProcessingMessage: {},
                onDisplayMessage: { _ in },
                onProcessingCompletion: { _ in },
                onCompletion: { _ in })
        }

        // Then
        XCTAssertEqual(paymentParameters.cardPresentCaptureMethod, .manualPreferred)
    }

    @MainActor
    func test_collect_payment_for_CA_sets_manual_preferred_card_present_capture_method() {
        // Given
        let order = Order.fake()
        let orderTotal: NSDecimalNumber = 150

        // When
        let paymentParameters = waitFor { promise in
            self.stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
                if case let .collectPayment(_, _, parameters, _, _, _, _, _, _) = action {
                    promise(parameters)
                }
            }

            self.sut.collectPayment(
                for: order,
                orderTotal: orderTotal,
                paymentGatewayAccount: PaymentGatewayAccount.fake(),
                readerType: .stripeM2,
                paymentMethodTypes: [.cardPresent, .interacPresent],
                stripeSmallestCurrencyUnitMultiplier: 100,
                countryCode: .CA,
                terminalPaymentPreparationEnabled: false,
                channel: .storeManagement,
                onPreparingReader: {},
                onWaitingForInput: { _ in },
                onCardInserted: {},
                onProcessingMessage: {},
                onDisplayMessage: { _ in },
                onProcessingCompletion: { _ in },
                onCompletion: { _ in })
        }

        // Then
        XCTAssertEqual(paymentParameters.cardPresentCaptureMethod, .manualPreferred)
    }

    @MainActor
    func test_collect_payment_starts_payment_with_valid_parameters() {
        // Given
        let order = Order.fake().copy(siteID: sampleSiteID,
                                      orderID: 293,
                                      number: "482",
                                      currency: "USD",
                                      billingAddress: .fake().copy(
                                        firstName: "Bob",
                                        lastName: "Smith",
                                        email: "bob.smith@example.com"))
        let orderTotal: NSDecimalNumber = 150
        sessionManager.defaultSite = Site.fake().copy(siteID: sampleSiteID, name: "AwesomeStore")

        // When
        let paymentParameters = waitFor { promise in
            self.stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
                if case let .collectPayment(_, _, parameters, _, _, _, _, _, _) = action {
                    promise(parameters)
                }
            }

            self.sut.collectPayment(
                for: order,
                orderTotal: orderTotal,
                paymentGatewayAccount: PaymentGatewayAccount.fake(),
                readerType: .stripeM2,
                paymentMethodTypes: [.cardPresent],
                stripeSmallestCurrencyUnitMultiplier: 100,
                countryCode: .US,
                terminalPaymentPreparationEnabled: false,
                channel: .storeManagement,
                onPreparingReader: {},
                onWaitingForInput: { _ in },
                onCardInserted: {},
                onProcessingMessage: {},
                onDisplayMessage: { _ in },
                onProcessingCompletion: { _ in },
                onCompletion: { _ in })
        }

        // Then
        let expectedParameters = PaymentParameters(
            amount: Decimal(150),
            currency: "USD",
            stripeSmallestCurrencyUnitMultiplier: 100,
            applicationFee: nil,
            receiptDescription: "In-Person Payment for Order #482 for AwesomeStore blog_id \(sampleSiteID)",
            statementDescription: "",
            receiptEmail: "bob.smith@example.com",
            paymentMethodTypes: [.cardPresent],
            metadata: PaymentIntent.initMetadata(
                store: "AwesomeStore",
                customerName: "Bob Smith",
                customerEmail: "bob.smith@example.com",
                siteURL: "", // Could not test this: when set on the default site, it gets reset to an empty string.
                orderID: 293,
                paymentType: .single,
                channel: .storeManagement))
        assertEqual(expectedParameters, paymentParameters)
    }

    @MainActor
    func test_collectPayment_for_US_configuration_does_not_include_applicationFee_in_the_payment_intent() throws {
        // Given
        let account = PaymentGatewayAccount.fake().copy(siteID: sampleSiteID,
                                                        defaultCurrency: "USD",
                                                        supportedCurrencies: ["USD"],
                                                        country: "US",
                                                        isCardPresentEligible: true)
        let order = Order.fake().copy(siteID: sampleSiteID, currency: "USD")
        let orderTotal: NSDecimalNumber = 150

        // When
        let parameters: PaymentParameters = waitFor { promise in
            self.stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
                if case let .collectPayment(_, _, parameters, _, _, _, _, _, _) = action {
                    promise(parameters)
                }
            }

            self.sut.collectPayment(
                for: order,
                orderTotal: orderTotal,
                paymentGatewayAccount: account,
                readerType: .stripeM2,
                paymentMethodTypes: [.cardPresent],
                stripeSmallestCurrencyUnitMultiplier: 100,
                countryCode: .US,
                terminalPaymentPreparationEnabled: false,
                channel: .storeManagement,
                onPreparingReader: {},
                onWaitingForInput: { _ in },
                onCardInserted: {},
                onProcessingMessage: {},
                onDisplayMessage: { _ in },
                onProcessingCompletion: { _ in },
                onCompletion: { _ in })
        }

        // Then
        XCTAssertNil(parameters.applicationFee)
    }

    @MainActor
    func test_collectPayment_for_CA_configuration_includes_15cents_applicationFee_in_the_payment_intent() throws {
        // Given
        let account = PaymentGatewayAccount.fake().copy(siteID: sampleSiteID,
                                                        defaultCurrency: "CAD",
                                                        supportedCurrencies: ["CAD"],
                                                        country: "CA",
                                                        isCardPresentEligible: true)
        let order = Order.fake().copy(siteID: sampleSiteID, currency: "CAD")
        let orderTotal: NSDecimalNumber = 150

        // When
        let parameters: PaymentParameters = waitFor { promise in
            self.stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
                if case let .collectPayment(_, _, parameters, _, _, _, _, _, _) = action {
                    promise(parameters)
                }
            }

            self.sut.collectPayment(
                for: order,
                orderTotal: orderTotal,
                paymentGatewayAccount: account,
                readerType: .stripeM2,
                paymentMethodTypes: [.cardPresent],
                stripeSmallestCurrencyUnitMultiplier: 100,
                countryCode: .CA,
                terminalPaymentPreparationEnabled: false,
                channel: .storeManagement,
                onPreparingReader: {},
                onWaitingForInput: { _ in },
                onCardInserted: {},
                onProcessingMessage: {},
                onDisplayMessage: { _ in },
                onProcessingCompletion: { _ in },
                onCompletion: { _ in })
        }

        // Then
        let expectedFee = NSDecimalNumber(string: "0.15").decimalValue
        assertEqual(expectedFee, parameters.applicationFee)
    }

    @MainActor
    func test_collectPayment_for_a_payment_to_an_AU_gateway_account_includes_applicationFee_in_the_payment_intent() throws {
        // Given
        let account = PaymentGatewayAccount.fake().copy(siteID: sampleSiteID,
                                                        defaultCurrency: "AUD",
                                                        supportedCurrencies: ["AUD"],
                                                        country: "AU",
                                                        isCardPresentEligible: true)
        let order = Order.fake().copy(siteID: sampleSiteID, currency: "AUD")
        let orderTotal: NSDecimalNumber = 150

        // When
        let parameters: PaymentParameters = waitFor { promise in
            self.stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
                if case let .collectPayment(_, _, parameters, _, _, _, _, _, _) = action {
                    promise(parameters)
                }
            }

            self.sut.collectPayment(
                for: order,
                orderTotal: orderTotal,
                paymentGatewayAccount: account,
                readerType: .stripeM2,
                paymentMethodTypes: [.cardPresent],
                stripeSmallestCurrencyUnitMultiplier: 100,
                countryCode: .AU,
                terminalPaymentPreparationEnabled: true,
                channel: .storeManagement,
                onPreparingReader: {},
                onWaitingForInput: { _ in },
                onCardInserted: {},
                onProcessingMessage: {},
                onDisplayMessage: { _ in },
                onProcessingCompletion: { _ in },
                onCompletion: { _ in })
        }

        // Then
        let expectedFee = NSDecimalNumber(string: "2.65").decimalValue
        assertEqual(expectedFee, parameters.applicationFee)
    }

    @MainActor
    func test_collect_payment_when_processing_completes_then_records_order_before_notifying_client() throws {
        // Given
        let order = Order.fake().copy(siteID: sampleSiteID, orderID: 9283)
        var processingCompletion: ((PaymentIntent) -> Void)?
        var recordedOrdersAtProcessing: [Order] = []
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            if case let .collectPayment(_, _, _, _, _, _, _, onProcessingCompletion, _) = action {
                processingCompletion = onProcessingCompletion
            }
        }
        sut.collectPayment(
            for: order,
            orderTotal: 1,
            paymentGatewayAccount: .fake(),
            readerType: .stripeM2,
            paymentMethodTypes: [.cardPresent],
            stripeSmallestCurrencyUnitMultiplier: 100,
            countryCode: .US,
            terminalPaymentPreparationEnabled: false,
            channel: .storeManagement,
            onPreparingReader: {},
            onWaitingForInput: { _ in },
            onCardInserted: {},
            onProcessingMessage: {},
            onDisplayMessage: { _ in },
            onProcessingCompletion: { _ in recordedOrdersAtProcessing = self.pushNotesManager.suppressedOrders },
            onCompletion: { _ in }
        )
        let recordedOrdersBeforeProcessing = pushNotesManager.suppressedOrders

        // When
        try XCTUnwrap(processingCompletion)(.fake())

        // Then
        XCTAssertTrue(recordedOrdersBeforeProcessing.isEmpty)
        XCTAssertEqual(pushNotesManager.suppressedOrders, [order])
        XCTAssertEqual(recordedOrdersAtProcessing, [order])
    }

    @MainActor
    func test_retry_payment_when_processing_completes_then_records_order_before_notifying_client() throws {
        // Given
        let order = Order.fake().copy(siteID: sampleSiteID, orderID: 9283)
        var retryProcessingCompletion: ((PaymentIntent) -> Void)?
        var recordedOrdersAtProcessing: [Order] = []
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            switch action {
            case let .collectPayment(_, _, _, _, _, _, _, _, onCompletion):
                onCompletion(.failure(NSError(domain: "test", code: 1)))
            case let .retryPayment(_, _, _, _, _, _, onProcessingCompletion, _):
                retryProcessingCompletion = onProcessingCompletion
            default:
                break
            }
        }
        sut.collectPayment(
            for: order,
            orderTotal: 1,
            paymentGatewayAccount: .fake(),
            readerType: .stripeM2,
            paymentMethodTypes: [.cardPresent],
            stripeSmallestCurrencyUnitMultiplier: 100,
            countryCode: .US,
            terminalPaymentPreparationEnabled: false,
            channel: .storeManagement,
            onPreparingReader: {},
            onWaitingForInput: { _ in },
            onCardInserted: {},
            onProcessingMessage: {},
            onDisplayMessage: { _ in },
            onProcessingCompletion: { _ in recordedOrdersAtProcessing = self.pushNotesManager.suppressedOrders },
            onCompletion: { _ in }
        )
        sut.retryPayment(for: order, onCompletion: { _ in })
        let recordedOrdersBeforeProcessing = pushNotesManager.suppressedOrders

        // When
        try XCTUnwrap(retryProcessingCompletion)(.fake())

        // Then
        XCTAssertTrue(recordedOrdersBeforeProcessing.isEmpty)
        XCTAssertEqual(pushNotesManager.suppressedOrders, [order])
        XCTAssertEqual(recordedOrdersAtProcessing, [order])
    }

    @MainActor
    func test_collectPayment_when_reader_requests_another_card_then_preserves_prompt_and_input_methods_on_initial_attempt_and_retry() {
        // Given
        let order = Order.fake()
        var readerMessage: ((CardReaderEvent) -> Void)?
        var messages: [CardReaderDisplayMessage] = []
        var inputs: [CardReaderInput] = []
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            switch action {
            case .collectPayment(_, _, _, _, _, _, let handler, _, _), .retryPayment(_, _, _, _, _, let handler, _, _):
                readerMessage = handler
            default:
                break
            }
        }
        sut.collectPayment(
            for: order,
            orderTotal: 1,
            paymentGatewayAccount: .fake(),
            readerType: .stripeM2,
            paymentMethodTypes: [.cardPresent],
            stripeSmallestCurrencyUnitMultiplier: 100,
            countryCode: .US,
            terminalPaymentPreparationEnabled: false,
            channel: .pos,
            onPreparingReader: {},
            onWaitingForInput: { inputs.append($0) },
            onCardInserted: {},
            onProcessingMessage: {},
            onDisplayMessage: { messages.append($0) },
            onProcessingCompletion: { _ in },
            onCompletion: { _ in }
        )

        // When
        readerMessage?(.displayMessage(.retryPrompt(.anotherCard, "Another card")))
        readerMessage?(.waitingForInput(.tap))
        readerMessage = nil
        sut.retryPayment(for: order, onCompletion: { _ in })
        readerMessage?(.displayMessage(.retryPrompt(.anotherReadMethod, "Another method")))
        readerMessage?(.waitingForInput(.insert))

        // Then
        XCTAssertEqual(messages, [.retryPrompt(.anotherCard, "Another card"), .retryPrompt(.anotherReadMethod, "Another method")])
        XCTAssertEqual(inputs, [.tap, .insert])
    }

    @MainActor
    func test_collect_payment_when_reader_rearms_after_multiple_cards_then_keeps_message_visible_until_payment_advances() {
        // Given
        var onCardReaderMessage: ((CardReaderEvent) -> Void)?
        var displayedMessages: [CardReaderDisplayMessage] = []
        var waitingForInputCount = 0
        var processingMessageCount = 0
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            guard case let .collectPayment(_, _, _, _, _, _, readerMessage, _, _) = action else { return }
            onCardReaderMessage = readerMessage
        }
        sut.collectPayment(
            for: .fake(),
            orderTotal: 1,
            paymentGatewayAccount: .fake(),
            readerType: .stripeM2,
            paymentMethodTypes: [.cardPresent],
            stripeSmallestCurrencyUnitMultiplier: 100,
            countryCode: .US,
            terminalPaymentPreparationEnabled: false,
            channel: .storeManagement,
            onPreparingReader: {},
            onWaitingForInput: { _ in waitingForInputCount += 1 },
            onCardInserted: {},
            onProcessingMessage: { processingMessageCount += 1 },
            onDisplayMessage: { displayedMessages.append($0) },
            onProcessingCompletion: { _ in },
            onCompletion: { _ in }
        )

        // When
        onCardReaderMessage?(.displayMessage(.multipleContactlessCardsDetected("Try one card")))
        onCardReaderMessage?(.waitingForInput(.tap))
        onCardReaderMessage?(.cardDetailsCollected)

        // Then
        XCTAssertEqual(displayedMessages, [.multipleContactlessCardsDetected("Try one card")])
        XCTAssertEqual(waitingForInputCount, 0)
        XCTAssertEqual(processingMessageCount, 1)
    }

    @MainActor
    func test_retry_payment_after_multiple_cards_then_forwards_waiting_for_input_for_new_attempt() {
        // Given
        var initialReaderMessage: ((CardReaderEvent) -> Void)?
        var retryReaderMessage: ((CardReaderEvent) -> Void)?
        var waitingForInputCount = 0
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            switch action {
            case .collectPayment(_, _, _, _, _, _, let readerMessage, _, _):
                initialReaderMessage = readerMessage
            case .retryPayment(_, _, _, _, _, let readerMessage, _, _):
                retryReaderMessage = readerMessage
            default:
                break
            }
        }
        let order = Order.fake()
        sut.collectPayment(
            for: order,
            orderTotal: 1,
            paymentGatewayAccount: .fake(),
            readerType: .stripeM2,
            paymentMethodTypes: [.cardPresent],
            stripeSmallestCurrencyUnitMultiplier: 100,
            countryCode: .US,
            terminalPaymentPreparationEnabled: false,
            channel: .storeManagement,
            onPreparingReader: {},
            onWaitingForInput: { _ in waitingForInputCount += 1 },
            onCardInserted: {},
            onProcessingMessage: {},
            onDisplayMessage: { _ in },
            onProcessingCompletion: { _ in },
            onCompletion: { _ in }
        )
        initialReaderMessage?(.displayMessage(.multipleContactlessCardsDetected("Try one card")))

        // When
        sut.retryPayment(for: order, onCompletion: { _ in })
        retryReaderMessage?(.waitingForInput(.tap))

        // Then
        XCTAssertEqual(waitingForInputCount, 1)
    }

    @MainActor
    func test_collectPayment_when_check_before_charge_is_given_then_passes_it_on_collect_and_retry() async throws {
        // Given
        var collectCheck: (@MainActor () async throws -> Void)?
        var retryCheck: (@MainActor () async throws -> Void)?
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            switch action {
            case .collectPayment(_, _, _, _, _, let checkBeforeCharge, _, _, _):
                collectCheck = checkBeforeCharge
            case .retryPayment(_, _, _, _, let checkBeforeCharge, _, _, _):
                retryCheck = checkBeforeCharge
            default:
                break
            }
        }
        var checkCount = 0

        // When
        sut.collectPayment(
            for: .fake(),
            orderTotal: 1,
            paymentGatewayAccount: .fake(),
            readerType: .stripeM2,
            paymentMethodTypes: [.cardPresent],
            stripeSmallestCurrencyUnitMultiplier: 100,
            countryCode: .US,
            terminalPaymentPreparationEnabled: false,
            checkBeforeCharge: { checkCount += 1 },
            channel: .pos,
            onPreparingReader: {},
            onWaitingForInput: { _ in },
            onCardInserted: {},
            onProcessingMessage: {},
            onDisplayMessage: { _ in },
            onProcessingCompletion: { _ in },
            onCompletion: { _ in }
        )
        sut.retryPayment(for: .fake(), onCompletion: { _ in })

        // Then
        try await XCTUnwrap(collectCheck)()
        try await XCTUnwrap(retryCheck)()
        XCTAssertEqual(checkCount, 2)
    }
}

struct MockReceiptEmailParameterDeterminer: ReceiptEmailParameterDeterminer {
    func receiptEmail(from order: Order) -> String? {
        return order.billingAddress?.email
    }
}
