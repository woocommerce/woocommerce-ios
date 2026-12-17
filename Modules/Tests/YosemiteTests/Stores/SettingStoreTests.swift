import XCTest
import TestKit
import YosemiteTestHelpers
@testable import Yosemite
@testable import Networking
@testable import Storage


/// SettingStoreTests Unit Tests
///
final class SettingStoreTests: XCTestCase {

    /// Mock Dispatcher!
    ///
    private var dispatcher: Dispatcher!

    /// Mock Network: Allows us to inject predefined responses!
    ///
    private var network: MockNetwork!

    /// Mock Storage: InMemory
    ///
    private var storageManager: MockStorageManager!

    /// Convenience Property: Returns the StorageType associated with the main thread.
    ///
    private var viewStorage: StorageType {
        return storageManager.viewStorage
    }

    /// Dummy Site ID
    ///
    private let sampleSiteID: Int64 = 123


    override func setUp() {
        super.setUp()
        dispatcher = Dispatcher()
        storageManager = MockStorageManager()
        network = MockDiagnosticReadNetwork()
    }


    // MARK: - SettingAction.retrieveGeneralSiteSettings

    @MainActor
    func test_retrieveGeneralSiteSettings_when_request_succeeds_then_returns_fresh_settings_without_caching() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/general", filename: "settings-general")

        // When
        let result: Result<[Networking.SiteSetting], Error> = try await waitForCompletion { completion in
            store.onAction(SettingAction.retrieveGeneralSiteSettings(siteID: self.sampleSiteID, onCompletion: completion))
        }

