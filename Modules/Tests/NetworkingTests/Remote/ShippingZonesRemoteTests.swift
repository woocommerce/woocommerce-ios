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

    @Test func test_loadShippingZoneMethods_when_response_is_valid_then_returns_all_methods_with_zoneID_and_raw_costs() async throws {
        // Given
        let remote = ShippingZonesRemote(network: network)
        network.simulateResponse(requestUrlSuffix: "shipping/zones/1/methods", filename: "shipping-zone-methods")

        // When
        let methods = try await remote.loadShippingZoneMethods(siteID: sampleSiteID, zoneID: 1)

        // Then
        #expect(methods == [
            // `settings` is an empty array, so there is no cost.
            ShippingZoneMethod(siteID: sampleSiteID, zoneID: 1, instanceID: 6, methodID: "local_pickup",
                               title: "Local pickup", order: 4, enabled: true, cost: nil),
            ShippingZoneMethod(siteID: sampleSiteID, zoneID: 1, instanceID: 3, methodID: "flat_rate",
                               title: "2-Day", order: 1, enabled: true, cost: "35"),
            ShippingZoneMethod(siteID: sampleSiteID, zoneID: 1, instanceID: 4, methodID: "flat_rate",
                               title: "Standard", order: 2, enabled: true, cost: "10 * [qty]"),
            ShippingZoneMethod(siteID: sampleSiteID, zoneID: 1, instanceID: 5, methodID: "free_shipping",
                               title: "Free shipping", order: 3, enabled: false, cost: nil)
        ])
        let request = try #require(network.requestsForResponseData.first as? JetpackRequest)
        #expect(request.path == "shipping/zones/1/methods")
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
