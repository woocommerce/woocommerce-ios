import XCTest
import TestKit
import YosemiteTestHelpers
@testable import Networking
@testable import Storage
@testable import Yosemite

@MainActor
final class MetaDataStoreTests: XCTestCase {
    private var network: MockNetwork!
    private var remote: MockMetaDataRemote!
    private var storageManager: MockStorageManager!
    private var storage: StorageType! {
        storageManager.viewStorage
    }
    private var viewStorage: StorageType {
        return storageManager.viewStorage
    }
    private let sampleSiteID: Int64 = 1234
    private let sampleOrderID: Int64 = 1
    private let sampleProductID: Int64 = 2
    private let newMetadataArray: [RequestParameterDictionary] = [["id": .int(1234), "key": .string("newValue")]]
    private let returnMetaDataArray = [MetaData(metadataID: 1234, key: "key", value: "newValue")]

    override func setUp() async throws {
        try await super.setUp()
        network = MockNetwork()
        storageManager = MockStorageManager()
        remote = MockMetaDataRemote()
    }

    override func tearDown() async throws {
        network = nil
        storageManager = nil
        remote = nil
        try await super.tearDown()
    }

    func test_updateMetaData_when_store_is_released_before_queued_write_then_skips_save_and_completes() async {
        // Given
        let queued = expectation(description: "Metadata write queued")
        let finished = expectation(description: "Metadata update completed")
        finished.assertForOverFulfill = true
        let deferredStorage = MockDeferredStatsStorageManager(storageManager: storageManager, onWriteQueued: { queued.fulfill() })
        let product = Yosemite.Product.fake().copy(siteID: sampleSiteID, productID: sampleProductID, customFields: [])
        storageManager.insertSampleProduct(readOnlyProduct: product)
        remote.whenUpdatingMetaData(thenReturn: .success(returnMetaDataArray))
        let dispatcher = Dispatcher()
        var store: MetaDataStore? = MetaDataStore(dispatcher: dispatcher, storageManager: deferredStorage, network: network, remote: remote)

        // When
        dispatcher.dispatch(MetaDataAction.updateMetaData(siteID: sampleSiteID,
                                                          parentItemID: sampleProductID,
                                                          metaDataType: .product,
                                                          metadata: newMetadataArray) { result in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertNil(result.failure)
            finished.fulfill()
        })
        await fulfillment(of: [queued], timeout: 5)
        XCTAssertNotNil(store)
        store = nil
        deferredStorage.performPendingWrite()

        // Then
        await fulfillment(of: [finished], timeout: 5)
        let storedProduct = viewStorage.loadProduct(siteID: sampleSiteID, productID: sampleProductID)
        XCTAssertEqual(storedProduct?.toReadOnly().customFields, [])
    }

    // MARK: - Update Order MetaData

    func test_updateOrderMetaData_is_successful_when_updating_successfully() async throws {
        // Given
        remote.whenUpdatingMetaData(thenReturn: .success(returnMetaDataArray))
        let store = MetaDataStore(dispatcher: Dispatcher(),
                                  storageManager: storageManager,
                                  network: network,
                                  remote: remote)

        // When
        let result = try await waitForCompletion { promise in
            store.onAction(MetaDataAction.updateMetaData(siteID: self.sampleSiteID,
                                                         parentItemID: self.sampleOrderID,
                                                         metaDataType: .order,
                                                         metadata: self.newMetadataArray,
                                                         onCompletion: { result in
                promise(result)
            }))
        }

        // Then
        let updatedMetaData = try result.get()
        XCTAssertEqual(updatedMetaData.count, 1)
        XCTAssertEqual(updatedMetaData.first?.key, "key")
        XCTAssertEqual(updatedMetaData.first?.value.stringValue, "newValue")
    }

    func test_updateOrderMetaData_returns_error_on_failure() async throws {
        // Given
        let metadata: [RequestParameterDictionary] = [["key": .string("newValue")]]
        remote.whenUpdatingMetaData(thenReturn: .failure(NetworkError.timeout()))
        let store = MetaDataStore(dispatcher: Dispatcher(),
                                  storageManager: storageManager,
                                  network: network,
                                  remote: remote)

        // When
        let result = try await waitForCompletion { promise in
            store.onAction(MetaDataAction.updateMetaData(siteID: self.sampleSiteID,
                                                         parentItemID: self.sampleOrderID,
                                                         metaDataType: .order,
                                                         metadata: metadata,
                                                         onCompletion: { result in
                                                             promise(result)
                                                         }))
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? NetworkError, .timeout())
    }

