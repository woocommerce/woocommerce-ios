import Combine
import TestKit
import XCTest
import Yosemite
import WooFoundation
import YosemiteTestHelpers
import enum NetworkingCore.DotcomError
@testable import WooCommerce
import protocol Storage.StorageManagerType
import protocol Storage.StorageType

private typealias Dependencies = RefundSubmissionUseCase<MockCardReaderSettingsAlerts, MockCardPresentPaymentAlertsPresenter>.Dependencies
private typealias RefundDetails = RefundSubmissionUseCase<MockCardReaderSettingsAlerts, MockCardPresentPaymentAlertsPresenter>.Details

final class RefundSubmissionUseCaseTests: XCTestCase {
    private var stores: MockStoresManager!
    private var analyticsProvider: MockAnalyticsProvider!
    private var analytics: WooAnalytics!
    private var alerts: MockOrderDetailsPaymentAlerts!
    private var cardReaderConnectionAlerts: MockCardReaderSettingsAlerts!
    private var knownCardReaderProvider: MockKnownReaderProvider!
    private var onboardingPresenter: MockCardPresentPaymentsOnboardingPresenter!
    private var storageManager: MockStorageManager!
    private var refundService: MockRefundService!

    override func setUp() {
        super.setUp()
        stores = MockStoresManager(sessionManager: .testingInstance)
        stores.reset()
        analyticsProvider = MockAnalyticsProvider()
        analytics = WooAnalytics(analyticsProvider: analyticsProvider)
        alerts = MockOrderDetailsPaymentAlerts()
        cardReaderConnectionAlerts = MockCardReaderSettingsAlerts(mode: .connectFoundReader)
        knownCardReaderProvider = MockKnownReaderProvider()
        onboardingPresenter = MockCardPresentPaymentsOnboardingPresenter()
        storageManager = MockStorageManager()
        refundService = MockRefundService()
        mockServerSideRefund(refund: nil, error: nil)
    }

    override func tearDown() {
        refundService = nil
        storageManager = nil
        onboardingPresenter = nil
        knownCardReaderProvider = nil
        cardReaderConnectionAlerts = nil
        alerts = nil
        analytics = nil
        analyticsProvider = nil
        stores = nil
        super.tearDown()
    }

    @MainActor
    func test_submitRefund_with_non_interac_payment_method_does_not_dispatch_CardPresentPaymentActions() throws {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .cardPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockServerSideRefund(result: .success(()))

        // When
        waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { _ in
                promise(())
            }
        }

