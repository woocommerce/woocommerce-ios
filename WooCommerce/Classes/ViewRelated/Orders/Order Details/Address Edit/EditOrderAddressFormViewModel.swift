import Combine
import Foundation
import Yosemite
import protocol Storage.StorageManagerType
import protocol WooFoundation.Analytics

@Observable
final class EditOrderAddressFormViewModel: AddressFormViewModel, AddressFormViewModelProtocol {

    enum AddressType {
        case shipping
        case billing
    }

    var siteID: Int64 {
        order.siteID
    }
    /// Order to be edited.
    ///
    private let order: Yosemite.Order

    /// Type of order address to edit
    ///
    private let type: AddressType

    /// Order update callback
    ///
    private let onOrderUpdate: ((Yosemite.Order) -> Void)?

    private(set) var customerAccount: OrderCustomerAccount?

    init(order: Yosemite.Order,
         type: AddressType,
         onOrderUpdate: ((Yosemite.Order) -> Void)? = nil,
         storageManager: StorageManagerType = ServiceLocator.storageManager,
         stores: StoresManager = ServiceLocator.stores,
         analytics: Analytics = ServiceLocator.analytics) {
        self.order = order
        self.type = type
        self.onOrderUpdate = onOrderUpdate

        let addressToEdit: Address?
        switch type {
        case .shipping:
            addressToEdit = order.shippingAddress
        case .billing:
            addressToEdit = order.billingAddress
        }

        super.init(siteID: order.siteID,
                   address: addressToEdit ?? .empty,
                   storageManager: storageManager,
                   stores: stores,
                   analytics: analytics)

        loadCustomerAccount()
    }

    /// Enables the done button when the only change is removing the customer account.
    ///
    override var navigationTrailingItem: AddressFormNavigationItem {
        let item = super.navigationTrailingItem
        return item == .done(enabled: false) && isCustomerAccountRemoved ? .done(enabled: true) : item
    }

    // MARK: - Protocol conformance

    var showCustomerAccount: Bool {
        order.customerID != 0
    }

    func removeCustomerAccount() {
        customerAccount = nil
    }

    var showEmailField: Bool {
        switch type {
        case .shipping:
            return false
        case .billing:
            return true
        }
    }

    let showPhoneCountryCodeField: Bool = false

    var viewTitle: String {
        switch type {
        case .shipping:
            return Localization.shippingTitle
        case .billing:
            return Localization.billingTitle
        }
    }

    var sectionTitle: String {
        switch type {
        case .shipping:
            return Localization.shippingTitle.uppercased()
        case .billing:
            return Localization.billingTitle.uppercased()
        }
    }

    var secondarySectionTitle: String {
        ""
    }

    var showAlternativeUsageToggle: Bool {
        true
    }

    var alternativeUsageToggleTitle: String? {
        switch type {
        case .shipping:
            return Localization.useAsBillingToggle
        case .billing:
            return Localization.useAsShippingToggle
        }
    }

    var showDifferentAddressToggle: Bool {
        false
    }

    var differentAddressToggleTitle: String? {
        nil
    }

