import Foundation
import Testing
@testable import PointOfSale

@MainActor
struct POSLockSettingsTests {
    private let defaultsScope = POSLockSettingsTestDefaults()

    @Test func test_preferences_when_nothing_is_saved_then_uses_spec_defaults() {
        // Given / When
        let sut = POSLockSettings(siteID: 1, userDefaults: defaultsScope.defaults)

        // Then
        #expect(sut.preferences.locksInBackground)
        #expect(!sut.preferences.locksAfterSale)
        #expect(sut.preferences.inactivityTimeout == .fiveMinutes)
    }

    @Test func test_update_when_settings_are_recreated_then_keeps_values_for_that_store_only() {
        // Given
        let sut = POSLockSettings(siteID: 1, userDefaults: defaultsScope.defaults)

        // When
        sut.update {
            $0.locksInBackground = false
            $0.locksAfterSale = true
            $0.inactivityTimeout = .fifteenMinutes
        }

        // Then
        let recreated = POSLockSettings(siteID: 1, userDefaults: defaultsScope.defaults)
        #expect(recreated.preferences == POSLockPreferences(locksInBackground: false,
                                                            locksAfterSale: true,
                                                            inactivityTimeout: .fifteenMinutes))
        #expect(POSLockSettings(siteID: 2, userDefaults: defaultsScope.defaults).preferences == POSLockPreferences())
    }

    @Test func test_update_when_repeated_then_tracks_only_saved_changes() {
        // Given
        let analytics = MockPOSAnalytics()
        let settings = POSLockSettings(siteID: 1, userDefaults: defaultsScope.defaults, analytics: analytics)
        #expect(analytics.events.isEmpty)

        // When
        settings.update { $0.locksInBackground = false }
        settings.update { $0.locksInBackground = false }
        settings.update { $0.inactivityTimeout = .never }

        // Then
        #expect(analytics.events.map(\.eventName) == ["pos_lock_setting_changed", "pos_lock_setting_changed"])
        #expect(analytics.events.compactMap { $0.properties["setting"] as? String } == ["lock_on_background", "inactivity_timeout"])
        #expect(analytics.events.first?.properties["new_value"] as? String == "false")
        #expect(analytics.events.last?.properties["new_value"] as? String == "never")
    }

    @Test(arguments: [true, false])
    func test_update_when_switches_change_then_tracks_string_values(isEnabled: Bool) {
        // Given
        let analytics = MockPOSAnalytics()
        let settings = POSLockSettings(siteID: 1, userDefaults: defaultsScope.defaults, analytics: analytics)
        settings.update {
            $0.locksInBackground = !isEnabled
            $0.locksAfterSale = !isEnabled
        }
        analytics.events.removeAll()

        // When
        settings.update {
            $0.locksInBackground = isEnabled
            $0.locksAfterSale = isEnabled
        }

        // Then
        #expect(analytics.events.map(\.eventName) == ["pos_lock_setting_changed", "pos_lock_setting_changed"])
        #expect(analytics.events.compactMap { $0.properties["setting"] as? String } == ["lock_on_background", "lock_after_sale"])
        #expect(analytics.events.compactMap { $0.properties["new_value"] as? String } == Array(repeating: isEnabled ? "true" : "false", count: 2))
    }

    @Test(arguments: zip(POSInactivityLockTimeout.allCases, ["never", "1", "2", "5", "10", "15"]))
    func test_update_when_timeout_changes_then_tracks_string_value(timeout: POSInactivityLockTimeout, expectedValue: String) {
        // Given
        let analytics = MockPOSAnalytics()
        let settings = POSLockSettings(siteID: 1, userDefaults: defaultsScope.defaults, analytics: analytics)
        settings.update { $0.inactivityTimeout = timeout == .never ? .oneMinute : .never }
        analytics.events.removeAll()

        // When
        settings.update { $0.inactivityTimeout = timeout }

        // Then
        #expect(analytics.events.count == 1)
        #expect(analytics.events.first?.eventName == "pos_lock_setting_changed")
        #expect(analytics.events.first?.properties["setting"] as? String == "inactivity_timeout")
        #expect(analytics.events.first?.properties["new_value"] as? String == expectedValue)
    }

    @Test func test_clearAll_when_logging_out_then_restores_defaults_for_every_store() throws {
        // Given
        POSLockSettings(siteID: 1, userDefaults: defaultsScope.defaults).update { $0.locksAfterSale = true }
        POSLockSettings(siteID: 2, userDefaults: defaultsScope.defaults).update { $0.inactivityTimeout = .never }

        // When
        try POSRolesPersistence.clearAll(pinStorage: InMemoryPOSSecureStorage(), userDefaults: defaultsScope.defaults)

        // Then
        #expect(POSLockSettings(siteID: 1, userDefaults: defaultsScope.defaults).preferences == POSLockPreferences())
        #expect(POSLockSettings(siteID: 2, userDefaults: defaultsScope.defaults).preferences == POSLockPreferences())
    }

    @Test func test_preferences_when_saved_data_is_unreadable_then_uses_defaults() {
        // Given
        defaultsScope.defaults.set(Data("invalid".utf8), forKey: "com.woocommerce.pos.lockSettings.1")

        // When
        let sut = POSLockSettings(siteID: 1, userDefaults: defaultsScope.defaults)

        // Then
        #expect(sut.preferences == POSLockPreferences())
    }

    @Test func test_preferences_when_saved_data_has_removed_launch_lock_setting_then_keeps_other_values() {
        // Given
        let saved = #"{"locksWhenPOSOpens":false,"locksInBackground":false,"locksAfterSale":true,"inactivityTimeout":15}"#
        defaultsScope.defaults.set(Data(saved.utf8), forKey: "com.woocommerce.pos.lockSettings.1")

        // When
        let sut = POSLockSettings(siteID: 1, userDefaults: defaultsScope.defaults)

        // Then
        #expect(sut.preferences == POSLockPreferences(locksInBackground: false, locksAfterSale: true, inactivityTimeout: .fifteenMinutes))
    }

    @Test(arguments: POSInactivityLockTimeout.allCases)
    func test_interval_when_timeout_is_selected_then_matches_minutes_or_never(timeout: POSInactivityLockTimeout) {
        // Given / When
        let interval = timeout.interval

        // Then
        #expect(interval == (timeout == .never ? nil : TimeInterval(timeout.rawValue) * 60))
    }
}

private final class POSLockSettingsTestDefaults {
    let defaults: UserDefaults
    private let name = "POSLockSettingsTests.\(UUID().uuidString)"
    init() { defaults = UserDefaults(suiteName: name) ?? .standard }
    deinit { defaults.removePersistentDomain(forName: name) }
}