        // Then
        XCTAssertFalse(stores.receivedActions.contains(where: { $0 is CardPresentPaymentAction }))
    }

    @MainActor
    func test_submitRefund_when_server_amount_is_pinned_without_card_reader_then_sends_no_amount_override_and_server_flow() throws {
        // Given
        let details = RefundDetails(order: .fake().copy(siteID: Mocks.siteID, total: "40"),
                                    charge: nil,
                                    amount: "36.3",
                                    paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID),
                                    serverLineItems: [.quantityBased(lineItemID: 10, quantity: 1)],
                                    pinsCardReaderRefundAmount: true)
        let useCase = createUseCase(details: details)
        refundService.createRefundResult = .success(.fake())

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(try XCTUnwrap(refundService.spyCreateRefundAmount), nil)
        let createIndex = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(of: "refund_create"))
        XCTAssertEqual(analyticsProvider.receivedProperties[createIndex]["refund_flow"] as? String, "server_computed")
    }

    @MainActor
    func test_submitRefund_when_server_amount_is_pinned_with_interac_then_sends_card_refund_amount() throws {
        // Given
        let details = RefundDetails(order: .fake().copy(siteID: Mocks.siteID, total: "40"),
                                    charge: .fake().copy(paymentMethodDetails: .interacPresent(
                                        details: .init(brand: .visa,
                                                       last4: "9969",
                                                       funding: .credit,
                                                       receipt: .init(accountType: .credit,
                                                                      applicationPreferredName: "Stripe Credit",
                                                                      dedicatedFileName: "A000000003101001")))),
                                    amount: "36.3",
                                    paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID),
                                    serverLineItems: [.quantityBased(lineItemID: 10, quantity: 1)],
                                    pinsCardReaderRefundAmount: true)
        let useCase = createUseCase(details: details)
        mockCardPresentPaymentActions(clientSideRefundResult: .success(()))
        refundService.createRefundResult = .success(.fake())

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(try XCTUnwrap(refundService.spyCreateRefundAmount), "36.3")
    }

    @MainActor
    func test_submitRefund_with_server_line_items_creates_computed_refund_with_restock_instead_of_classic_create() throws {
        // Given
        let details = RefundDetails(order: .fake().copy(siteID: Mocks.siteID, total: "2.28"),
                                    charge: nil,
                                    amount: "2.28",
                                    paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID),
                                    serverLineItems: [.quantityBased(lineItemID: 10, quantity: 2)])
        let useCase = createUseCase(details: details)
        refundService.createRefundResult = .success(.fake())

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(refundService.spyCreateRefundRestockItems, true)
        // The server owns the math: the submission path never sends an amount override.
        XCTAssertEqual(try XCTUnwrap(refundService.spyCreateRefundAmount), nil)
        let dispatchedV3Create = stores.receivedActions.contains(where: { action in
            guard let refundAction = action as? RefundAction, case .createRefund = refundAction else {
                return false
            }
            return true
        })
        XCTAssertFalse(dispatchedV3Create)
    }

    @MainActor
    func test_submitRefund_when_lost_refund_is_found_on_store_then_succeeds_and_tracks_success() {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: nil,
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        let refund = MockRefunds.sampleRefund(isAutomated: true).copy(items: [])
        var storeRefunds: [Refund] = []
        stores.whenReceivingAction(ofType: RefundAction.self) { action in
            switch action {
            case let .createRefund(_, _, _, completion):
                storeRefunds = [refund]
                completion(nil, URLError(.timedOut))
            case let .fetchRefunds(_, _, completion):
                completion(.success(storeRefunds))
            default:
                break
            }
        }

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(refund, showInProgressUI: {}) { promise($0) }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertTrue(analyticsProvider.receivedEvents.contains(WooAnalyticsStat.refundCreateSuccess.rawValue))
    }

    // Regression test for WOOMOB-3522: the create response is sufficient, so submission must not
    // dispatch an additional `retrieveRefund` action.
    @MainActor
    func test_submitRefund_regression_with_server_line_items_does_not_retrieve_refund_after_creation() {
        // Given
        let details = RefundDetails(order: .fake().copy(siteID: Mocks.siteID, total: "2.28"),
                                    charge: nil,
                                    amount: "2.28",
                                    paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID),
                                    serverLineItems: [.quantityBased(lineItemID: 10, quantity: 2)])
        let useCase = createUseCase(details: details)
        refundService.createRefundResult = .success(MockRefunds.sampleRefund(isAutomated: true))

        // When
        waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { _ in
                promise(())
            }
        }

        // Then
        XCTAssertFalse(didDispatchRetrieveRefund)
    }

    @MainActor
    func test_submitRefund_with_server_line_items_relays_create_failure() throws {
        // Given
        let details = RefundDetails(order: .fake().copy(siteID: Mocks.siteID, total: "2.28"),
                                    charge: nil,
                                    amount: "2.28",
                                    paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID),
                                    serverLineItems: [.quantityBased(lineItemID: 10, quantity: 2)])
        let useCase = createUseCase(details: details)
        refundService.createRefundResult = .failure(NSError(domain: "test", code: 1))

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    @MainActor
    func test_submitRefund_with_server_line_items_maps_rejection_code_to_RefundAPIError() throws {
        // Given a computed create the server rejects because the order changed in the meantime
        let details = RefundDetails(order: .fake().copy(siteID: Mocks.siteID, total: "2.28"),
                                    charge: nil,
                                    amount: "2.28",
                                    paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID),
                                    serverLineItems: [.quantityBased(lineItemID: 10, quantity: 2)])
        let useCase = createUseCase(details: details)
        refundService.createRefundResult = .failure(DotcomError.unknown(code: "woocommerce_rest_refund_exceeds_remaining", message: nil, data: nil))

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then the typed rejection (with its user-facing copy) is relayed
        XCTAssertEqual(result.failure as? RefundAPIError, .refundExceedsRemaining)
    }

    @MainActor
    func test_submitRefund_with_server_line_items_keeps_unmapped_error_code_unchanged() throws {
        // Given a rejection code that indicates a client bug rather than an actionable state change
        let details = RefundDetails(order: .fake().copy(siteID: Mocks.siteID, total: "2.28"),
                                    charge: nil,
                                    amount: "2.28",
                                    paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID),
                                    serverLineItems: [.quantityBased(lineItemID: 10, quantity: 2)])
        let useCase = createUseCase(details: details)
        let error = DotcomError.unknown(code: "woocommerce_rest_invalid_line_item", message: nil, data: nil)
        refundService.createRefundResult = .failure(error)

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then the original error keeps the generic path
        XCTAssertNil(result.failure as? RefundAPIError)
        XCTAssertEqual(result.failure as? DotcomError, error)
    }

    @MainActor
    func test_submitRefund_with_classic_create_maps_rejection_code_to_RefundAPIError() throws {
        // Given the classic v3 create fails with an actionable rejection code
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: nil,
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockServerSideRefund(refund: nil, error: DotcomError.unknown(code: "woocommerce_rest_order_not_refundable", message: nil, data: nil))

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertEqual(result.failure as? RefundAPIError, .orderNotRefundable)
    }

    // Regression test for WOOMOB-3522: the create response is sufficient, so submission must not
    // dispatch an additional `retrieveRefund` action.
    @MainActor
    func test_submitRefund_regression_with_classic_create_does_not_retrieve_refund_after_creation() {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: nil,
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockServerSideRefund(refund: MockRefunds.sampleRefund(isAutomated: true), error: nil)

        // When
        waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { _ in
                promise(())
            }
        }

        // Then
        XCTAssertFalse(didDispatchRetrieveRefund)
    }

    @MainActor
    func test_submitRefund_with_interac_payment_method_dispatches_CardPresentPaymentActions() throws {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .interacPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))

        // When
        useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: { _ in })

        // Then
        XCTAssertTrue(stores.receivedActions.contains(where: { $0 is CardPresentPaymentAction }))
    }

    @MainActor
    func test_submitRefund_with_cardInserted_reader_event_shows_cardInserted_alert() {
        // Given
        let useCase = createUseCase(details: interacRefundDetails())
        mockCardPresentPaymentActions(returnCardReaderMessage: .cardInserted)
        mockServerSideRefund(result: .success(()))

        // When
        let result = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertTrue(alerts.cardInsertedWasCalled)
    }

    @MainActor
    func test_submitRefund_with_removeCardRequested_reader_event_shows_reader_message() {
        // Given
        let useCase = createUseCase(details: interacRefundDetails())
        mockCardPresentPaymentActions(returnCardReaderMessage: .removeCardRequested("Remove card"))
        mockServerSideRefund(result: .success(()))

        // When
        let result = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertTrue(alerts.displayReaderMessageWasCalled)
        XCTAssertEqual(alerts.spyDisplayReaderMessage, "Remove card")
    }

    @MainActor
    func test_submitRefund_with_non_interac_payment_method_does_not_call_showOnboardingIfRequired() throws {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .cardPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockServerSideRefund(result: .success(()))

        // When
        waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { _ in
                promise(())
            }
        }

        // Then
        XCTAssertFalse(onboardingPresenter.spyShowOnboardingWasCalled)
    }

    @MainActor
    func test_submitRefund_with_missing_server_side_refund_response_returns_failure() throws {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .cardPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockServerSideRefund(refund: nil, error: nil)

        // When
        let result = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertEqual(result.failure as? RefundOutcomeError, .notRecorded)
    }

    @MainActor
    func test_submitRefund_with_interac_payment_method_calls_showOnboardingIfRequired() throws {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .interacPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))

        // When
        useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: { _ in })

        // Then
        XCTAssertTrue(onboardingPresenter.spyShowOnboardingWasCalled)
    }

    @MainActor
    func test_submitRefund_without_a_paymentGatewayAccount_in_storage_returns_failure() {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .interacPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: nil))
        mockCardPresentPaymentActions(clientSideRefundResult: .success(()))

        // When
        let result = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: { result in
                promise(result)
            })
        }

        // Then
        XCTAssertEqual(result.failure as? RefundSubmissionUseCaseSubmissionError, .unknownPaymentGatewayAccount)
    }

    @MainActor
    func test_submitRefund_successfully_tracks_interacRefundSuccess_event_when_payment_method_is_interac() throws {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .interacPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockCardPresentPaymentActions(clientSideRefundResult: .success(()))
        mockServerSideRefund(result: .success(()))

        // When
        let result = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: { result in
                promise(result)
            })
        }

        // Then
        XCTAssertTrue(result.isSuccess)

        let indexOfEvent = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(where: { $0 == "interac_refund_success"}))
        let eventProperties = try XCTUnwrap(analyticsProvider.receivedProperties[indexOfEvent])
        XCTAssertEqual(eventProperties["card_reader_model"] as? String, Mocks.cardReaderModel)
        XCTAssertEqual(eventProperties["country"] as? String, "US")
        XCTAssertEqual(eventProperties["plugin_slug"] as? String, Mocks.paymentGatewayID)
    }

    @MainActor
    func test_submitRefund_successfully_does_not_track_interacRefundSuccess_event_when_payment_method_is_not_interac() throws {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .unknown),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockCardPresentPaymentActions(clientSideRefundResult: .success(()))
        mockServerSideRefund(result: .success(()))

        // When
        let result = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: { result in
                promise(result)
            })
        }

        // Then
        XCTAssertTrue(result.isSuccess)

        XCTAssertFalse(analyticsProvider.receivedEvents.contains("interac_refund_success"))
    }

    @MainActor
    func test_submitRefund_with_client_side_success_and_server_side_failure_tracks_interacRefundSuccess_event_when_payment_method_is_interac() throws {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .interacPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockCardPresentPaymentActions(clientSideRefundResult: .success(()))
        mockServerSideRefund(result: .failure(RefundSubmissionUseCaseSubmissionError.cardReaderDisconnected))

        // When
        let result = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: { result in
                promise(result)
            })
        }

        // Then
        XCTAssertEqual(result.failure as? RefundOutcomeError, .cardRefundedOrderNotUpdated)

        let indexOfEvent = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(where: { $0 == "interac_refund_success"}))
        let eventProperties = try XCTUnwrap(analyticsProvider.receivedProperties[indexOfEvent])
        XCTAssertEqual(eventProperties["card_reader_model"] as? String, Mocks.cardReaderModel)
        XCTAssertEqual(eventProperties["country"] as? String, "US")
        XCTAssertEqual(eventProperties["plugin_slug"] as? String, Mocks.paymentGatewayID)
    }

    @MainActor
    func test_submitRefund_with_client_side_failure_tracks_interacRefundFailed_event_when_payment_method_is_interac() throws {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .interacPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockCardPresentPaymentActions(clientSideRefundResult: .failure(RefundSubmissionUseCaseSubmissionError.cardReaderDisconnected))

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: { result in
                promise(result)
            })
            self.waitUntil { self.alerts.dismissErrorCompletion != nil }
            self.alerts.dismissErrorCompletion?()
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? RefundSubmissionUseCaseSubmissionError, .cardReaderDisconnected)

        let indexOfEvent = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(where: { $0 == "interac_refund_failed"}))
        let eventProperties = try XCTUnwrap(analyticsProvider.receivedProperties[indexOfEvent])
        XCTAssertEqual(eventProperties["card_reader_model"] as? String, Mocks.cardReaderModel)
        XCTAssertEqual(eventProperties["country"] as? String, "US")
        XCTAssertEqual(eventProperties["plugin_slug"] as? String, Mocks.paymentGatewayID)
    }

    @MainActor
    func test_submitRefund_with_client_side_retryable_failure_shows_non_retryable_error_alert() throws {
        // Given
        let shouldRetry = false
        let error = CardReaderServiceError.refundPayment(shouldRetry: shouldRetry)
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .interacPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockCardPresentPaymentActions(clientSideRefundResult: .failure(error))

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: { result in
                promise(result)
            })
            self.waitUntil { self.alerts.dismissErrorCompletion != nil }
            self.alerts.dismissErrorCompletion?()
        }

        var theRightFailureResultWasReturned = false
        switch result {
        case let .failure(error):
            if let cardReaderServiceError = error as? CardReaderServiceError,
               case let .refundPayment(_, retry) = cardReaderServiceError {
                theRightFailureResultWasReturned = shouldRetry == retry
            }
        case .success:
            break
        }

        // Then
        XCTAssertTrue(theRightFailureResultWasReturned)
        XCTAssertTrue(self.alerts.nonRetryableErrorWasCalled)
    }

    @MainActor
    func test_canceling_scanningForReader_alert_tracks_interacRefundCanceled_event_when_payment_method_is_interac() throws {
        // Given
        let siteID: Int64 = 863
        cardReaderConnectionAlerts = MockCardReaderSettingsAlerts(mode: .cancelScanning)
        let useCase = createUseCase(details: .init(order: .fake().copy(siteID: siteID, total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .interacPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockCardPresentPaymentActions(connectedCardReaders: [])
        // Payment gateway account is required for card reader connection.
        let paymentGatewayAccount = createPaymentGatewayAccount(siteID: siteID)
        storageManager.insertSamplePaymentGatewayAccount(readOnlyAccount: paymentGatewayAccount)

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: { result in
                promise(result)
            })
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? RefundSubmissionUseCaseSubmissionError, .cardReaderDisconnected)

        let indexOfEvent = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(where: { $0 == "interac_refund_cancelled"}))
        let eventProperties = try XCTUnwrap(analyticsProvider.receivedProperties[indexOfEvent])
        XCTAssertEqual(eventProperties["card_reader_model"] as? String, "")
        XCTAssertEqual(eventProperties["country"] as? String, "US")
        XCTAssertEqual(eventProperties["plugin_slug"] as? String, Mocks.paymentGatewayID)
    }

    @MainActor
    func test_canceling_preparingReader_alert_tracks_interacRefundCanceled_event_when_payment_method_is_interac() throws {
        // Given
        let useCase = createUseCase(details: .init(order: .fake().copy(total: "2.28"),
                                                   charge: .fake().copy(paymentMethodDetails: .interacPresent(
                                                    details: .init(brand: .visa,
                                                                   last4: "9969",
                                                                   funding: .credit,
                                                                   receipt: .init(accountType: .credit,
                                                                                  applicationPreferredName: "Stripe Credit",
                                                                                  dedicatedFileName: "A000000003101001")))),
                                                   amount: "2.28",
                                                   paymentGatewayAccount: createPaymentGatewayAccount(siteID: Mocks.siteID)))
        mockCardPresentPaymentActions(clientSideRefundResult: .failure(RefundSubmissionUseCaseSubmissionError.cardReaderDisconnected),
                                      cancelRefundResult: .success(()))

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: { result in
                promise(result)
            })
            self.alerts.cancelPreparingReaderAlert?()
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? RefundSubmissionUseCaseSubmissionError, .canceledByUser)

        let indexOfEvent = try XCTUnwrap(analyticsProvider.receivedEvents.firstIndex(where: { $0 == "interac_refund_cancelled"}))
        let eventProperties = try XCTUnwrap(analyticsProvider.receivedProperties[indexOfEvent])
        XCTAssertEqual(eventProperties["card_reader_model"] as? String, Mocks.cardReaderModel)
        XCTAssertEqual(eventProperties["country"] as? String, "US")
        XCTAssertEqual(eventProperties["plugin_slug"] as? String, Mocks.paymentGatewayID)
    }

    @MainActor
    func test_interruptCardPresentRefundForPOSLock_when_error_is_waiting_for_dismissal_then_completes_without_alert_interaction() {
        // Given
        let useCase = createUseCase(details: interacRefundDetails())
        mockCardPresentPaymentActions(clientSideRefundResult: .failure(CardReaderServiceError.refundPayment(
            underlyingError: .featureNotAvailableWithConnectedReader, shouldRetry: true
        )))

        // When
        var result: Result<Void, Error>?
        useCase.submitRefund(.fake(), showInProgressUI: {}) { result = $0 }
        waitUntil { self.alerts.dismissErrorCompletion != nil }
        useCase.interruptCardPresentRefundForPOSLock()

        // Then
        guard case .refundPayment(.featureNotAvailableWithConnectedReader, _) = result?.failure as? CardReaderServiceError else {
            return XCTFail("Expected the reader rejection")
        }
    }

    @MainActor
    func test_interruptCardPresentRefundForPOSLock_when_cancellation_fails_then_waits_for_the_original_result() {
        // Given
        let useCase = createUseCase(details: interacRefundDetails())
        var completeReaderRefund: ((Result<Void, Error>) -> Void)?
        mockCardPresentPaymentActions(cancelRefundResult: .failure(RefundSubmissionUseCaseSubmissionError.cardReaderDisconnected),
                                      onRefundRequested: { completeReaderRefund = $0 })
        mockServerSideRefund(result: .success(()))

        // When
        var result: Result<Void, Error>?
        useCase.submitRefund(.fake(), showInProgressUI: {}) { result = $0 }
        waitUntil { completeReaderRefund != nil }
        useCase.interruptCardPresentRefundForPOSLock()
        XCTAssertNil(result)
        completeReaderRefund?(.success(()))
        waitUntil { result != nil }

        // Then
        XCTAssertEqual(result?.isSuccess, true)
        XCTAssertTrue(stores.receivedActions.contains { action in
            guard let action = action as? CardPresentPaymentAction, case .cancelRefund(preserveResult: true, _) = action else { return false }
            return true
        })
    }

    @MainActor
    func test_submitRefund_when_POS_Cancel_precedes_lock_and_reader_succeeds_then_records_one_refund() throws {
        // Given
        let useCase = createUseCase(details: interacRefundDetails(), preservesRefundResultOnCancel: true)
        var completeReaderRefund: ((Result<Void, Error>) -> Void)?
        mockCardPresentPaymentActions(cancelRefundResult: .failure(RefundSubmissionUseCaseSubmissionError.cardReaderDisconnected),
                                      onRefundRequested: { completeReaderRefund = $0 })
        mockServerSideRefund(result: .success(()))

        // When
        var result: Result<Void, Error>?
        useCase.submitRefund(.fake(), showInProgressUI: {}) { result = $0 }
        waitUntil { completeReaderRefund != nil }
        alerts.cancelPreparingReaderAlert?()
        useCase.interruptCardPresentRefundForPOSLock()
        completeReaderRefund?(.success(()))
        waitUntil { result != nil }

        // Then
        XCTAssertEqual(result?.isSuccess, true)
        XCTAssertEqual(createRefundCount, 1)
        let cancelActions = stores.receivedActions.compactMap { action -> Bool? in
            guard let action = action as? CardPresentPaymentAction, case .cancelRefund(let preserveResult, _) = action else { return nil }
            return preserveResult
        }
        XCTAssertEqual(cancelActions, [true])
    }

    @MainActor
    func test_submitRefund_when_POS_Cancel_follows_reader_success_then_waits_for_the_site_result() throws {
        // Given
        let useCase = createUseCase(details: interacRefundDetails(), preservesRefundResultOnCancel: true)
        var completeReaderRefund: ((Result<Void, Error>) -> Void)?
        var completeSiteRefund: ((Refund?, Error?) -> Void)?
        var results: [Result<Void, Error>] = []
        mockCardPresentPaymentActions(cancelRefundResult: .failure(RefundSubmissionUseCaseSubmissionError.cardReaderDisconnected),
                                      onRefundRequested: { completeReaderRefund = $0 })
        stores.whenReceivingAction(ofType: RefundAction.self) { action in
            switch action {
            case let .createRefund(_, _, _, completion):
                completeSiteRefund = completion
            case let .fetchRefunds(_, _, completion):
                completion(.success([]))
            default:
                break
            }
        }

        // When
        useCase.submitRefund(.fake(), showInProgressUI: {}) { results.append($0) }
        waitUntil { completeReaderRefund != nil }
        let queuedCancel = try XCTUnwrap(alerts.cancelPreparingReaderAlert)
        let finishReader = try XCTUnwrap(completeReaderRefund)
        finishReader(.success(()))
        waitUntil { completeSiteRefund != nil }
        let finishSite = try XCTUnwrap(completeSiteRefund)
        queuedCancel()

        // Then
        XCTAssertTrue(results.isEmpty)
        XCTAssertFalse(stores.receivedActions.contains { action in
            guard let action = action as? CardPresentPaymentAction, case .cancelRefund = action else { return false }
            return true
        })
        XCTAssertEqual(createRefundCount, 1)

        finishSite(.fake(), nil)
        waitUntil { results.isNotEmpty }
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(try XCTUnwrap(results.first).isSuccess)
    }

    @MainActor
    func test_submitRefund_when_POS_onboarding_is_cancelled_then_finishes_without_requesting_a_refund() {
        // Given
        let useCase = createUseCase(details: interacRefundDetails())
        onboardingPresenter.defersReadiness = true

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: promise)
            useCase.cancelCardPresentRefundOnboarding()
            self.onboardingPresenter.pendingReadiness?()
        }

        // Then
        XCTAssertEqual(result.failure as? RefundSubmissionUseCaseSubmissionError, .canceledByUser)
        XCTAssertFalse(stores.receivedActions.contains { $0 is CardPresentPaymentAction })
    }

    @MainActor
    func test_interruptCardPresentRefundForPOSLock_when_reader_is_confirming_then_waits_without_cancelling() {
        // Given
        let useCase = createUseCase(details: interacRefundDetails())
        var completeReaderRefund: ((Result<Void, Error>) -> Void)?
        mockCardPresentPaymentActions(returnCardReaderMessage: .cardDetailsCollected,
                                      onRefundRequested: { completeReaderRefund = $0 })
        mockServerSideRefund(result: .success(()))

        // When
        var result: Result<Void, Error>?
        useCase.submitRefund(.fake(), showInProgressUI: {}) { result = $0 }
        waitUntil { completeReaderRefund != nil }
        useCase.interruptCardPresentRefundForPOSLock()
        completeReaderRefund?(.success(()))
        waitUntil { result != nil }

        // Then
        XCTAssertEqual(result?.isSuccess, true)
        XCTAssertFalse(stores.receivedActions.contains { action in
            guard let action = action as? CardPresentPaymentAction, case .cancelRefund = action else { return false }
            return true
        })
    }

    @MainActor
    func test_submitRefund_when_the_card_has_a_refund_missing_on_the_order_then_does_not_start_the_reader() {
        // Given
        let useCase = createUseCase(details: interacRefundDetails())
        mockCardPresentPaymentActions(amountRefundedOnCard: 228)

        // When
        let result: Result<Void, Error> = waitFor { promise in
            useCase.submitRefund(.fake(), showInProgressUI: {}, onCompletion: promise)
        }

        // Then
        XCTAssertEqual(result.failure as? RefundOutcomeError, .cardRefundNotOnOrder)
        XCTAssertEqual(readerRefundCount, 0)
    }

    @MainActor
    func test_submitRefund_when_reader_is_tried_again_then_checks_the_card_first() {
        // Given
        let useCase = createUseCase(details: interacRefundDetails())
        let lostReply = CardReaderServiceError.refundPayment(underlyingError: .internalServiceError, shouldRetry: true)
        mockCardPresentPaymentActions(clientSideRefundResult: .failure(lostReply))
        var result: Result<Void, Error>?
        useCase.submitRefund(.fake(), showInProgressUI: {}) { result = $0 }
        waitUntil { self.alerts.retryFromError != nil }
        mockCardPresentPaymentActions(amountRefundedOnCard: 228)

        // When
        alerts.retryFromError?()
        waitUntil { result != nil }

        // Then
        XCTAssertEqual(result?.failure as? RefundOutcomeError, .cardRefundNotOnOrder)
        XCTAssertEqual(readerRefundCount, 1)
    }

    @MainActor
    func test_submitRefund_when_the_order_update_failed_then_next_submission_only_updates_the_order() {
        // Given
        let verifier = RefundOutcomeVerifier(stores: stores)
        mockCardPresentPaymentActions()
        mockServerSideRefund(result: .failure(URLError(.timedOut)))
        let first: Result<Void, Error> = waitFor { promise in
            self.createUseCase(details: self.interacRefundDetails(), outcomeVerifier: verifier)
                .submitRefund(.fake(), showInProgressUI: {}, onCompletion: promise)
        }
        XCTAssertEqual(first.failure as? RefundOutcomeError, .cardRefundedOrderNotUpdated)
        mockServerSideRefund(result: .success(()))
        var showsProgress = false

        // When
        let second: Result<Void, Error> = waitFor { promise in
            self.createUseCase(details: self.interacRefundDetails(), outcomeVerifier: verifier)
                .submitRefund(.fake(), showInProgressUI: { showsProgress = true }, onCompletion: promise)
        }

        // Then
        XCTAssertTrue(second.isSuccess)
        XCTAssertTrue(showsProgress)
        XCTAssertEqual(readerRefundCount, 1)
        XCTAssertEqual(createRefundCount, 2)
    }

    @MainActor
    func test_interruptCardPresentRefundForPOSLock_when_the_card_is_being_checked_then_never_starts_the_reader() {
        // Given
        let useCase = createUseCase(details: interacRefundDetails())
        var completeCheck: ((Result<[Refund], Error>) -> Void)?
        mockCardPresentPaymentActions()
        stores.whenReceivingAction(ofType: RefundAction.self) { action in
            if case let .fetchRefunds(_, _, completion) = action {
                completeCheck = completion
            }
        }
        var results: [Result<Void, Error>] = []
        useCase.submitRefund(.fake(), showInProgressUI: {}) { results.append($0) }
        waitUntil { completeCheck != nil }

        // When
        useCase.interruptCardPresentRefundForPOSLock()
        completeCheck?(.success([]))
        let settled = expectation(description: "Late check result is handled")
        Task { @MainActor in
            for _ in 0..<10 { await Task.yield() }
            settled.fulfill()
        }
        wait(for: [settled], timeout: 1)

        // Then
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.failure as? RefundSubmissionUseCaseSubmissionError, .canceledByUser)
        XCTAssertEqual(readerRefundCount, 0)
    }
}

