import Foundation
import Testing
@testable import Networking
@testable import NetworkingCore

struct ShippingZoneMapperTests {

    private let sampleSiteID: Int64 = 1234

    @Test func test_map_when_zone_name_contains_HTML_entities_then_name_is_decoded() throws {
        // Given
        let response = Data("""
        [{"id": 1, "name": "Europe &amp; UK", "order": 1}]
        """.utf8)

        // When
        let zones = try ListMapper<ShippingZone>(siteID: sampleSiteID).map(response: response)

        // Then
        #expect(zones.map(\.name) == ["Europe & UK"])
    }

    @Test func test_map_when_method_title_contains_HTML_entities_then_title_is_decoded() throws {
        // Given
        let response = Data("""
        [{"instance_id": 6, "method_id": "local_pickup", "title": "Pickup &amp; Go", "order": 1, "enabled": true, "settings": []}]
        """.utf8)

        // When
        let methods = try ListMapper<ShippingZoneMethod>(siteID: sampleSiteID).map(response: response)

        // Then
        #expect(methods.map(\.title) == ["Pickup & Go"])
    }
}
