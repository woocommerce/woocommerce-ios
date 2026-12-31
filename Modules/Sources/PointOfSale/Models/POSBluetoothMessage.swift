import Foundation

/// What to tell the merchant when Bluetooth stops a device from connecting.
enum POSBluetoothMessage {
    /// The app's Bluetooth permission is denied.
    case accessRequired
    /// The device's Bluetooth is switched off.
    case unavailable

    var title: String {
        switch self {
        case .accessRequired:
            Localization.accessRequiredTitle
        case .unavailable:
            Localization.unavailableTitle
        }
    }

    var message: String {
        switch self {
        case .accessRequired:
            Localization.accessRequiredMessage
        case .unavailable:
            Localization.unavailableMessage
        }
    }
}

private extension POSBluetoothMessage {
    enum Localization {
        static let accessRequiredTitle = NSLocalizedString(
            "pointOfSale.bluetooth.accessRequired.title",
            value: "Bluetooth access required",
            comment: "Title shown in POS when a device such as a receipt printer can't connect because the app has no Bluetooth permission.")

        static let accessRequiredMessage = NSLocalizedString(
            "pointOfSale.bluetooth.accessRequired.message",
            value: "Allow Bluetooth access to connect your devices.",
            comment: "Message shown in POS when a device such as a receipt printer can't connect because the app has no Bluetooth "
                + "permission. A button below opens the app's page in the iOS Settings app.")

        static let unavailableTitle = NSLocalizedString(
            "pointOfSale.bluetooth.unavailable.title",
            value: "Bluetooth unavailable",
            comment: "Title shown in POS when a device such as a receipt printer can't connect because Bluetooth is switched off.")

        static let unavailableMessage = NSLocalizedString(
            "pointOfSale.bluetooth.unavailable.message",
            value: "Turn on Bluetooth to connect your device.",
            comment: "Message shown in POS when a device such as a receipt printer can't connect because Bluetooth is switched off.")
    }
}
