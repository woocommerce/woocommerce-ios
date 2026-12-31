import Foundation
import Testing
@testable import PointOfSale

struct POSCompatiblePrintersNoticePreferencesTests {
    @Test func test_isDismissed_when_never_dismissed_then_is_false() throws {
        // Given
        let scope = try PreferencesScope()

        // When
        let sut = POSCompatiblePrintersNoticePreferences(userDefaults: scope.defaults)

        // Then
        #expect(!sut.isDismissed)
    }

    @Test func test_markDismissed_when_reloaded_then_stays_dismissed() throws {
        // Given
        let scope = try PreferencesScope()

        // When
        POSCompatiblePrintersNoticePreferences(userDefaults: scope.defaults).markDismissed()

        // Then
        #expect(POSCompatiblePrintersNoticePreferences(userDefaults: scope.defaults).isDismissed)
    }

    @Test func test_clear_when_dismissed_then_shows_the_notice_again_and_preserves_other_preferences() throws {
        // Given
        let scope = try PreferencesScope()
        let sut = POSCompatiblePrintersNoticePreferences(userDefaults: scope.defaults)
        sut.markDismissed()
        scope.defaults.set("keep", forKey: "unrelated.preference")

        // When
        sut.clear()

        // Then
        #expect(!sut.isDismissed)
        #expect(scope.defaults.string(forKey: "unrelated.preference") == "keep")
    }
}

private final class PreferencesScope {
    let defaults: UserDefaults
    private let suiteName = "POSCompatiblePrintersNoticePreferencesTests.\(UUID().uuidString)"

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }
}
