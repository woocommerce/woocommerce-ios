import Foundation
import Testing
@testable import Yosemite

struct FetchedConfigStoreTests {
    private let userDefaults: UserDefaults

    init() throws {
        userDefaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    }

    @Test func test_config_when_nothing_saved_then_returns_nil_so_callers_fall_back_to_defaults() {
        // Given
        let sut = FetchedConfigStore(marketingVersion: "1.0", userDefaults: userDefaults)

        // When
        let config = sut.config

        // Then
        #expect(config == nil)
    }

    @Test func test_config_when_all_value_types_saved_then_reads_them_back_unchanged() {
        // Given
        let sut = FetchedConfigStore(marketingVersion: "1.0", userDefaults: userDefaults)
        let saved: RemoteConfigValues = ["a_string": .string("text"), "an_int": .int(5), "a_double": .double(5.5), "a_bool": .bool(true)]

        // When
        sut.save(saved)

        // Then
        let reader = FetchedConfigStore(marketingVersion: "1.0", userDefaults: userDefaults)
        #expect(reader.config == saved)
    }

    @Test func test_config_when_saved_by_another_marketing_version_then_returns_nil_so_old_values_do_not_leak_into_a_new_release() {
        // Given
        FetchedConfigStore(marketingVersion: "1.0", userDefaults: userDefaults).save(["key": .int(1)])

        // When
        let config = FetchedConfigStore(marketingVersion: "2.0", userDefaults: userDefaults).config

        // Then
        #expect(config == nil)
    }

    @Test func test_save_when_called_again_then_replaces_the_earlier_config_so_dropped_keys_do_not_linger() {
        // Given
        let sut = FetchedConfigStore(marketingVersion: "1.0", userDefaults: userDefaults)
        sut.save(["old": .int(1), "kept": .string("before")])

        // When
        sut.save(["kept": .string("after")])

        // Then
        #expect(sut.config == ["kept": .string("after")])
    }
}
