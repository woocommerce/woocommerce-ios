import Foundation
import Testing
import Yosemite
@testable import Networking
@testable import WooCommerce

final class RemoteConfigOverrideStoreTests {
    private let suiteName = "RemoteConfigOverrideStoreTests.\(UUID().uuidString)"
    private let userDefaults: UserDefaults
    private let sut: RemoteConfigOverrideStore

    init() throws {
        userDefaults = try #require(UserDefaults(suiteName: suiteName))
        sut = RemoteConfigOverrideStore(userDefaults: userDefaults)
    }

    deinit {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    @Test func test_overrides_when_nothing_set_then_returns_nil() {
        // Then
        #expect(sut.overrides == nil)
    }

    @Test func test_setOverride_when_values_of_each_type_set_then_stores_one_object_keyed_by_wire_name() throws {
        // When
        sut.setOverride(Data(#""11.0""#.utf8), forKey: "push_notifications_min_woo_version")
        sut.setOverride(Data("5".utf8), forKey: "some_int")
        sut.setOverride(Data("true".utf8), forKey: "some_bool")

        // Then
        let object = try storedObject()
        #expect(object.count == 3)
        #expect(object["push_notifications_min_woo_version"] as? String == "11.0")
        #expect(object["some_int"] as? Int == 5)
        #expect(object["some_bool"] as? Bool == true)
    }

    @Test func test_setOverride_when_value_is_nil_then_removes_only_that_key() throws {
        // Given
        sut.setOverride(Data("5".utf8), forKey: "some_int")
        sut.setOverride(Data("true".utf8), forKey: "some_bool")

        // When
        sut.setOverride(nil, forKey: "some_int")

        // Then
        let object = try storedObject()
        #expect(object.keys.sorted() == ["some_bool"])
    }

    @Test func test_setOverride_when_last_override_removed_then_overrides_is_nil() {
        // Given
        sut.setOverride(Data("5".utf8), forKey: "some_int")

        // When
        sut.setOverride(nil, forKey: "some_int")

        // Then
        #expect(sut.overrides == nil)
    }

    @Test func test_setOverride_when_value_is_not_json_then_keeps_existing_overrides() throws {
        // Given
        sut.setOverride(Data("5".utf8), forKey: "some_int")

        // When
        sut.setOverride(Data("not json".utf8), forKey: "some_bool")

        // Then
        let object = try storedObject()
        #expect(object.keys.sorted() == ["some_int"])
    }

    @Test func test_removeAll_when_overrides_set_then_overrides_is_nil() {
        // Given
        sut.setOverride(Data("5".utf8), forKey: "some_int")
        sut.setOverride(Data("true".utf8), forKey: "some_bool")

        // When
        sut.removeAll()

        // Then
        #expect(sut.overrides == nil)
    }

    @Test func test_overrides_when_read_by_RemoteConfigService_then_override_wins_over_default() throws {
        // Given
        let serviceSuiteName = "\(suiteName).service"
        let serviceDefaults = try #require(UserDefaults(suiteName: serviceSuiteName))
        defer { serviceDefaults.removePersistentDomain(forName: serviceSuiteName) }
        sut.setOverride(Data(#""99.0""#.utf8), forKey: "push_notifications_min_woo_version")
        let store = sut

        // When
        let service = RemoteConfigService(remote: Networking.RemoteConfigRemote(network: MockNetwork()),
                                          identifier: "test",
                                          marketingVersion: "1.0",
                                          userDefaults: serviceDefaults,
                                          overrides: { store.overrides })

        // Then
        #expect(service.values.pushNotificationsMinWooVersion == "99.0")
    }
}

private extension RemoteConfigOverrideStoreTests {
    func storedObject() throws -> [String: Any] {
        let data = try #require(sut.overrides)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