    /// Update the address remotely and invoke a completion block when finished
    ///
    func saveAddress(onFinish: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard validateEmail() else {
            notice = AddressFormViewModel.NoticeFactory.createInvalidEmailNotice()
            return onFinish(false)
        }

        let updatedAddress = fields.toAddress()
        var orderFields: [OrderUpdateField]

        var modifiedOrder: Yosemite.Order
        switch type {
        case .shipping where fields.useAsToggle:
            modifiedOrder = order.copy(billingAddress: updatedAddress.removingEmptyEmail(),
                                       shippingAddress: updatedAddress.removingEmptyEmail())
            orderFields = [.shippingAddress, .billingAddress]
        case .shipping:
            modifiedOrder = order.copy(shippingAddress: updatedAddress.removingEmptyEmail())
            orderFields = [.shippingAddress]
        case .billing where fields.useAsToggle:
            modifiedOrder = order.copy(billingAddress: updatedAddress,
                                       shippingAddress: updatedAddress.copy(email: .some(nil)))
            orderFields = [.billingAddress, .shippingAddress]
        case .billing:
            modifiedOrder = order.copy(billingAddress: updatedAddress)
            orderFields = [.billingAddress]
        }

        if isCustomerAccountRemoved {
            modifiedOrder = modifiedOrder.copy(customerID: 0)
            orderFields.append(.customerID)
        }

        let action = OrderAction.updateOrder(siteID: order.siteID, order: modifiedOrder, giftCard: nil, fields: orderFields) { [weak self] result in
            guard let self else { return }
            Task { @MainActor in
                self.performingNetworkRequest = false
                switch result {
                case .success(let updatedOrder):
                    self.onOrderUpdate?(updatedOrder)
                    self.notice = NoticeFactory.createSuccessNotice()
                    self.analytics.track(event: .OrderDetailsEdit.orderDetailEditFlowCompleted(subject: self.analyticsFlowType()))

                case .failure(let error):
                    DDLogError("⛔️ Error updating order: \(error)")
                    if self.type == .billing, updatedAddress.hasEmailAddress == false {
                        DDLogError("⛔️ Email is nil in address. It won't work in WC < 5.9.0 (https://git.io/J68Gl)")
                    }
                    self.notice = AddressFormViewModel.NoticeFactory.createErrorNotice(from: .unableToUpdateAddress)
                    self.analytics.track(event: .OrderDetailsEdit.orderDetailEditFlowFailed(subject: self.analyticsFlowType()))
                }
                onFinish(result.isSuccess)
            }
        }

        performingNetworkRequest = true
        stores.dispatch(action)
    }

    override func trackOnLoad() {
        analytics.track(event: .OrderDetailsEdit.orderDetailEditFlowStarted(subject: self.analyticsFlowType()))
    }

    func userDidCancelFlow() {
        analytics.track(event: .OrderDetailsEdit.orderDetailEditFlowCanceled(subject: self.analyticsFlowType()))
    }
}

extension EditOrderAddressFormViewModel {
    /// Creates edit address form notices.
    ///
    enum NoticeFactory {
        /// Creates a success notice for editing an address.
        ///
        static func createSuccessNotice() -> Notice {
            .init(title: Localization.success, feedbackType: .success)
        }
    }
}

private extension EditOrderAddressFormViewModel {

    var isCustomerAccountRemoved: Bool {
        showCustomerAccount && customerAccount == nil
    }

    /// Shows the customer ID until the account details are loaded.
    ///
    func loadCustomerAccount() {
        guard showCustomerAccount else { return }
        customerAccount = OrderCustomerAccount(customerID: order.customerID)
        OrderCustomerAccount.retrieve(siteID: order.siteID, customerID: order.customerID, stores: stores) { [weak self] account in
            // The account can be removed while the request is in progress.
            guard let self, !isCustomerAccountRemoved else { return }
            customerAccount = account
        }
    }

    /// Returns the correct analytics subject for the current address form type.
    ///
    func analyticsFlowType() -> WooAnalyticsEvent.OrderDetailsEdit.Subject {
        switch type {
        case .shipping:
            return .shippingAddress
        case .billing:
            return .billingAddress
        }
    }

    enum Localization {
        static let shippingTitle = NSLocalizedString(
            "editOrderAddressFormViewModel.shippingTitle",
            value: "Shipping Address",
            comment: "Title for the Edit Shipping Address Form")
        static let billingTitle = NSLocalizedString(
            "editOrderAddressFormViewModel.billingTitle",
            value: "Billing Address",
            comment: "Title for the Edit Billing Address Form")
        static let useAsBillingToggle = NSLocalizedString(
            "editOrderAddressFormViewModel.useAsBillingToggle",
            value: "Use as Billing Address",
            comment: "Title for the Use as Billing Address switch in the Address form")
        static let useAsShippingToggle = NSLocalizedString(
            "editOrderAddressFormViewModel.useAsShippingToggle",
            value: "Use as Shipping Address",
            comment: "Title for the Use as Shipping Address switch in the Address form")
        static let success = NSLocalizedString(
            "editOrderAddressFormViewModel.success",
            value: "Address successfully updated.",
            comment: "Notice text after updating the shipping or billing address")
    }
}

private extension Address {
    /// Sets the email value to `nil` when it is empty.
    /// Needed because core has a validation where a billing address can only be a valid email or `nil`(instead of empty).
    ///
    func removingEmptyEmail() -> Yosemite.Address {
        guard let email, email.isEmpty else {
            return self
        }
        return copy(email: .some(nil))
    }
}
