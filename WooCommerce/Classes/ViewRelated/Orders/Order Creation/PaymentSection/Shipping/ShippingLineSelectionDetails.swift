import SwiftUI
import WooFoundation
import Yosemite

/// View to add/edit a single shipping line in an order, including shipping method selection, with the option to remove it.
///
struct ShippingLineSelectionDetails: View {

    /// View model to drive the view content
    ///
    @StateObject var viewModel: ShippingLineSelectionDetailsViewModel
    @State private var keyboardObserver = KeyboardObserver()

    @Environment(\.dismiss) var dismiss

    @State private var isMethodPickerPresented = false
    @FocusState private var isNameFieldFocused: Bool

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                List {
                    // MARK: Shipping Method
                    Button {
                        // Dismissing the keyboard before the push keeps SwiftUI's keyboard avoidance working
                        // when this screen returns: pushing while the keyboard is visible permanently breaks
                        // the keyboard safe area for the rest of the sheet's lifetime.
                        endEditing()
                        isMethodPickerPresented = true
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(Localization.methodTitle)
                                    .font(.title3)
                                    .foregroundColor(Color(.textSubtle))
                                Text(viewModel.selectedMethod.title)
                                    .font(.title2.bold())
                                    .foregroundColor(viewModel.selectedMethodColor)
                            }
                            Spacer()
                            DisclosureIndicator()
                        }
                    }

                    // MARK: Amount
                    VStack(alignment: .leading) {
                        Text(Localization.amountTitle)
                            .font(.title3)
                            .foregroundColor(Color(.textSubtle))
                        FormattableAmountTextField(viewModel: viewModel.formattableAmountViewModel)
                    }

                    // MARK: Name
                    VStack(alignment: .leading) {
                        Text(Localization.nameTitle)
                            .font(.title3)
                            .foregroundColor(Color(.textSubtle))
                        TextField(Localization.namePlaceholder, text: $viewModel.methodTitle)
                            .secondaryTitleStyle()
                            .focused($isNameFieldFocused)
                            .accessibilityIdentifier(Accessibility.nameField)
                    }

                    // MARK: Delete Shipping Button
                    Button(Localization.deleteShippingButton) {
                        viewModel.removeShippingLine()
                        dismiss()
                    }
                    .foregroundColor(.init(uiColor: .error))
                    .buttonStyle(RoundedBorderedStyle(borderColor: .init(uiColor: .error)))
                    .renderedIf(viewModel.isExistingShippingLine)
                    .listRowSeparator(.hidden, edges: .bottom)
                }
                .listStyle(.plain)
                .mask(Rectangle().ignoresSafeArea(.container, edges: .bottom))
                .safeAreaInset(edge: .bottom, spacing: .zero, content: {
                    // MARK: Add Shipping Button
                    Button(Localization.doneButton(isEditing: viewModel.isExistingShippingLine)) {
                        viewModel.saveData()
                        dismiss()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!viewModel.enableDoneButton)
                    .accessibilityIdentifier(Accessibility.doneButton)
                    .padding([.top, .horizontal])
                    .padding(.bottom, keyboardObserver.isKeyboardVisible || geometry.safeAreaInsets.bottom == 0 ? Layout.footerBottomPadding : 0)
                    .background(Color(.systemBackground), ignoresSafeAreaEdges: .bottom)
                })
                .navigationDestination(isPresented: $isMethodPickerPresented) {
                    if viewModel.zoneSections.isNotEmpty {
                        ShippingMethodPickerList(zoneSections: viewModel.zoneSections,
                                                 otherMethods: viewModel.shippingMethods,
                                                 selectedKey: viewModel.selectedMethodKey,
                                                 onZoneMethodSelection: viewModel.selectZoneMethod,
                                                 onMethodSelection: viewModel.selectMethod)
                    } else {
                        SingleSelectionList(title: Localization.methodTitle,
                                            items: viewModel.shippingMethods,
                                            contentKeyPath: \.title,
                                            selected: $viewModel.selectedMethod,
                                            showDoneButton: false,
                                            backgroundColor: nil) { method in
                            viewModel.selectMethod(method)
                        }
                    }
                }
                .navigationTitle(Localization.shipping)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(Localization.cancel) {
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}