private extension RefundSubmissionUseCaseTests {
    var readerRefundCount: Int {
        stores.receivedActions.filter { action in
            guard let action = action as? CardPresentPaymentAction, case .refundPayment = action else { return false }
            return true
        }.count
    }

    var createRefundCount: Int {
        stores.receivedActions.filter { action in
            guard let action = action as? RefundAction, case .createRefund = action else { return false }
            return true
        }.count
    }

    var didDispatchRetrieveRefund: Bool {
        stores.receivedActions.contains { action in
            guard let refundAction = action as? RefundAction,
                  case .retrieveRefund = refundAction else {
                return false
            }
            return true
        }
    }

    func interacRefundDetails(siteID: Int64 = Mocks.siteID) -> RefundDetails {
        .init(order: .fake().copy(siteID: siteID, total: "2.28"),
              charge: .fake().copy(paymentMethodDetails: .interacPresent(
                details: .init(brand: .visa,
                               last4: "9969",
                               funding: .credit,
                               receipt: .init(accountType: .credit,
                                              applicationPreferredName: "Stripe Credit",
                                              dedicatedFileName: "A000000003101001")))),
              amount: "2.28",
              paymentGatewayAccount: createPaymentGatewayAccount(siteID: siteID))
    }

    func mockServerSideRefund(result: Result<Void, Error>) {
        let refund: Refund?
        let error: Error?
        switch result {
        case .success:
            refund = .fake()
            error = nil
        case .failure(let failure):
            refund = nil
            error = failure
        }
        mockServerSideRefund(refund: refund, error: error)
    }

