import Foundation
import UIKit
import Yosemite
import WooFoundation

/// ViewModel for presenting refund confirmation to the user.
///
final class RefundConfirmationViewModel {

    /// Amount to refund, formatted with the order's currency
    ///
    private(set) lazy var refundAmount: String = {
        currencyFormatter.formatAmount(details.amount, with: details.order.currency) ?? ""
    }()

    var refundActionTitle: String {
        shouldShowManualRefund ? Localization.recordRefund : Localization.refund
    }

    var refundConfirmationTitle: String {
        if shouldShowManualRefund {
            return String(format: Localization.recordRefundConfirmationTitle, refundAmount)
        }
        return "\(Localization.refund) \(refundAmount)"
    }

    var refundConfirmationMessage: String {
        shouldShowManualRefund ? Localization.recordRefundConfirmationMessage : Localization.refundConfirmationMessage
    }

    /// Struct with all refund details needed to create a `Refund` object.
    ///
    private let details: Details

    /// Amount currency formatter
    ///
    private let currencyFormatter: CurrencyFormatter
    private let numberOfDecimals: Int

    /// StoresManager to dispatch the "Create Refund" action.
    ///
    private let actionProcessor: StoresManager

    private let refundService: RefundServiceProtocol?

    private let outcomeVerifier: RefundOutcomeVerifier

    /// Contains the current value of the Reason for Refund text field.
    ///
    private let reasonForRefundCellViewModel =
        TitleAndEditableValueTableViewCellViewModel(title: Localization.reasonForRefund,
                                                    placeholder: Localization.reasonForRefundingOrder)

    /// The sections and rows to display in the `UITableView`.
    ///
    private(set) lazy var sections: [Section] = [
        Section(
            title: nil,
            rows: [
                makePreviouslyRefundedRow(),
                TwoColumnRow(title: Localization.refundAmount, value: refundAmount, isHeadline: true),
                TitleAndEditableValueRow(cellViewModel: reasonForRefundCellViewModel),
            ]
        ),
        Section(
            title: Localization.refundVia,
            rows: [
                makeRefundViaRow()
            ]
        )
    ]

    /// Retains the use-case so it can perform all of its async tasks.
    ///
    private var submissionUseCase: RefundSubmissionProtocol?

    private let analytics: Analytics

    private let cardPresentPaymentsOnboardingPresenter: CardPresentPaymentsOnboardingPresenting

    init(details: Details,
         actionProcessor: StoresManager = ServiceLocator.stores,
         currencySettings: CurrencySettings = ServiceLocator.currencySettings,
         analytics: Analytics = ServiceLocator.analytics,
         refundService: RefundServiceProtocol? = nil,
         outcomeVerifier: RefundOutcomeVerifier? = nil,
         cardPresentPaymentsOnboardingPresenter: CardPresentPaymentsOnboardingPresenting = CardPresentPaymentsOnboardingPresenter()) {
        self.details = details
        self.actionProcessor = actionProcessor
        self.outcomeVerifier = outcomeVerifier ?? RefundOutcomeVerifier(stores: actionProcessor)
        self.refundService = refundService
        self.cardPresentPaymentsOnboardingPresenter = cardPresentPaymentsOnboardingPresenter
        self.currencyFormatter = CurrencyFormatter(currencySettings: currencySettings)
        self.numberOfDecimals = currencySettings.fractionDigits
        self.analytics = analytics
    }

