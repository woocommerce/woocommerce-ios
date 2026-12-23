import SwiftUI

/// Represents the Customer section
///
struct OrderCustomerSection: View {

    /// Parent view model to access all data
    @ObservedObject var viewModel: EditableOrderViewModel

    /// View model for the address form.
    ///
    let addressFormViewModel: CreateOrderAddressFormViewModel

    /// Safe-area insets of the form's container.
    ///
    let safeAreaInsets: EdgeInsets

    @State private var showAddressForm: Bool = false
    @State private var showAccountSelector: Bool = false

    var body: some View {
        OrderCustomerSectionContent(viewModel: viewModel.customerDataViewModel,
                                    customerAccount: viewModel.customerAccount,
                                    onChangeAccount: { showAccountSelector = true },
                                    onRemoveAccount: viewModel.removeCustomerAccountFromOrder,
                                    showAddressForm: $showAddressForm,
                                    safeAreaInsets: safeAreaInsets)
            .sheet(isPresented: $showAddressForm) {
                NavigationStack {
                    switch viewModel.customerNavigationScreen {
                    case .form:
                        EditOrderAddressForm(dismiss: { _ in
                                                showAddressForm.toggle()
                                             },
                                             viewModel: addressFormViewModel)
                    case .selector:
                        CustomerSelectorView(
                            siteID: viewModel.siteID,
                            configuration: .configurationForOrderCustomerSection,
                            addressFormViewModel: addressFormViewModel) { customer in
                            viewModel.addCustomerAddressToOrder(customer: customer)
                        }
                        .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
                    }
                }
                .discardChangesPrompt(canDismiss: !addressFormViewModel.hasPendingChanges,
                                      didDismiss: addressFormViewModel.userDidCancelFlow)
                .onDisappear {
                    viewModel.resetAddressForm()
                }
            }
            .sheet(isPresented: $showAccountSelector) {
                CustomerSelectorView(
                    siteID: viewModel.siteID,
                    configuration: .configurationForChangingOrderCustomerAccount,
                    addressFormViewModel: addressFormViewModel) { customer in
                    viewModel.addCustomerAddressToOrder(customer: customer)
                }
                .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
            }
    }
}

private extension CustomerSelectorViewController.Configuration {
    static let configurationForOrderCustomerSection = CustomerSelectorViewController.Configuration(
        title: OrderCustomerLocalization.customerSelectorTitle,
        disallowSelectingGuest: false,
        disallowCreatingCustomer: false,
        showGuestLabel: false,
        shouldTrackCustomerAdded: true,
        isModal: true,
        analyticsSource: .orderForm
    )

    static let configurationForChangingOrderCustomerAccount = CustomerSelectorViewController.Configuration(
        title: OrderCustomerLocalization.changeAccountTitle,
        disallowSelectingGuest: false,
        disallowCreatingCustomer: true,
        showGuestLabel: false,
        shouldTrackCustomerAdded: true,
        isModal: true,
        analyticsSource: .orderForm
    )

    enum OrderCustomerLocalization {
        static let changeAccountTitle = NSLocalizedString(
            "configurationForChangingOrderCustomerAccount.changeAccountTitle",
            value: "Change customer",
            comment: "Title of the screen to select a different customer for an order.")
        static let customerSelectorTitle = NSLocalizedString(
            "configurationForOrderCustomerSection.customerSelectorTitle",
            value: "Add customer details",
            comment: "Title of the order customer selection screen.")
    }
}


private struct OrderCustomerSectionContent: View {

    /// View model to drive the view content
    var viewModel: EditableOrderViewModel.CustomerDataViewModel

    /// Store account linked to the order, `nil` for guest orders
    var customerAccount: EditableOrderViewModel.CustomerAccount?

    var onChangeAccount: () -> Void = {}
    var onRemoveAccount: () -> Void = {}

    @Binding var showAddressForm: Bool

    let safeAreaInsets: EdgeInsets

    var body: some View {
        VStack(alignment: .leading, spacing: .zero) {
            HStack(alignment: .top) {
                if viewModel.isDataAvailable {
                    Text(Localization.customer)
                        .accessibilityAddTraits(.isHeader)
                        .headlineStyle()
                    Spacer()

                    PencilEditButton() {
                        showAddressForm.toggle()
                    }
                    .accessibilityLabel(Text(Localization.editButtonAccessibilityLabel))
                }
            }
            .padding([.leading, .top, .trailing])
            .renderedIf(viewModel.isDataAvailable)

            if !viewModel.isDataAvailable {
                createCustomerView
                    .frame(minHeight: Layout.buttonHeight)
            } else {
                customerDataView
            }
        }
        .padding(.horizontal, insets: safeAreaInsets)
        .background(Color(.listForeground(modal: true)), ignoresSafeAreaEdges: [])
    }

    private var createCustomerView: some View {
        Button(Localization.addCustomerDetails) {
            showAddressForm.toggle()
        }
        .buttonStyle(PlusButtonStyle())
        .accessibilityIdentifier("add-customer-details-button")
        .padding([.leading, .trailing])
    }

