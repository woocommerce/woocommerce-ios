import Foundation
import Testing
@testable import Networking
@testable import NetworkingCore

struct ShippingZonesRemoteTests {

    private let network = MockNetwork()
    private let sampleSiteID: Int64 = 1234

    // MARK: - Load shipping zones

    @Test func test_loadShippingZones_when_response_is_valid_then_returns_parsed_zones() async throws {
        // Given
        let remote = ShippingZonesRemote(network: network)
        network.simulateResponse(requestUrlSuffix: "shipping/zones", filename: "shipping-zones")

        // When
        let zones = try await remote.loadShippingZones(siteID: sampleSiteID)

        // Then
        #expect(zones == [
            ShippingZone(siteID: sampleSiteID, zoneID: 0, name: "Locations not covered by your other zones", order: 0, methods: []),
            ShippingZone(siteID: sampleSiteID, zoneID: 1, name: "US", order: 1, methods: []),
            ShippingZone(siteID: sampleSiteID, zoneID: 2, name: "Europe", order: 2, methods: [])
        ])
    }

    @Test func test_loadShippingZones_sends_request_to_zones_path() async throws {
        // Given
        let remote = ShippingZonesRemote(network: network)
        network.simulateResponse(requestUrlSuffix: "shipping/zones", filename: "shipping-zones")

        // When
        _ = try await remote.loadShippingZones(siteID: sampleSiteID)

        // Then
        let request = try #require(network.requestsForResponseData.first as? JetpackRequest)
        #expect(request.path == "shipping/zones")
        #expect(request.method == .get)
    }

    @Test func test_loadShippingZones_when_request_fails_then_relays_networking_error() async {
        // Given
        let remote = ShippingZonesRemote(network: network)
        let expectedError = NetworkError.unacceptableStatusCode(statusCode: 403)
        network.simulateError(requestUrlSuffix: "shipping/zones", error: expectedError)

        // When/Then
        await #expect(throws: expectedError) {
            _ = try await remote.loadShippingZones(siteID: sampleSiteID)
        }
    }

    // MARK: - Load shipping zone methods

    @Test func test_loadShippingZoneMethods_when_response_is_valid_then_returns_parsed_methods_with_zoneID() async throws {
        // Given
        let remote = ShippingZonesRemote(network: network)
        network.simulateResponse(requestUrlSuffix: "shipping/zones/1/methods", filename: "shipping-zone-methods")

        // When
        let methods = try await remote.loadShippingZoneMethods(siteID: sampleSiteID, zoneID: 1)

        // Then
        #expect(methods.count == 4)
        let flatRate = try #require(methods.first(where: { $0.instanceID == 3 }))
        #expect(flatRate == ShippingZoneMethod(siteID: sampleSiteID,
                                               zoneID: 1,
                                               instanceID: 3,
                                               methodID: "flat_rate",
                                               title: "2-Day",
                                               order: 1,
                                               enabled: true,
                                               cost: "35"))
    }

    @Test func test_loadShippingZoneMethods_when_cost_is_a_formula_then_returns_raw_cost() async throws {
        // Given
        let remote = ShippingZonesRemote(network: network)
        network.simulateResponse(requestUrlSuffix: "shipping/zones/1/methods", filename: "shipping-zone-methods")

        // When
        let methods = try await remote.loadShippingZoneMethods(siteID: sampleSiteID, zoneID: 1)

        // Then
        let formulaMethod = try #require(methods.first(where: { $0.instanceID == 4 }))
        #expect(formulaMethod.cost == "10 * [qty]")
    }

    @Test func test_loadShippingZoneMethods_when_method_is_disabled_and_has_no_cost_then_returns_it_with_nil_cost() async throws {
        // Given
        let remote = ShippingZonesRemote(network: network)
        network.simulateResponse(requestUrlSuffix: "shipping/zones/1/methods", filename: "shipping-zone-methods")

        // When
        let methods = try await remote.loadShippingZoneMethods(siteID: sampleSiteID, zoneID: 1)

        // Then
        let freeShipping = try #require(methods.first(where: { $0.instanceID == 5 }))
        #expect(freeShipping.methodID == "free_shipping")
        #expect(freeShipping.enabled == false)
        #expect(freeShipping.cost == nil)
    }

    @Test func test_loadShippingZoneMethods_when_settings_is_an_empty_array_then_returns_method_with_nil_cost() async throws {
        // Given
        let remote = ShippingZonesRemote(network: network)
        network.simulateResponse(requestUrlSuffix: "shipping/zones/1/methods", filename: "shipping-zone-methods")

        // When
        let methods = try await remote.loadShippingZoneMethods(siteID: sampleSiteID, zoneID: 1)

        // Then
        let localPickup = try #require(methods.first(where: { $0.instanceID == 6 }))
        #expect(localPickup.methodID == "local_pickup")
        #expect(localPickup.title == "Local pickup")
        #expect(localPickup.cost == nil)
    }

    @Test func test_loadShippingZoneMethods_sends_request_to_zone_methods_path() async throws {
        // Given
        let remote = ShippingZonesRemote(network: network)
        network.simulateResponse(requestUrlSuffix: "shipping/zones/7/methods", filename: "shipping-zone-methods")

        // When
        _ = try await remote.loadShippingZoneMethods(siteID: sampleSiteID, zoneID: 7)

        // Then
        let request = try #require(network.requestsForResponseData.first as? JetpackRequest)
        #expect(request.path == "shipping/zones/7/methods")
        #expect(request.method == .get)
    }

    @Test func test_loadShippingZoneMethods_when_request_fails_then_relays_networking_error() async {
        // Given
        let remote = ShippingZonesRemote(network: network)
        let expectedError = NetworkError.unacceptableStatusCode(statusCode: 403)
        network.simulateError(requestUrlSuffix: "shipping/zones/1/methods", error: expectedError)

        // When/Then
        await #expect(throws: expectedError) {
            _ = try await remote.loadShippingZoneMethods(siteID: sampleSiteID, zoneID: 1)
        }
    }
}
