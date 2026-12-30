import Combine
import XCTest
import Fakes
import YosemiteTestHelpers
@testable import Yosemite
@testable import Networking
@testable import NetworkingCore
@testable import Storage
@testable import Hardware

/// CardPresentPaymentStore Unit Tests
///
/// All mock properties are necessary because
/// CardPresentPaymentStore extends Store.
@MainActor
final class CardPresentPaymentStoreTests: XCTestCase {
    /// Mock Dispatcher!
    ///
    private var dispatcher: Dispatcher!

    /// Mock Storage: InMemory
    ///
    private var storageManager: MockStorageManager!

    /// Mock Network: Allows us to inject predefined responses!
    ///
    private var network: MockNetwork!

    /// Convenience Property: Returns the StorageType associated with the main thread.
    ///
    private var viewStorage: StorageType {
        return storageManager.viewStorage
    }

    /// Mock Card Reader Service: In memory
    private var mockCardReaderService: MockCardReaderService!

    private var mockCardReaderConfigProvider: MockCommonReaderConfigProviding!

    private var cardPresentStore: CardPresentPaymentStore!

    /// Dummy Site ID
    ///
    private let sampleSiteID: Int64 = 1234

    /// Testing OrderID
    ///
    private let sampleOrderID: Int64 = 560

    /// Testing Charge ID
    ///
    private let sampleChargeID = "ch_3KMVap2EdyGr1FMV1uKJEWtg"

    /// Testing Charge ID for interac transaction
    ///
    private let sampleInteracChargeID = "ch_3KdC1s2ETjwGHy9P0Cawro7o"

    /// Testing Charge ID for card transaction
    ///
    private let sampleCardChargeID = "ch_3KMuym2EdyGr1FMV0uQZeFqm"

    /// Testing Charge ID for error
    ///
    private let sampleErrorChargeID = "ch_3KMVapErrorERROR"

    /// Testing PaymentIntentID
    ///
    private let samplePaymentIntentID: String = "p_idREDACTED"

    override func setUp() async throws {
        try await super.setUp()
        dispatcher = Dispatcher()
        storageManager = MockStorageManager()
        network = MockDiagnosticReadNetwork()
        mockCardReaderService = MockCardReaderService()
        mockCardReaderConfigProvider = MockCommonReaderConfigProviding()
        cardPresentStore = CardPresentPaymentStore(dispatcher: dispatcher,
                                                   storageManager: storageManager,
                                                   network: network,
                                                   cardReaderService: mockCardReaderService,
                                                   cardReaderConfigProvider: mockCardReaderConfigProvider)
    }

    override func tearDown() async throws {
        dispatcher = nil
        storageManager = nil
        network = nil
        mockCardReaderService = nil

        try await super.tearDown()
    }

    // MARK: - CardPresentPaymentAction.startCardReaderDiscovery

    func test_retrievePaymentIntent_action_returns_refreshed_intent_from_service() throws {
        // Given
        let clientSecret = "pi_client_secret"
        let intent = PaymentIntent.fake().copy(status: .succeeded)
        mockCardReaderService.whenRetrievingPaymentIntent(
            thenReturn: Just(intent).setFailureType(to: Error.self).eraseToAnyPublisher()
        )

        // When
        let result: Result<PaymentIntent, Error> = waitFor { promise in
            let action = CardPresentPaymentAction.retrievePaymentIntent(clientSecret: clientSecret, onCompletion: promise)
            self.cardPresentStore.onAction(action)
        }

        // Then
        XCTAssertEqual(try result.get().id, intent.id)
        XCTAssertEqual(mockCardReaderService.retrievedPaymentIntentClientSecret, clientSecret)
    }

    /// Verifies that CardPresentPaymentAction.startCardReaderDiscovery hits the `start` method in the service.
    ///
    func test_start_discovery_action_hits_start_in_service() {
        let action = CardPresentPaymentAction.startCardReaderDiscovery(
            siteID: sampleSiteID,
            discoveryMethod: .bluetoothScan,
            onReaderDiscovered: { _ in }, onError: { _ in })

        cardPresentStore.onAction(action)

        XCTAssertTrue(mockCardReaderService.didHitStart)
    }