    private var customerDataView: some View {
        Group {
            accountDetails
            Divider()
                .padding(.leading)
            addressDetails(title: Localization.billingTitle, formattedAddress: viewModel.billingAddressFormatted)
            Divider()
                .padding(.leading)
            addressDetails(title: Localization.shippingTitle, formattedAddress: viewModel.shippingAddressFormatted)
        }
    }

    private var accountDetails: some View {
        VStack(alignment: .leading, spacing: Layout.verticalAddressSpacing) {
            Group {
                Text(Localization.accountTitle)
                    .headlineStyle()
                Text(customerAccount?.description ?? Localization.guest)
                    .bodyStyle()
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: Layout.accountActionsSpacing) {
                Button(Localization.changeAccount, action: onChangeAccount)
                    .accessibilityLabel(Localization.changeAccountAccessibilityLabel)
                Button(Localization.removeAccount, action: onRemoveAccount)
                    .accessibilityLabel(Localization.removeAccountAccessibilityLabel)
                    .renderedIf(customerAccount != nil)
            }
            .buttonStyle(TextButtonStyle())
        }
        .padding()
    }

    @ViewBuilder private func addressDetails(title: String, formattedAddress: String?) -> some View {
        VStack(alignment: .leading, spacing: Layout.verticalAddressSpacing) {
            Text(title)
                .headlineStyle()
            if let formattedAddress, formattedAddress.isNotEmpty {
                Text(formattedAddress)
                    .bodyStyle()
            } else {
                Text(Localization.noAddress)
                    .bodyStyle()
            }
        }
        .accessibilityElement(children: .combine)
        .padding()
    }
}

// MARK: Constants
private extension OrderCustomerSectionContent {
    enum Layout {
        static let verticalHeadlineSpacing: CGFloat = 22.0
        static let verticalEmailSpacing: CGFloat = 4.0
        static let verticalAddressSpacing: CGFloat = 6.0
        static let buttonHeight: CGFloat = 56.0
        static let accountActionsSpacing: CGFloat = 24.0
    }

    enum Localization {
        static let customer = NSLocalizedString("Customer", comment: "Title text of the section that shows Customer details when creating a new order")
        static let addCustomerDetails = NSLocalizedString("Add Customer Details",
                                                          comment: "Title text of the button that adds customer data when creating a new order")
        static let editButtonAccessibilityLabel = NSLocalizedString(
            "Edit Customer Details",
            comment: "Accessibility label for the button to edit customer details on the New Order screen"
        )

        static let accountTitle = NSLocalizedString(
            "orderCustomerSection.accountTitle",
            value: "Customer Account",
            comment: "Title for the store account linked to an order, in order customer data")
        static let guest = NSLocalizedString(
            "orderCustomerSection.guest",
            value: "Guest",
            comment: "Shown in order customer data when the order is not linked to a store account")
        static let changeAccount = NSLocalizedString(
            "orderCustomerSection.changeAccount",
            value: "Change",
            comment: "Button to change the store account linked to an order")
        static let changeAccountAccessibilityLabel = NSLocalizedString(
            "orderCustomerSection.changeAccountAccessibilityLabel",
            value: "Change customer account",
            comment: "Accessibility label for the button to change the store account linked to an order")
        static let removeAccount = NSLocalizedString(
            "orderCustomerSection.removeAccount",
            value: "Remove",
            comment: "Button to remove the store account linked to an order. The addresses in the order don't change.")
        static let removeAccountAccessibilityLabel = NSLocalizedString(
            "orderCustomerSection.removeAccountAccessibilityLabel",
            value: "Remove customer account",
            comment: "Accessibility label for the button to remove the store account linked to an order")

        static let billingTitle = NSLocalizedString("Billing Address", comment: "Title for the Billing Address section in order customer data")
        static let shippingTitle = NSLocalizedString("Shipping Address", comment: "Title for the Edit Shipping Address section in order customer data")

        static let noAddress = NSLocalizedString("No address specified.", comment: "Placeholder for empty address in order customer data")
    }
}

struct OrderCustomerSection_Previews: PreviewProvider {
    static var previews: some View {
        let emptyViewModel = EditableOrderViewModel.CustomerDataViewModel(billingAddress: nil, shippingAddress: nil)
        let addressViewModel = EditableOrderViewModel.CustomerDataViewModel(fullName: "Johnny Appleseed",
                                                                       billingAddressFormatted: nil,
                                                                       shippingAddressFormatted: """
                                                                            Johnny Appleseed
                                                                            234 70th Street
                                                                            Niagara Falls NY 14304
                                                                            US
                                                                            """)

        ScrollView {
            OrderCustomerSectionContent(viewModel: emptyViewModel, showAddressForm: .constant(false), safeAreaInsets: .zero)
            OrderCustomerSectionContent(viewModel: addressViewModel, showAddressForm: .constant(false), safeAreaInsets: .zero)
        }
    }
}
