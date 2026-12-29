import Foundation
import Testing
@testable import Yosemite

struct RemoteConfigOverrideStoreTests {
    private static let key = "remote-config-overrides"
    private let userDefaults: UserDefaults

    init() throws {
        userDefaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    }

    @Test func test_overrides_when_nothing_set_then_returns_empty_so_fetched_values_apply() {
        // Given
        let sut = RemoteConfigOverrideStore(userDefaults: userDefaults)

        // When
        let overrides = sut.overrides

        // Then
        #expect(overrides.isEmpty)
    }

    @Test func test_setOverride_when_several_keys_of_different_types_set_then_reads_them_all_back() {
        // Given
        let sut = RemoteConfigOverrideStore(userDefaults: userDefaults)

        // When
        sut.setOverride(.string("text"), forKey: "a_string")
        sut.setOverride(.int(5), forKey: "an_int")
        sut.setOverride(.double(5.5), forKey: "a_double")
        sut.setOverride(.bool(false), forKey: "a_bool")

        // Then
        let reader = RemoteConfigOverrideStore(userDefaults: userDefaults)
        #expect(reader.overrides == ["a_string": .string("text"), "an_int": .int(5), "a_double": .double(5.5), "a_bool": .bool(false)])
    }

    @Test func test_setOverride_when_value_is_nil_then_removes_only_that_key() {
        // Given
        let sut = RemoteConfigOverrideStore(userDefaults: userDefaults)
        sut.setOverride(.int(1), forKey: "removed")
        sut.setOverride(.bool(true), forKey: "kept")

        // When
        sut.setOverride(nil, forKey: "removed")

        // Then
        #expect(sut.overrides == ["kept": .bool(true)])
    }

    @Test func test_setOverride_when_last_key_removed_then_stored_entry_is_gone_so_no_empty_data_lingers() {
        // Given
        let sut = RemoteConfigOverrideStore(userDefaults: userDefaults)
        sut.setOverride(.int(1), forKey: "only")

        // When
        sut.setOverride(nil, forKey: "only")

        // Then
        #expect(userDefaults.object(forKey: Self.key) == nil)
    }

    @Test func test_removeAll_when_overrides_set_then_clears_them_all() {
        // Given
        let sut = RemoteConfigOverrideStore(userDefaults: userDefaults)
        sut.setOverride(.int(1), forKey: "first")
        sut.setOverride(.string("two"), forKey: "second")

        // When
        sut.removeAll()

        // Then
        #expect(sut.overrides.isEmpty)
        #expect(userDefaults.object(forKey: Self.key) == nil)
    }
}
