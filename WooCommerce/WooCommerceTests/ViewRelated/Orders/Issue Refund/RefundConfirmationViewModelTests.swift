import XCTest

@testable import WooCommerce
import WooFoundation
import Yosemite
import enum NetworkingCore.DotcomError

/// Tests for `RefundConfirmationViewModel`.
final class RefundConfirmationViewModelTests: XCTestCase {

    private var analyticsProvider: MockAnalyticsProvider!
    private var analytics: WooAnalytics!

    override func setUp() {
        super.setUp()
        analyticsProvider = MockAnalyticsProvider()
        analytics = WooAnalytics(analyticsProvider: analyticsProvider)
    }

    override func tearDown() {
        super.tearDown()
        analytics = nil
        analyticsProvider = nil
    }

    func test_sections_includes_a_previously_refunded_row() throws {
        // Given
        let currencySettings = CurrencySettings(currencyCode: .USD,
                                                currencyPosition: .left,
                                                thousandSeparator: ",",
                                                decimalSeparator: ".",
                                                numberOfDecimals: 4)

        let refundItems = [
            OrderRefundCondensed(refundID: 0, reason: nil, total: "-1.6719"),
            OrderRefundCondensed(refundID: 0, reason: nil, total: "-78.56"),
            OrderRefundCondensed(refundID: 0, reason: nil, total: "-67"),
        ]
        let order = MockOrders().empty().copy(refunds: refundItems)

        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "0.0",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: nil,
                                                          paymentGatewayAccount: nil)

        let viewModel = RefundConfirmationViewModel(details: details, currencySettings: currencySettings)

        // When
        // We expect the Previously Refunded row to be the first item.
        let previouslyRefundedRow = try XCTUnwrap(viewModel.sections.first?.rows.first as? RefundConfirmationViewModel.TwoColumnRow)