    func test_start_discovery_action_returns_data_eventually() {
        let expectation = self.expectation(description: "Readers discovered")

        let action = CardPresentPaymentAction.startCardReaderDiscovery(
            siteID: sampleSiteID,
            discoveryMethod: .bluetoothScan,
            onReaderDiscovered: { _ in
                expectation.fulfill()
            },
            onError: { _ in }
        )

        cardPresentStore.onAction(action)

        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    func test_start_discovery_action_passes_configuration_provider_to_service() {
        let action = CardPresentPaymentAction.startCardReaderDiscovery(siteID: sampleSiteID,
                                                                       discoveryMethod: .bluetoothScan,
                                                                       onReaderDiscovered: { _ in },
                                                                       onError: { _ in })

        cardPresentStore.onAction(action)

        XCTAssertTrue(mockCardReaderService.didReceiveAConfigurationProvider)
    }

    func test_start_discovery_action_passes_discovery_method_to_service() {
        let action = CardPresentPaymentAction.startCardReaderDiscovery(siteID: sampleSiteID,
                                                                       discoveryMethod: .bluetoothScan,
                                                                       onReaderDiscovered: { _ in },
                                                                       onError: { _ in })

        cardPresentStore.onAction(action)

        XCTAssertTrue(mockCardReaderService.didReceiveAConfigurationProvider)
    }

    /// This test is meant to cover the error when there is a failure to fetch
    /// the connection token
    /// We do not have proper error handling for now, but it is in the pipeline
    /// https://github.com/woocommerce/woocommerce-ios/issues/3734
    /// https://github.com/woocommerce/woocommerce-ios/issues/3741
    /// This test will be edited to assert an error was received when
    /// proper error support is implemented.
    func test_start_discovery_action_returns_empty_error_when_token_fetching_fails() {
        let expectation = self.expectation(description: "Empty readers on failure to obtain a connection token")

        network.simulateResponse(requestUrlSuffix: "payments/connection_tokens", filename: "generic_error")

        let action = CardPresentPaymentAction.startCardReaderDiscovery(
            siteID: sampleSiteID,
            discoveryMethod: .bluetoothScan,
            onReaderDiscovered: { discoveredReaders in
                XCTAssertTrue(self.mockCardReaderService.didReceiveAConfigurationProvider)
                if discoveredReaders.isEmpty {
                    expectation.fulfill()
                }
            },
            onError: { _ in }
        )

        cardPresentStore.onAction(action)

        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    func test_cancel_discovery_action_hits_cancel_in_service() {
        let action = CardPresentPaymentAction.cancelCardReaderDiscovery { _ in
            //
        }

        cardPresentStore.onAction(action)

        XCTAssertTrue(mockCardReaderService.didHitCancel)
    }

    /// We are still not handling errors, so we will need a new test here
    /// for the case when cancelation fails, which apparently is a thing
    func test_cancel_discovery_action_publishes_idle_as_new_discovery_status() {
        let expectation = self.expectation(description: "Cancelling discovery published idle as discoveryStatus")

        let action = CardPresentPaymentAction.cancelCardReaderDiscovery { result in
            if result.isSuccess {
                expectation.fulfill()
            }
        }

        cardPresentStore.onAction(action)

        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    func test_cancel_discovery_after_start_rdpchanges_discovery_status_to_idle_eventually() {
        let expectation = self.expectation(description: "Cancelling discovery changes discoveryStatus to idle")

        let startDiscoveryAction = CardPresentPaymentAction.startCardReaderDiscovery(
            siteID: sampleSiteID,
            discoveryMethod: .bluetoothScan,
            onReaderDiscovered: { _ in },
            onError: { _ in })

        cardPresentStore.onAction(startDiscoveryAction)

        let action = CardPresentPaymentAction.cancelCardReaderDiscovery { result in
            print("=== hitting cancellation completion")
            if result.isSuccess {
                expectation.fulfill()
            }
        }

        cardPresentStore.onAction(action)

        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    func test_connect_to_reader_action_updates_returns_provided_reader_on_success() {
        let expectation = self.expectation(description: "Connect to card reader")

        let reader = MockCardReader.bbposChipper2XBT()
        let action = CardPresentPaymentAction.connect(reader: reader) { result in
            switch result {
            case .failure:
                XCTFail()
            case .success(let connectedReader):
                XCTAssertEqual(connectedReader, reader)

                expectation.fulfill()
            }
        }

        cardPresentStore.onAction(action)

        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    func test_disconnect_action_hits_disconnect_in_service() {
        let action = CardPresentPaymentAction.disconnect(onCompletion: { _ in
            //
        })

        cardPresentStore.onAction(action)

        XCTAssertTrue(mockCardReaderService.didHitDisconnect)
    }

    func test_fetchPaymentGatewayAccount_when_gateway_is_requested_then_returns_only_its_mapped_account() throws {
        // Given
        network.simulateResponse(requestUrlSuffix: "payments/accounts", filename: "wcpay-account-complete")
        network.simulateResponse(requestUrlSuffix: "wc_stripe/account/summary", filename: "stripe-account-complete")
        let expectedPaths: [CardPresentPaymentsPlugin: String] = [.wcPay: "payments/accounts", .stripe: "wc_stripe/account/summary"]

        for gateway in CardPresentPaymentsPlugin.allCases {
            // When
            let result = fetchPaymentGatewayAccount(gateway: gateway)

            // Then
            XCTAssertEqual(try result.get(), expectedPaymentGatewayAccount(gatewayID: gateway.gatewayID))
            XCTAssertEqual(requestedPaths().last, expectedPaths[gateway])
        }
        XCTAssertEqual(requestedPaths().count, CardPresentPaymentsPlugin.allCases.count)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.PaymentGatewayAccount.self, matching: nil), 0)
    }

    func test_fetchPaymentGatewayAccount_when_either_gateway_fails_then_forwards_original_error() {
        // Given
        let error = NSError(domain: "PaymentGatewayAccountTests", code: 42)
        network.simulateError(requestUrlSuffix: "payments/accounts", error: error)
        network.simulateError(requestUrlSuffix: "wc_stripe/account/summary", error: error)

        for gateway in CardPresentPaymentsPlugin.allCases {
            // When
            let result = fetchPaymentGatewayAccount(gateway: gateway)

            // Then
            XCTAssertTrue(result.isFailure)
            XCTAssertTrue((result.failure as NSError?) === error)
        }
        XCTAssertEqual(Set(requestedPaths()), ["payments/accounts", "wc_stripe/account/summary"])
    }

    @MainActor
    func test_fetchPaymentGatewayAccount_when_requests_succeed_or_fail_then_preserves_cache_selection_and_reader_context() async throws {
        // Given
        let storedWCPay = Yosemite.PaymentGatewayAccount.fake().copy(siteID: sampleSiteID, gatewayID: WCPayAccount.gatewayID, status: "restricted")
        let storedStripe = Yosemite.PaymentGatewayAccount.fake().copy(siteID: sampleSiteID, gatewayID: StripeAccount.gatewayID, status: "restricted")
        await storageManager.performAndSaveAsync { storage in
            storage.insertNewObject(ofType: Storage.PaymentGatewayAccount.self).update(with: storedWCPay)
            storage.insertNewObject(ofType: Storage.PaymentGatewayAccount.self).update(with: storedStripe)
        }
        cardPresentStore.onAction(CardPresentPaymentAction.use(paymentGatewayAccount: storedStripe))
        mockCardReaderConfigProvider.setContext(siteID: sampleSiteID, remote: StripeRemote(network: network))
        mockCardReaderService.didHitDisconnect = false
        network.simulateResponse(requestUrlSuffix: "payments/accounts", filename: "wcpay-account-complete")
        network.simulateResponse(requestUrlSuffix: "wc_stripe/account/summary", filename: "stripe-account-complete")

        for shouldFail in [false, true] {
            if shouldFail {
                let error = NSError(domain: "PaymentGatewayAccountTests", code: 42)
                network.simulateError(requestUrlSuffix: "payments/accounts", error: error)
                network.simulateError(requestUrlSuffix: "wc_stripe/account/summary", error: error)
            }
            for gateway in CardPresentPaymentsPlugin.allCases {
                // When
                let result: Result<Yosemite.PaymentGatewayAccount, Error> = await withCheckedContinuation { continuation in
                    cardPresentStore.onAction(CardPresentPaymentAction.fetchPaymentGatewayAccount(siteID: sampleSiteID, gateway: gateway) {
                        continuation.resume(returning: $0)
                    })
                }

                // Then
                XCTAssertEqual(result.isFailure, shouldFail)
                XCTAssertEqual(viewStorage.countObjects(ofType: Storage.PaymentGatewayAccount.self, matching: nil), 2)
                XCTAssertEqual(viewStorage.loadPaymentGatewayAccount(siteID: sampleSiteID, gatewayID: WCPayAccount.gatewayID)?.toReadOnly(), storedWCPay)
                XCTAssertEqual(viewStorage.loadPaymentGatewayAccount(siteID: sampleSiteID, gatewayID: StripeAccount.gatewayID)?.toReadOnly(), storedStripe)
                cardPresentStore.onAction(CardPresentPaymentAction.selectedPaymentGatewayAccount { account in
                    XCTAssertEqual(account, storedStripe)
                })
                XCTAssertEqual(mockCardReaderConfigProvider.currentSiteID, sampleSiteID)
                XCTAssertFalse(mockCardReaderService.didHitDisconnect)
                XCTAssertFalse(mockCardReaderService.didHitStart)
            }
        }
    }

    /// Verifies that the PaymentGatewayAccountStore hits the network when loading a WCPay Account and places nothing in storage in case of error.
    ///
    func test_loadAccounts_handles_failure() throws {
        network.simulateResponse(requestUrlSuffix: "payments/accounts",
                                 filename: "generic_error")
        network.simulateResponse(requestUrlSuffix: "wc_stripe/account/summary",
                                 filename: "generic_error")

        // When
        let result = waitFor { promise in
            self.cardPresentStore.onAction(CardPresentPaymentAction.loadAccounts(siteID: self.sampleSiteID, onCompletion: { result in
                promise(result)
            }))
        }

        // Then
        XCTAssertTrue(result.isFailure)

        XCTAssertNil(viewStorage.firstObject(ofType: Storage.PaymentGatewayAccount.self, matching: nil))
    }

    /// Verifies that the PaymentGatewayAccountStore hits the network when loading a WCPay Account, propagates success and upserts the account into storage.
    ///
    func test_loadAccounts_returns_expected_data() throws {
        network.simulateResponse(requestUrlSuffix: "payments/accounts",
                                 filename: "wcpay-account-complete")
        network.simulateResponse(requestUrlSuffix: "wc_stripe/account/summary",
                                 filename: "stripe-account-complete")
        // When
        let result = waitFor { promise in
            self.cardPresentStore.onAction(CardPresentPaymentAction.loadAccounts(siteID: self.sampleSiteID, onCompletion: { result in
                promise(result)
            }))
        }

        // Then
        XCTAssertTrue(result.isSuccess)

        XCTAssert(viewStorage.countObjects(ofType: Storage.PaymentGatewayAccount.self, matching: nil) == 2)

        let storageAccount = viewStorage.loadPaymentGatewayAccount(
            siteID: sampleSiteID,
            gatewayID: WCPayAccount.gatewayID
        )

        XCTAssert(storageAccount?.siteID == sampleSiteID)
        XCTAssert(storageAccount?.gatewayID == WCPayAccount.gatewayID)
        XCTAssert(storageAccount?.status == "complete")
    }

    /// Verifies that loadAccounts succeeds when only WCPay succeeds and Stripe fails.
    ///
    func test_loadAccounts_succeeds_when_only_wcpay_succeeds() throws {
        // Given
        network.simulateResponse(requestUrlSuffix: "payments/accounts",
                                 filename: "wcpay-account-complete")
        network.simulateResponse(requestUrlSuffix: "wc_stripe/account/summary",
                                 filename: "generic_error")

        // When
        let result = waitFor { promise in
            self.cardPresentStore.onAction(CardPresentPaymentAction.loadAccounts(siteID: self.sampleSiteID, onCompletion: { result in
                promise(result)
            }))
        }

        // Then
        XCTAssertTrue(result.isSuccess)

        XCTAssert(viewStorage.countObjects(ofType: Storage.PaymentGatewayAccount.self, matching: nil) == 1)

        let storageAccount = viewStorage.loadPaymentGatewayAccount(
            siteID: sampleSiteID,
            gatewayID: WCPayAccount.gatewayID
        )

        XCTAssert(storageAccount?.siteID == sampleSiteID)
        XCTAssert(storageAccount?.gatewayID == WCPayAccount.gatewayID)
        XCTAssert(storageAccount?.status == "complete")
    }

    /// Verifies that loadAccounts succeeds when only Stripe succeeds and WCPay fails.
    ///
    func test_loadAccounts_succeeds_when_only_stripe_succeeds() throws {
        // Given
        network.simulateResponse(requestUrlSuffix: "payments/accounts",
                                 filename: "generic_error")
        network.simulateResponse(requestUrlSuffix: "wc_stripe/account/summary",
                                 filename: "stripe-account-complete")

        // When
        let result = waitFor { promise in
            self.cardPresentStore.onAction(CardPresentPaymentAction.loadAccounts(siteID: self.sampleSiteID, onCompletion: { result in
                promise(result)
            }))
        }

        // Then
        XCTAssertTrue(result.isSuccess)

        XCTAssert(viewStorage.countObjects(ofType: Storage.PaymentGatewayAccount.self, matching: nil) == 1)

        let storageAccount = viewStorage.loadPaymentGatewayAccount(
            siteID: sampleSiteID,
            gatewayID: StripeAccount.gatewayID
        )

        XCTAssert(storageAccount?.siteID == sampleSiteID)
        XCTAssert(storageAccount?.gatewayID == StripeAccount.gatewayID)
        XCTAssert(storageAccount?.status == "complete")
    }

    /// Verifies that loadAccounts returns an error when both WCPay and Stripe fail.
    ///
    func test_loadAccounts_fails_when_both_wcpay_and_stripe_fail() throws {
        // Given
        network.simulateResponse(requestUrlSuffix: "payments/accounts",
                                 filename: "generic_error")
        network.simulateResponse(requestUrlSuffix: "wc_stripe/account/summary",
                                 filename: "generic_error")
        // When
        let result = waitFor { promise in
            self.cardPresentStore.onAction(CardPresentPaymentAction.loadAccounts(siteID: self.sampleSiteID, onCompletion: { result in
                promise(result)
            }))
        }

        // Then
        XCTAssertTrue(result.isFailure)

        XCTAssertNil(viewStorage.firstObject(ofType: Storage.PaymentGatewayAccount.self, matching: nil))
    }

    func test_loadAccounts_when_only_stripe_gateway_is_requested_then_skips_wcpay_request_and_deletes_stored_wcpay_account() throws {
        // Given
        storageManager.insertSamplePaymentGatewayAccount(readOnlyAccount: .fake().copy(siteID: sampleSiteID, gatewayID: WCPayAccount.gatewayID))
        network.simulateResponse(requestUrlSuffix: "payments/accounts", filename: "wcpay-account-complete")
        network.simulateResponse(requestUrlSuffix: "wc_stripe/account/summary", filename: "stripe-account-complete")

        // When
        let result = loadAccounts(gateways: [.stripe])

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(requestedPaths(), ["wc_stripe/account/summary"])
        XCTAssertNil(viewStorage.loadPaymentGatewayAccount(siteID: sampleSiteID, gatewayID: WCPayAccount.gatewayID))
        XCTAssertNotNil(viewStorage.loadPaymentGatewayAccount(siteID: sampleSiteID, gatewayID: StripeAccount.gatewayID))
    }

    func test_loadAccounts_when_only_wcpay_gateway_is_requested_then_skips_stripe_request_and_deletes_stored_stripe_account() throws {
        // Given
        storageManager.insertSamplePaymentGatewayAccount(readOnlyAccount: .fake().copy(siteID: sampleSiteID, gatewayID: StripeAccount.gatewayID))
        network.simulateResponse(requestUrlSuffix: "payments/accounts", filename: "wcpay-account-complete")
        network.simulateResponse(requestUrlSuffix: "wc_stripe/account/summary", filename: "stripe-account-complete")

        // When
        let result = loadAccounts(gateways: [.wcPay])

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(requestedPaths(), ["payments/accounts"])
        XCTAssertNotNil(viewStorage.loadPaymentGatewayAccount(siteID: sampleSiteID, gatewayID: WCPayAccount.gatewayID))
        XCTAssertNil(viewStorage.loadPaymentGatewayAccount(siteID: sampleSiteID, gatewayID: StripeAccount.gatewayID))
    }

    func test_loadAccounts_when_only_stripe_gateway_is_requested_and_stripe_request_fails_then_returns_failure() throws {
        // Given
        network.simulateResponse(requestUrlSuffix: "payments/accounts", filename: "wcpay-account-complete")
        network.simulateResponse(requestUrlSuffix: "wc_stripe/account/summary", filename: "generic_error")

        // When
        let result = loadAccounts(gateways: [.stripe])

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertNil(viewStorage.firstObject(ofType: Storage.PaymentGatewayAccount.self, matching: nil))
    }

    func test_loadAccounts_when_gateways_are_not_specified_and_stored_plugins_are_stale_then_loads_the_active_wcpay_account() throws {
        // Given the stored plugins still show Stripe as the only active gateway, but the store switched to WooPayments.
        insertPaymentPlugin(.wcPay, active: false)
        insertPaymentPlugin(.stripe, active: true)
        network.simulateResponse(requestUrlSuffix: "payments/accounts", filename: "wcpay-account-complete")
        network.simulateResponse(requestUrlSuffix: "wc_stripe/account/summary", filename: "generic_error")

        // When
        let result = loadAccounts()

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(Set(requestedPaths()), ["payments/accounts", "wc_stripe/account/summary"])
        XCTAssertNotNil(viewStorage.loadPaymentGatewayAccount(siteID: sampleSiteID, gatewayID: WCPayAccount.gatewayID))
    }

    /// Verifies that the store hits the network when fetching a charge, and propagates success.
    ///
    func test_fetchWCPayCharge_returns_expected_data() throws {
        network.simulateResponse(requestUrlSuffix: "payments/charges/\(sampleChargeID)",
                                 filename: "wcpay-charge-card-present")

        let result: Result<Yosemite.WCPayCharge, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction.fetchWCPayCharge(siteID: self.sampleSiteID, chargeID: self.sampleChargeID, onCompletion: { result in
                promise(result)
            })
            cardPresentStore.onAction(action)
        }
        XCTAssertTrue(result.isSuccess)
        let charge = try XCTUnwrap(result).get()
        XCTAssertEqual(charge.id, sampleChargeID)
    }

    func test_fetchWCPayCharge_inserts_charge_in_storage() throws {
        network.simulateResponse(requestUrlSuffix: "payments/charges/\(sampleChargeID)",
                                 filename: "wcpay-charge-card-present")

        let result: Result<Yosemite.WCPayCharge, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction.fetchWCPayCharge(siteID: self.sampleSiteID, chargeID: self.sampleChargeID, onCompletion: { result in
                promise(result)
            })
            cardPresentStore.onAction(action)
        }
        XCTAssertTrue(result.isSuccess)

        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCharge.self, matching: nil) == 1)