    /// Submit the refund.
    ///
    /// - Parameters:
    ///   - rootViewController: view controller used to present in-person refund alerts if needed.
    ///   - showInProgressUI: called when in-progress UI should be shown during refund submission. In-person refund submission does not show in-progress UI.
    ///   - onCompletion: called when the refund submission completes.
    @MainActor
    func submit(rootViewController: UIViewController,
                showInProgressUI: @escaping (() -> Void),
                onCompletion: @escaping (Result<Void, Error>) -> Void) {
        // A card reader refund has no completion when the merchant leaves the card payments onboarding.
        let canBeAbandoned = details.charge?.requiresCardReaderForRefund == true
        guard submissionUseCase == nil || canBeAbandoned else { return }

        // Creates refund object.
        let shippingLines = details.refundsShipping ? details.shippingLines : []
        let fees = details.refundsFees ? details.fees : []
        let useCase = RefundCreationUseCase(amount: details.amount,
                                            reason: reasonForRefundCellViewModel.value,
                                            automaticallyRefundsPayment: gatewaySupportsAutomaticRefunds(),
                                            items: details.items,
                                            shippingLines: shippingLines,
                                            fees: fees,
                                            currencyFormatter: currencyFormatter,
                                            numberOfDecimals: numberOfDecimals)
        let refund = useCase.createRefund()

        // Submits refund.
        let submissionUseCase = RefundSubmissionUseCase(
            details: .init(order: details.order,
                           charge: details.charge,
                           amount: details.amount,
                           paymentGatewayAccount: details.paymentGatewayAccount,
                           serverLineItems: details.serverLineItems,
                           pinsCardReaderRefundAmount: details.serverLineItems != nil),
            rootViewController: rootViewController,
            alerts: OrderDetailsPaymentAlerts(transactionType: .refund,
                                              presentingController: rootViewController),
            cardPresentConfiguration: CardPresentConfigurationLoader().configuration,
            cardReaderConnectionAlerts: BluetoothReaderConnectionAlertsProvider(),
            alertPresenter: CardPresentPaymentAlertsPresenter(rootViewController: rootViewController),
            outcomeVerifier: outcomeVerifier,
            dependencies: RefundSubmissionUseCase.Dependencies(
                currencyFormatter: currencyFormatter,
                cardPresentPaymentsOnboardingPresenter: cardPresentPaymentsOnboardingPresenter,
                stores: actionProcessor,
                analytics: analytics,
                refundService: refundService))

        self.submissionUseCase = submissionUseCase
        submissionUseCase.submitRefund(refund,
                                       showInProgressUI: showInProgressUI,
                                       onCompletion: { [weak self] result in
            guard let self else { return }
            let complete = {
                self.submissionUseCase = nil
                onCompletion(result)
            }

            switch result {
            case .success:
                // We don't care if the "update order" fails. We return .success() as the refund creation already succeeded.
                self.updateOrder { _ in
                    complete()
                }
            case .failure(RefundAPIError.refundSentOrderUpdateFailed), .failure(RefundOutcomeError.cardRefundedOrderNotUpdated),
                .failure(RefundOutcomeError.cardRefundNotOnOrder),
                .failure(RefundOutcomeError.orderOutdated):
                // The store may have a refund that the order details don't show yet, so reload before the merchant can act again.
                self.updateOrderAndRefunds(onCompletion: complete)
            default:
                complete()
            }
        })
    }

    /// `nil` when the flow shows an alert for the error instead.
    func noticeMessage(for error: Error) -> String? {
        switch error {
        case RefundAPIError.refundSentOrderUpdateFailed, RefundOutcomeError.cardRefundedOrderNotUpdated,
            RefundOutcomeError.cardRefundNotOnOrder, RefundOutcomeError.orderOutdated, RefundOutcomeError.checkFailed, RefundOutcomeError.notConfirmed:
            return nil
        case let error as RefundAPIError:
            return error.errorDescription
        case let error as RefundOutcomeError:
            return error.errorDescription
        default:
            return Localization.refundError
        }
    }

    /// Reloads the order and its refunds. The failed request returned no refund to store locally,
    /// so the order details would otherwise list the refund without its amount.
    @MainActor
    private func updateOrderAndRefunds(onCompletion: @escaping () -> Void) {
        let finish: @MainActor @Sendable () -> Void = { onCompletion() }
        let reloadRefunds: @MainActor @Sendable (Order?) -> Void = { [weak self] order in
            guard let self, let order, order.refunds.isNotEmpty else {
                return finish()
            }
            let refundsAction = RefundAction.retrieveRefunds(siteID: order.siteID,
                                                             orderID: order.orderID,
                                                             refundIDs: order.refunds.map { $0.refundID },
                                                             deleteStaleRefunds: false) { @Sendable _ in
                Task { @MainActor in
                    finish()
                }
            }
            self.actionProcessor.dispatch(refundsAction)
        }
        let action = OrderAction.retrieveOrderRemotely(siteID: details.order.siteID, orderID: details.order.orderID) { result in
            Task { @MainActor in
                reloadRefunds(try? result.get())
            }
        }
        actionProcessor.dispatch(action)
    }

    /// Updates the order associated with the refund to reflect the latest refund status.
    ///
    @MainActor
    func updateOrder(onCompletion: @escaping (Result<Void, Error>) -> Void) {
        let finish: @MainActor @Sendable (Result<Void, Error>) -> Void = { result in
            onCompletion(result)
        }
        let action = OrderAction.retrieveOrder(siteID: details.order.siteID, orderID: details.order.orderID) { _, error  in
            Task { @MainActor in
                if let error {
                    return finish(.failure(error))
                }
                finish(.success(()))
            }
        }
        actionProcessor.dispatch(action)
    }
}

// MARK: Refund Details
extension RefundConfirmationViewModel {
    struct Details {
        /// Order to refund
        ///
        let order: Order

        /// Charge of original payment
        ///
        let charge: WCPayCharge?

        /// Total amount to refund
        ///
        let amount: String

        /// Indicates if shipping will be refunded
        ///
        let refundsShipping: Bool