        // Then
        XCTAssertEqual(previouslyRefundedRow.value, "$147.2319")
    }

    func test_refund_amount_is_properly_formatted_with_currency() throws {
        // Given
        let currencySettings = CurrencySettings(currencyCode: .USD,
                                                currencyPosition: .left,
                                                thousandSeparator: ",",
                                                decimalSeparator: ".",
                                                numberOfDecimals: 2)

        let order = MockOrders().empty()
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "130.3473",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: nil,
                                                          paymentGatewayAccount: nil)

        // When
        let viewModel = RefundConfirmationViewModel(details: details, currencySettings: currencySettings)

        // Then
        XCTAssertEqual(viewModel.refundAmount, "$130.35")
    }

    func test_viewModel_has_automatic_refundVia_values_when_using_a_gateway_that_support_refunds() throws {
        // Given
        let order = MockOrders().empty().copy(paymentMethodID: "stripe", paymentMethodTitle: "Stripe")
        let gateway = PaymentGateway.fake().copy(siteID: 123, gatewayID: "stripe", title: "Stripe", description: "", enabled: true, features: [.refunds])
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: gateway,
                                                          paymentGatewayAccount: nil)

        // When
        let viewModel = RefundConfirmationViewModel(details: details)

        // We expect the Refund Via row to be the last item in the last row.
        let row = try XCTUnwrap(viewModel.sections.last?.rows.last as? RefundConfirmationViewModel.SimpleTextRow)

        // Then
        XCTAssertEqual(row.text, order.paymentMethodTitle)
        XCTAssertEqual(viewModel.refundActionTitle, "Refund")
        XCTAssertEqual(viewModel.refundConfirmationTitle, "Refund \(viewModel.refundAmount)")
        XCTAssertEqual(viewModel.refundConfirmationMessage, "Are you sure you want to issue a refund? This can't be undone.")
    }

    func test_viewModel_includes_card_details_in_refundVia_values_when_charge_is_available() throws {
        // Given
        let order = MockOrders().empty().copy(paymentMethodID: "stripe", paymentMethodTitle: "Stripe")
        let paymentMethodDetails = WCPayCardPresentPaymentDetails(brand: .mastercard, last4: "6292", funding: .credit, receipt: .fake())
        let charge = WCPayCharge.fake().copy(paymentMethodDetails: .cardPresent(details: paymentMethodDetails))
        let gateway = PaymentGateway.fake().copy(siteID: 123, gatewayID: "stripe", title: "Stripe", description: "", enabled: true, features: [.refunds])
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: charge,
                                                          amount: "",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: gateway,
                                                          paymentGatewayAccount: nil)

        // When
        let viewModel = RefundConfirmationViewModel(details: details)

        // We expect the Refund Via row to be the last item in the last row.
        let row = try XCTUnwrap(viewModel.sections.last?.rows.last as? RefundConfirmationViewModel.PaymentDetailsRow)

        // Then
        XCTAssertEqual(row.paymentGateway, order.paymentMethodTitle)
        let paymentMethodDescription = try XCTUnwrap(row.paymentMethodDescription)
        XCTAssert(paymentMethodDescription.contains("Mastercard"))
        XCTAssert(paymentMethodDescription.contains("6292"))
        XCTAssertNotNil(row.cardIcon)
    }

    func test_refund_summary_when_named_gateway_does_not_advertise_refunds_then_shows_manual_refund_warning() throws {
        // Given
        let title = "Credit Card - Authorize.net"
        let order = MockOrders().empty().copy(paymentMethodID: "anet", paymentMethodTitle: title)
        let gateway = PaymentGateway.fake().copy(gatewayID: "anet", title: title, enabled: true, features: [.products])

        // When
        let viewModel = makeViewModel(order: order, gateway: gateway)

        // Then
        let row = try XCTUnwrap(viewModel.sections.last?.rows.last as? RefundConfirmationViewModel.TitleAndBodyRow)
        XCTAssertEqual(row.title, "Manual refund via Credit Card - Authorize.net")
        XCTAssertEqual(row.body, "If you still owe a refund, complete it outside the app using the original payment method.")
        XCTAssertEqual(viewModel.refundActionTitle, "Record refund")
        XCTAssertEqual(viewModel.refundConfirmationTitle, "Record refund of \(viewModel.refundAmount)?")
        XCTAssertEqual(viewModel.refundConfirmationMessage, "WooCommerce will save the refund on this order. No money will be sent to the customer.")
    }

    func test_refund_summary_when_gateway_is_missing_then_shows_manual_refund_warning() throws {
        for (id, title) in [("anet", "Credit Card - Authorize.net"), ("other", "Order marked as paid")] {
            // Given
            let order = MockOrders().empty().copy(paymentMethodID: id, paymentMethodTitle: title)

            // When
            let viewModel = makeViewModel(order: order)

            // Then
            let row = try XCTUnwrap(viewModel.sections.last?.rows.last as? RefundConfirmationViewModel.TitleAndBodyRow, id)
            XCTAssertEqual(row.title, "Manual Refund", id)
            XCTAssertEqual(row.body, "If you still owe a refund, complete it outside the app using the original payment method.", id)
            XCTAssertEqual(viewModel.refundActionTitle, "Record refund", id)
        }
    }

    func test_refund_summary_when_payment_is_cash_then_shows_payment_title_and_standard_confirmation() throws {
        for (id, title) in [("cod", "Cash on delivery"), ("bacs", "Direct bank transfer"), ("cheque", "Check payments")] {
            // Given
            let order = MockOrders().empty().copy(paymentMethodID: id, paymentMethodTitle: title)
            let gateway = PaymentGateway.fake().copy(gatewayID: id, title: title, enabled: true, features: [.products])

            // When
            let viewModel = makeViewModel(order: order, gateway: gateway)

            // Then
            let row = try XCTUnwrap(viewModel.sections.last?.rows.last as? RefundConfirmationViewModel.SimpleTextRow, id)
            XCTAssertEqual(row.text, title)
            XCTAssertEqual(viewModel.refundActionTitle, "Refund", id)
            XCTAssertEqual(viewModel.refundConfirmationTitle, "Refund \(viewModel.refundAmount)", id)
            XCTAssertEqual(viewModel.refundConfirmationMessage, "Are you sure you want to issue a refund? This can't be undone.", id)
        }
    }

    func test_refund_summary_when_interac_gateway_is_missing_then_shows_card_details() throws {
        // Given
        let order = MockOrders().empty().copy(paymentMethodID: "stripe", paymentMethodTitle: "Interac")
        let charge = WCPayCharge.fake().copy(paymentMethodDetails: .interacPresent(
            details: .init(brand: .visa, last4: "9969", funding: .credit, receipt: .fake())
        ))

        // When
        let viewModel = makeViewModel(order: order, charge: charge)

        // Then
        let row = try XCTUnwrap(viewModel.sections.last?.rows.last as? RefundConfirmationViewModel.PaymentDetailsRow)
        XCTAssertEqual(row.paymentGateway, order.paymentMethodTitle)
        XCTAssertTrue(row.paymentMethodDescription.contains("9969"))
        XCTAssertEqual(viewModel.refundActionTitle, "Refund")
    }

    private func makeViewModel(order: Order, gateway: PaymentGateway? = nil, charge: WCPayCharge? = nil) -> RefundConfirmationViewModel {
        RefundConfirmationViewModel(details: .init(order: order,
                                                   charge: charge,
                                                   amount: "100.00",
                                                   refundsShipping: false,
                                                   refundsFees: false,
                                                   items: [],
                                                   paymentGateway: gateway,
                                                   paymentGatewayAccount: nil))
    }

    @MainActor
    func test_view_model_submits_refund_and_completes_successfully() throws {
        // Given
        let order = MockOrders().empty()
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "100.0",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: nil,
                                                          paymentGatewayAccount: nil)
        let dispatcher = MockStoresManager(sessionManager: .testingInstance)
        dispatcher.whenReceivingAction(ofType: RefundAction.self) { action in
            switch action {
            case let .fetchRefunds(_, _, onCompletion):
                onCompletion(.success([]))
            case let .createRefund(_, _, _, onCompletion):
                onCompletion(MockRefunds.sampleRefund(), nil)
            default:
                break
            }
        }
        dispatcher.whenReceivingAction(ofType: OrderAction.self) { action in
            if case let .retrieveOrder(_, _, onCompletion) = action {
                onCompletion(order, nil)
            }
        }

        // When
        let viewModel = RefundConfirmationViewModel(details: details, actionProcessor: dispatcher)
        let result = waitFor { promise in
            viewModel.submit(rootViewController: .init(),
                             showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
    }

    @MainActor
    func test_view_model_submits_refund_and_updates_order() throws {
        // Given
        let order = MockOrders().empty()
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "100.0",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: nil,
                                                          paymentGatewayAccount: nil)
        let dispatcher = MockStoresManager(sessionManager: .testingInstance)
        dispatcher.whenReceivingAction(ofType: RefundAction.self) { action in
            switch action {
            case let .fetchRefunds(_, _, onCompletion):
                onCompletion(.success([]))
            case let .createRefund(_, _, _, onCompletion):
                onCompletion(MockRefunds.sampleRefund(), nil)
            default:
                break
            }
        }

        let viewModel = RefundConfirmationViewModel(details: details, actionProcessor: dispatcher)

        // When
        let orderUpdated: Bool = waitFor { promise in
            // Capture order updated value
            dispatcher.whenReceivingAction(ofType: OrderAction.self) { action in
                if case let .retrieveOrder(_, _, onCompletion) = action {
                    onCompletion(order, nil)
                    promise(true)
                }
            }

            // Submit refund
            viewModel.submit(rootViewController: .init(),
                             showInProgressUI: {},
                             onCompletion: { _ in })
        }

        // Then
        XCTAssertTrue(orderUpdated)
    }

    @MainActor
    func test_submit_when_the_store_has_a_refund_the_order_does_not_include_then_reloads_order_and_refunds_and_reports_error() {
        // Given
        let order = Order.fake().copy(siteID: 1, orderID: 2)
        let reloadedOrder = order.copy(refunds: [OrderRefundCondensed(refundID: 10, reason: nil, total: "-10.00")])
        let dispatcher = MockStoresManager(sessionManager: .testingInstance)
        var createCount = 0
        var retrievedRefundIDs: [Int64] = []
        dispatcher.whenReceivingAction(ofType: RefundAction.self) { action in
            switch action {
            case let .fetchRefunds(_, _, onCompletion):
                onCompletion(.success([Refund.fake().copy(refundID: 10)]))
            case let .retrieveRefunds(_, _, refundIDs, _, onCompletion):
                retrievedRefundIDs = refundIDs
                onCompletion(nil)
            case .createRefund:
                createCount += 1
            default:
                break
            }
        }
        dispatcher.whenReceivingAction(ofType: OrderAction.self) { action in
            if case let .retrieveOrderRemotely(_, _, onCompletion) = action {
                onCompletion(.success(reloadedOrder))
            }
        }
        let viewModel = RefundConfirmationViewModel(details: .init(order: order,
                                                                   charge: nil,
                                                                   amount: "10",
                                                                   refundsShipping: false,
                                                                   refundsFees: false,
                                                                   items: [],
                                                                   paymentGateway: nil,
                                                                   paymentGatewayAccount: nil),
                                                    actionProcessor: dispatcher)

        // When
        let result = waitFor { promise in
            viewModel.submit(rootViewController: .init(), showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertEqual(result.failure as? RefundOutcomeError, .orderOutdated)
        XCTAssertEqual(retrievedRefundIDs, [10])
        XCTAssertEqual(createCount, 0)
    }

    @MainActor
    func test_view_model_submits_refund_with_automatic_refund_enabled() throws {
        // Given
        let order = MockOrders().empty().copy(paymentMethodID: "stripe", paymentMethodTitle: "Stripe")
        let gateway = PaymentGateway.fake().copy(siteID: 123,
                                                 gatewayID: "stripe",
                                                 title: "Stripe",
                                                 description: "",
                                                 enabled: true,
                                                 features: [.refunds])
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "100.0",
                                                          refundsShipping: true,
                                                          refundsFees: true,
                                                          items: [],
                                                          paymentGateway: gateway,
                                                          paymentGatewayAccount: nil)
        let dispatcher = MockStoresManager(sessionManager: .testingInstance)

        // When
        let viewModel = RefundConfirmationViewModel(details: details, actionProcessor: dispatcher)
        let refund: Refund = waitFor { promise in
            dispatcher.whenReceivingAction(ofType: RefundAction.self) { action in
                switch action {
                case let .fetchRefunds(_, _, onCompletion):
                    onCompletion(.success([]))
                case let .createRefund(_, _, refund, onCompletion):
                    promise(refund)
                    onCompletion(refund, nil)
                default:
                    break
                }
            }
            viewModel.submit(rootViewController: .init(),
                             showInProgressUI: {},
                             onCompletion: { _ in })
        }


        // Then
        let wasAutomated = try XCTUnwrap(refund.createAutomated)
        XCTAssertTrue(wasAutomated)
    }

    @MainActor
    func test_view_model_submits_refund_with_automatic_refund_disabled() throws {
        // Given
        let order = MockOrders().empty().copy(paymentMethodID: "stripe", paymentMethodTitle: "Stripe")
        let gateway = PaymentGateway.fake().copy(siteID: 123,
                                                 gatewayID: "stripe",
                                                 title: "Stripe",
                                                 description: "",
                                                 enabled: true,
                                                 features: [.products])
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "100.0",
                                                          refundsShipping: true,
                                                          refundsFees: true,
                                                          items: [],
                                                          paymentGateway: gateway,
                                                          paymentGatewayAccount: nil)
        let dispatcher = MockStoresManager(sessionManager: .testingInstance)

        // When
        let viewModel = RefundConfirmationViewModel(details: details, actionProcessor: dispatcher)
        let refund: Refund = waitFor { promise in
            dispatcher.whenReceivingAction(ofType: RefundAction.self) { action in
                switch action {
                case let .fetchRefunds(_, _, onCompletion):
                    onCompletion(.success([]))
                case let .createRefund(_, _, refund, onCompletion):
                    promise(refund)
                    onCompletion(refund, nil)
                default:
                    break
                }
            }
            viewModel.submit(rootViewController: .init(),
                             showInProgressUI: {},
                             onCompletion: { _ in })
        }

        // Then
        let wasAutomated = try XCTUnwrap(refund.createAutomated)
        XCTAssertFalse(wasAutomated)
    }

    @MainActor
    func test_view_model_submits_refund_with_all_shipping_lines_when_refunds_shipping() throws {
        // Given
        let shippingLines = [
            ShippingLine(shippingID: 1, methodTitle: "Standard", methodID: "standard", total: "5.00", totalTax: "0.50", taxes: []),
            ShippingLine(shippingID: 2, methodTitle: "Local delivery", methodID: "local_delivery", total: "3.00", totalTax: "0.30", taxes: [])
        ]
        let order = MockOrders().empty().copy(shippingLines: shippingLines)
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "8.80",
                                                          refundsShipping: true,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: nil,
                                                          paymentGatewayAccount: nil)
        let dispatcher = MockStoresManager(sessionManager: .testingInstance)

        // When
        let viewModel = RefundConfirmationViewModel(details: details, actionProcessor: dispatcher)
        let refund: Refund = waitFor { promise in
            dispatcher.whenReceivingAction(ofType: RefundAction.self) { action in
                switch action {
                case let .fetchRefunds(_, _, onCompletion):
                    onCompletion(.success([]))
                case let .createRefund(_, _, refund, onCompletion):
                    promise(refund)
                    onCompletion(refund, nil)
                default:
                    break
                }
            }
            viewModel.submit(rootViewController: .init(),
                             showInProgressUI: {},
                             onCompletion: { _ in })
        }

        // Then
        XCTAssertEqual(refund.items.map { $0.itemID }, [1, 2])
        XCTAssertEqual(refund.items.map { $0.total }, ["5.00", "3.00"])
    }

    @MainActor
    func test_view_model_submits_refund_and_relays_error() throws {
        // Given
        let order = MockOrders().empty()
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "100.0",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: nil,
                                                          paymentGatewayAccount: nil)
        let expectedError = DotcomError.unknown(code: "woocommerce_rest_cannot_create_order_refund", message: nil, data: nil)
        let dispatcher = MockStoresManager(sessionManager: .testingInstance)
        dispatcher.whenReceivingAction(ofType: RefundAction.self) { action in
            switch action {
            case let .fetchRefunds(_, _, onCompletion):
                onCompletion(.success([]))
            case let .createRefund(_, _, _, onCompletion):
                onCompletion(nil, expectedError)
            default:
                break
            }
        }
        dispatcher.whenReceivingAction(ofType: OrderAction.self) { action in
            if case let .retrieveOrder(_, _, onCompletion) = action {
                onCompletion(order, nil)
            }
        }

        // When
        let viewModel = RefundConfirmationViewModel(details: details, actionProcessor: dispatcher)
        let result = waitFor { promise in
            viewModel.submit(rootViewController: .init(),
                             showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertEqual(result.failure as? DotcomError, expectedError)
    }

    @MainActor
    func test_noticeMessage_when_the_flow_shows_an_alert_then_returns_nil() {
        // Given
        let viewModel = RefundConfirmationViewModel(details: .init(order: .fake(),
                                                                   charge: nil,
                                                                   amount: "10",
                                                                   refundsShipping: false,
                                                                   refundsFees: false,
                                                                   items: [],
                                                                   paymentGateway: nil,
                                                                   paymentGatewayAccount: nil))

        // When/Then
        XCTAssertNil(viewModel.noticeMessage(for: RefundOutcomeError.checkFailed))
        XCTAssertNil(viewModel.noticeMessage(for: RefundOutcomeError.notConfirmed))
        XCTAssertNil(viewModel.noticeMessage(for: RefundOutcomeError.cardRefundedOrderNotUpdated))
        XCTAssertNil(viewModel.noticeMessage(for: RefundOutcomeError.cardRefundNotOnOrder))
        XCTAssertNil(viewModel.noticeMessage(for: RefundOutcomeError.orderOutdated))
        XCTAssertNil(viewModel.noticeMessage(for: RefundAPIError.refundSentOrderUpdateFailed))
        XCTAssertEqual(viewModel.noticeMessage(for: RefundOutcomeError.notRecorded), RefundOutcomeError.notRecorded.errorDescription)
        XCTAssertNotNil(viewModel.noticeMessage(for: URLError(.timedOut)))
    }

    @MainActor
    func test_submit_when_card_onboarding_was_left_then_starts_the_refund_again() {
        // Given
        let onboardingPresenter = MockCardPresentPaymentsOnboardingPresenter()
        onboardingPresenter.defersReadiness = true
        let interacDetails = WCPayCardPresentPaymentDetails(brand: .visa,
                                                            last4: "9969",
                                                            funding: .credit,
                                                            receipt: .init(accountType: .credit,
                                                                           applicationPreferredName: "Stripe Credit",
                                                                           dedicatedFileName: "A000000003101001"))
        let viewModel = RefundConfirmationViewModel(details: .init(order: .fake(),
                                                                   charge: .fake().copy(paymentMethodDetails: .interacPresent(details: interacDetails)),
                                                                   amount: "10",
                                                                   refundsShipping: false,
                                                                   refundsFees: false,
                                                                   items: [],
                                                                   paymentGateway: nil,
                                                                   paymentGatewayAccount: nil),
                                                    actionProcessor: MockStoresManager(sessionManager: .testingInstance),
                                                    cardPresentPaymentsOnboardingPresenter: onboardingPresenter)
        viewModel.submit(rootViewController: .init(), showInProgressUI: {}, onCompletion: { _ in })
        onboardingPresenter.spyShowOnboardingWasCalled = false

        // When
        viewModel.submit(rootViewController: .init(), showInProgressUI: {}, onCompletion: { _ in })

        // Then
        XCTAssertTrue(onboardingPresenter.spyShowOnboardingWasCalled)
    }

    @MainActor
    func test_submit_when_a_store_refund_is_in_progress_then_does_not_start_another() {
        // Given
        let viewModel = RefundConfirmationViewModel(details: .init(order: .fake(),
                                                                   charge: nil,
                                                                   amount: "10",
                                                                   refundsShipping: false,
                                                                   refundsFees: false,
                                                                   items: [],
                                                                   paymentGateway: nil,
                                                                   paymentGatewayAccount: nil),
                                                    actionProcessor: MockStoresManager(sessionManager: .testingInstance))
        var startedRefunds = 0

        // When
        viewModel.submit(rootViewController: .init(), showInProgressUI: { startedRefunds += 1 }, onCompletion: { _ in })
        viewModel.submit(rootViewController: .init(), showInProgressUI: { startedRefunds += 1 }, onCompletion: { _ in })

        // Then
        XCTAssertEqual(startedRefunds, 1)
    }

    func test_viewModel_correctly_tracks_when_the_summary_button_is_tapped() {
        // Given
        let order = MockOrders().makeOrder()
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "0.0",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: nil,
                                                          paymentGatewayAccount: nil)
        let viewModel = RefundConfirmationViewModel(details: details, analytics: analytics)

        // When
        viewModel.trackSummaryButtonTapped()

        // Then
        XCTAssertEqual(analyticsProvider.receivedEvents.first, WooAnalyticsStat.createOrderRefundSummaryRefundButtonTapped.rawValue)
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["order_id"] as? String, "\(order.orderID)")
    }

    @MainActor
    func test_viewModel_correctly_tracks_full_create_refund_request_when_submit_method_is_called() {
        // Given
        let order = MockOrders().empty().copy(orderID: 123, total: "100.0", paymentMethodID: "stripe")
        let gateway = PaymentGateway.fake().copy(siteID: 234,
                                                 gatewayID: "stripe",
                                                 title: "Stripe",
                                                 description: "",
                                                 enabled: true,
                                                 features: [])
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "100.0",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: gateway,
                                                          paymentGatewayAccount: nil)
        let stores = MockStoresManager(sessionManager: .testingInstance)
        let viewModel = RefundConfirmationViewModel(details: details, actionProcessor: stores, analytics: analytics)

        // When
        waitFor { promise in
            stores.whenReceivingAction(ofType: RefundAction.self) { action in
                switch action {
                case let .fetchRefunds(_, _, onCompletion):
                    onCompletion(.success([]))
                case let .createRefund(_, _, refund, onCompletion):
                    DispatchQueue.main.async {
                        onCompletion(refund, nil)
                        promise(())
                    }
                default:
                    break
                }
            }
            viewModel.submit(rootViewController: .init(),
                             showInProgressUI: {},
                             onCompletion: { _ in })
        }

        // Then
        XCTAssertEqual(analyticsProvider.receivedEvents.first, WooAnalyticsStat.refundCreate.rawValue)
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["order_id"] as? String, "\(order.orderID)")
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["is_full"] as? String, "true")
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["method"] as? String, WooAnalyticsEvent.IssueRefund.RefundMethod.items.rawValue)
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["gateway"] as? String, order.paymentMethodID)
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["amount"] as? String, details.amount)
    }

    @MainActor
    func test_viewModel_correctly_tracks_full_partial_refund_request_when_submit_method_is_called() {
        // Given
        let order = MockOrders().empty().copy(orderID: 123, total: "120.0", paymentMethodID: "stripe")
        let gateway = PaymentGateway.fake().copy(siteID: 234,
                                                 gatewayID: "stripe",
                                                 title: "Stripe",
                                                 description: "",
                                                 enabled: true,
                                                 features: [])
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "100.0",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: gateway,
                                                          paymentGatewayAccount: nil)
        let stores = MockStoresManager(sessionManager: .testingInstance)
        let viewModel = RefundConfirmationViewModel(details: details, actionProcessor: stores, analytics: analytics)

        // When
        waitFor { promise in
            stores.whenReceivingAction(ofType: RefundAction.self) { action in
                switch action {
                case let .fetchRefunds(_, _, onCompletion):
                    onCompletion(.success([]))
                case let .createRefund(_, _, refund, onCompletion):
                    DispatchQueue.main.async {
                        onCompletion(refund, nil)
                        promise(())
                    }
                default:
                    break
                }
            }
            viewModel.submit(rootViewController: .init(),
                             showInProgressUI: {},
                             onCompletion: { _ in })
        }

        // Then
        XCTAssertEqual(analyticsProvider.receivedEvents.first, WooAnalyticsStat.refundCreate.rawValue)
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["order_id"] as? String, "\(order.orderID)")
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["is_full"] as? String, "false")
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["method"] as? String, WooAnalyticsEvent.IssueRefund.RefundMethod.items.rawValue)
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["gateway"] as? String, order.paymentMethodID)
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["amount"] as? String, details.amount)
    }

    @MainActor
    func test_view_model_tracks_when_refund_creation_fails() throws {
        // Given
        let order = MockOrders().empty()
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "100.0",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: nil,
                                                          paymentGatewayAccount: nil)
        let expectedError = DotcomError.unknown(code: "woocommerce_rest_cannot_create_order_refund", message: nil, data: nil)
        let dispatcher = MockStoresManager(sessionManager: .testingInstance)
        dispatcher.whenReceivingAction(ofType: RefundAction.self) { action in
            switch action {
            case let .fetchRefunds(_, _, onCompletion):
                onCompletion(.success([]))
            case let .createRefund(_, _, _, onCompletion):
                onCompletion(nil, expectedError)
            default:
                break
            }
        }

        // When
        let viewModel = RefundConfirmationViewModel(details: details, actionProcessor: dispatcher, analytics: analytics)
        let result = waitFor { promise in
            viewModel.submit(rootViewController: .init(),
                             showInProgressUI: {}) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertEqual(analyticsProvider.receivedEvents.first, WooAnalyticsStat.refundCreateFailed.rawValue)
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["order_id"] as? String, "\(order.orderID)")
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["error_description"] as? String, result.failure?.localizedDescription)
    }

    @MainActor
    func test_view_model_tracks_when_refund_creation_succeeds() throws {
        // Given
        let order = MockOrders().empty()
        let details = RefundConfirmationViewModel.Details(order: order,
                                                          charge: nil,
                                                          amount: "100.0",
                                                          refundsShipping: false,
                                                          refundsFees: false,
                                                          items: [],
                                                          paymentGateway: nil,
                                                          paymentGatewayAccount: nil)
        let dispatcher = MockStoresManager(sessionManager: .testingInstance)
        dispatcher.whenReceivingAction(ofType: RefundAction.self) { action in
            switch action {
            case let .fetchRefunds(_, _, onCompletion):
                onCompletion(.success([]))
            case let .createRefund(_, _, refund, onCompletion):
                onCompletion(refund, nil)
            default:
                break
            }
        }
        dispatcher.whenReceivingAction(ofType: OrderAction.self) { action in
            if case let .retrieveOrder(_, _, onCompletion) = action {
                onCompletion(order, nil)
            }
        }

        // When
        let viewModel = RefundConfirmationViewModel(details: details, actionProcessor: dispatcher, analytics: analytics)
        waitForExpectation { exp in
            viewModel.submit(rootViewController: .init(),
                             showInProgressUI: {}) { _ in
                exp.fulfill()
            }
        }

        // Then
        XCTAssertEqual(analyticsProvider.receivedEvents.first, WooAnalyticsStat.refundCreateSuccess.rawValue)
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["order_id"] as? String, "\(order.orderID)")
    }
}
