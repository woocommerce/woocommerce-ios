@testable import PointOfSale

final class MockPOSPaymentSettingsService: POSPaymentSettingsServiceProtocol {
    var isPaymentSuccessSoundEnabled: Bool = true

    func setPaymentSuccessSoundEnabled(_ isEnabled: Bool) {
        isPaymentSuccessSoundEnabled = isEnabled
    }

    func paymentMethodPreferences(for siteID: Int64) -> POSPaymentMethodPreferences {
        POSPaymentMethodPreferences()
    }

    func setPaymentMethodPreferences(_ preferences: POSPaymentMethodPreferences, for siteID: Int64) {}
}
