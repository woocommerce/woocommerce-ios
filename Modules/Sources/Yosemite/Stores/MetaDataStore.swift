import Foundation
import Networking
import Storage


// MARK: - MetaDataStore
//
public final class MetaDataStore: Store {
    private let handler: MetaDataRequestHandler

    init(dispatcher: Dispatcher,
         storageManager: StorageManagerType,
         network: Network,
         remote: MetaDataRemoteProtocol) {
        handler = MetaDataRequestHandler(remote: remote, storageManager: storageManager)
        super.init(dispatcher: dispatcher, storageManager: storageManager, network: network)
    }

    /// Initializes a new MetaDataStore.
    /// - Parameters:
    ///   - dispatcher: The dispatcher used to subscribe to `MetaDataAction`.
    ///   - storageManager: The storage layer used to store and retrieve persisted MetaData for Orders and Products.
    ///   - network: The network layer used to update MetaData.
    ///
    override public convenience init(dispatcher: Dispatcher,
                                     storageManager: StorageManagerType,
                                     network: Network) {
        self.init(dispatcher: dispatcher,
                  storageManager: storageManager,
                  network: network,
                  remote: MetaDataRemote(network: network))
    }

    // MARK: - Actions

    /// Registers for supported Actions.
    ///
    override public func registerSupportedActions(in dispatcher: Dispatcher) {
        dispatcher.register(processor: self, for: MetaDataAction.self)
    }

    /// Receives and executes Actions.
    /// - Parameters:
    ///   - action: An action to handle. Must be a `MetaDataAction`
    ///
    override public func onAction(_ action: Action) {
        guard let action = action as? MetaDataAction else {
            assertionFailure("MetaDataStore received an unsupported action")
            return
        }

        switch action {
        case let .updateMetaData(siteID, parentItemId, metaDataType, metadata, onCompletion):
            handler.updateMetaData(siteID: siteID, parentItemID: parentItemId, metaDataType: metaDataType, metadata: metadata, onCompletion: onCompletion)
        }
    }
}

// MARK: - Upsert MetaData for Orders and Products
//
private final class MetaDataRequestHandler: Sendable {
    private let remote: MetaDataRemoteProtocol
    private let storageManager: StorageManagerType

    init(remote: MetaDataRemoteProtocol, storageManager: StorageManagerType) {
        self.remote = remote
        self.storageManager = storageManager
    }

    /// Updates metadata both remotely and in the local database.
    /// - Parameters:
    /// - siteID: Site id of the order.
    /// - parentItemID: ID of the parent item.
    /// - metaDataType: Type of metadata.
    /// - metadata: Metadata to be updated.
    func updateMetaData(siteID: Int64,
                        parentItemID: Int64,
                        metaDataType: MetaDataType,
                        metadata: [RequestParameterDictionary],
                        onCompletion: @escaping @Sendable (Result<[MetaData], Error>) -> Void) {
        switch metaDataType {
        case .order:
            updateOrderMetaData(siteID: siteID, orderID: parentItemID, metadata: metadata, onCompletion: onCompletion)
        case .product:
            updateProductMetaData(siteID: siteID, productID: parentItemID, metadata: metadata, onCompletion: onCompletion)
        }
    }

    /// Updates order metadata both remotely and in the local database..
    /// - Parameters:
    ///   - siteID: Site id of the order.
    ///   - orderID: ID of the order.
    ///   - metadata: Metadata to be updated.
    ///   - onCompletion: Callback called when the action is finished, including the result of the update operation.
    ///
    func updateOrderMetaData(siteID: Int64,
                             orderID: Int64,
                             metadata: [RequestParameterDictionary],
                             onCompletion: @escaping @Sendable (Result<[MetaData], Error>) -> Void) {
        Task { @MainActor in
            do {
                let results = try await self.remote.updateMetaData(for: siteID, for: orderID, type: .order, metadata: metadata)
                upsertStoredOrderMetaDataInBackground(readOnlyOrderMetaDatas: results, orderID: orderID, siteID: siteID) {
                    onCompletion(.success(results))
                }
            } catch {
                onCompletion(.failure(error))
            }
        }
    }

    /// Updates (OR Inserts) the specified ReadOnly `MetaData` Entities into the Storage Layer.
    /// - Parameters:
    ///   - readOnlyOrderMetaDatas: Array of read-only order metadata.
    ///   - orderID: ID of the order.
    ///   - siteID: Site id of the order.
    ///   - onCompletion: Callback called when the action is finished.
    ///
    func upsertStoredOrderMetaDataInBackground(readOnlyOrderMetaDatas: [Networking.MetaData],
                                               orderID: Int64,
                                               siteID: Int64,
                                               onCompletion: @escaping @Sendable () -> Void) {
        storageManager.performAndSave({ [weak self] storage in
            guard let self else { return }
            let storedMetaData = storage.loadOrderMetaData(siteID: siteID, orderID: orderID)

            guard let storageOrder = storage.loadOrder(siteID: siteID, orderID: orderID) else {
                DDLogWarn("⚠️ Could not persist the Order MetaData — unable to retrieve stored order with ID \(orderID).")
                return
            }
            for readOnlyOrderMetaData in readOnlyOrderMetaDatas {
                saveMetaData(storage, readOnlyOrderMetaData, storedMetaData, storageOrder: storageOrder)
            }

            storedMetaData.forEach { storedMetaData in
                if !readOnlyOrderMetaDatas.contains(where: { $0.metadataID == storedMetaData.metadataID }) {
                    storage.deleteObject(storedMetaData)
                }
            }
        }, completion: onCompletion, on: .main)
    }

