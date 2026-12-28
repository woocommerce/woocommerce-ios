import CocoaLumberjackSwift
import struct Storage.GeneralAppSettingsStorage
import struct Storage.POSPaymentMethodSettings

protocol POSPaymentSettingsServiceProtocol {
    var isPaymentSuccessSoundEnabled: Bool { get }
    func setPaymentSuccessSoundEnabled(_ isEnabled: Bool)
    func paymentMethodPreferences(for siteID: Int64) -> POSPaymentMethodPreferences
    func setPaymentMethodPreferences(_ preferences: POSPaymentMethodPreferences, for siteID: Int64) throws
}

/// Payment settings set in POS Settings → Payments. They stay on this device and survive app restarts.
/// The success sound applies to every store. Payment methods are kept per store.
struct POSPaymentSettingsService: POSPaymentSettingsServiceProtocol {
    private let generalAppSettings: GeneralAppSettingsStorage

    init(generalAppSettings: GeneralAppSettingsStorage = GeneralAppSettingsStorage()) {
        self.generalAppSettings = generalAppSettings
    }

    var isPaymentSuccessSoundEnabled: Bool {
        generalAppSettings.value(for: \.isPOSPaymentSuccessSoundEnabled)
    }

    func setPaymentSuccessSoundEnabled(_ isEnabled: Bool) {
        do {
            try generalAppSettings.setValue(isEnabled, for: \.isPOSPaymentSuccessSoundEnabled)
        } catch {
            DDLogError("⛔️ POSPaymentSettingsService: Failed to save the payment success sound setting: \(error)")
        }
    }

    func paymentMethodPreferences(for siteID: Int64) -> POSPaymentMethodPreferences {
        guard let settings = generalAppSettings.value(for: \.posPaymentMethodSettingsBySite)[siteID] else {
            return POSPaymentMethodPreferences()
        }
        return POSPaymentMethodPreferences(settings: settings)
    }

    func setPaymentMethodPreferences(_ preferences: POSPaymentMethodPreferences, for siteID: Int64) throws {
        var settingsBySite = generalAppSettings.value(for: \.posPaymentMethodSettingsBySite)
        settingsBySite[siteID] = preferences.settings
        try generalAppSettings.setValue(settingsBySite, for: \.posPaymentMethodSettingsBySite)
    }
}

private extension POSPaymentMethodPreferences {
    init(settings: POSPaymentMethodSettings) {
        self.init(isCardEnabled: settings.isCardEnabled,
                  nonCardMethodOrder: settings.methodOrder.compactMap(POSNonCardPaymentMethod.init),
                  disabledNonCardMethods: Set(settings.disabledMethods.compactMap(POSNonCardPaymentMethod.init)))
    }

    var settings: POSPaymentMethodSettings {
        POSPaymentMethodSettings(isCardEnabled: isCardEnabled,
                                 methodOrder: nonCardMethodOrder.map(\.rawValue),
                                 disabledMethods: nonCardMethodOrder.filter(disabledNonCardMethods.contains).map(\.rawValue))
    }
}