    func mockServerSideRefund(refund: Refund?, error: Error?) {
        stores.whenReceivingAction(ofType: RefundAction.self) { action in
            switch action {
            case let .createRefund(_, _, _, completion):
                completion(refund, error)
            case let .fetchRefunds(_, _, completion):
                completion(.success([]))
            default:
                break
            }
        }
    }

    /// Mocks successful card reader connection and allows mocking for subsequent actions - client-side refund, refund cancellation, and what message
    /// it returns to the card reader.
    /// Because `MockStoresManager.whenReceivingAction` has to include all actions for the same store in one call, default values
    /// are set to optional actions.
    /// - Parameters:
    ///   - connectedCardReaders: an array of connected card readers. Default value is one WisePad 3 reader.
    ///   - amountRefundedOnCard: what the charge has refunded, in the smallest currency unit. Default is nothing.
    ///   - clientSideRefundResult: the result of client-side refund on the card reader in `CardPresentPaymentAction.refundPayment`. Default result is success.
    ///   - cancelRefundResult: the result of refund cancellation on the card reader. Default result is success.
    ///   - returnCardReaderMessage: optional message to refund during the client-side refund flow on the card reader in
    ///                             `CardPresentPaymentAction.refundPayment`.
    ///   - cancelCardReaderDiscoveryResult: the result of cancelling reader discovery in `CardPresentPaymentAction.cancelCardReaderDiscovery`.
    ///                                      Default result is success.
    func mockCardPresentPaymentActions(connectedCardReaders: [CardReader] = [MockCardReader.wisePad3()],
                                       amountRefundedOnCard: Int64 = 0,
                                       clientSideRefundResult: Result<Void, Error> = .success(()),
                                       cancelRefundResult: Result<Void, Error> = .success(()),
                                       returnCardReaderMessage: CardReaderEvent? = nil,
                                       cancelCardReaderDiscoveryResult: Result<Void, Error> = .success(()),
                                       onRefundRequested: ((@escaping (Result<Void, Error>) -> Void) -> Void)? = nil) {
        stores.whenReceivingAction(ofType: CardPresentPaymentAction.self) { action in
            if case let .publishCardReaderConnections(completion) = action {
                if connectedCardReaders.isEmpty {
                    // If there are no connected readers, we don't want the publisher to finish which is considered a reader is connected.
                    let subject = CurrentValueSubject<[CardReader], Never>([])
                    completion(subject.eraseToAnyPublisher())
                } else {
                    completion(Just<[CardReader]>(connectedCardReaders).eraseToAnyPublisher())
                }
            } else if case let .observeConnectedReaders(completion) = action {
                completion(connectedCardReaders)
            } else if case let .fetchWCPayCharge(_, _, completion) = action {
                completion(.success(.fake().copy(amountRefunded: amountRefundedOnCard, currency: "cad")))
            } else if case let .refundPayment(_, onCardReaderMessage, completion) = action {
                if let cardReaderMessage = returnCardReaderMessage {
                    onCardReaderMessage(cardReaderMessage)
                }
                if let onRefundRequested, let completion {
                    onRefundRequested(completion)
                } else {
                    completion?(clientSideRefundResult)
                }
            } else if case let .cancelRefund(_, completion) = action {
                completion?(cancelRefundResult)
            } else if case let .cancelCardReaderDiscovery(completion) = action {
                completion(cancelCardReaderDiscoveryResult)
            } else if case let .cancelReconnection(completion) = action {
                completion(.success(()))
            }
        }
    }

