import Foundation

/// The payment methods that a merchant can reorder. Card payments have a fixed position, so they are not included.
/// The raw values are saved on the device, so do not change them.
enum POSNonCardPaymentMethod: String, CaseIterable {
    case cash
    case scanToPay
    case markAsPaid
}

/// The merchant's payment method switches and order. By default, every method is on.
struct POSPaymentMethodPreferences: Equatable {
    let isCardEnabled: Bool
    /// Every method in the merchant's order, including the ones that are turned off.
    let nonCardMethodOrder: [POSNonCardPaymentMethod]
    let disabledNonCardMethods: Set<POSNonCardPaymentMethod>

    init(isCardEnabled: Bool = true,
         nonCardMethodOrder: [POSNonCardPaymentMethod] = POSNonCardPaymentMethod.allCases,
         disabledNonCardMethods: Set<POSNonCardPaymentMethod> = []) {
        self.isCardEnabled = isCardEnabled
        self.disabledNonCardMethods = disabledNonCardMethods
        // A saved order can lack a method that a later app version adds.
        self.nonCardMethodOrder = (nonCardMethodOrder + POSNonCardPaymentMethod.allCases).reduce(into: []) { order, method in
            if !order.contains(method) {
                order.append(method)
            }
        }
    }

    var enabledNonCardMethods: [POSNonCardPaymentMethod] {
        nonCardMethodOrder.filter { !disabledNonCardMethods.contains($0) }
    }
}
