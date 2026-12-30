import Foundation
import Networking
import Storage

/// Handles `ShippingZoneAction` actions
///
public final class ShippingZoneStore: Store {
    private let requestHandler: ShippingZoneStoreRequestHandler

    public init(remote: ShippingZonesRemote,
                dispatcher: Dispatcher,
                storageManager: StorageManagerType,
                network: Network) {
        self.requestHandler = ShippingZoneStoreRequestHandler(remote: remote, storageManager: storageManager)
        super.init(dispatcher: dispatcher, storageManager: storageManager, network: network)
    }

    override public convenience init(dispatcher: Dispatcher,
                                     storageManager: StorageManagerType,
                                     network: Network) {
        let remote = ShippingZonesRemote(network: network)
        self.init(remote: remote,
                  dispatcher: dispatcher,
                  storageManager: storageManager,
                  network: network)
    }

    /// Registers to support `ShippingZoneAction`
    ///
    override public func registerSupportedActions(in dispatcher: Dispatcher) {
        dispatcher.register(processor: self, for: ShippingZoneAction.self)
    }

    /// Receives and executes actions
    ///
    override public func onAction(_ action: Action) {
        guard let action = action as? ShippingZoneAction else {
            assertionFailure("ShippingZoneStore receives an unsupported action!")
            return
        }

        switch action {
        case let .synchronizeShippingZones(siteID, completion):
            requestHandler.synchronizeShippingZones(siteID: siteID, completion: completion)
        }
    }
}

private final class ShippingZoneStoreRequestHandler: Sendable {
    let remote: ShippingZonesRemote
    let storageManager: StorageManagerType

    init(remote: ShippingZonesRemote, storageManager: StorageManagerType) {
        self.remote = remote
        self.storageManager = storageManager
    }
}

// MARK: - Network request
//
private extension ShippingZoneStoreRequestHandler {
    /// Fetches the zones of the site and each zone's methods, then replaces the site's stored zones.
    /// Storage stays untouched when any request fails.
    ///
    func synchronizeShippingZones(siteID: Int64, completion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        Task { @MainActor in
            do {
                let zones = try await loadShippingZonesWithMethods(siteID: siteID)
                replaceShippingZonesInBackground(siteID: siteID, readOnlyZones: zones) {
                    completion(.success(()))
                }
            } catch {
                completion(.failure(error))
            }
        }
    }

    /// Keeps only enabled methods, sorted by `order`, and drops zones left without methods.
    ///
    func loadShippingZonesWithMethods(siteID: Int64) async throws -> [ShippingZone] {
        let zones = try await remote.loadShippingZones(siteID: siteID)
        let methodsByZoneID = try await withThrowingTaskGroup(of: (Int64, [ShippingZoneMethod]).self) { group in
            for zone in zones {
                group.addTask { [remote] in
                    let methods = try await remote.loadShippingZoneMethods(siteID: siteID, zoneID: zone.zoneID)
                    return (zone.zoneID, methods)
                }
            }

            var methodsByZoneID: [Int64: [ShippingZoneMethod]] = [:]
            for try await (zoneID, methods) in group {
                methodsByZoneID[zoneID] = methods
            }
            return methodsByZoneID
        }

        return zones.compactMap { zone in
            let methods = (methodsByZoneID[zone.zoneID] ?? [])
                .filter { $0.enabled }
                .sorted { $0.order < $1.order }
            guard methods.isNotEmpty else {
                return nil
            }
            return zone.copy(methods: methods)
        }
    }
}

// MARK: - Storage
//
private extension ShippingZoneStoreRequestHandler {

    /// Replaces the stored zones of the site in background.
    /// Triggers `completion` on main thread.
    ///
    func replaceShippingZonesInBackground(siteID: Int64, readOnlyZones: [ShippingZone], completion: @escaping @Sendable () -> Void) {
        storageManager.performAndSave({ [weak self] storage in
            guard let self else { return }
            self.replaceShippingZones(siteID: siteID, readOnlyZones: readOnlyZones, in: storage)
        }, completion: completion, on: .main)
    }

    /// Deletes only this site's zones (methods cascade) and inserts the new ones.
    ///
    func replaceShippingZones(siteID: Int64, readOnlyZones: [ShippingZone], in storage: StorageType) {
        let sitePredicate = NSPredicate(format: "siteID == %lld", siteID)
        storage.allObjects(ofType: Storage.ShippingZone.self, matching: sitePredicate, sortedBy: nil)
            .forEach { storage.deleteObject($0) }

        readOnlyZones.forEach { readOnlyZone in
            let storageZone = storage.insertNewObject(ofType: Storage.ShippingZone.self)
            storageZone.update(with: readOnlyZone)
            let storageMethods = readOnlyZone.methods.map { readOnlyMethod in
                let storageMethod = storage.insertNewObject(ofType: Storage.ShippingZoneMethod.self)
                storageMethod.update(with: readOnlyMethod)
                return storageMethod
            }
            storageZone.methods = NSOrderedSet(array: storageMethods)
        }
    }
}