        /// Shipping lines to refund
        ///
        let shippingLines: [ShippingLine]

        /// Indicates if fees will be refunded
        ///
        let refundsFees: Bool
        let fees: [OrderFeeLine]

        /// Order items and quantities to refund
        ///
        let items: [RefundableOrderItem]

        /// Payment gateway used with the order
        ///
        let paymentGateway: PaymentGateway?

        /// Payment gateway account of the site (e.g. WCPay or Stripe extension)
        ///
        let paymentGatewayAccount: PaymentGatewayAccount?

        let serverLineItems: [ComputedRefundLineItem]?

        init(order: Order,
             charge: WCPayCharge?,
             amount: String,
             refundsShipping: Bool,
             refundsFees: Bool,
             items: [RefundableOrderItem],
             paymentGateway: PaymentGateway?,
             paymentGatewayAccount: PaymentGatewayAccount?,
             shippingLines: [ShippingLine]? = nil,
             fees: [OrderFeeLine]? = nil,
             serverLineItems: [ComputedRefundLineItem]? = nil) {
            self.order = order
            self.charge = charge
            self.amount = amount
            self.refundsShipping = refundsShipping
            self.shippingLines = shippingLines ?? order.shippingLines
            self.refundsFees = refundsFees
            self.fees = fees ?? order.fees
            self.items = items
            self.paymentGateway = paymentGateway
            self.paymentGatewayAccount = paymentGatewayAccount
            self.serverLineItems = serverLineItems
        }
    }
}

// MARK: - Builders

private extension RefundConfirmationViewModel {
    func makePreviouslyRefundedRow() -> TwoColumnRow {
        let useCase = TotalRefundedCalculationUseCase(order: details.order, currencyFormatter: currencyFormatter)
        let totalRefunded = useCase.totalRefunded().abs()
        let totalRefundedFormatted = currencyFormatter.formatAmount(totalRefunded) ?? ""
        return TwoColumnRow(title: Localization.previouslyRefunded, value: totalRefundedFormatted, isHeadline: false)
    }

    func makeRefundViaRow() -> RefundConfirmationViewModelRow {
        if shouldShowManualRefund {
            let gatewayTitle = details.paymentGateway?.title ?? ""
            let title = gatewayTitle.isEmpty ? Localization.manualRefund : Localization.manualRefundVia(gatewayTitle)
            return TitleAndBodyRow(title: title, body: Localization.manualRefundInstructions)
        }

        switch details.charge?.paymentMethodDetails {
        case .some(.cardPresent(let cardDetails)), .some(.interacPresent(let cardDetails)):
            return PaymentDetailsRow(cardIcon: cardDetails.brand.icon,
                                     paymentGateway: details.order.paymentMethodTitle,
                                     paymentMethodDescription: cardDetails.brand.cardDescription(last4: cardDetails.last4),
                                     accessibilityDescription: cardDetails.brand.cardAccessibilityDescription(last4: cardDetails.last4))
        default:
            return SimpleTextRow(text: details.order.paymentMethodTitle)
        }
    }

    var shouldShowManualRefund: Bool {
        !Self.cashPaymentMethodIDs.contains(details.order.paymentMethodID) &&
            !gatewaySupportsAutomaticRefunds() && details.charge?.requiresCardReaderForRefund != true
    }

    static let cashPaymentMethodIDs: Set<String> = [PaymentGateway.Constants.cashOnDeliveryGatewayID, "bacs", "cheque"]
}

// MARK: Helpers
private extension RefundConfirmationViewModel {
    /// Returns `true` if the payment gateway associated with this order supports automatic money refunds. `False` otherwise.
    /// If no payment gateway is found, `false` will be returned.
    ///
    func gatewaySupportsAutomaticRefunds() -> Bool {
        guard let paymentGateway = details.paymentGateway else {
            return false
        }
        return paymentGateway.features.contains(.refunds)
    }
}

// MARK: Analytics
extension RefundConfirmationViewModel {
    /// Tracks when the user taps the "summary" button
    ///
    func trackSummaryButtonTapped() {
        analytics.track(event: WooAnalyticsEvent.IssueRefund.summaryButtonTapped(orderID: details.order.orderID))
    }
}

// MARK: - Section and Row Types

/// A base protocol for the row types used by `RefundConfirmationViewModel`.
protocol RefundConfirmationViewModelRow {
}

extension RefundConfirmationViewModel {
    struct Section {
        let title: String?
        let rows: [RefundConfirmationViewModelRow]
    }

    /// A row that shows a title on the left and a value on the right.
    struct TwoColumnRow: RefundConfirmationViewModelRow {
        let title: String
        let value: String
        /// Indicates the style to use. If true, the view should use an emphasized (bold) style.
        let isHeadline: Bool
    }