        // Then
        let settings = try result.get()
        XCTAssertEqual(settings.count, 20)
        XCTAssertTrue(settings.contains(sampleGeneralSiteSetting()))
        XCTAssertTrue(settings.allSatisfy { $0.siteID == sampleSiteID && $0.settingGroupKey == SiteSettingGroup.general.rawValue })
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
    }

    @MainActor
    func test_retrieveGeneralSiteSettings_when_request_succeeds_then_preserves_stored_settings() async throws {
        // Given
        let storedSetting = sampleGeneralSiteSettingMutated()
        await storageManager.performAndSaveAsync { storage in
            storage.insertNewObject(ofType: Storage.SiteSetting.self).update(with: storedSetting)
        }
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/general", filename: "settings-general")

        // When
        let result: Result<[Networking.SiteSetting], Error> = try await waitForCompletion { completion in
            store.onAction(SettingAction.retrieveGeneralSiteSettings(siteID: self.sampleSiteID, onCompletion: completion))
        }

        // Then
        XCTAssertTrue(try result.get().contains(sampleGeneralSiteSetting()))
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 1)
        XCTAssertEqual(viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: storedSetting.settingID)?.toReadOnly(), storedSetting)
    }

    @MainActor
    func test_retrieveGeneralSiteSettings_when_request_fails_then_forwards_error_and_preserves_stored_settings() async throws {
        // Given
        let storedSetting = sampleGeneralSiteSetting()
        await storageManager.performAndSaveAsync { storage in
            storage.insertNewObject(ofType: Storage.SiteSetting.self).update(with: storedSetting)
        }
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let error = NSError(domain: "GeneralSiteSettingsTests", code: 42)
        network.simulateError(requestUrlSuffix: "settings/general", error: error)

        // When
        let result: Result<[Networking.SiteSetting], Error> = try await waitForCompletion { completion in
            store.onAction(SettingAction.retrieveGeneralSiteSettings(siteID: self.sampleSiteID, onCompletion: completion))
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertTrue((result.failure as NSError?) === error)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 1)
        XCTAssertEqual(viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: storedSetting.settingID)?.toReadOnly(), storedSetting)
    }

    // MARK: - SettingAction.synchronizeGeneralSiteSettings

    /// Verifies that `SettingAction.synchronizeGeneralSiteSettings` effectively persists any retrieved SiteSettings.
    ///
    @MainActor
    func testRetrieveGerneralSiteSettingsEffectivelyPersistsRetrievedSettings() async throws {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        network.simulateResponse(requestUrlSuffix: "settings/general", filename: "settings-general")
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)

        let error: Error? = try await waitForCompletion { completion in
            settingStore.onAction(SettingAction.synchronizeGeneralSiteSettings(siteID: sampleSiteID) { error in
                completion(error)
            })
        }

        XCTAssertNil(error)
        XCTAssertEqual(self.viewStorage.countObjects(ofType: Storage.SiteSetting.self), 20)

        let readOnlySiteSetting = self.viewStorage.loadSiteSetting(siteID: self.sampleSiteID, settingID: self.sampleGeneralSiteSetting().settingID)
        XCTAssertEqual(readOnlySiteSetting?.toReadOnly(), self.sampleGeneralSiteSetting())

        let readOnlySiteSetting2 = self.viewStorage.loadSiteSetting(siteID: self.sampleSiteID, settingID: self.sampleGeneralSiteSetting2().settingID)
        XCTAssertEqual(readOnlySiteSetting2?.toReadOnly(), self.sampleGeneralSiteSetting2())
    }

    /// Verifies that `SettingAction.synchronizeGeneralSiteSettings` effectively persists any updated SiteSettings.
    ///
    @MainActor
    func testRetrieveGeneralSiteSettingsEffectivelyPersistsUpdatedSettings() async throws {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSetting(), sampleGeneralSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)

        network.simulateResponse(requestUrlSuffix: "settings/general", filename: "settings-general-alt")
        let error: Error? = try await waitForCompletion { completion in
            settingStore.onAction(SettingAction.synchronizeGeneralSiteSettings(siteID: sampleSiteID) { error in
                completion(error)
            })
        }

        XCTAssertNil(error)
        XCTAssertEqual(self.viewStorage.countObjects(ofType: Storage.SiteSetting.self), 19)

        let readOnlySiteSetting = self.viewStorage.loadSiteSetting(siteID: self.sampleSiteID, settingID: self.sampleGeneralSiteSetting().settingID)
        XCTAssertEqual(readOnlySiteSetting?.toReadOnly(), self.sampleGeneralSiteSettingMutated())

        let readOnlySiteSetting2 = self.viewStorage.loadSiteSetting(siteID: self.sampleSiteID, settingID: self.sampleGeneralSiteSetting2().settingID)
        XCTAssertEqual(readOnlySiteSetting2?.toReadOnly(), self.sampleGeneralSiteSetting2Mutated())
    }

    /// Verifies that `SettingAction.synchronizeGeneralSiteSettings` returns an error whenever there is an error response from the backend.
    ///
    func testRetrieveGeneralSiteSettingsReturnsErrorUponReponseError() {
        let expectation = self.expectation(description: "Retrieve general site settings error response")
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        network.simulateResponse(requestUrlSuffix: "settings/general", filename: "generic_error")
        let action = SettingAction.synchronizeGeneralSiteSettings(siteID: sampleSiteID) { error in
            XCTAssertNotNil(error)
            expectation.fulfill()
        }

        settingStore.onAction(action)
        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    /// Verifies that `SettingAction.synchronizeGeneralSiteSettings` returns an error whenever there is no backend response.
    ///
    func testRetrieveGeneralSiteSettingsReturnsErrorUponEmptyResponse() {
        let expectation = self.expectation(description: "Retrieve general site settings empty response")
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        let action = SettingAction.synchronizeGeneralSiteSettings(siteID: sampleSiteID) { error in
            XCTAssertNotNil(error)
            expectation.fulfill()
        }

        settingStore.onAction(action)
        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }


    // MARK: - SettingStore.upsertStoredGeneralSiteSettings

    /// Verifies that `upsertStoredGeneralSiteSettings` effectively inserts a new SiteSetting, with the specified payload.
    ///
    func testUpsertStoredGeneralSiteSettingsEffectivelyPersistsNewSiteSettings() {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let remoteSiteSettings = [sampleGeneralSiteSetting(), sampleGeneralSiteSetting2()].sorted()

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSetting(), sampleGeneralSiteSetting2()],
                                                     in: viewStorage)

        let storageSiteSettings = viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: SiteSettingGroup.general.rawValue)
        XCTAssertNotNil(storageSiteSettings)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)
        XCTAssertEqual(storageSiteSettings?.map({ $0.toReadOnly() }).sorted(), remoteSiteSettings)
    }

    /// Verifies that `upsertStoredGeneralSiteSettings` does not produce duplicate entries.
    ///
    func testUpsertStoredGeneralSiteSettingsEffectivelyUpdatesPreexistantSiteSettings() {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSetting()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 1)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSettingMutated()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 1)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSettingMutated(), sampleGeneralSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSettingMutated(), sampleGeneralSiteSetting2Mutated()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)

        let expectedSiteSetting = sampleGeneralSiteSettingMutated()
        let storageSiteSetting = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: sampleGeneralSiteSettingMutated().settingID)
        XCTAssertEqual(storageSiteSetting?.toReadOnly(), expectedSiteSetting)

        let expectedSiteSetting2 = sampleGeneralSiteSetting2Mutated()
        let storageSiteSetting2 = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: sampleGeneralSiteSetting2Mutated().settingID)
        XCTAssertEqual(storageSiteSetting2?.toReadOnly(), expectedSiteSetting2)
    }

    /// Verifies that `upsertStoredGeneralSiteSettings` removes previously stored SiteSettings correctly.
    ///
    func testUpsertStoredGeneralSiteSettingsEffectivelyRemovesInvalidSiteSettings() {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSetting(), sampleGeneralSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSetting2Mutated()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 1)

        let expectedSiteSetting = sampleGeneralSiteSetting2Mutated()
        let storageSiteSetting = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: sampleGeneralSiteSetting2Mutated().settingID)
        XCTAssertEqual(storageSiteSetting?.toReadOnly(), expectedSiteSetting)
    }

    /// Verifies that `upsertStoredGeneralSiteSettings` removes previously stored SiteSettings correctly if an empty read-only array is passed in.
    ///
    func testUpsertStoredGeneralSiteSettingsEffectivelyRemovesSiteSettings() {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSetting(), sampleGeneralSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
    }


    // MARK: - SettingAction.synchronizeProductSiteSettings

    /// Verifies that `SettingAction.synchronizeProductSiteSettings` effectively persists any retrieved SiteSettings.
    ///
    @MainActor
    func testRetrieveProductSiteSettingsEffectivelyPersistsRetrievedSettings() async throws {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        network.simulateResponse(requestUrlSuffix: "settings/products", filename: "settings-product")
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)

        let error: Error? = try await waitForCompletion { completion in
            settingStore.onAction(SettingAction.synchronizeProductSiteSettings(siteID: sampleSiteID) { error in
                completion(error)
            })
        }

        XCTAssertNil(error)
        XCTAssertEqual(self.viewStorage.countObjects(ofType: Storage.SiteSetting.self), 23)

        let readOnlySiteSetting = self.viewStorage.loadSiteSetting(siteID: self.sampleSiteID, settingID: self.sampleProductSiteSetting().settingID)
        XCTAssertEqual(readOnlySiteSetting?.toReadOnly(), self.sampleProductSiteSetting())

        let readOnlySiteSetting2 = self.viewStorage.loadSiteSetting(siteID: self.sampleSiteID, settingID: self.sampleProductSiteSetting2().settingID)
        XCTAssertEqual(readOnlySiteSetting2?.toReadOnly(), self.sampleProductSiteSetting2())
    }

    /// Verifies that `SettingAction.synchronizeProductSiteSettings` effectively persists any updated SiteSettings.
    ///
    @MainActor
    func testRetrieveProductSiteSettingsEffectivelyPersistsUpdatedSettings() async throws {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSetting(), sampleProductSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)

        network.simulateResponse(requestUrlSuffix: "settings/products", filename: "settings-product-alt")
        let error: Error? = try await waitForCompletion { completion in
            settingStore.onAction(SettingAction.synchronizeProductSiteSettings(siteID: sampleSiteID) { error in
                completion(error)
            })
        }

        XCTAssertNil(error)
        XCTAssertEqual(self.viewStorage.countObjects(ofType: Storage.SiteSetting.self), 22)

        let readOnlySiteSetting = self.viewStorage.loadSiteSetting(siteID: self.sampleSiteID, settingID: self.sampleProductSiteSetting().settingID)
        XCTAssertEqual(readOnlySiteSetting?.toReadOnly(), self.sampleProductSiteSettingMutated())

        let readOnlySiteSetting2 = self.viewStorage.loadSiteSetting(siteID: self.sampleSiteID, settingID: self.sampleProductSiteSetting2().settingID)
        XCTAssertEqual(readOnlySiteSetting2?.toReadOnly(), self.sampleProductSiteSetting2Mutated())
    }

    /// Verifies that `SettingAction.synchronizeProductSiteSettings` returns an error whenever there is an error response from the backend.
    ///
    func testRetrieveProductSiteSettingsReturnsErrorUponReponseError() {
        let expectation = self.expectation(description: "Retrieve product site settings error response")
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        network.simulateResponse(requestUrlSuffix: "settings/products", filename: "generic_error")
        let action = SettingAction.synchronizeProductSiteSettings(siteID: sampleSiteID) { error in
            XCTAssertNotNil(error)
            expectation.fulfill()
        }

        settingStore.onAction(action)
        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }

    /// Verifies that `SettingAction.synchronizeProductSiteSettings` returns an error whenever there is no backend response.
    ///
    func testRetrieveProductSiteSettingsReturnsErrorUponEmptyResponse() {
        let expectation = self.expectation(description: "Retrieve product site settings empty response")
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        let action = SettingAction.synchronizeProductSiteSettings(siteID: sampleSiteID) { error in
            XCTAssertNotNil(error)
            expectation.fulfill()
        }

        settingStore.onAction(action)
        wait(for: [expectation], timeout: Constants.expectationTimeout)
    }


    // MARK: - SettingStore.upsertStoredProductSiteSettings

    /// Verifies that `upsertStoredProductSiteSettings` effectively inserts a new SiteSetting, with the specified payload.
    ///
    func testUpsertStoredProductSiteSettingsEffectivelyPersistsNewSiteSettings() {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let remoteSiteSettings = [sampleProductSiteSetting(), sampleProductSiteSetting2()].sorted()

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSetting(), sampleProductSiteSetting2()],
                                                     in: viewStorage)

        let storageSiteSettings = viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: SiteSettingGroup.product.rawValue)
        XCTAssertNotNil(storageSiteSettings)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)
        XCTAssertEqual(storageSiteSettings?.map({ $0.toReadOnly() }).sorted(), remoteSiteSettings)
    }

    /// Verifies that `upsertStoredProductSiteSettings` does not produce duplicate entries.
    ///
    func testUpsertStoredProductSiteSettingsEffectivelyUpdatesPreexistantSiteSettings() {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSetting()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 1)
        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSettingMutated()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 1)
        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSettingMutated(), sampleProductSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)
        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSettingMutated(), sampleProductSiteSetting2Mutated()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)

        let expectedSiteSetting = sampleProductSiteSettingMutated()
        let storageSiteSetting = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: sampleProductSiteSettingMutated().settingID)
        XCTAssertEqual(storageSiteSetting?.toReadOnly(), expectedSiteSetting)

        let expectedSiteSetting2 = sampleProductSiteSetting2Mutated()
        let storageSiteSetting2 = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: sampleProductSiteSetting2Mutated().settingID)
        XCTAssertEqual(storageSiteSetting2?.toReadOnly(), expectedSiteSetting2)
    }

    /// Verifies that `upsertStoredProductSiteSettings` removes previously stored SiteSettings correctly.
    ///
    func testUpsertStoredProductSiteSettingsEffectivelyRemovesInvalidSiteSettings() {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSetting(), sampleProductSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)
        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSetting2Mutated()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 1)

        let expectedSiteSetting = sampleProductSiteSetting2Mutated()
        let storageSiteSetting = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: sampleProductSiteSetting2Mutated().settingID)
        XCTAssertEqual(storageSiteSetting?.toReadOnly(), expectedSiteSetting)
    }

    /// Verifies that `upsertStoredProductSiteSettings` removes previously stored SiteSettings correctly if an empty read-only array is passed in.
    ///
    func testUpsertStoredProductSiteSettingsEffectivelyRemovesSiteSettings() {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSetting(), sampleProductSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)
        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
    }


    // MARK: - Misc SettingStore Upsert Tests

    /// Verifies that `upsertStored*SiteSettings` effectively persists SiteSettings for multiple setting groups
    ///
    func testUpsertMultipleSiteSettingsGroupsEffectivelyPersistsSiteSettings() {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let remoteGeneralSiteSettings = [sampleGeneralSiteSetting(), sampleGeneralSiteSetting2()].sorted()
        let remoteProductSiteSettings = [sampleProductSiteSetting(), sampleProductSiteSetting2()].sorted()
        let remoteAllSiteSettings = [sampleGeneralSiteSetting(), sampleGeneralSiteSetting2(), sampleProductSiteSetting(), sampleProductSiteSetting2()].sorted()

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSetting(), sampleGeneralSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)

        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSetting(), sampleProductSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 4)

        let storageSiteSettings = viewStorage.loadAllSiteSettings(siteID: sampleSiteID)
        XCTAssertNotNil(storageSiteSettings)
        XCTAssertEqual(storageSiteSettings?.map({ $0.toReadOnly() }).sorted(), remoteAllSiteSettings)

        let storageGeneralSiteSettings = viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: SiteSettingGroup.general.rawValue)
        XCTAssertNotNil(storageGeneralSiteSettings)
        XCTAssertEqual(storageGeneralSiteSettings?.map({ $0.toReadOnly() }).sorted(), remoteGeneralSiteSettings)

        let storageProductSiteSettings = viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: SiteSettingGroup.product.rawValue)
        XCTAssertNotNil(storageProductSiteSettings)
        XCTAssertEqual(storageProductSiteSettings?.map({ $0.toReadOnly() }).sorted(), remoteProductSiteSettings)
    }

    /// Verifies that `upsertStored*SiteSettings` effectively updates + prunes SiteSettings for multiple setting groups
    ///
    func testUpsertMultipleSiteSettingsGroupsEffectivelyUpdatesSiteSettings() {
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let remoteGeneralSiteSettings = [sampleGeneralSiteSetting(), sampleGeneralSiteSetting2()].sorted()
        let remoteProductSiteSettings = [sampleProductSiteSetting(), sampleProductSiteSetting2()].sorted()

        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 0)
        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSetting(), sampleGeneralSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)

        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSetting(), sampleProductSiteSetting2()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 4)

        let storageGeneralSiteSettings = viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: SiteSettingGroup.general.rawValue)
        XCTAssertNotNil(storageGeneralSiteSettings)
        XCTAssertEqual(storageGeneralSiteSettings?.map({ $0.toReadOnly() }).sorted(), remoteGeneralSiteSettings)

        let storageProductSiteSettings = viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: SiteSettingGroup.product.rawValue)
        XCTAssertNotNil(storageProductSiteSettings)
        XCTAssertEqual(storageProductSiteSettings?.map({ $0.toReadOnly() }).sorted(), remoteProductSiteSettings)

        settingStore.upsertStoredGeneralSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleGeneralSiteSetting2Mutated()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 3)

        settingStore.upsertStoredProductSiteSettings(siteID: sampleSiteID,
                                                     readOnlySiteSettings: [sampleProductSiteSetting2Mutated()],
                                                     in: viewStorage)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSetting.self), 2)

        let storageGeneralSiteSettings2 = viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: SiteSettingGroup.general.rawValue)
        XCTAssertNotNil(storageGeneralSiteSettings2)
        XCTAssertEqual(storageGeneralSiteSettings2?.map({ $0.toReadOnly() }).sorted(), [sampleGeneralSiteSetting2Mutated()])

        let storageProductSiteSettings2 = viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: SiteSettingGroup.product.rawValue)
        XCTAssertNotNil(storageProductSiteSettings2)
        XCTAssertEqual(storageProductSiteSettings2?.map({ $0.toReadOnly() }).sorted(), [sampleProductSiteSetting2Mutated()])
    }


    // MARK: - SettingAction.retrieveSiteAPI

    /// Verifies that `SettingAction.retrieveSiteAPI` returns the expected API information.
    ///
    @MainActor
    func test_retrieveSiteAPI_returns_expected_status() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "", filename: "site-api")

        // When
        let result: Result<SiteAPI, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveSiteAPI(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let siteAPI = try result.get()
        XCTAssertEqual(siteAPI, sampleSiteAPIWithWoo())
    }

    /// `routes` is a large payload, so launch-time `retrieveSiteAPI` calls must not request it.
    @MainActor
    func test_retrieveSiteAPI_when_dispatched_then_does_not_request_routes() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "", filename: "site-api")

        // When
        let _: Result<SiteAPI, Error> = try await waitForCompletion { completion in
            store.onAction(SettingAction.retrieveSiteAPI(siteID: self.sampleSiteID, onCompletion: completion))
        }

        // Then
        let request = try XCTUnwrap(network.requestsForResponseData.first as? JetpackRequest)
        let fields = try XCTUnwrap(request.parameters["_fields"] as? String)
        XCTAssertFalse(fields.contains("routes"))
    }

    /// `SiteAPI.routes` is nil unless requested, so the routes check must request the field.
    @MainActor
    func test_retrieveSiteAPIIncludingRoutes_when_dispatched_then_requests_routes_and_parses_them() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "", filename: "site-api")

        // When
        let result: Result<SiteAPI, Error> = try await waitForCompletion { completion in
            store.onAction(SettingAction.retrieveSiteAPIIncludingRoutes(siteID: self.sampleSiteID, onCompletion: completion))
        }

        // Then
        let request = try XCTUnwrap(network.requestsForResponseData.first as? JetpackRequest)
        let fields = try XCTUnwrap(request.parameters["_fields"] as? String)
        XCTAssertTrue(fields.split(separator: ",").contains("routes"))
        XCTAssertEqual(try result.get().routes?.isEmpty, false)
    }

    /// Verifies that `SettingAction.retrieveSiteAPI` returns the expected API information.
    ///
    @MainActor
    func test_retrieveSiteAPI_returns_expected_status_for_non_woo_site() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "", filename: "site-api-no-woo")

        // When
        let result: Result<SiteAPI, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveSiteAPI(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let siteAPI = try result.get()
        XCTAssertEqual(siteAPI, sampleSiteAPINoWoo())
    }

    /// Verifies that `SettingAction.retrieveSiteAPI` returns an error whenever there is an error response from the backend.
    ///
    @MainActor
    func test_retrieveSiteAPI_returns_error_upon_reponse_error() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "", filename: "generic_error")

        // When
        let result: Result<SiteAPI, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveSiteAPI(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that `SettingAction.retrieveSiteAPI` returns an error whenever there is no backend response.
    ///
    @MainActor
    func test_retrieveSiteAPI_returns_error_upon_empty_response() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<SiteAPI, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveSiteAPI(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    @MainActor
    func test_retrieveCouponSetting_returns_correct_setting() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/general/woocommerce_enable_coupons", filename: "setting-coupon")

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveCouponSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        let isEnabled = try XCTUnwrap(result.get())
        XCTAssertTrue(isEnabled)
    }

    @MainActor
    func test_retrieveCouponSetting_when_store_is_released_before_the_response_then_calls_completion() async throws {
        // Given
        let network = MockDeferredNetwork()
        network.simulateResponse(requestUrlSuffix: "settings/general/woocommerce_enable_coupons", filename: "setting-coupon")
        var store: SettingStore? = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            store?.onAction(SettingAction.retrieveCouponSetting(siteID: self.sampleSiteID, onCompletion: completion))
            store = nil
            network.deliverPendingResponses()
        }

        // Then
        XCTAssertTrue(try result.get())
    }

    @MainActor
    func test_synchronizeGeneralSiteSettings_when_store_is_released_before_the_response_then_calls_completion() async throws {
        // Given
        let network = MockDeferredNetwork()
        network.simulateResponse(requestUrlSuffix: "settings/general", filename: "settings-general")
        var store: SettingStore? = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let error: Error? = try await waitForCompletion { completion in
            store?.onAction(SettingAction.synchronizeGeneralSiteSettings(siteID: self.sampleSiteID, onCompletion: completion))
            store = nil
            network.deliverPendingResponses()
        }

        // Then
        XCTAssertNil(error)
    }

    @MainActor
    func test_retrieveTaxBasedOnSetting_returns_correct_setting() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/tax/woocommerce_tax_based_on", filename: "setting-tax-based-on-shipping-success")

        // When
        let result: Result<TaxBasedOnSetting, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveTaxBasedOnSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        let taxBasedOnSetting = try XCTUnwrap(result.get())
        XCTAssertEqual(taxBasedOnSetting, .customerShippingAddress)
    }

    @MainActor
    func test_retrieveTaxBasedOnSetting_returns_error_when_it_cannot_be_parsed() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/tax/woocommerce_tax_based_on", filename: "setting-tax-based-on-parse-error")

        // When
        let result: Result<TaxBasedOnSetting, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveTaxBasedOnSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        guard case let .failure(error) = result else {
            XCTFail()
            return
        }

        XCTAssertEqual(error as? SettingError, .parseError)
    }

    @MainActor
    func test_retrieveCouponSetting_updates_stored_settings() async throws {
        // Given
        let oldSetting = SiteSetting.fake().copy(siteID: sampleSiteID, settingID: "woocommerce_enable_coupons", value: "no", settingGroupKey: "general")
        storageManager.insertSampleSiteSetting(readOnlySiteSetting: oldSetting)
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/general/woocommerce_enable_coupons", filename: "setting-coupon")

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveCouponSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let updated = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: "woocommerce_enable_coupons")?.toReadOnly()
        XCTAssertEqual(updated?.value, "yes")
    }

    @MainActor
    func test_retrieveCouponSetting_returns_error_when_loading_fails_and_setting_is_found_in_storage() async throws {
        // Given
        let oldSetting = SiteSetting.fake().copy(siteID: sampleSiteID, settingID: "woocommerce_enable_coupons", value: "no", settingGroupKey: "general")
        storageManager.insertSampleSiteSetting(readOnlySiteSetting: oldSetting)
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let expectedError = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: "settings/general/woocommerce_enable_coupons", error: expectedError)

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveCouponSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    @MainActor
    func test_enableCouponSetting_updates_stored_settings() async throws {
        // Given
        let oldSetting = SiteSetting.fake().copy(siteID: sampleSiteID, settingID: "woocommerce_enable_coupons", value: "no", settingGroupKey: "general")
        storageManager.insertSampleSiteSetting(readOnlySiteSetting: oldSetting)
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/general/woocommerce_enable_coupons", filename: "setting-coupon")

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            let action = SettingAction.enableCouponSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertFalse(result.isFailure)
        let updated = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: "woocommerce_enable_coupons")?.toReadOnly()
        XCTAssertEqual(updated?.value, "yes")
    }

    @MainActor
    func test_enableCouponSetting_returns_error_if_remote_request_fails() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let expectedError = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: "settings/general/woocommerce_enable_coupons", error: expectedError)

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            let action = SettingAction.enableCouponSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    @MainActor
    func test_retrieveAnalyticsSetting_returns_correct_setting() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/advanced/woocommerce_analytics_enabled", filename: "setting-analytics")

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        let isEnabled = try XCTUnwrap(result.get())
        XCTAssertTrue(isEnabled)
    }

    @MainActor
    func test_retrieveAnalyticsSetting_updates_stored_settings() async throws {
        // Given
        let oldSetting = SiteSetting.fake().copy(siteID: sampleSiteID, settingID: "woocommerce_analytics_enabled", value: "no", settingGroupKey: "advanced")
        storageManager.insertSampleSiteSetting(readOnlySiteSetting: oldSetting)
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/advanced/woocommerce_analytics_enabled", filename: "setting-analytics")

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let updated = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: "woocommerce_analytics_enabled")?.toReadOnly()
        XCTAssertEqual(updated?.value, "yes")
    }

    @MainActor
    func test_retrieveAnalyticsSetting_returns_error_when_loading_fails_and_setting_is_found_in_storage() async throws {
        // Given
        let oldSetting = SiteSetting.fake().copy(siteID: sampleSiteID, settingID: "woocommerce_analytics_enabled", value: "no", settingGroupKey: "general")
        storageManager.insertSampleSiteSetting(readOnlySiteSetting: oldSetting)
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let expectedError = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: "settings/advanced/woocommerce_analytics_enabled", error: expectedError)

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    @MainActor
    func test_retrieveAnalyticsSetting_returns_settingNotExposed_when_tunnel_reports_invalid_setting() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let tunnelError = DotcomError.unknown(code: "rest_setting_setting_invalid", message: "Invalid setting.", data: nil)
        network.simulateError(requestUrlSuffix: "settings/advanced/woocommerce_analytics_enabled", error: tunnelError)

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        guard case let .failure(error) = result, case .settingNotExposed? = error as? SettingError else {
            return XCTFail("Expected SettingError.settingNotExposed, got \(result)")
        }
    }

    @MainActor
    func test_retrieveAnalyticsSetting_returns_settingNotExposed_when_direct_rest_reports_invalid_setting() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let body = Data("{\"code\":\"rest_setting_setting_invalid\",\"message\":\"Invalid setting.\",\"data\":{\"status\":404}}".utf8)
        network.simulateError(requestUrlSuffix: "settings/advanced/woocommerce_analytics_enabled", error: NetworkError.notFound(response: body))

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        guard case let .failure(error) = result, case .settingNotExposed? = error as? SettingError else {
            return XCTFail("Expected SettingError.settingNotExposed, got \(result)")
        }
    }

    @MainActor
    func test_enableAnalyticsSetting_returns_settingNotExposed_when_setting_is_invalid() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let tunnelError = DotcomError.unknown(code: "rest_setting_setting_invalid", message: "Invalid setting.", data: nil)
        network.simulateError(requestUrlSuffix: "settings/advanced/woocommerce_analytics_enabled", error: tunnelError)

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            let action = SettingAction.enableAnalyticsSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        guard case let .failure(error) = result, case .settingNotExposed? = error as? SettingError else {
            return XCTFail("Expected SettingError.settingNotExposed, got \(result)")
        }
    }

    @MainActor
    func test_enableAnalyticsSetting_updates_stored_settings() async throws {
        // Given
        let oldSetting = SiteSetting.fake().copy(siteID: sampleSiteID, settingID: "woocommerce_analytics_enabled", value: "no", settingGroupKey: "advanced")
        storageManager.insertSampleSiteSetting(readOnlySiteSetting: oldSetting)
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/advanced/woocommerce_analytics_enabled", filename: "setting-analytics")

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            let action = SettingAction.enableAnalyticsSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertFalse(result.isFailure)
        let updated = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: "woocommerce_analytics_enabled")?.toReadOnly()
        XCTAssertEqual(updated?.value, "yes")
    }

    @MainActor
    func test_enableAnalyticsSetting_returns_error_if_remote_request_fails() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let expectedError = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: "settings/advanced/woocommerce_analytics_enabled", error: expectedError)

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            let action = SettingAction.enableAnalyticsSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    @MainActor
    func test_retrieveCouponSetting_does_not_remove_other_settings_in_same_group() async throws {
        // Given
        let oldSetting = SiteSetting.fake().copy(siteID: sampleSiteID, settingID: "woocommerce_enable_coupons", value: "no", settingGroupKey: "general")
        let otherSetting = SiteSetting.fake().copy(siteID: sampleSiteID, settingID: "woocommerce_currency", value: "USD", settingGroupKey: "general")
        storageManager.insertSampleSiteSetting(readOnlySiteSetting: oldSetting)
        storageManager.insertSampleSiteSetting(readOnlySiteSetting: otherSetting)
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/general/woocommerce_enable_coupons", filename: "setting-coupon")

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveCouponSetting(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)

        // Verify coupon setting was updated
        let updatedCouponSetting = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: "woocommerce_enable_coupons")?.toReadOnly()
        XCTAssertEqual(updatedCouponSetting?.value, "yes")

        // Verify other setting still exists and wasn't modified
        let otherSettingAfterUpdate = viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: "woocommerce_currency")?.toReadOnly()
        XCTAssertEqual(otherSettingAfterUpdate?.value, "USD")

        // Verify total count of settings in the group remains the same
        let allSettings = viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: "general")
        XCTAssertEqual(allSettings?.count, 2)
    }

    // MARK: - SettingAction.synchronizeSubscriptionSiteSettings

    @MainActor
    func test_synchronizeSubscriptionSiteSettings_when_request_succeeds_then_persists_settings_in_subscriptions_group() async throws {
        // Given
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/subscriptions", filename: "settings-subscriptions")

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            settingStore.onAction(SettingAction.synchronizeSubscriptionSiteSettings(siteID: self.sampleSiteID, onCompletion: completion))
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let storedSettings = try XCTUnwrap(viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: "subscriptions"))
        XCTAssertEqual(storedSettings.count, 3)
        XCTAssertEqual(storedSettings.first { $0.settingID == "woocommerce_subscriptions_enable_simple_subscription" }?.value, "yes")
        XCTAssertEqual(storedSettings.first { $0.settingID == "woocommerce_subscriptions_enable_variable_subscription" }?.value, "no")
    }

    @MainActor
    func test_synchronizeSubscriptionSiteSettings_when_request_succeeds_then_replaces_stored_subscription_settings_only() async throws {
        // Given
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let staleSubscriptionSetting = SiteSetting.fake().copy(siteID: sampleSiteID, settingID: "stale_setting", settingGroupKey: "subscriptions")
        let generalSetting = SiteSetting.fake().copy(siteID: sampleSiteID, settingID: "woocommerce_currency", settingGroupKey: "general")
        await storageManager.performAndSaveAsync { storage in
            storage.insertNewObject(ofType: Storage.SiteSetting.self).update(with: staleSubscriptionSetting)
            storage.insertNewObject(ofType: Storage.SiteSetting.self).update(with: generalSetting)
        }
        network.simulateResponse(requestUrlSuffix: "settings/subscriptions", filename: "settings-subscriptions")

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            settingStore.onAction(SettingAction.synchronizeSubscriptionSiteSettings(siteID: self.sampleSiteID, onCompletion: completion))
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let subscriptionSettingIDs = viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: "subscriptions")?.compactMap { $0.settingID }
        XCTAssertEqual(subscriptionSettingIDs?.count, 3)
        XCTAssertEqual(subscriptionSettingIDs?.contains("stale_setting"), false)
        XCTAssertEqual(viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: "general")?.count, 1)
    }

    @MainActor
    func test_synchronizeSubscriptionSiteSettings_when_request_fails_then_returns_error_and_keeps_stored_settings() async throws {
        // Given
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let storedSetting = SiteSetting.fake().copy(siteID: sampleSiteID,
                                                    settingID: "woocommerce_subscriptions_enable_simple_subscription",
                                                    value: "no",
                                                    settingGroupKey: "subscriptions")
        await storageManager.performAndSaveAsync { storage in
            storage.insertNewObject(ofType: Storage.SiteSetting.self).update(with: storedSetting)
        }
        network.simulateError(requestUrlSuffix: "settings/subscriptions", error: NetworkError.notFound())

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            settingStore.onAction(SettingAction.synchronizeSubscriptionSiteSettings(siteID: self.sampleSiteID, onCompletion: completion))
        }

        // Then
        XCTAssertTrue(result.isFailure)
        let storedSettings = viewStorage.loadSiteSettings(siteID: sampleSiteID, settingGroupKey: "subscriptions")
        XCTAssertEqual(storedSettings?.map { $0.value }, ["no"])
    }

    // MARK: - SettingAction.retrievePointOfSaleSettings

    @MainActor
    func test_retrievePointOfSaleSettings_returns_expected_settings() async throws {
        // Given
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/point-of-sale", filename: "settings-point-of-sale")

        // When
        let result: Result<[Networking.SiteSetting], Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrievePointOfSaleSettings(siteID: self.sampleSiteID, onCompletion: completion)
            settingStore.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let settings = try result.get()
        XCTAssertEqual(settings.count, 5)

        let storeNameSetting = settings.first { $0.settingID == "woocommerce_pos_store_name" }
        XCTAssertEqual(storeNameSetting?.value, "Best store")
        XCTAssertEqual(storeNameSetting?.label, "Store name")
        XCTAssertEqual(storeNameSetting?.settingGroupKey, "point-of-sale")

        let storeAddressSetting = settings.first { $0.settingID == "woocommerce_pos_store_address" }
        XCTAssertEqual(storeAddressSetting?.value, "60 29th Street #343\r\nCalifornia, CA 94110")
        XCTAssertEqual(storeAddressSetting?.label, "Physical address")
        XCTAssertEqual(storeAddressSetting?.settingGroupKey, "point-of-sale")

        let storePhoneSetting = settings.first { $0.settingID == "woocommerce_pos_store_phone" }
        XCTAssertEqual(storePhoneSetting?.value, "650-000-0000")
        XCTAssertEqual(storePhoneSetting?.label, "Phone number")
        XCTAssertEqual(storePhoneSetting?.settingGroupKey, "point-of-sale")

        let storeEmailSetting = settings.first { $0.settingID == "woocommerce_pos_store_email" }
        XCTAssertEqual(storeEmailSetting?.value, "some@email.com")
        XCTAssertEqual(storeEmailSetting?.label, "Email")
        XCTAssertEqual(storeEmailSetting?.settingGroupKey, "point-of-sale")

        let refundPolicySetting = settings.first { $0.settingID == "woocommerce_pos_refund_returns_policy" }
        XCTAssertEqual(refundPolicySetting?.value, "This is a brief refunds and return policy")
        XCTAssertEqual(refundPolicySetting?.label, "Refund & Returns Policy")
        XCTAssertEqual(refundPolicySetting?.settingGroupKey, "point-of-sale")
    }

    @MainActor
    func test_retrievePointOfSaleSettings_returns_error_upon_response_error() async throws {
        // Given
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/point-of-sale", filename: "generic_error")

        // When
        let result: Result<[Networking.SiteSetting], Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrievePointOfSaleSettings(siteID: self.sampleSiteID, onCompletion: completion)
            settingStore.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    @MainActor
    func test_retrievePointOfSaleSettings_returns_error_upon_empty_response() async throws {
        // Given
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<[Networking.SiteSetting], Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrievePointOfSaleSettings(siteID: self.sampleSiteID, onCompletion: completion)
            settingStore.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    // MARK: - SettingAction.isFeatureEnabled

    @MainActor
    func test_isFeatureEnabled_returns_true_when_feature_is_enabled() async throws {
        // Given
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/advanced/woocommerce_feature_point_of_sale_enabled",
                                 filename: "settings-advanced-feature-pos-enabled")

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            settingStore.onAction(SettingAction.isFeatureEnabled(siteID: self.sampleSiteID, feature: .pointOfSale, onCompletion: completion))
        }

        // Then
        let isFeatureEnabled = try result.get()
        XCTAssertTrue(isFeatureEnabled)
    }

    @MainActor
    func test_isFeatureEnabled_returns_failure_when_no_response() async throws {
        // Given
        let settingStore = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<Bool, Error> = try await waitForCompletion { completion in
            settingStore.onAction(SettingAction.isFeatureEnabled(siteID: self.sampleSiteID, feature: .pointOfSale, onCompletion: completion))
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    // MARK: - SettingAction.retrieveAnalyticsOrderDateType

    @MainActor
    func test_retrieveAnalyticsOrderDateType_returns_paid_value() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/wc_admin/woocommerce_date_type",
                                 filename: "setting-analytics-date-type-paid")

        // When
        let result: Result<AnalyticsOrderDateType, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsOrderDateType(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        let dateType = try XCTUnwrap(result.get())
        XCTAssertEqual(dateType, .paid)
    }

    @MainActor
    func test_retrieveAnalyticsOrderDateType_returns_completed_value() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/wc_admin/woocommerce_date_type",
                                 filename: "setting-analytics-date-type-completed")

        // When
        let result: Result<AnalyticsOrderDateType, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsOrderDateType(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        let dateType = try XCTUnwrap(result.get())
        XCTAssertEqual(dateType, .completed)
    }

    @MainActor
    func test_retrieveAnalyticsOrderDateType_returns_parse_error_and_skips_cache_when_value_is_unknown() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/wc_admin/woocommerce_date_type",
                                 filename: "setting-analytics-date-type-parse-error")

        // When
        let result: Result<AnalyticsOrderDateType, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsOrderDateType(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        guard case let .failure(error) = result else {
            return XCTFail("Expected failure")
        }
        XCTAssertEqual(error as? SettingError, .parseError)
        XCTAssertNil(viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: "woocommerce_date_type"))
    }

    @MainActor
    func test_retrieveAnalyticsOrderDateType_returns_failure_when_network_fails() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let expectedError = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: "settings/wc_admin/woocommerce_date_type", error: expectedError)

        // When
        let result: Result<AnalyticsOrderDateType, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsOrderDateType(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    // MARK: - SettingAction.updateAnalyticsOrderDateType

    @MainActor
    func test_updateAnalyticsOrderDateType_returns_success_when_response_parses() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/wc_admin/woocommerce_date_type",
                                 filename: "setting-analytics-date-type-completed")

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            let action = SettingAction.updateAnalyticsOrderDateType(siteID: self.sampleSiteID, value: .completed, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
    }

    @MainActor
    func test_updateAnalyticsOrderDateType_returns_parse_error_and_skips_cache_when_value_is_unknown() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/wc_admin/woocommerce_date_type",
                                 filename: "setting-analytics-date-type-parse-error")

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            let action = SettingAction.updateAnalyticsOrderDateType(siteID: self.sampleSiteID, value: .completed, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        guard case let .failure(error) = result else {
            return XCTFail("Expected failure")
        }
        XCTAssertEqual(error as? SettingError, .parseError)
        XCTAssertNil(viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: "woocommerce_date_type"))
    }

    @MainActor
    func test_updateAnalyticsOrderDateType_returns_failure_when_network_fails() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let expectedError = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: "settings/wc_admin/woocommerce_date_type", error: expectedError)

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            let action = SettingAction.updateAnalyticsOrderDateType(siteID: self.sampleSiteID, value: .allOrders, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    // MARK: - SettingAction.retrieveAnalyticsImportUpdateMode

    @MainActor
    func test_retrieveAnalyticsImportUpdateMode_returns_scheduled_value() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/wc_admin/woocommerce_analytics_scheduled_import",
                                 filename: "setting-analytics-scheduled-import-yes")

        // When
        let result: Result<AnalyticsImportUpdateMode, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsImportUpdateMode(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        let mode = try XCTUnwrap(result.get())
        XCTAssertEqual(mode, .scheduled)
    }

    @MainActor
    func test_retrieveAnalyticsImportUpdateMode_when_value_is_null_then_returns_immediate_value_and_caches_no() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/wc_admin/woocommerce_analytics_scheduled_import",
                                 filename: "setting-analytics-scheduled-import-null")

        // When
        let result: Result<AnalyticsImportUpdateMode, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsImportUpdateMode(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        let mode = try XCTUnwrap(result.get())
        XCTAssertEqual(mode, .immediate)
        XCTAssertEqual(viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: "woocommerce_analytics_scheduled_import")?.value, "no")
    }

    @MainActor
    func test_retrieveAnalyticsImportUpdateMode_returns_parse_error_and_skips_cache_when_value_is_unknown() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/wc_admin/woocommerce_analytics_scheduled_import",
                                 filename: "setting-analytics-scheduled-import-parse-error")

        // When
        let result: Result<AnalyticsImportUpdateMode, Error> = try await waitForCompletion { completion in
            let action = SettingAction.retrieveAnalyticsImportUpdateMode(siteID: self.sampleSiteID, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        guard case let .failure(error) = result else {
            return XCTFail("Expected failure")
        }
        XCTAssertEqual(error as? SettingError, .parseError)
        XCTAssertNil(viewStorage.loadSiteSetting(siteID: sampleSiteID, settingID: "woocommerce_analytics_scheduled_import"))
    }

    // MARK: - SettingAction.updateAnalyticsImportUpdateMode

    @MainActor
    func test_updateAnalyticsImportUpdateMode_returns_success_when_response_parses() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "settings/wc_admin/woocommerce_analytics_scheduled_import",
                                 filename: "setting-analytics-scheduled-import-no")

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            let action = SettingAction.updateAnalyticsImportUpdateMode(siteID: self.sampleSiteID, value: .immediate, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
    }

    @MainActor
    func test_updateAnalyticsImportUpdateMode_returns_failure_when_network_fails() async throws {
        // Given
        let store = SettingStore(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let expectedError = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: "settings/wc_admin/woocommerce_analytics_scheduled_import", error: expectedError)

        // When
        let result: Result<Void, Error> = try await waitForCompletion { completion in
            let action = SettingAction.updateAnalyticsImportUpdateMode(siteID: self.sampleSiteID, value: .scheduled, onCompletion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }
}


// MARK: - Private Methods
//
private extension SettingStoreTests {

    // MARK: - General SiteSetting Samples

    func sampleGeneralSiteSetting() -> Networking.SiteSetting {
        return SiteSetting(siteID: sampleSiteID,
                           settingID: "woocommerce_currency",
                           label: "Currency",
                           settingDescription: "This controls what currency prices are listed at in the catalog"
                            + " and which currency gateways will take payments in.",
                           value: "USD",
                           settingGroupKey: SiteSettingGroup.general.rawValue)
    }

    func sampleGeneralSiteSettingMutated() -> Networking.SiteSetting {
        return SiteSetting(siteID: sampleSiteID,
                           settingID: "woocommerce_currency",
                           label: "Currency!",
                           settingDescription: "This controls what currency prices are listed!",
                           value: "GBP",
                           settingGroupKey: SiteSettingGroup.general.rawValue)
    }

    func sampleGeneralSiteSetting2() -> Networking.SiteSetting {
        return SiteSetting(siteID: sampleSiteID,
                           settingID: "woocommerce_price_thousand_sep",
                           label: "Thousand separator",
                           settingDescription: "This sets the thousand separator of displayed prices.",
                           value: ",",
                           settingGroupKey: SiteSettingGroup.general.rawValue)
    }

    func sampleGeneralSiteSetting2Mutated() -> Networking.SiteSetting {
        return SiteSetting(siteID: sampleSiteID,
                           settingID: "woocommerce_price_thousand_sep",
                           label: "Thousand separator!!",
                           settingDescription: "This sets the thousand separator!!",
                           value: "~",
                           settingGroupKey: SiteSettingGroup.general.rawValue)
    }

    // MARK: - Product SiteSetting Samples

    func sampleProductSiteSetting() -> Networking.SiteSetting {
        return SiteSetting(siteID: sampleSiteID,
                           settingID: "woocommerce_dimension_unit",
                           label: "Dimensions unit",
                           settingDescription: "This controls what unit you will define lengths in.",
                           value: "m",
                           settingGroupKey: SiteSettingGroup.product.rawValue)
    }

    func sampleProductSiteSettingMutated() -> Networking.SiteSetting {
        return SiteSetting(siteID: sampleSiteID,
                           settingID: "woocommerce_dimension_unit",
                           label: "Dimension Fruit",
                           settingDescription: "This controls what fruit you will define lengths in.",
                           value: "Kumquat",
                           settingGroupKey: SiteSettingGroup.product.rawValue)
    }

    func sampleProductSiteSetting2() -> Networking.SiteSetting {
        return SiteSetting(siteID: sampleSiteID,
                           settingID: "woocommerce_weight_unit",
                           label: "Weight unit",
                           settingDescription: "This controls what unit you will define weights in.",
                           value: "kg",
                           settingGroupKey: SiteSettingGroup.product.rawValue)
    }

    func sampleProductSiteSetting2Mutated() -> Networking.SiteSetting {
        return SiteSetting(siteID: sampleSiteID,
                           settingID: "woocommerce_weight_unit",
                           label: "Animal unit",
                           settingDescription: "This controls what animal you will define weights in.",
                           value: "elephants",
                           settingGroupKey: SiteSettingGroup.product.rawValue)
    }

    // MARK: - SiteAPI Samples

    func sampleSiteAPIWithWoo() -> Networking.SiteAPI {
        return SiteAPI(siteID: sampleSiteID,
                       namespaces: ["oembed/1.0", "akismet/v1", "jetpack/v4", "wpcom/v2", "wc/v1", "wc/v2", "wc/v3", "wc-pb/v3", "wp/v2"],
                       applicationPasswordAvailable: false,
                       routes: ["/wc/v3/payments/orders/(?P<order_id>\\w+)/prepare_terminal_payment"])
    }

    func sampleSiteAPINoWoo() -> Networking.SiteAPI {
        return SiteAPI(siteID: sampleSiteID,
                       namespaces: ["oembed/1.0", "akismet/v1", "jetpack/v4", "wpcom/v2", "wc-pb/v3", "wp/v2"],
                       applicationPasswordAvailable: false)
    }
}
