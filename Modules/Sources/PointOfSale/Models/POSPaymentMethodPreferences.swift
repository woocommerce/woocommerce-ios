import Foundation

/// The payment methods that a merchant can reorder. Card payments have a fixed position, so they are not included.
/// The raw values are saved on the device, so do not change them.
enum POSNonCardPaymentMethod: String, CaseIterable {
    case cash
    case scanToPay
    case markAsPaid
}

/// A row in the payment methods settings. One switch controls both the card reader and Tap to Pay.
enum POSPaymentMethodSetting: Hashable {
    case card
    case nonCard(POSNonCardPaymentMethod)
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

    func isEnabled(_ method: POSPaymentMethodSetting) -> Bool {
        switch method {
        case .card:
            isCardEnabled
        case .nonCard(let method):
            !disabledNonCardMethods.contains(method)
        }
    }

    func setting(_ method: POSPaymentMethodSetting, isEnabled: Bool) -> POSPaymentMethodPreferences {
        switch method {
        case .card:
            return .init(isCardEnabled: isEnabled, nonCardMethodOrder: nonCardMethodOrder, disabledNonCardMethods: disabledNonCardMethods)
        case .nonCard(let method):
            let disabledMethods = isEnabled ? disabledNonCardMethods.subtracting([method]) : disabledNonCardMethods.union([method])
            return .init(isCardEnabled: isCardEnabled, nonCardMethodOrder: nonCardMethodOrder, disabledNonCardMethods: disabledMethods)
        }
    }

    func moving(_ method: POSNonCardPaymentMethod, to index: Int) -> POSPaymentMethodPreferences {
        var order = nonCardMethodOrder.filter { $0 != method }
        order.insert(method, at: min(max(index, 0), order.count))
        return .init(isCardEnabled: isCardEnabled, nonCardMethodOrder: order, disabledNonCardMethods: disabledNonCardMethods)
    }
}
