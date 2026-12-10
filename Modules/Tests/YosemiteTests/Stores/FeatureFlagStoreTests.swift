import XCTest
import YosemiteTestHelpers
@testable import Networking
@testable import Yosemite

final class FeatureFlagStoreTests: XCTestCase {
    /// Mock Dispatcher.
    private var dispatcher: Dispatcher!

    /// Mock Storage: InMemory.
    private var storageManager: MockStorageManager!

    /// Mock Network: Allows us to inject predefined responses.
    private var network: MockNetwork!

    private var remote: MockFeatureFlagRemote!
    private var store: FeatureFlagStore!
    private var currentDate: Date!
    private var rolesDefaults: UserDefaults!
    private var rolesFlag: POSRolesRemoteFeatureFlag!

    override func setUp() {
        super.setUp()
        dispatcher = Dispatcher()
        storageManager = MockStorageManager()
        network = MockNetwork()
        remote = MockFeatureFlagRemote()
        currentDate = Date()
        rolesDefaults = UserDefaults(suiteName: UUID().uuidString)!
        rolesFlag = POSRolesRemoteFeatureFlag(userDefaults: rolesDefaults)
        store = FeatureFlagStore(dispatcher: dispatcher,
                                 storageManager: storageManager,
                                 network: network,
                                 remote: remote,
                                 rolesFlag: rolesFlag,
                                 currentDate: { self.currentDate })
    }

    override func tearDown() {
        store = nil
        remote = nil
        network = nil
        storageManager = nil
        dispatcher = nil
        currentDate = nil
        rolesDefaults.removeObject(forKey: "woo_pos_roles")
        rolesDefaults = nil
        rolesFlag = nil
        super.tearDown()
    }

