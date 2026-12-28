import Foundation
import Testing
@testable import PointOfSale

@MainActor
struct POSPaymentMethodPreferencesModelTests {
    private let paymentSettings = MockPOSPaymentSettingsService()

    @Test func test_init_when_store_has_saved_preferences_then_loads_them() {
        // Given
        let saved = POSPaymentMethodPreferences(disabledNonCardMethods: [.cash])
        paymentSettings.paymentMethodPreferencesBySite = [1: saved]

        // When
        let sut = POSPaymentMethodPreferencesModel(siteID: 1, paymentSettings: paymentSettings)
        let otherStore = POSPaymentMethodPreferencesModel(siteID: 2, paymentSettings: paymentSettings)

        // Then
        #expect(sut.preferences == saved)
        #expect(otherStore.preferences == POSPaymentMethodPreferences())
    }

    @Test func test_save_when_storage_succeeds_then_updates_preferences() throws {
        // Given
        let sut = POSPaymentMethodPreferencesModel(siteID: 1, paymentSettings: paymentSettings)
        let updated = POSPaymentMethodPreferences(isCardEnabled: false)

        // When
        try sut.save(updated)

        // Then
        #expect(sut.preferences == updated)
        #expect(paymentSettings.paymentMethodPreferencesBySite == [1: updated])
    }

    @Test func test_save_when_storage_fails_then_throws_and_keeps_previous_preferences() {
        // Given
        paymentSettings.paymentMethodPreferencesError = NSError(domain: "test", code: 0)
        let sut = POSPaymentMethodPreferencesModel(siteID: 1, paymentSettings: paymentSettings)

        // When
        #expect(throws: NSError.self) {
            try sut.save(POSPaymentMethodPreferences(isCardEnabled: false))
        }

        // Then
        #expect(sut.preferences == POSPaymentMethodPreferences())
    }
}