        let storageCharge = viewStorage.loadWCPayCharge(siteID: sampleSiteID, chargeID: sampleChargeID)

        XCTAssertEqual(storageCharge?.siteID, sampleSiteID)
        XCTAssertEqual(storageCharge?.chargeID, sampleChargeID)
        XCTAssertEqual(storageCharge?.status, "succeeded")
    }

    func test_fetchWCPayCharge_inserts_card_present_charge_details_in_storage() throws {
        network.simulateResponse(requestUrlSuffix: "payments/charges/\(sampleChargeID)",
                                 filename: "wcpay-charge-card-present")

        let result: Result<Yosemite.WCPayCharge, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction.fetchWCPayCharge(siteID: self.sampleSiteID, chargeID: self.sampleChargeID, onCompletion: { result in
                promise(result)
            })
            cardPresentStore.onAction(action)
        }
        XCTAssertTrue(result.isSuccess)

        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCharge.self, matching: nil) == 1)

        let storageCharge = viewStorage.loadWCPayCharge(siteID: sampleSiteID, chargeID: sampleChargeID)

        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCardPaymentDetails.self, matching: nil) == 0)
        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCardPresentPaymentDetails.self, matching: nil) == 1)
        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCardPresentReceiptDetails.self, matching: nil) == 1)

        let storedDetails = storageCharge?.cardPresentDetails
        XCTAssertEqual(storedDetails?.receipt?.applicationPreferredName, "Stripe Credit")
        XCTAssertEqual(storedDetails?.last4, "9969")
        XCTAssertNil(storageCharge?.cardDetails)
    }

    func test_fetchWCPayCharge_inserts_card_charge_details_in_storage() throws {
        network.simulateResponse(requestUrlSuffix: "payments/charges/\(sampleCardChargeID)",
                                 filename: "wcpay-charge-card")

        let result: Result<Yosemite.WCPayCharge, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction.fetchWCPayCharge(siteID: self.sampleSiteID, chargeID: self.sampleCardChargeID, onCompletion: { result in
                promise(result)
            })
            cardPresentStore.onAction(action)
        }
        XCTAssertTrue(result.isSuccess)

        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCharge.self, matching: nil) == 1)

        let storageCharge = viewStorage.loadWCPayCharge(siteID: sampleSiteID, chargeID: sampleCardChargeID)

        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCardPaymentDetails.self, matching: nil) == 1)
        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCardPresentPaymentDetails.self, matching: nil) == 0)
        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCardPresentReceiptDetails.self, matching: nil) == 0)

        let storedDetails = storageCharge?.cardDetails
        XCTAssertEqual(storedDetails?.last4, "1111")
        XCTAssertNil(storageCharge?.cardPresentDetails)
    }

    func test_fetchWCPayCharge_inserts_interac_present_charge_details_in_storage() throws {
        network.simulateResponse(requestUrlSuffix: "payments/charges/\(sampleInteracChargeID)",
                                 filename: "wcpay-charge-interac-present")

        let result: Result<Yosemite.WCPayCharge, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction.fetchWCPayCharge(siteID: self.sampleSiteID, chargeID: self.sampleInteracChargeID, onCompletion: { result in
                promise(result)
            })
            cardPresentStore.onAction(action)
        }
        XCTAssertTrue(result.isSuccess)

        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCharge.self, matching: nil) == 1)

        let storageCharge = viewStorage.loadWCPayCharge(siteID: sampleSiteID, chargeID: sampleInteracChargeID)

        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCardPaymentDetails.self, matching: nil) == 0)
        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCardPresentPaymentDetails.self, matching: nil) == 1)
        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCardPresentReceiptDetails.self, matching: nil) == 1)

        let storedDetails = storageCharge?.cardPresentDetails
        XCTAssertEqual(storedDetails?.receipt?.applicationPreferredName, "Interac")
        XCTAssertEqual(storedDetails?.last4, "1933")
        XCTAssertNil(storageCharge?.cardDetails)
    }

    /// Verifies that the store hits the network when fetching a charge, and propagates errors.
    ///
    func test_fetchWCPayCharge_returns_error_on_failure() {
        network.simulateResponse(requestUrlSuffix: "payments/charges/\(sampleErrorChargeID)",
                                 filename: "wcpay-charge-error")
        let result: Result<Yosemite.WCPayCharge, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction.fetchWCPayCharge(siteID: self.sampleSiteID, chargeID: self.sampleErrorChargeID, onCompletion: { result in
                promise(result)
            })
            cardPresentStore.onAction(action)
        }
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that the store deletes the charge if it's gone from the remote.
    ///
    func test_fetchWCPayCharge_deletes_existing_charge_on_no_such_charge_failure() {
        let charge = viewStorage.insertNewObject(ofType: Storage.WCPayCharge.self)
        let networkCharge = WCPayCharge.fake().copy(siteID: sampleSiteID, id: sampleErrorChargeID)
        charge.update(with: networkCharge)
        let otherCharge = viewStorage.insertNewObject(ofType: Storage.WCPayCharge.self)
        let otherNetworkCharge = WCPayCharge.fake().copy(siteID: sampleSiteID, id: sampleChargeID)
        otherCharge.update(with: otherNetworkCharge)

        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCharge.self, matching: nil) == 2)

        network.simulateResponse(requestUrlSuffix: "payments/charges/\(sampleErrorChargeID)",
                                 filename: "wcpay-charge-error")
        let _: Result<Yosemite.WCPayCharge, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction.fetchWCPayCharge(siteID: self.sampleSiteID, chargeID: self.sampleErrorChargeID, onCompletion: { result in
                promise(result)
            })
            cardPresentStore.onAction(action)
        }
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.WCPayCharge.self, matching: nil), 1)

        let storageCharge = viewStorage.firstObject(ofType: Storage.WCPayCharge.self)
        XCTAssertEqual(storageCharge, otherCharge)
    }

    /// Verifies that the store deletes the charge if it's gone from the remote.
    ///
    func test_fetchWCPayCharge_deletes_existing_charge_on_no_such_charge_failure_when_using_site_credentials() {
        // Given
        let charge = viewStorage.insertNewObject(ofType: Storage.WCPayCharge.self)
        let networkCharge = WCPayCharge.fake().copy(siteID: sampleSiteID, id: sampleErrorChargeID)
        charge.update(with: networkCharge)
        let otherCharge = viewStorage.insertNewObject(ofType: Storage.WCPayCharge.self)
        let otherNetworkCharge = WCPayCharge.fake().copy(siteID: sampleSiteID, id: sampleChargeID)
        otherCharge.update(with: otherNetworkCharge)

        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCharge.self, matching: nil) == 2)

        let errorResponseData = Loader.contentsOf("wcpay-charge-error-site-credentials")
        network.simulateError(requestUrlSuffix: "payments/charges/\(sampleErrorChargeID)",
                              error: NetworkError.unacceptableStatusCode(statusCode: 500, response: errorResponseData))

        // When
        let _: Result<Yosemite.WCPayCharge, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction.fetchWCPayCharge(siteID: self.sampleSiteID, chargeID: self.sampleErrorChargeID, onCompletion: { result in
                promise(result)
            })
            cardPresentStore.onAction(action)
        }

        // Then
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.WCPayCharge.self, matching: nil), 1)

        let storageCharge = viewStorage.firstObject(ofType: Storage.WCPayCharge.self)
        XCTAssertEqual(storageCharge, otherCharge)
    }

    /// Verifies that the store doesn't delete charges just for any old error.
    ///
    func test_fetchWCPayCharge_does_not_delete_existing_charge_on_unknown_failure() {
        let charge = viewStorage.insertNewObject(ofType: Storage.WCPayCharge.self)
        let networkCharge = WCPayCharge.fake().copy(siteID: sampleSiteID, id: sampleErrorChargeID)
        charge.update(with: networkCharge)
        let otherCharge = viewStorage.insertNewObject(ofType: Storage.WCPayCharge.self)
        let otherNetworkCharge = WCPayCharge.fake().copy(siteID: sampleSiteID, id: sampleChargeID)
        otherCharge.update(with: otherNetworkCharge)

        XCTAssert(viewStorage.countObjects(ofType: Storage.WCPayCharge.self, matching: nil) == 2)

        network.simulateError(requestUrlSuffix: "payments/charges/\(sampleErrorChargeID)",
                              error: DotcomError.unknown(code: "beep", message: "boop", data: nil))

        let _: Result<Yosemite.WCPayCharge, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction.fetchWCPayCharge(siteID: self.sampleSiteID, chargeID: self.sampleErrorChargeID, onCompletion: { result in
                promise(result)
            })
            cardPresentStore.onAction(action)
        }
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.WCPayCharge.self, matching: nil), 2)
    }

    // MARK: - `collectPayment`

    /// Verifies that  only `onProcessingCompletion` is called after card reader finishes capturing payment, since card has to be removed before
    /// `onCompletion` is called.
    ///
    func test_collectPayment_calls_onProcessingCompletion_but_not_onCompletion_after_card_reader_capturePayment_success() {
        // Given
        let intent = paymentIntent(collectedPaymentMethod: .cardPresent(details: cardPresentDetails(brand: .visa)))
        mockCardReaderService.whenCapturingPayment(thenReturn: Just(intent)
            .setFailureType(to: Error.self)
            .eraseToAnyPublisher())
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Future<Void, Never> { _ in
            // Card is not removed.
        })

        // When
        let processedIntent: PaymentIntent = waitFor { [self] promise in
            let action = CardPresentPaymentAction
                .collectPayment(siteID: sampleSiteID,
                                orderID: sampleOrderID,
                                parameters: .init(amount: 2.5, currency: "USD", stripeSmallestCurrencyUnitMultiplier: 100),
                                countryCode: .US,
                                terminalPaymentPreparationEnabled: false) { _ in
                } onProcessingCompletion: { intent in
                    promise(intent)
                } onCompletion: { _ in
                    XCTFail("Payment collection is not complete until the card removal step completes.")
                }
            cardPresentStore.onAction(action)
        }

        // Then
        XCTAssertEqual(processedIntent.id, intent.id)
        XCTAssertEqual(processedIntent.status, intent.status)
    }

    /// Verifies that `onCompletion` is called after card reader finishes capturing payment, then the card is removed successfully
    /// and the site finishes capturing payment.
    ///
    func test_collectPayment_calls_onCompletion_after_card_reader_capturePayment_success_and_card_removal_and_site_capturePayment() throws {
        // Given
        let intent = paymentIntent(collectedPaymentMethod: .cardPresent(details: cardPresentDetails(brand: .visa)))
        mockCardReaderService.whenCapturingPayment(thenReturn: Just(intent)
            .setFailureType(to: Error.self)
            .eraseToAnyPublisher())
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Future<Void, Never> { promise in
            promise(.success(()))
        })
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/capture_terminal_payment",
                                 filename: "wcpay-payment-intent-succeeded")

        // When
        let result: Result<PaymentIntent, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction
                .collectPayment(siteID: sampleSiteID,
                                orderID: sampleOrderID,
                                parameters: .init(amount: 2.5, currency: "USD", stripeSmallestCurrencyUnitMultiplier: 100),
                                countryCode: .US,
                                terminalPaymentPreparationEnabled: false) { _ in
                } onProcessingCompletion: { _ in
                } onCompletion: { result in
                    promise(result)
                }
            cardPresentStore.onAction(action)
        }

        // Then
        let finalIntent = try XCTUnwrap(result.get())
        XCTAssertEqual(finalIntent.id, intent.id)
        XCTAssertEqual(finalIntent.status, intent.status)

        let requestedPaths = network.requestsForResponseData.compactMap { ($0 as? JetpackRequest)?.path }
        XCTAssertEqual(requestedPaths, [
            "payments/orders/\(sampleOrderID)/capture_terminal_payment"
        ])
    }

    func test_collectPayment_when_card_is_reinserted_during_site_capture_then_waits_for_removal_without_recapturing() throws {
        // Given
        let intent = paymentIntent(collectedPaymentMethod: .cardPresent(details: cardPresentDetails(brand: .visa)))
        mockCardReaderService.whenCapturingPayment(thenReturn: Just(intent).setFailureType(to: Error.self).eraseToAnyPublisher())
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Just(()))
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/capture_terminal_payment",
                                 filename: "wcpay-payment-intent-succeeded")
        var removedAgain = false

        // When
        let result: Result<PaymentIntent, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction.collectPayment(
                siteID: sampleSiteID,
                orderID: sampleOrderID,
                parameters: .init(amount: 2.5, currency: "USD", stripeSmallestCurrencyUnitMultiplier: 100),
                countryCode: .US,
                terminalPaymentPreparationEnabled: false,
                onCardReaderMessage: { [self] event in
                    guard event == .cardRemovedAfterClientSidePaymentCapture else { return }
                    mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Just(())
                        .receive(on: DispatchQueue.main)
                        .handleEvents(receiveOutput: { removedAgain = true }))
                },
                onProcessingCompletion: { _ in },
                onCompletion: { result in
                    XCTAssertTrue(removedAgain)
                    promise(result)
                })
            cardPresentStore.onAction(action)
        }

        // Then
        XCTAssertEqual(try result.get().id, intent.id)
        XCTAssertEqual(network.requestsForResponseData.count, 1)
    }

    func test_collectPayment_prepares_au_eftpos_payment_before_site_capturePayment() throws {
        // Given
        let intent = paymentIntent(collectedPaymentMethod: .cardPresent(details: cardPresentDetails(brand: .eftposAu)))
        mockCardReaderService.whenCapturingPayment(thenReturn: Just(intent)
            .setFailureType(to: Error.self)
            .eraseToAnyPublisher())
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Future<Void, Never> { promise in
            promise(.success(()))
        })
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/prepare_terminal_payment",
                                 filename: "wcpay-payment-intent-requires-confirmation")
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/capture_terminal_payment",
                                 filename: "wcpay-payment-intent-succeeded")

        // When
        let result: Result<PaymentIntent, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction
                .collectPayment(siteID: sampleSiteID,
                                orderID: sampleOrderID,
                                parameters: .init(amount: 2.5, currency: "AUD", stripeSmallestCurrencyUnitMultiplier: 100),
                                countryCode: .AU,
                                terminalPaymentPreparationEnabled: true) { _ in
                } onProcessingCompletion: { _ in
                } onCompletion: { result in
                    promise(result)
                }
            cardPresentStore.onAction(action)
        }

        // Then
        let finalIntent = try XCTUnwrap(result.get())
        XCTAssertEqual(finalIntent.id, intent.id)

        let requestedPaths = network.requestsForResponseData.compactMap { ($0 as? JetpackRequest)?.path }
        XCTAssertEqual(requestedPaths, [
            "payments/orders/\(sampleOrderID)/prepare_terminal_payment",
            "payments/orders/\(sampleOrderID)/capture_terminal_payment"
        ])
    }

    func test_collectPayment_prepares_au_card_payment_with_eftpos_available_before_site_capturePayment() throws {
        // Given
        let intent = paymentIntent(collectedPaymentMethod: .cardPresent(details: cardPresentDetails(brand: .visa,
                                                                                                    availableNetworks: [.visa, .eftposAu])))
        mockCardReaderService.whenCapturingPayment(thenReturn: Just(intent)
            .setFailureType(to: Error.self)
            .eraseToAnyPublisher())
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Future<Void, Never> { promise in
            promise(.success(()))
        })
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/prepare_terminal_payment",
                                 filename: "wcpay-payment-intent-requires-confirmation")
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/capture_terminal_payment",
                                 filename: "wcpay-payment-intent-succeeded")

        // When
        let result: Result<PaymentIntent, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction
                .collectPayment(siteID: sampleSiteID,
                                orderID: sampleOrderID,
                                parameters: .init(amount: 2.5, currency: "AUD", stripeSmallestCurrencyUnitMultiplier: 100),
                                countryCode: .AU,
                                terminalPaymentPreparationEnabled: true) { _ in
                } onProcessingCompletion: { _ in
                } onCompletion: { result in
                    promise(result)
                }
            cardPresentStore.onAction(action)
        }

        // Then
        let finalIntent = try XCTUnwrap(result.get())
        XCTAssertEqual(finalIntent.id, intent.id)

        let requestedPaths = network.requestsForResponseData.compactMap { ($0 as? JetpackRequest)?.path }
        XCTAssertEqual(requestedPaths, [
            "payments/orders/\(sampleOrderID)/prepare_terminal_payment",
            "payments/orders/\(sampleOrderID)/capture_terminal_payment"
        ])
    }

    func test_collectPayment_skips_preparing_au_card_payment_when_eftpos_is_not_available() throws {
        // Given
        let intent = paymentIntent(collectedPaymentMethod: .cardPresent(details: cardPresentDetails(brand: .visa,
                                                                                                    availableNetworks: [.visa])))
        mockCardReaderService.whenCapturingPayment(thenReturn: Just(intent)
            .setFailureType(to: Error.self)
            .eraseToAnyPublisher())
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Future<Void, Never> { promise in
            promise(.success(()))
        })
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/capture_terminal_payment",
                                 filename: "wcpay-payment-intent-succeeded")

        // When
        let result: Result<PaymentIntent, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction
                .collectPayment(siteID: sampleSiteID,
                                orderID: sampleOrderID,
                                parameters: .init(amount: 2.5, currency: "AUD", stripeSmallestCurrencyUnitMultiplier: 100),
                                countryCode: .AU,
                                terminalPaymentPreparationEnabled: true) { _ in
                } onProcessingCompletion: { _ in
                } onCompletion: { result in
                    promise(result)
                }
            cardPresentStore.onAction(action)
        }

        // Then
        let finalIntent = try XCTUnwrap(result.get())
        XCTAssertEqual(finalIntent.id, intent.id)

        let requestedPaths = network.requestsForResponseData.compactMap { ($0 as? JetpackRequest)?.path }
        XCTAssertEqual(requestedPaths, [
            "payments/orders/\(sampleOrderID)/capture_terminal_payment"
        ])
    }

    func test_collectPayment_skips_preparing_interac_payment_when_terminal_payment_preparation_is_disabled() throws {
        // Given
        let intent = paymentIntent(collectedPaymentMethod: .interacPresent(details: cardPresentDetails(brand: .interac)))
        mockCardReaderService.whenCapturingPayment(thenReturn: Just(intent)
            .setFailureType(to: Error.self)
            .eraseToAnyPublisher())
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Future<Void, Never> { promise in
            promise(.success(()))
        })
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/capture_terminal_payment",
                                 filename: "wcpay-payment-intent-succeeded")

        // When
        let result: Result<PaymentIntent, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction
                .collectPayment(siteID: sampleSiteID,
                                orderID: sampleOrderID,
                                parameters: .init(amount: 2.5, currency: "CAD", stripeSmallestCurrencyUnitMultiplier: 100),
                                countryCode: .CA,
                                terminalPaymentPreparationEnabled: false) { _ in
                } onProcessingCompletion: { _ in
                } onCompletion: { result in
                    promise(result)
                }
            cardPresentStore.onAction(action)
        }

        // Then
        let finalIntent = try XCTUnwrap(result.get())
        XCTAssertEqual(finalIntent.id, intent.id)

        let requestedPaths = network.requestsForResponseData.compactMap { ($0 as? JetpackRequest)?.path }
        XCTAssertEqual(requestedPaths, [
            "payments/orders/\(sampleOrderID)/capture_terminal_payment"
        ])
    }

    /// Verifies that `onCompletion` is called with an error after card reader finishes capturing payment, the card is removed successfully
    /// but the site fails to capture payment.
    ///
    func test_collectPayment_calls_onCompletion_with_failure_after_card_reader_capturePayment_success_but_site_capturePayment_failure() throws {
        // Given
        let intent = paymentIntent(collectedPaymentMethod: .cardPresent(details: cardPresentDetails(brand: .visa)))
        // Success on client-side processing.
        mockCardReaderService.whenCapturingPayment(thenReturn: Just(intent)
            .setFailureType(to: Error.self)
            .eraseToAnyPublisher())
        // Success on card removal.
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Future<Void, Never> { promise in
            promise(.success(()))
        })
        // Error on server-side processing.
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/capture_terminal_payment", filename: "generic_error")

        // When
        let result: Result<PaymentIntent, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction
                .collectPayment(siteID: sampleSiteID,
                                orderID: sampleOrderID,
                                parameters: .init(amount: 2.5, currency: "USD", stripeSmallestCurrencyUnitMultiplier: 100),
                                countryCode: .US,
                                terminalPaymentPreparationEnabled: false) { _ in
                } onProcessingCompletion: { _ in
                } onCompletion: { result in
                    promise(result)
                }
            cardPresentStore.onAction(action)
        }

        // Then
        let error = try XCTUnwrap(result.failure as? ServerSidePaymentCaptureError)
        guard case .paymentGateway = error else {
            return XCTFail("Unexpected payment gateway error: \(error)")
        }
    }

    func test_collectPayment_calls_onCompletion_with_failure_when_prepare_terminal_payment_fails_before_processing_completion() throws {
        // Given
        let intent = paymentIntent(collectedPaymentMethod: .interacPresent(details: cardPresentDetails(brand: .interac)))
        mockCardReaderService.whenCapturingPayment(thenReturn: Just(intent)
            .setFailureType(to: Error.self)
            .eraseToAnyPublisher())
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Future<Void, Never> { promise in
            promise(.success(()))
        })
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/prepare_terminal_payment",
                                 filename: "generic_error")

        // When
        let result: Result<PaymentIntent, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction
                .collectPayment(siteID: sampleSiteID,
                                orderID: sampleOrderID,
                                parameters: .init(amount: 2.5, currency: "USD", stripeSmallestCurrencyUnitMultiplier: 100),
                                countryCode: .CA,
                                terminalPaymentPreparationEnabled: true) { _ in
                } onProcessingCompletion: { _ in
                    XCTFail("`onProcessingCompletion` should only be called after the payment intent is prepared and confirmed.")
                } onCompletion: { result in
                    promise(result)
                }
            cardPresentStore.onAction(action)
        }

        // Then
        let error = try XCTUnwrap(result.failure as? ServerSidePaymentCaptureError)
        guard case .terminalPaymentPreparation = error else {
            return XCTFail("Unexpected terminal payment preparation error: \(error)")
        }
        XCTAssertFalse(mockCardReaderService.didHitWaitForInsertedCardToBeRemoved)
    }

    func test_collectPayment_when_check_before_charge_passes_then_check_runs_before_terminal_preparation() throws {
        // Given
        mockSuccessfulInteracPayment()
        var requestCountAtCheck: Int?

        // When
        let result = collectInteracPayment(checkBeforeCharge: { [self] in
            requestCountAtCheck = network.requestsForResponseData.count
        })

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(requestCountAtCheck, 0)
        XCTAssertEqual(requestedPaths(), [
            "payments/orders/\(sampleOrderID)/prepare_terminal_payment",
            "payments/orders/\(sampleOrderID)/capture_terminal_payment"
        ])
    }

    func test_collectPayment_when_check_before_charge_fails_then_does_not_prepare_confirm_or_capture() throws {
        // Given
        mockSuccessfulInteracPayment()

        // When
        let result = collectInteracPayment(checkBeforeCharge: { throw CollectOrderPaymentUseCaseError.orderAlreadyPaid },
                                           onProcessingCompletion: { XCTFail("The payment must not be confirmed") })

        // Then
        guard case .orderAlreadyPaid = result.failure as? CollectOrderPaymentUseCaseError else {
            return XCTFail("Unexpected result: \(result)")
        }
        XCTAssertTrue(requestedPaths().isEmpty)
    }

    func test_retryPayment_when_check_before_charge_fails_then_does_not_confirm_or_capture() throws {
        // Given
        mockSuccessfulInteracPayment()

        // When
        let result: Result<PaymentIntent, Error> = waitFor { [self] promise in
            cardPresentStore.onAction(CardPresentPaymentAction.retryPayment(
                siteID: sampleSiteID,
                orderID: sampleOrderID,
                countryCode: .CA,
                terminalPaymentPreparationEnabled: true,
                checkBeforeCharge: { throw CollectOrderPaymentUseCaseError.orderAlreadyPaid },
                onCardReaderMessage: { _ in },
                onProcessingCompletion: { _ in XCTFail("The payment must not be confirmed") },
                onCompletion: { promise($0) }))
        }

        // Then
        guard case .orderAlreadyPaid = result.failure as? CollectOrderPaymentUseCaseError else {
            return XCTFail("Unexpected result: \(result)")
        }
        XCTAssertTrue(requestedPaths().isEmpty)
    }

    private func mockSuccessfulInteracPayment() {
        let intent = paymentIntent(collectedPaymentMethod: .interacPresent(details: cardPresentDetails(brand: .interac)))
        mockCardReaderService.whenCapturingPayment(thenReturn: Just(intent).setFailureType(to: Error.self).eraseToAnyPublisher())
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Just(()))
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/prepare_terminal_payment",
                                 filename: "wcpay-payment-intent-requires-confirmation")
        network.simulateResponse(requestUrlSuffix: "payments/orders/\(sampleOrderID)/capture_terminal_payment",
                                 filename: "wcpay-payment-intent-succeeded")
    }

    private func collectInteracPayment(checkBeforeCharge: @escaping @MainActor () async throws -> Void,
                                       onProcessingCompletion: @escaping () -> Void = {}) -> Result<PaymentIntent, Error> {
        waitFor { [self] promise in
            cardPresentStore.onAction(CardPresentPaymentAction.collectPayment(
                siteID: sampleSiteID,
                orderID: sampleOrderID,
                parameters: .init(amount: 2.5, currency: "CAD", stripeSmallestCurrencyUnitMultiplier: 100),
                countryCode: .CA,
                terminalPaymentPreparationEnabled: true,
                checkBeforeCharge: checkBeforeCharge,
                onCardReaderMessage: { _ in },
                onProcessingCompletion: { _ in onProcessingCompletion() },
                onCompletion: { promise($0) }))
        }
    }

    /// Verifies that `CardReaderEvent.cardRemovedAfterPaymentCapture` is sent after card reader finishes capturing payment, the card is removed successfully
    /// and before the site captures payment.
    ///
    func test_collectPayment_sends_cardRemovedAfterPaymentCapture_event_after_card_removal_and_before_site_capturePayment_completion() {
        // Given
        let intent = paymentIntent(collectedPaymentMethod: .cardPresent(details: cardPresentDetails(brand: .visa)))
        // Success on client-side processing.
        mockCardReaderService.whenCapturingPayment(thenReturn: Just(intent)
            .setFailureType(to: Error.self)
            .eraseToAnyPublisher())
        // Success on card removal.
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Future<Void, Never> { promise in
            promise(.success(()))
        })
        // No mock response on the network call to `payments/orders/\(sampleOrderID)/capture_terminal_payment`.

        // When
        var cardReaderEvents: [CardReaderEvent] = []
        let _: Void = waitFor { promise in
            let action = CardPresentPaymentAction
                .collectPayment(siteID: self.sampleSiteID,
                                orderID: self.sampleOrderID,
                                parameters: .init(amount: 2.5, currency: "USD", stripeSmallestCurrencyUnitMultiplier: 100),
                                countryCode: .US,
                                terminalPaymentPreparationEnabled: false) { cardReaderEvent in
                    cardReaderEvents.append(cardReaderEvent)
                    if cardReaderEvent == .cardRemovedAfterClientSidePaymentCapture {
                        promise(())
                    }
                } onProcessingCompletion: { _ in
                } onCompletion: { _ in
                }
            self.cardPresentStore.onAction(action)
        }

        // Then
        // Only `cardRemovedAfterPaymentCapture` is sent from `CardPresentPaymentStore` while other events in production
        // are sent from `StripeCardReaderService` which is mocked here.
        XCTAssertEqual(cardReaderEvents, [.cardRemovedAfterClientSidePaymentCapture])
    }

    /// Verifies that after card reader finishes capturing payment with an error, `onCompletion` is called with a failure result
    /// and `onProcessingCompletion` is not called. Card removal is not necessary since the previous step already fails.
    ///
    func test_collectPayment_calls_onCompletion_but_not_onProcessingCompletion_after_card_reader_capturePayment_failure() throws {
        // Given
        let error = UnderlyingError.readerBusy
        mockCardReaderService.whenCapturingPayment(thenReturn: Fail<PaymentIntent, Error>(error: error)
            .eraseToAnyPublisher())
        mockCardReaderService.whenWaitForInsertedCardToBeRemoved(thenReturn: Future<Void, Never> { _ in
            // Card is not removed.
        })

        // When
        let result: Result<PaymentIntent, Error> = waitFor { [self] promise in
            let action = CardPresentPaymentAction
                .collectPayment(siteID: sampleSiteID,
                                orderID: sampleOrderID,
                                parameters: .init(amount: 2.5, currency: "USD", stripeSmallestCurrencyUnitMultiplier: 100),
                                countryCode: .US,
                                terminalPaymentPreparationEnabled: false) { _ in
                } onProcessingCompletion: { _ in
                    XCTFail("`onProcessingCompletion` should only be called when payment capture succeeds.")
                } onCompletion: { result in
                    promise(result)
                }
            cardPresentStore.onAction(action)
        }

        // Then
        let errorFromResult = try XCTUnwrap(result.failure)
        XCTAssertEqual(errorFromResult as? UnderlyingError, error)
    }

    func test_cancelPayment_keeps_payment_subscription_alive_when_reader_cancellation_fails() throws {
        // Given
        let capturePaymentSubject = PassthroughSubject<PaymentIntent, Error>()
        let cancellationError = UnderlyingError.readerBusy
        let paymentError = UnderlyingError.commandNotAllowed
        mockCardReaderService.whenCapturingPayment(thenReturn: capturePaymentSubject.eraseToAnyPublisher())
        mockCardReaderService.whenCancelingPaymentIntent(thenReturn: Future { promise in
            promise(.failure(cancellationError))
        })

        let paymentCompleted = expectation(description: "Ongoing payment publisher remains subscribed")
        var receivedPaymentError: Error?
        let collectAction = CardPresentPaymentAction.collectPayment(
            siteID: sampleSiteID,
            orderID: sampleOrderID,
            parameters: .init(amount: 2.5, currency: "USD", stripeSmallestCurrencyUnitMultiplier: 100),
            countryCode: .US,
            terminalPaymentPreparationEnabled: false,
            onCardReaderMessage: { _ in },
            onProcessingCompletion: { _ in },
            onCompletion: { result in
                receivedPaymentError = result.failure
                paymentCompleted.fulfill()
            })
        cardPresentStore.onAction(collectAction)

        // When
        let cancellationResult: Result<Void, Error> = waitFor { promise in
            self.cardPresentStore.onAction(CardPresentPaymentAction.cancelPayment(onCompletion: promise))
        }
        capturePaymentSubject.send(completion: .failure(paymentError))
        wait(for: [paymentCompleted], timeout: Constants.expectationTimeout)

        // Then
        XCTAssertEqual(cancellationResult.failure as? UnderlyingError, cancellationError)
        XCTAssertEqual(receivedPaymentError as? UnderlyingError, paymentError)
    }

    func test_selectedPaymentGatewayAccount_when_sent_use_before_then_returns_the_same_account() {
        // Given
        let account = PaymentGatewayAccount.fake()
        cardPresentStore.onAction(CardPresentPaymentAction.use(paymentGatewayAccount: account))

        let result = waitFor { promise in
            self.cardPresentStore.onAction(CardPresentPaymentAction.selectedPaymentGatewayAccount(onCompletion: { selectedAccount in
                promise(selectedAccount)
            }))
        }

        // Then
        XCTAssertEqual(result, account)
    }

    func test_checkDeviceSupport_action_passes_configuration_provider_to_service() {
        let action = CardPresentPaymentAction.checkDeviceSupport(siteID: sampleSiteID,
                                                                 cardReaderType: .tapToPay,
                                                                 discoveryMethod: .tapToPay,
                                                                 minimumOperatingSystemVersionOverride: nil,
                                                                 onCompletion: { _ in })

        cardPresentStore.onAction(action)

        XCTAssertNotNil(mockCardReaderService.spyCheckSupportConfigProvider)
    }

    func test_checkDeviceSupport_action_passes_reader_type_and_discovery_method_to_service() {
        let action = CardPresentPaymentAction.checkDeviceSupport(siteID: sampleSiteID,
                                                                 cardReaderType: .chipper,
                                                                 discoveryMethod: .bluetoothScan,
                                                                 minimumOperatingSystemVersionOverride: nil,
                                                                 onCompletion: { _ in })

        cardPresentStore.onAction(action)

        assertEqual(.bluetoothScan, mockCardReaderService.spyCheckSupportDiscoveryMethod)
        assertEqual(.chipper, mockCardReaderService.spyCheckSupportCardReaderType)
    }

    func test_checkDeviceSupport_action_passes_operating_system_override_version_to_service() {
        let expectedVersion = OperatingSystemVersion(majorVersion: 18, minorVersion: 0, patchVersion: 1)
        let action = CardPresentPaymentAction.checkDeviceSupport(
            siteID: sampleSiteID,
            cardReaderType: .tapToPay,
            discoveryMethod: .tapToPay,
            minimumOperatingSystemVersionOverride: expectedVersion,
            onCompletion: { _ in })

        cardPresentStore.onAction(action)

        XCTAssertNotNil(mockCardReaderService.spyCheckSupportMinimumOperatingSystemVersionOverride)
    }

    // MARK: - CardPresentPaymentAction.observeCardReaderReconnectionState

    func test_observeCardReaderReconnectionState_returns_publisher() {
        let expectation = self.expectation(description: "Reconnection state publisher received")

        let action = CardPresentPaymentAction.observeCardReaderReconnectionState { publisher in
            XCTAssertNotNil(publisher)
            expectation.fulfill()
        }

        cardPresentStore.onAction(action)

        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    func test_observeCardReaderReconnectionState_emits_reconnecting_state() {
        let expectation = self.expectation(description: "Reconnecting state received")

        let reader = MockCardReader.bbposChipper2XBT()

        let action = CardPresentPaymentAction.observeCardReaderReconnectionState { [weak self] publisher in
            let cancellable = publisher
                .dropFirst() // Skip initial .idle
                .sink { state in
                    if case .reconnecting(let reconnectingReader) = state {
                        XCTAssertEqual(reconnectingReader.serial, reader.serial)
                        expectation.fulfill()
                    }
                }
            // Simulate reconnection started
            self?.mockCardReaderService.simulateReconnectionStarted(reader: reader)
            _ = cancellable
        }

        cardPresentStore.onAction(action)

        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    func test_observeCardReaderReconnectionState_emits_succeeded_state() {
        let expectation = self.expectation(description: "Reconnection succeeded state received")

        let reader = MockCardReader.bbposChipper2XBT()

        let action = CardPresentPaymentAction.observeCardReaderReconnectionState { [weak self] publisher in
            let cancellable = publisher
                .dropFirst() // Skip initial .idle
                .sink { state in
                    if case .succeeded(let reconnectedReader) = state {
                        XCTAssertEqual(reconnectedReader.serial, reader.serial)
                        expectation.fulfill()
                    }
                }
            // Simulate reconnection succeeded
            self?.mockCardReaderService.simulateReconnectionSucceeded(reader: reader)
            _ = cancellable
        }

        cardPresentStore.onAction(action)

        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    func test_observeCardReaderReconnectionState_emits_failed_state() {
        let expectation = self.expectation(description: "Reconnection failed state received")

        let reader = MockCardReader.bbposChipper2XBT()

        let action = CardPresentPaymentAction.observeCardReaderReconnectionState { [weak self] publisher in
            let cancellable = publisher
                .dropFirst() // Skip initial .idle
                .sink { state in
                    if case .failed(let failedReader) = state {
                        XCTAssertEqual(failedReader.serial, reader.serial)
                        expectation.fulfill()
                    }
                }
            // Simulate reconnection failed
            self?.mockCardReaderService.simulateReconnectionFailed(reader: reader)
            _ = cancellable
        }

        cardPresentStore.onAction(action)

        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    // MARK: - CardPresentPaymentAction.cancelReconnection

    func test_cancelReconnection_action_hits_cancelReconnection_in_service() {
        let expectation = self.expectation(description: "Cancel reconnection completed")

        let action = CardPresentPaymentAction.cancelReconnection { result in
            XCTAssertTrue(result.isSuccess)
            expectation.fulfill()
        }

        cardPresentStore.onAction(action)

        wait(for: [expectation], timeout: Constants.expectationTimeout)
        XCTAssertTrue(mockCardReaderService.didHitCancelReconnection)
    }

    // MARK: - CardPresentPaymentAction.reset

    func test_reset_clears_config_provider_context() {
        // Given
        mockCardReaderConfigProvider.setContext(siteID: sampleSiteID, remote: WCPayRemote(network: network))
        XCTAssertNotNil(mockCardReaderConfigProvider.currentSiteID)

        // When
        let action = CardPresentPaymentAction.reset(onCompletion: {})
        cardPresentStore.onAction(action)

        // Then
        XCTAssertTrue(mockCardReaderConfigProvider.didResetContext)
        XCTAssertNil(mockCardReaderConfigProvider.currentSiteID)
    }

    func test_reset_disconnects_card_reader() {
        // When
        let action = CardPresentPaymentAction.reset(onCompletion: {})
        cardPresentStore.onAction(action)

        // Then
        XCTAssertTrue(mockCardReaderService.didHitDisconnect)
    }

    func test_use_paymentGatewayAccount_when_account_changes_then_resets_config_provider() {
        // Given
        let accountA = PaymentGatewayAccount.fake().copy(siteID: 111)
        let accountB = PaymentGatewayAccount.fake().copy(siteID: 222)
        cardPresentStore.onAction(CardPresentPaymentAction.use(paymentGatewayAccount: accountA))
        mockCardReaderConfigProvider.setContext(siteID: 111, remote: WCPayRemote(network: network))
        XCTAssertNotNil(mockCardReaderConfigProvider.currentSiteID)

        // When
        cardPresentStore.onAction(CardPresentPaymentAction.use(paymentGatewayAccount: accountB))

        // Then
        XCTAssertNil(mockCardReaderConfigProvider.currentSiteID)
    }
}

private extension CardPresentPaymentStoreTests {
    func fetchPaymentGatewayAccount(gateway: CardPresentPaymentsPlugin) -> Result<Yosemite.PaymentGatewayAccount, Error> {
        waitFor { promise in
            self.cardPresentStore.onAction(CardPresentPaymentAction.fetchPaymentGatewayAccount(siteID: self.sampleSiteID,
                                                                                               gateway: gateway,
                                                                                               onCompletion: promise))
        }
    }

    func expectedPaymentGatewayAccount(gatewayID: String) -> Yosemite.PaymentGatewayAccount {
        .fake().copy(siteID: sampleSiteID,
                     gatewayID: gatewayID,
                     status: "complete",
                     hasPendingRequirements: false,
                     hasOverdueRequirements: false,
                     currentDeadline: nil,
                     statementDescriptor: "MY.FANCY.US.STORE",
                     defaultCurrency: "usd",
                     supportedCurrencies: ["usd"],
                     country: "US",
                     isCardPresentEligible: true,
                     isLive: true,
                     isInTestMode: false)
    }

    func insertPaymentPlugin(_ plugin: CardPresentPaymentsPlugin, active: Bool) {
        let systemPlugin = SystemPlugin.fake().copy(siteID: sampleSiteID,
                                                    plugin: plugin.fileNameWithPathExtension + ".php",
                                                    active: active)
        storageManager.insertSampleSystemPlugin(readOnlySystemPlugin: systemPlugin)
    }

    func loadAccounts(gateways: [CardPresentPaymentsPlugin] = CardPresentPaymentsPlugin.allCases) -> Result<Void, Error> {
        waitFor { promise in
            self.cardPresentStore.onAction(CardPresentPaymentAction.loadAccounts(siteID: self.sampleSiteID, gateways: gateways, onCompletion: promise))
        }
    }

    func requestedPaths() -> [String] {
        network.requestsForResponseData.compactMap { ($0.originalResponseRequest as? JetpackRequest)?.path }
    }

    func paymentIntent(collectedPaymentMethod: PaymentMethod?) -> PaymentIntent {
        PaymentIntent.fake().copy(collectedPaymentMethod: collectedPaymentMethod)
    }

    func cardPresentDetails(brand: CardBrand, availableNetworks: [CardBrand]? = nil) -> CardPresentTransactionDetails {
        CardPresentTransactionDetails(last4: "1234",
                                      expMonth: 12,
                                      expYear: 2030,
                                      cardholderName: nil,
                                      brand: brand,
                                      availableNetworks: availableNetworks,
                                      generatedCard: nil,
                                      receipt: nil,
                                      emvAuthData: nil,
                                      wallet: nil,
                                      network: nil)
    }
}
