import Foundation
import Testing
import YosemiteTestHelpers
@testable import Networking
@testable import Storage
@testable import Yosemite

@Suite(.timeLimit(.minutes(5)))
@MainActor
struct ShippingZoneStoreTests {
    private let network = MockNetwork()
    private let storageManager = MockStorageManager()
    private let sampleSiteID: Int64 = 123
    private let otherSiteID: Int64 = 456

    private var viewStorage: StorageType {
        storageManager.viewStorage
    }

    @Test func test_synchronizeShippingZones_when_requests_succeed_then_saves_zones_with_enabled_methods_in_order() async throws {
        // Given
        let store = makeStore()
        simulateZonesResponses()

        // When
        let result = await synchronizeShippingZones(store: store)

        // Then
        #expect(result.isSuccess)
        let zones = storedZones(siteID: sampleSiteID)
        #expect(zones.map(\.zoneID) == [0, 1])
        let zone = try #require(zones.first { $0.zoneID == 1 })
        #expect(zone.name == "US")
        #expect(zone.methods == [
            Networking.ShippingZoneMethod(siteID: sampleSiteID, zoneID: 1, instanceID: 3, methodID: "flat_rate",
                               title: "2-Day", order: 1, enabled: true, cost: "35"),
            Networking.ShippingZoneMethod(siteID: sampleSiteID, zoneID: 1, instanceID: 4, methodID: "flat_rate",
                               title: "Standard", order: 2, enabled: true, cost: "10 * [qty]"),
            Networking.ShippingZoneMethod(siteID: sampleSiteID, zoneID: 1, instanceID: 6, methodID: "local_pickup",
                               title: "Local pickup", order: 4, enabled: true, cost: nil)
        ])
    }

    @Test func test_synchronizeShippingZones_when_zone_has_no_enabled_methods_then_drops_zone() async {
        // Given
        let store = makeStore()
        simulateZonesResponses()

        // When
        _ = await synchronizeShippingZones(store: store)

        // Then
        #expect(storedZones(siteID: sampleSiteID).contains { $0.zoneID == 2 } == false)
        #expect(viewStorage.countObjects(ofType: Storage.ShippingZoneMethod.self) == 6)
    }

    @Test func test_synchronizeShippingZones_when_zones_are_stored_then_replaces_only_this_site_zones() async {
        // Given
        let store = makeStore()
        simulateZonesResponses()
        await insertZone(Networking.ShippingZone.fake().copy(siteID: sampleSiteID, zoneID: 9, name: "Stale"))
        await insertZone(Networking.ShippingZone.fake().copy(siteID: otherSiteID, zoneID: 9, name: "Other site"))

        // When
        let result = await synchronizeShippingZones(store: store)

        // Then
        #expect(result.isSuccess)
        #expect(storedZones(siteID: sampleSiteID).map(\.zoneID) == [0, 1])
        #expect(storedZones(siteID: otherSiteID).map(\.name) == ["Other site"])
    }

    @Test func test_synchronizeShippingZones_when_methods_request_fails_then_returns_error_and_keeps_stored_zones() async {
        // Given
        let store = makeStore()
        simulateZonesResponses()
        network.simulateError(requestUrlSuffix: "shipping/zones/2/methods", error: NetworkError.timeout())
        let storedZone = Networking.ShippingZone.fake().copy(siteID: sampleSiteID, zoneID: 9, name: "Stored")
        await insertZone(storedZone)

        // When
        let result = await synchronizeShippingZones(store: store)

        // Then
        #expect(result.isFailure)
        #expect(storedZones(siteID: sampleSiteID) == [storedZone])
    }

    @Test func test_synchronizeShippingZones_when_zones_request_fails_then_returns_error() async {
        // Given
        let store = makeStore()
        network.simulateResponse(requestUrlSuffix: "shipping/zones", filename: "generic_error")

        // When
        let result = await synchronizeShippingZones(store: store)

        // Then
        #expect(result.isFailure)
        #expect(viewStorage.countObjects(ofType: Storage.ShippingZone.self) == 0)
    }
}

private extension ShippingZoneStoreTests {
    func makeStore() -> ShippingZoneStore {
        ShippingZoneStore(dispatcher: Dispatcher(), storageManager: storageManager, network: network)
    }

    /// Zones 0 and 1 get the methods fixture (out of `order`, one disabled method). Zone 2 has no methods.
    func simulateZonesResponses() {
        network.simulateResponse(requestUrlSuffix: "shipping/zones", filename: "shipping-zones")
        network.simulateResponse(requestUrlSuffix: "shipping/zones/0/methods", filename: "shipping-zone-methods")
        network.simulateResponse(requestUrlSuffix: "shipping/zones/1/methods", filename: "shipping-zone-methods")
        network.simulateResponse(requestUrlSuffix: "shipping/zones/2/methods", filename: "empty-data-array")
    }

    func synchronizeShippingZones(store: ShippingZoneStore) async -> Result<Void, Error> {
        await withCheckedContinuation { continuation in
            store.onAction(ShippingZoneAction.synchronizeShippingZones(siteID: sampleSiteID) { result in
                continuation.resume(returning: result)
            })
        }
    }

    func storedZones(siteID: Int64) -> [Networking.ShippingZone] {
        viewStorage.allObjects(ofType: Storage.ShippingZone.self,
                               matching: NSPredicate(format: "siteID == %lld", siteID),
                               sortedBy: [NSSortDescriptor(key: "zoneID", ascending: true)])
            .map { $0.toReadOnly() }
    }

    func insertZone(_ zone: Networking.ShippingZone) async {
        await withCheckedContinuation { continuation in
            storageManager.performAndSave({ storage in
                let storageZone = storage.insertNewObject(ofType: Storage.ShippingZone.self)
                storageZone.update(with: zone)
            }, completion: {
                continuation.resume()
            }, on: .main)
        }
    }
}