    func test_updateOrderMetaData_removes_deleted_items() async throws {
        // Given
        let metaData = [MetaData(metadataID: 1, key: "key", value: "value"),
                        MetaData(metadataID: 2, key: "key", value: "value")]
        let order = Yosemite.Order.fake().copy(siteID: sampleSiteID, orderID: sampleOrderID, customFields: metaData)
        storageManager.insertSampleOrder(readOnlyOrder: order)

        remote.whenUpdatingMetaData(thenReturn: .success([metaData.last!]))
        let store = MetaDataStore(dispatcher: Dispatcher(),
                                  storageManager: storageManager,
                                  network: network,
                                  remote: remote)

        // When
        try await waitForCompletion { promise in
            store.onAction(MetaDataAction.updateMetaData(siteID: self.sampleSiteID,
                                                         parentItemID: self.sampleOrderID,
                                                         metaDataType: .order,
                                                         metadata: [["id": .int(1), "value": .null]],
                                                         onCompletion: { _ in promise(()) }))
        }

        // Then
        let updatedOrder = storageManager.viewStorage.loadOrder(siteID: order.siteID, orderID: order.orderID)?.toReadOnly()
        XCTAssertEqual(updatedOrder?.customFields.count, 1)
        XCTAssertEqual(updatedOrder?.customFields.first, metaData.last)
    }

    // MARK: - Update Product MetaData

    func test_updateProductMetaData_is_successful_when_updating_successfully() async throws {
        // Given
        let product = Yosemite.Product.fake().copy(siteID: sampleSiteID, productID: sampleProductID, customFields: [])
        storageManager.insertSampleProduct(readOnlyProduct: product)
        remote.whenUpdatingMetaData(thenReturn: .success(returnMetaDataArray))
        let store = MetaDataStore(dispatcher: Dispatcher(),
                                  storageManager: storageManager,
                                  network: network,
                                  remote: remote)

        // When
        let result = try await waitForCompletion { promise in
            store.onAction(MetaDataAction.updateMetaData(siteID: self.sampleSiteID,
                                                         parentItemID: self.sampleProductID,
                                                         metaDataType: .product,
                                                         metadata: self.newMetadataArray,
                                                         onCompletion: { result in
                                                             XCTAssertTrue(Thread.isMainThread)
                                                             promise(result)
                                                         }))
        }

        // Then
        let updatedMetaData = try result.get()
        let storedProduct = viewStorage.loadProduct(siteID: sampleSiteID, productID: sampleProductID)
        XCTAssertEqual(storedProduct?.toReadOnly().customFields, updatedMetaData)
        XCTAssertEqual(updatedMetaData.count, 1)
        XCTAssertEqual(updatedMetaData.first?.key, "key")
        XCTAssertEqual(updatedMetaData.first?.value.stringValue, "newValue")
    }

    func test_updateProductMetaData_returns_error_on_failure() async throws {
        // Given
        let metadata: [RequestParameterDictionary] = [["key": .string("value")]]
        remote.whenUpdatingMetaData(thenReturn: .failure(NetworkError.timeout()))
        let store = MetaDataStore(dispatcher: Dispatcher(),
                                  storageManager: storageManager,
                                  network: network,
                                  remote: remote)

        // When
        let result = try await waitForCompletion { promise in
            store.onAction(MetaDataAction.updateMetaData(siteID: self.sampleSiteID,
                                                         parentItemID: self.sampleProductID,
                                                         metaDataType: .product,
                                                         metadata: metadata,
                                                         onCompletion: { result in
                                                             XCTAssertTrue(Thread.isMainThread)
                                                             promise(result)
                                                         }))
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? NetworkError, .timeout())
    }


    func test_updateProductMetaData_removes_deleted_items() async throws {
        // Given
        let metaData = [MetaData(metadataID: 1, key: "key", value: "value"),
                        MetaData(metadataID: 2, key: "key", value: "value")]
        let product = Yosemite.Product.fake().copy(siteID: sampleSiteID, productID: sampleProductID, customFields: metaData)
        // Insert product with metadata
        storageManager.insertSampleProduct(readOnlyProduct: product)

        remote.whenUpdatingMetaData(thenReturn: .success([metaData.last!]))
        let store = MetaDataStore(dispatcher: Dispatcher(),
                                  storageManager: storageManager,
                                  network: network,
                                  remote: remote)

        // When
        try await waitForCompletion { promise in
            store.onAction(MetaDataAction.updateMetaData(siteID: self.sampleSiteID,
                                                         parentItemID: self.sampleProductID,
                                                         metaDataType: .product,
                                                         metadata: [["id": .int(1), "value": .null]],
                                                         onCompletion: { _ in promise(()) }))
        }

        // Then
        let updatedProduct = storageManager.viewStorage.loadProduct(siteID: product.siteID, productID: product.productID)?.toReadOnly()
        XCTAssertEqual(updatedProduct?.customFields.count, 1)
        XCTAssertEqual(updatedProduct?.customFields.first?.key, metaData.last!.key)
    }
}

private extension MockStorageManager {
    func insertSampleMetaData(_ metaData: Networking.MetaData) {
        let storageObj = viewStorage.insertNewObject(ofType: MetaData.self)
        storageObj.update(with: metaData)
    }
}