    func test_roles_when_remote_flips_then_applies_on_next_launch_only() {
        // Given a launch with no saved remote value
        XCTAssertNil(rolesFlag.valueAtLaunch)
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.pointOfSaleRoles: true]))

        // When
        fetchRoles()

        // Then this launch is unchanged; the next launch uses the fetched value
        XCTAssertNil(rolesFlag.valueAtLaunch)
        let nextLaunch = POSRolesRemoteFeatureFlag(userDefaults: rolesDefaults)
        XCTAssertEqual(nextLaunch.valueAtLaunch, true)

        // When the server disables Roles during the same session
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.pointOfSaleRoles: false]))
        fetchRoles()

        // Then only a later launch sees false
        XCTAssertEqual(nextLaunch.valueAtLaunch, true)
        XCTAssertEqual(POSRolesRemoteFeatureFlag(userDefaults: rolesDefaults).valueAtLaunch, false)
    }

    func test_roles_when_key_missing_or_fetch_fails_then_keeps_previous_saved_value() {
        for previous in [true, false] {
            // Given
            rolesFlag.saveForNextLaunch(previous)

            // When
            remote.whenLoadingAllFeatureFlags(thenReturn: .success([.pointOfSale: true]))
            fetchRoles()
            // Then
            XCTAssertEqual(POSRolesRemoteFeatureFlag(userDefaults: rolesDefaults).valueAtLaunch, previous)

            // When
            remote.whenLoadingAllFeatureFlags(thenReturn: .failure(NetworkError.timeout()))
            fetchRoles()
            // Then
            XCTAssertEqual(POSRolesRemoteFeatureFlag(userDefaults: rolesDefaults).valueAtLaunch, previous)
        }
    }

    func test_roles_when_no_saved_value_and_key_missing_or_fetch_fails_then_keeps_build_fallback_available() {
        // Given
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([:]))
        // When
        fetchRoles()
        // Then
        XCTAssertNil(POSRolesRemoteFeatureFlag(userDefaults: rolesDefaults).valueAtLaunch)

        // Given
        remote.whenLoadingAllFeatureFlags(thenReturn: .failure(NetworkError.timeout()))
        // When
        fetchRoles()
        // Then
        XCTAssertNil(POSRolesRemoteFeatureFlag(userDefaults: rolesDefaults).valueAtLaunch)
    }

    private func fetchRoles() {
        waitFor { promise in
            self.store.onAction(FeatureFlagAction.isRemoteFeatureFlagEnabled(.pointOfSaleRoles, defaultValue: false, useCache: false) { _ in
                promise(())
            })
        }
    }

    func test_isRemoteFeatureFlagEnabled_returns_value_from_remote_on_success() throws {
        // Given
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: true]))

        // When
        let isEnabled = waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { result in
                promise(result)
            })
        }

        // Then
        XCTAssertTrue(isEnabled)
    }

    func test_isRemoteFeatureFlagEnabled_returns_default_value_on_failure() throws {
        // Given
        remote.whenLoadingAllFeatureFlags(thenReturn: .failure(NetworkError.timeout()))

        // When
        let isEnabled = waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { result in
                    promise(result)
                })
        }

        // Then
        XCTAssertFalse(isEnabled)
    }

    func test_isRemoteFeatureFlagEnabled_when_useCache_is_true_returns_cached_value_without_remote_call() throws {
        // Given
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: true]))

        // First call to populate the cache
        waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { _ in
                    promise(())
                })
        }

        // Change the remote response to verify cache is used
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: false]))

        // When
        let isEnabled = waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { result in
                    promise(result)
                })
        }

        // Then - should return cached value (true), not the new remote value (false)
        XCTAssertTrue(isEnabled)
        XCTAssertEqual(remote.loadAllFeatureFlagsCallCount, 1)
    }

    func test_isRemoteFeatureFlagEnabled_when_useCache_is_false_fetches_from_remote() throws {
        // Given
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: true]))

        // First call to populate the cache
        waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { _ in
                    promise(())
                })
        }

        // Change the remote response
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: false]))

        // When - use useCache: false to force remote fetch
        let isEnabled = waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: true, useCache: false) { result in
                    promise(result)
                })
        }

        // Then - should return the new remote value (false)
        XCTAssertFalse(isEnabled)
        XCTAssertEqual(remote.loadAllFeatureFlagsCallCount, 2)
    }

    func test_isRemoteFeatureFlagEnabled_when_cache_is_expired_fetches_from_remote() throws {
        // Given
        let cacheMaxAge: TimeInterval = 24 * 60 * 60
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: true]))

        // First call to populate the cache
        waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { _ in
                    promise(())
                })
        }

        // Advance time past the 24-hour limit
        currentDate = currentDate.addingTimeInterval(cacheMaxAge + 1)

        // Change the remote response
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: false]))

        // When - useCache is true but cache is expired
        let isEnabled = waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: true, useCache: true) { result in
                    promise(result)
                })
        }

        // Then - should fetch from remote and return the new value (false)
        XCTAssertFalse(isEnabled)
        XCTAssertEqual(remote.loadAllFeatureFlagsCallCount, 2)
    }

    func test_isRemoteFeatureFlagEnabled_when_cache_is_not_expired_returns_cached_value() throws {
        // Given
        let cacheMaxAge: TimeInterval = 24 * 60 * 60
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: true]))

        // First call to populate the cache
        waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { _ in
                    promise(())
                })
        }

        // Advance time but stay within the 24-hour limit
        currentDate = currentDate.addingTimeInterval(cacheMaxAge - 1)

        // Change the remote response
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: false]))

        // When
        let isEnabled = waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { result in
                    promise(result)
                })
        }

        // Then - should return cached value (true), not the new remote value (false)
        XCTAssertTrue(isEnabled)
        XCTAssertEqual(remote.loadAllFeatureFlagsCallCount, 1)
    }

    func test_isRemoteFeatureFlagEnabled_when_useCache_is_false_updates_cache() throws {
        // Given
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: true]))

        // First call to populate the cache
        waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { _ in
                    promise(())
                })
        }

        // Change the remote response and fetch with useCache: false
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: false]))
        waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: true, useCache: false) { _ in
                    promise(())
                })
        }

        // When - fetch with useCache: true, should use updated cache
        let isEnabled = waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: true, useCache: true) { result in
                    promise(result)
                })
        }

        // Then - should return the updated cached value (false)
        XCTAssertFalse(isEnabled)
        XCTAssertEqual(remote.loadAllFeatureFlagsCallCount, 2)
    }

    func test_loadRemoteFeatureFlagsInEffect_reports_nothing_when_no_fetch_has_succeeded() throws {
        // Given
        // No fetch has been performed.

        // When
        let values: [RemoteFeatureFlag: Bool]? = waitFor { promise in
            self.store.onAction(FeatureFlagAction.loadRemoteFeatureFlagsInEffect { result in
                promise(result)
            })
        }

        // Then
        XCTAssertNil(values)
        XCTAssertEqual(remote.loadAllFeatureFlagsCallCount, 0)
    }

    func test_loadRemoteFeatureFlagsInEffect_reports_nothing_when_the_only_fetch_failed() throws {
        // Given
        remote.whenLoadingAllFeatureFlags(thenReturn: .failure(NetworkError.timeout()))
        waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { _ in
                    promise(())
                })
        }

        // When
        let values: [RemoteFeatureFlag: Bool]? = waitFor { promise in
            self.store.onAction(FeatureFlagAction.loadRemoteFeatureFlagsInEffect { result in
                promise(result)
            })
        }

        // Then
        XCTAssertNil(values)
    }

    func test_loadRemoteFeatureFlagsInEffect_reports_fetched_values_without_fetching_again() throws {
        // Given
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: true,
                                                                .pointOfSale: false]))
        waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { _ in
                    promise(())
                })
        }

        // When
        let values: [RemoteFeatureFlag: Bool]? = waitFor { promise in
            self.store.onAction(FeatureFlagAction.loadRemoteFeatureFlagsInEffect { result in
                promise(result)
            })
        }

        // Then
        XCTAssertEqual(values, [.qrCodeLogin: true, .pointOfSale: false])
        XCTAssertEqual(remote.loadAllFeatureFlagsCallCount, 1)
    }

    /// An expired cache is not consulted by `isRemoteFeatureFlagEnabled`, so reporting its values would describe
    /// behaviour the app is not exhibiting.
    func test_loadRemoteFeatureFlagsInEffect_reports_nothing_rather_than_the_aged_out_values() throws {
        // Given
        remote.whenLoadingAllFeatureFlags(thenReturn: .success([.qrCodeLogin: true]))
        waitFor { promise in
            self.store.onAction(FeatureFlagAction
                .isRemoteFeatureFlagEnabled(.qrCodeLogin, defaultValue: false, useCache: true) { _ in
                    promise(())
                })
        }
        currentDate = currentDate.addingTimeInterval(25 * 60 * 60)

        // When
        let values: [RemoteFeatureFlag: Bool]? = waitFor { promise in
            self.store.onAction(FeatureFlagAction.loadRemoteFeatureFlagsInEffect { result in
                promise(result)
            })
        }

        // Then - the aged-out values are not reported, and no fetch was triggered to find out
        XCTAssertNil(values)
        XCTAssertEqual(remote.loadAllFeatureFlagsCallCount, 1)
    }
}