    @MainActor
    func createUseCase(details: RefundDetails, preservesRefundResultOnCancel: Bool = false, outcomeVerifier: RefundOutcomeVerifier? = nil) ->
    RefundSubmissionUseCase<MockCardReaderSettingsAlerts, MockCardPresentPaymentAlertsPresenter> {
        let dependencies = Dependencies(
            currencyFormatter: CurrencyFormatter(currencySettings: .init()),
            currencySettings: .init(),
            knownReaderProvider: knownCardReaderProvider,
            cardPresentPaymentsOnboardingPresenter:
                onboardingPresenter,
            stores: stores,
            storageManager: storageManager,
            analytics: analytics,
            refundService: refundService)

        return RefundSubmissionUseCase(
            details: details,
            rootViewController: NullViewControllerPresenting(),
            alerts: alerts,
            cardPresentConfiguration: Mocks.configuration,
            cardReaderConnectionAlerts: cardReaderConnectionAlerts,
            alertPresenter: MockCardPresentPaymentAlertsPresenter(),
            preservesRefundResultOnCancel: preservesRefundResultOnCancel,
            outcomeVerifier: outcomeVerifier ?? RefundOutcomeVerifier(stores: stores),
            dependencies: dependencies)
    }

    func createPaymentGatewayAccount(siteID: Int64) -> PaymentGatewayAccount {
        .fake()
        .copy(
            siteID: siteID,
            gatewayID: Mocks.paymentGatewayID,
            status: "complete",
            hasPendingRequirements: false,
            hasOverdueRequirements: false,
            isCardPresentEligible: true,
            isLive: true,
            isInTestMode: false
        )
    }
}

private extension RefundSubmissionUseCaseTests {
    enum Mocks {
        static let configuration = CardPresentPaymentsConfiguration(country: .US)
        static let cardReaderModel: String = "WISEPAD_3"
        static let paymentGatewayID: String = "woocommerce-payments"
        static let siteID: Int64 = 322
    }
}