    /// A row that shows a title and a text field below it.
    struct TitleAndEditableValueRow: RefundConfirmationViewModelRow {
        let cellViewModel: TitleAndEditableValueTableViewCellViewModel
    }

    /// A row that shows a title and a paragraph (label) below it.
    struct TitleAndBodyRow: RefundConfirmationViewModelRow {
        let title: String
        let body: String?
    }

    /// A row that shows an optional payment method image, a gateway name, and an description for the payment below
    struct PaymentDetailsRow: RefundConfirmationViewModelRow {
        let cardIcon: UIImage?
        let paymentGateway: String
        let paymentMethodDescription: String
        let accessibilityDescription: NSAttributedString
    }

    /// A row that shows a simple text on it.
    struct SimpleTextRow: RefundConfirmationViewModelRow {
        let text: String
    }
}

// MARK: - Localization

private extension RefundConfirmationViewModel {
    enum Localization {
        static let refundError = NSLocalizedString("There was an error issuing the refund",
                                                   comment: "Text of the notice that is displayed while the refund creation fails.")
        static let refund = NSLocalizedString("Refund", comment: "The title of the button to confirm the refund.")
        static let recordRefund = NSLocalizedString("orderDetails.refundConfirmation.recordRefund",
                                                   value: "Record refund",
                                                   comment: "Button that records a refund without sending money to the customer.")
        static let refundConfirmationMessage = NSLocalizedString("Are you sure you want to issue a refund? This can't be undone.",
                                                                 comment: "The text on the confirmation alert before issuing a refund.")
        static let recordRefundConfirmationTitle = NSLocalizedString(
            "orderDetails.refundConfirmation.recordRefundConfirmationTitle",
            value: "Record refund of %1$@?",
            comment: "Title of the alert for recording a refund. The placeholder is the formatted total."
        )
        static let recordRefundConfirmationMessage = NSLocalizedString(
            "orderDetails.refundConfirmation.recordRefundConfirmationMessage",
            value: "WooCommerce will save the refund on this order. No money will be sent to the customer.",
            comment: "Message on the confirmation alert for recording a refund without sending money."
        )
        static let previouslyRefunded = NSLocalizedString("Previously Refunded",
                                                          comment: "A label representing the amount that was previously refunded for the order.")
        static let refundAmount =
            NSLocalizedString("Refund Amount",
                              comment: "A label representing the amount that will be refunded if the user confirms to proceed with the refund.")
        static let refundVia = NSLocalizedString("Refund Via",
                                                 comment: "The title of the section containing information about how the refund will be processed.")
        static let reasonForRefund =
            NSLocalizedString("Reason for Refund (Optional)",
                              comment: "A label for the text field that the user can edit to indicate why they are issuing a refund.")
        static let reasonForRefundingOrder =
            NSLocalizedString("Reason for refunding order",
                              comment: "A placeholder for the text field that the user can edit to indicate why they are issuing a refund.")

        static let manualRefund =
            NSLocalizedString("Manual Refund",
                              comment: "In Refund Confirmation, The title shown to the user to inform them that"
                              + " they have to issue the refund manually.")
        static func manualRefundVia(_ paymentMethod: String) -> String {
            let format = NSLocalizedString("orderDetails.refundConfirmation.manualRefundVia",
                                           value: "Manual refund via %1$@",
                                           comment: "Title for a manual refund. The placeholder is the payment method name.")
            return String(format: format, paymentMethod)
        }

        static let manualRefundInstructions = NSLocalizedString(
            "orderDetails.refundConfirmation.manualRefundInstructions",
            value: "If you still owe a refund, complete it outside the app using the original payment method.",
            comment: "Instructions for refunding the original payment when the app can only record the refund."
        )
    }
}

private extension WCPayCardBrand {
    func cardDescription(last4: String) -> String {
        refundCardDescription(last4: last4)
    }

    func cardAccessibilityDescription(last4: String) -> NSAttributedString {
        let localizedDescription = String(format: Localization.cardAccessibilityDescriptionFormat, displayName, last4)
        let attributedLocalizedDescription = NSMutableAttributedString(string: localizedDescription)

        guard let last4Range = localizedDescription.range(of: last4) else {
            return attributedLocalizedDescription
        }

        let last4NSRange = NSRange(last4Range, in: localizedDescription)
        attributedLocalizedDescription.setAttributes([.accessibilitySpeechSpellOut: true], range: last4NSRange)

        return attributedLocalizedDescription
    }

    enum Localization {
        static let cardAccessibilityDescriptionFormat = NSLocalizedString(
            "%1$@ card ending %2$@",
            comment: "Accessibility description for a card payment method, used by assistive technologies " +
            "such as screen reader. %1$@ is a placeholder for the card brand, %2$@ is a placeholder for the " +
            "last 4 digits of the card number")
    }
}
