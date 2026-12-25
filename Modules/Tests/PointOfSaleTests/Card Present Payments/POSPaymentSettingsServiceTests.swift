import Testing
import Foundation
import Storage
@testable import PointOfSale

struct POSPaymentSettingsServiceTests {
    private let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).plist")

    @Test func isPaymentSuccessSoundEnabled_when_nothing_is_stored_then_returns_true() {
        // Given
        let sut = makeService()

        // When
        let isEnabled = sut.isPaymentSuccessSoundEnabled

        // Then
        #expect(isEnabled == true)
    }

    @Test(arguments: [false, true])
    func setPaymentSuccessSoundEnabled_when_read_by_a_new_instance_then_returns_the_saved_value(isEnabled: Bool) {
        // Given
        makeService().setPaymentSuccessSoundEnabled(!isEnabled)

        // When
        makeService().setPaymentSuccessSoundEnabled(isEnabled)

        // Then
        #expect(makeService().isPaymentSuccessSoundEnabled == isEnabled)
        try? FileManager.default.removeItem(at: fileURL)
    }

    @Test func test_paymentMethodPreferences_when_nothing_is_stored_then_returns_defaults() {
        // When
        let preferences = makeService().paymentMethodPreferences(for: 1)

        // Then
        #expect(preferences == POSPaymentMethodPreferences())
    }

    @Test func test_paymentMethodPreferences_when_read_by_a_new_instance_then_returns_the_saved_value() throws {
        // Given
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let preferences = POSPaymentMethodPreferences(isCardEnabled: false,
                                                      nonCardMethodOrder: [.scanToPay, .markAsPaid, .cash],
                                                      disabledNonCardMethods: [.markAsPaid])

        // When
        try makeService().setPaymentMethodPreferences(preferences, for: 1)

        // Then
        #expect(makeService().paymentMethodPreferences(for: 1) == preferences)
    }

    @Test func test_setPaymentMethodPreferences_when_every_method_is_off_then_saves_them_off() throws {
        // Given
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let preferences = POSPaymentMethodPreferences(isCardEnabled: false,
                                                      disabledNonCardMethods: Set(POSNonCardPaymentMethod.allCases))

        // When
        try makeService().setPaymentMethodPreferences(preferences, for: 1)

        // Then
        #expect(makeService().paymentMethodPreferences(for: 1) == preferences)
    }

    @Test func test_setPaymentMethodPreferences_when_another_store_has_preferences_then_keeps_both() throws {
        // Given
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let storeA = POSPaymentMethodPreferences(disabledNonCardMethods: [.cash])
        let storeB = POSPaymentMethodPreferences(isCardEnabled: false)
        try makeService().setPaymentMethodPreferences(storeA, for: 1)

        // When
        try makeService().setPaymentMethodPreferences(storeB, for: 2)

        // Then
        #expect(makeService().paymentMethodPreferences(for: 1) == storeA)
        #expect(makeService().paymentMethodPreferences(for: 2) == storeB)
        #expect(makeService().paymentMethodPreferences(for: 3) == POSPaymentMethodPreferences())
    }

    @Test func test_setPaymentMethodPreferences_when_saved_then_keeps_success_sound_setting() throws {
        // Given
        defer { try? FileManager.default.removeItem(at: fileURL) }
        makeService().setPaymentSuccessSoundEnabled(false)

        // When
        try makeService().setPaymentMethodPreferences(POSPaymentMethodPreferences(isCardEnabled: false), for: 1)

        // Then
        #expect(makeService().isPaymentSuccessSoundEnabled == false)
    }

    @Test func test_paymentMethodPreferences_when_an_unknown_method_is_stored_then_ignores_it() throws {
        // Given
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let settings = POSPaymentMethodSettings(isCardEnabled: true, methodOrder: ["future", "markAsPaid"], disabledMethods: ["future", "cash"])
        try GeneralAppSettingsStorage(fileStorage: PListFileStorage(), fileURL: fileURL).setValue([1: settings], for: \.posPaymentMethodSettingsBySite)

        // When
        let preferences = makeService().paymentMethodPreferences(for: 1)

        // Then
        #expect(preferences == POSPaymentMethodPreferences(nonCardMethodOrder: [.markAsPaid, .cash, .scanToPay], disabledNonCardMethods: [.cash]))
    }
}

private extension POSPaymentSettingsServiceTests {
    /// A new instance over the same file stands in for reading the setting after an app restart.
    func makeService() -> POSPaymentSettingsService {
        POSPaymentSettingsService(generalAppSettings: GeneralAppSettingsStorage(fileStorage: PListFileStorage(), fileURL: fileURL))
    }
}