private extension ShippingLineSelectionDetails {
    func endEditing() {
        viewModel.formattableAmountViewModel.isFocused = false
        isNameFieldFocused = false
        // Resign synchronously as well: the focus bindings above take effect on the next view update,
        // which is after the push has started — late enough for UIKit to capture the field as the
        // navigation stack's first responder and restore it (with the keyboard) on pop.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// Method picker with a section per shipping zone above the "Other methods" section.
///
private struct ShippingMethodPickerList: View {
    typealias ViewModel = ShippingLineSelectionDetailsViewModel

    let zoneSections: [ViewModel.ZoneSection]
    let otherMethods: [ShippingMethod]
    let selectedKey: ViewModel.MethodKey
    let onZoneMethodSelection: (ViewModel.ZoneMethodOption) -> Void
    let onMethodSelection: (ShippingMethod) -> Void

    var body: some View {
        List {
            ForEach(zoneSections) { zone in
                Section(zone.title) {
                    ForEach(zone.options) { option in
                        row(title: option.title, selected: option.key == selectedKey) {
                            onZoneMethodSelection(option)
                        }
                    }
                }
            }
            Section(ShippingLineSelectionDetails.Localization.otherMethodsSection) {
                ForEach(otherMethods, id: \.self) { method in
                    row(title: method.title, selected: ViewModel.MethodKey(methodID: method.methodID, instanceID: nil) == selectedKey) {
                        onMethodSelection(method)
                    }
                }
            }
        }
        .listStyle(.plain)
        .mask(Rectangle().ignoresSafeArea(.container, edges: .bottom))
        .navigationTitle(ShippingLineSelectionDetails.Localization.methodTitle)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(title: String, selected: Bool, onTap: @escaping () -> Void) -> some View {
        SelectableItemRow(title: title,
                          selected: selected,
                          displayMode: .compact,
                          alignment: .trailing)
        .onTapGesture(perform: onTap)
        .listRowInsets(.zero)
    }
}

private extension ShippingLineSelectionDetails {
    enum Layout {
        static let footerBottomPadding: CGFloat = 16
    }

    enum Localization {
        static let shipping = NSLocalizedString("order.shippingLineDetails.shippingTitle",
                                                value: "Shipping",
                                                comment: "Title for the Shipping Line Details screen during order creation")
        static let cancel = NSLocalizedString("order.shippingLineDetails.cancel",
                                              value: "Cancel",
                                              comment: "Text for the cancel button in the Shipping Line Details screen")

        static let methodTitle = NSLocalizedString("order.shippingLineDetails.method",
                                                 value: "Method",
                                                 comment: "Title above the shipping method field on the Shipping Line Details screen")

        static let amountTitle = NSLocalizedString("order.shippingLineDetails.amount",
                                                 value: "Amount",
                                                 comment: "Title above the amount field on the Shipping Line Details screen")

        static let otherMethodsSection = NSLocalizedString("order.shippingLineDetails.otherMethodsSection",
                                                           value: "Other methods",
                                                           comment: "Title of the section with shipping method types, below the shipping zone sections, " +
                                                           "in the shipping method picker on the Shipping Line Details screen")

        static let nameTitle = NSLocalizedString("order.shippingLineDetails.name",
                                                 value: "Name",
                                                 comment: "Title above the name field on the Shipping Line Details screen")
        static let namePlaceholder = NSLocalizedString("order.shippingLineDetails.namePlaceholder",
                                                       value: "Shipping",
                                                       comment: "Placeholder for the name field on the Shipping Line Details screen")

        static func doneButton(isEditing: Bool) -> String {
            if isEditing {
                return editShippingButton
            } else {
                return addShippingButton
            }
        }
        static let editShippingButton = NSLocalizedString("order.shippingLineDetails.editShipping",
                                                          value: "Edit Shipping",
                                                          comment: "Button to edit a shipping line to the order during order creation")
        static let addShippingButton = NSLocalizedString("order.shippingLineDetails.addShipping",
                                                         value: "Add Shipping",
                                                         comment: "Button to add a shipping line to the order during order creation")
        static let deleteShippingButton = NSLocalizedString("order.shippingLineDetails.removeShipping",
                                                            value: "Remove Shipping from Order",
                                                            comment: "Button to remove a shipping line from the order during order creation")
    }

    enum Accessibility {
        static let nameField = "add-shipping-name-field"
        static let doneButton = "add-shipping-done-button"
    }
}

#Preview("Add shipping") {
    ShippingLineSelectionDetails(viewModel: ShippingLineSelectionDetailsViewModel(siteID: 1,
                                                                                  shippingID: nil,
                                                                                  initialMethodID: "",
                                                                                  initialMethodTitle: "",
                                                                                  shippingTotal: "",
                                                                                  didSelectSave: { _ in },
                                                                                  didSelectRemove: { _ in }))
}

#Preview("Edit shipping") {
    ShippingLineSelectionDetails(viewModel: ShippingLineSelectionDetailsViewModel(siteID: 1,
                                                                                  shippingID: 1,
                                                                                  initialMethodID: "flat_rate",
                                                                                  initialMethodTitle: "Shipping",
                                                                                  shippingTotal: "10.00",
                                                                                  didSelectSave: { _ in },
                                                                                  didSelectRemove: { _ in }))
}

#Preview("Method picker with zones") {
    NavigationStack {
        ShippingMethodPickerList(zoneSections: [
            .init(id: 1, title: "United States", options: [
                .init(methodID: "flat_rate", instanceID: "3", title: "2-Day", cost: "35"),
                .init(methodID: "free_shipping", instanceID: "4", title: "Free shipping", cost: nil)
            ]),
            .init(id: 0, title: "Locations not covered by your other zones", options: [
                .init(methodID: "flat_rate", instanceID: "5", title: "Intl", cost: "50")
            ])
        ],
                                 otherMethods: [
                                    ShippingMethod(siteID: 1, methodID: "flat_rate", title: "Flat rate"),
                                    ShippingMethod(siteID: 1, methodID: "other", title: "Other")
                                 ],
                                 selectedKey: .init(methodID: "flat_rate", instanceID: "3"),
                                 onZoneMethodSelection: { _ in },
                                 onMethodSelection: { _ in })
    }
}