    /// Using the provided StorageType, update or insert a Storage.MetaData using the provided ReadOnly
    /// MetaData. This func does *not* persist any unsaved changes to storage.
    /// - Parameters:
    ///   - storage: The storage type to use.
    ///   - readOnlyMetaData: The read-only metadata to save.
    ///   - orderID: ID of the order.
    ///   - siteID: Site id of the order.
    ///
    func saveMetaData(_ storage: StorageType, _ readOnlyMetaData: MetaData, _ storedMetaData: [Storage.MetaData], storageOrder: Storage.Order) {
        if let existingStorageMetaData = storedMetaData.first(where: { $0.metadataID == readOnlyMetaData.metadataID }) {
            existingStorageMetaData.update(with: readOnlyMetaData)
            return
        }

        let newStorageMetaData = storage.insertNewObject(ofType: Storage.MetaData.self)
        newStorageMetaData.update(with: readOnlyMetaData)
        newStorageMetaData.order = storageOrder
        storageOrder.addToCustomFields(newStorageMetaData)
    }

    /// Updates product metadata both remotely and in the local database.
    /// - Parameters:
    ///   - siteID: Site id of the product.
    ///   - productID: ID of the product.
    ///   - metadata: Metadata to be updated.
    ///   - onCompletion: Callback called when the action is finished, including the result of the update operation.
    ///
    func updateProductMetaData(siteID: Int64,
                               productID: Int64,
                               metadata: [RequestParameterDictionary],
                               onCompletion: @escaping @Sendable (Result<[MetaData], Error>) -> Void) {
        Task { @MainActor in
            do {
                let results = try await self.remote.updateMetaData(for: siteID, for: productID, type: .product, metadata: metadata)
                upsertStoredProductMetaDataInBackground(readOnlyProductMetaDatas: results, productID: productID, siteID: siteID) {
                    onCompletion(.success(results))
                }
            } catch {
                onCompletion(.failure(error))
            }
        }
    }

    /// Updates (OR Inserts) the specified ReadOnly `MetaData` Entities for given product ID into the Storage Layer.
    /// - Parameters:
    ///   - readOnlyProductMetaDatas: Array of read-only product metadata.
    ///   - productID: ID of the product.
    ///   - siteID: Site id of the product.
    ///   - onCompletion: Callback called when the action is finished.
    ///
    func upsertStoredProductMetaDataInBackground(readOnlyProductMetaDatas: [Networking.MetaData],
                                                 productID: Int64,
                                                 siteID: Int64,
                                                 onCompletion: @escaping @Sendable () -> Void) {
        storageManager.performAndSave({ [weak self] storage in
            guard let self else { return }

            let storedMetaData = storage.loadProductMetaData(siteID: siteID, productID: productID)

            guard let storageProduct = storage.loadProduct(siteID: siteID, productID: productID) else {
                DDLogWarn("⚠️ Could not persist the Product MetaData — unable to retrieve stored product with ID \(productID).")
                return
            }
            for readOnlyProductMetaData in readOnlyProductMetaDatas {
                saveMetaData(storage, readOnlyProductMetaData, storedMetaData, storageProduct: storageProduct)
            }

            storedMetaData.forEach { storedMetaData in
                if !readOnlyProductMetaDatas.contains(where: { $0.metadataID == storedMetaData.metadataID }) {
                    storage.deleteObject(storedMetaData)
                }
            }
        }, completion: onCompletion, on: .main)
    }

    /// Using the provided StorageType, update or insert a Storage.MetaData using the provided ReadOnly
    /// MetaData. This func does *not* persist any unsaved changes to storage.
    /// - Parameters:
    ///   - storage: The storage type to use.
    ///   - readOnlyMetaData: The read-only metadata to save.
    ///   - productID: ID of the product.
    ///   - siteID: Site id of the product.
    ///
    func saveMetaData(_ storage: StorageType, _ readOnlyMetaData: MetaData, _ storedMetaData: [Storage.MetaData], storageProduct: Storage.Product) {
        if let existingStorageMetaData = storedMetaData.first(where: { $0.metadataID == readOnlyMetaData.metadataID }) {
            existingStorageMetaData.update(with: readOnlyMetaData)
            return
        }

        let newStorageMetaData = storage.insertNewObject(ofType: Storage.MetaData.self)
        newStorageMetaData.update(with: readOnlyMetaData)
        newStorageMetaData.product = storageProduct
        storageProduct.addToCustomFields(newStorageMetaData)
    }
}
