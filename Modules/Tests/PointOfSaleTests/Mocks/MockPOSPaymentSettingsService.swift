@testable import PointOfSale

final class MockPOSPaymentSettingsService: POSPaymentSettingsServiceProtocol {
    var isPaymentSuccessSoundEnabled: Bool = true
    private(set) var setPaymentSuccessSoundEnabledValues: [Bool] = []
    var paymentMethodPreferencesBySite: [Int64: POSPaymentMethodPreferences] = [:]
    var paymentMethodPreferencesError: Error?

    func setPaymentSuccessSoundEnabled(_ isEnabled: Bool) {
        setPaymentSuccessSoundEnabledValues.append(isEnabled)
        isPaymentSuccessSoundEnabled = isEnabled
    }

    func paymentMethodPreferences(for siteID: Int64) -> POSPaymentMethodPreferences {
        paymentMethodPreferencesBySite[siteID] ?? POSPaymentMethodPreferences()
    }

    func setPaymentMethodPreferences(_ preferences: POSPaymentMethodPreferences, for siteID: Int64) throws {
        if let paymentMethodPreferencesError {
            throw paymentMethodPreferencesError
        }
        paymentMethodPreferencesBySite[siteID] = preferences
    }
}
