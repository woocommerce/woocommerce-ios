import XCTest
import Fakes

import YosemiteTestHelpers
@testable import Yosemite
@testable import Networking
@testable import Storage

final class SitePluginStoreTests: XCTestCase {
    /// Mock Dispatcher
    ///
    private var dispatcher: Dispatcher!

    /// Mock Storage: InMemory
    ///
    private var storageManager: MockStorageManager!

    /// Mock Network: Allows us to inject predefined responses!
    ///
    private var network: MockNetwork!

    private var remote: MockSitePluginsRemote!

    /// Convenience Property: Returns the StorageType associated with the main thread.
    ///
    private var viewStorage: StorageType {
        return storageManager.viewStorage
    }

    /// Testing SiteID
    ///
    private let sampleSiteID: Int64 = 12345

    override func setUp() {
        super.setUp()
        dispatcher = Dispatcher()
        storageManager = MockStorageManager()
        network = MockNetwork()
        remote = MockSitePluginsRemote()
    }

    override func tearDown() {
        super.tearDown()
        remote = nil
        network = nil
        storageManager = nil
        dispatcher = nil
    }

    @MainActor
    func test_synchronizeSitePlugins_stores_plugins_correctly() async {
        // Given
        network.simulateResponse(requestUrlSuffix: "plugins", filename: "plugins")
        let store = SitePluginStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<Void, Error> = await withCheckedContinuation { continuation in
            let action = SitePluginAction.synchronizeSitePlugins(siteID: self.sampleSiteID) { result in
                continuation.resume(returning: result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(viewStorage.countObjects(ofType: StorageSitePlugin.self), 5) // number of plugins in json file
    }

    @MainActor
    func test_synchronizeSitePlugins_removes_stale_plugins_correctly() async {
        // Given
        let stalePluginName = "Stale Plugin"
        let stalePlugin = SitePlugin.fake().copy(siteID: sampleSiteID, name: stalePluginName)
        let storedStalePlugin = viewStorage.insertNewObject(ofType: StorageSitePlugin.self)
        storedStalePlugin.update(with: stalePlugin)
        XCTAssertEqual(viewStorage.countObjects(ofType: StorageSitePlugin.self), 1)

        network.simulateResponse(requestUrlSuffix: "plugins", filename: "plugins")
        let store = SitePluginStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<Void, Error> = await withCheckedContinuation { continuation in
            let action = SitePluginAction.synchronizeSitePlugins(siteID: self.sampleSiteID) { result in
                continuation.resume(returning: result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(viewStorage.countObjects(ofType: StorageSitePlugin.self), 5) // number of plugins in json file
        XCTAssertNil(viewStorage.loadPlugin(siteID: sampleSiteID, name: stalePluginName))
    }

    @MainActor
    func test_synchronizeSitePlugins_when_two_copies_have_same_name_then_updates_each_copy() async {
        // Given
        let activeCopy = Yosemite.SitePlugin.fake().copy(siteID: sampleSiteID,
                                                         plugin: "woocommerce-payments/woocommerce-payments",
                                                         status: .active,
                                                         name: "WooPayments",
                                                         version: "9.0.0")
        let inactiveCopy = activeCopy.copy(plugin: "woocommerce-payments-old/woocommerce-payments", status: .inactive, version: "8.0.0")
        let store = SitePluginStore(remote: remote, dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        await synchronizeSitePlugins([activeCopy, inactiveCopy], in: store)
        await synchronizeSitePlugins([activeCopy.copy(version: "9.1.0"), inactiveCopy.copy(version: "8.1.0")], in: store)

        // Then
        let plugins = viewStorage.loadPlugins(siteID: sampleSiteID).map { [$0.plugin, $0.status, $0.version] }
        XCTAssertEqual(plugins.count, 2)
        XCTAssertTrue(plugins.contains(["woocommerce-payments/woocommerce-payments", "active", "9.1.0"]))
        XCTAssertTrue(plugins.contains(["woocommerce-payments-old/woocommerce-payments", "inactive", "8.1.0"]))
    }

    @MainActor
    func test_synchronizeSitePlugins_when_stored_plugins_have_same_path_then_keeps_one_updated_plugin() async {
        // Given
        let plugin = Yosemite.SitePlugin.fake().copy(siteID: sampleSiteID,
                                                     plugin: "woocommerce-payments/woocommerce-payments",
                                                     name: "WooPayments",
                                                     version: "9.0.0")
        storageManager.insertSampleSitePlugin(readOnlySitePlugin: plugin)
        storageManager.insertSampleSitePlugin(readOnlySitePlugin: plugin)
        let store = SitePluginStore(remote: remote, dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        await synchronizeSitePlugins([plugin.copy(version: "9.1.0")], in: store)

        // Then
        XCTAssertEqual(viewStorage.loadPlugins(siteID: sampleSiteID).map(\.version), ["9.1.0"])
    }

    @MainActor
    func test_installSitePlugin_stores_plugin_correctly() async {
        // Given
        network.simulateResponse(requestUrlSuffix: "plugins", filename: "plugin")
        let store = SitePluginStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<Void, Error> = await withCheckedContinuation { continuation in
            let action = SitePluginAction.installSitePlugin(siteID: self.sampleSiteID, slug: "jetpack") { result in
                continuation.resume(returning: result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let plugins = viewStorage.loadPlugins(siteID: sampleSiteID)
        XCTAssertEqual(plugins.count, 1) // the installed plugin
        XCTAssertEqual(plugins.first?.plugin, "jetpack/jetpack")
    }

    @MainActor
    func test_activateSitePlugin_updates_plugin_correctly() async {
        // Given
        let pluginName = "jetpack/jetpack"
        let plugin = SitePlugin.fake().copy(siteID: sampleSiteID, status: .inactive, name: pluginName)
        let storedPlugin = viewStorage.insertNewObject(ofType: StorageSitePlugin.self)
        storedPlugin.update(with: plugin)
        XCTAssertEqual(viewStorage.countObjects(ofType: StorageSitePlugin.self), 1)

        network.simulateResponse(requestUrlSuffix: "plugins/jetpack/jetpack", filename: "plugin")
        let store = SitePluginStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<Void, Error> = await withCheckedContinuation { continuation in
            let action = SitePluginAction.activateSitePlugin(siteID: self.sampleSiteID, pluginName: pluginName) { result in
                continuation.resume(returning: result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let plugins = viewStorage.loadPlugins(siteID: sampleSiteID)
        XCTAssertEqual(plugins.count, 1) // the installed plugin
        XCTAssertEqual(plugins.first?.status, SitePluginStatusEnum.active.rawValue)
    }

    @MainActor
    func test_activateSitePlugin_completes_with_failure_when_receiving_inactive_plugin() async {
        // Given
        network.simulateResponse(requestUrlSuffix: "plugins/jetpack/jetpack", filename: "plugin-inactive")
        let store = SitePluginStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<Void, Error> = await withCheckedContinuation { continuation in
            let action = SitePluginAction.activateSitePlugin(siteID: self.sampleSiteID, pluginName: "jetpack/jetpack") { result in
                continuation.resume(returning: result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    @MainActor
    func test_getPluginDetails_stores_plugin_correctly() async {
        // Given
        network.simulateResponse(requestUrlSuffix: "plugins/jetpack/jetpack", filename: "plugin")
        let store = SitePluginStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let pluginName = "jetpack/jetpack"

        // When
        let result: Result<Networking.SitePlugin, Error> = await withCheckedContinuation { continuation in
            let action = SitePluginAction.getPluginDetails(siteID: self.sampleSiteID, pluginName: pluginName) { result in
                continuation.resume(returning: result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let plugins = viewStorage.loadPlugins(siteID: sampleSiteID)
        XCTAssertEqual(plugins.count, 1) // the installed plugin
        XCTAssertEqual(plugins.first?.plugin, "jetpack/jetpack")
    }
}

private extension SitePluginStoreTests {
    @MainActor
    func synchronizeSitePlugins(_ plugins: [Yosemite.SitePlugin], in store: SitePluginStore) async {
        remote.pluginsToLoad = plugins
        await withCheckedContinuation { continuation in
            store.onAction(SitePluginAction.synchronizeSitePlugins(siteID: sampleSiteID) { _ in
                continuation.resume()
            })
        }
    }
}
