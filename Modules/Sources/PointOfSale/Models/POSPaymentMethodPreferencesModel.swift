import Foundation
import Observation

/// The current store's payment method preferences, shared by POS settings and checkout.
@MainActor
@Observable
final class POSPaymentMethodPreferencesModel {
    private(set) var preferences: POSPaymentMethodPreferences

    @ObservationIgnored private let siteID: Int64
    @ObservationIgnored private let paymentSettings: POSPaymentSettingsServiceProtocol

    init(siteID: Int64, paymentSettings: POSPaymentSettingsServiceProtocol) {
        self.siteID = siteID
        self.paymentSettings = paymentSettings
        self.preferences = paymentSettings.paymentMethodPreferences(for: siteID)
    }

    /// Keeps the previous preferences when saving fails.
    func save(_ preferences: POSPaymentMethodPreferences) throws {
        try paymentSettings.setPaymentMethodPreferences(preferences, for: siteID)
        self.preferences = preferences
    }
}
