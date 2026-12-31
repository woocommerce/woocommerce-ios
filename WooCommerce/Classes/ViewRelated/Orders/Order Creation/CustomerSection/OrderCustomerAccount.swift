import SwiftUI
import Yosemite

/// Store account linked to an order
///
struct OrderCustomerAccount: Equatable {
    let customerID: Int64
    let description: String

    /// Describes the account by its ID, for when its details are not available.
    ///
    init(customerID: Int64) {
        self.customerID = customerID
        self.description = String.localizedStringWithFormat(Localization.customerNumber, String(customerID))
    }

    init(customer: Customer) {
        self.customerID = customer.customerID
        let fullName = [customer.firstName, customer.lastName]
            .compactMap { $0 }
            .filter { $0.isNotEmpty }
            .joined(separator: " ")
        self.description = [fullName, customer.email]
            .filter { $0.isNotEmpty }
            .joined(separator: "\n")
    }

    /// Fetches the account details. The closure is not called if the request fails.
    ///
    @MainActor
    static func retrieve(siteID: Int64, customerID: Int64, stores: StoresManager, onSuccess: @escaping (OrderCustomerAccount) -> Void) {
        stores.dispatch(CustomerAction.retrieveCustomer(siteID: siteID, customerID: customerID) { result in
            switch result {
            case .success(let customer):
                onSuccess(OrderCustomerAccount(customer: customer))
            case .failure(let error):
                DDLogError("⛔️ Error retrieving the customer account linked to the order: \(error)")
            }
        })
    }
}

private extension OrderCustomerAccount {
    enum Localization {
        static let customerNumber = NSLocalizedString(
            "orderCustomerAccount.customerNumber",
            value: "Customer #%1$@",
            comment: "Customer account linked to an order, shown when its name and email are not available. %1$@ is the customer ID.")
    }
}

/// Shows the store account linked to an order, with actions to change or remove it
///
struct OrderCustomerAccountView: View {
    /// `nil` for guest orders
    let account: OrderCustomerAccount?

    /// The change button is hidden when `nil`
    var onChange: (() -> Void)?

    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.verticalSpacing) {
            Group {
                Text(Localization.title)
                    .headlineStyle()
                Text(account?.description ?? Localization.guest)
                    .bodyStyle()
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: Layout.actionsSpacing) {
                if let onChange {
                    Button(Localization.change, action: onChange)
                        .accessibilityLabel(Localization.changeAccessibilityLabel)
                }
                if account != nil {
                    Button(Localization.remove, action: onRemove)
                        .accessibilityLabel(Localization.removeAccessibilityLabel)
                }
            }
            .buttonStyle(TextButtonStyle())
        }
        .padding()
    }
}

private extension OrderCustomerAccountView {
    enum Layout {
        static let verticalSpacing: CGFloat = 6.0
        static let actionsSpacing: CGFloat = 24.0
    }

    enum Localization {
        static let title = NSLocalizedString(
            "orderCustomerAccountView.title",
            value: "Customer Account",
            comment: "Title for the store account linked to an order, in order customer data")
        static let guest = NSLocalizedString(
            "orderCustomerAccountView.guest",
            value: "Guest",
            comment: "Shown in order customer data when the order is not linked to a store account")
        static let change = NSLocalizedString(
            "orderCustomerAccountView.change",
            value: "Change",
            comment: "Button to change the store account linked to an order")
        static let changeAccessibilityLabel = NSLocalizedString(
            "orderCustomerAccountView.changeAccessibilityLabel",
            value: "Change customer account",
            comment: "Accessibility label for the button to change the store account linked to an order")
        static let remove = NSLocalizedString(
            "orderCustomerAccountView.remove",
            value: "Remove",
            comment: "Button to remove the store account linked to an order. The addresses in the order don't change.")
        static let removeAccessibilityLabel = NSLocalizedString(
            "orderCustomerAccountView.removeAccessibilityLabel",
            value: "Remove customer account",
            comment: "Accessibility label for the button to remove the store account linked to an order")
    }
}
