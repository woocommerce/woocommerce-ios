import Foundation
import Testing
@testable import Networking
@testable import NetworkingCore

struct RemoteConfigRemoteTests {
    private let network = MockNetwork()
    private let path = "mobile/config"

    @Test func test_loadConfig_when_called_then_requests_mobile_config_with_identifier_platform_and_marketing_version() async throws {
        // Given
        let remote = RemoteConfigRemote(network: network)
        network.simulateResponse(requestUrlSuffix: path, filename: "remote-config-success")

        // When
        _ = try await remote.loadConfig(identifier: "com.automattic.woocommerce", marketingVersion: "26.2")

        // Then
        let request = try #require(network.requestsForResponseData.first as? DotcomRequest)
        #expect(request.path == path)
        #expect(request.method == .get)
        #expect(request.wordpressApiVersion == .wpcomMark2)
        let parameters = try #require(network.queryParametersDictionary)
        #expect(parameters["identifier"] as? String == "com.automattic.woocommerce")
        #expect(parameters["platform"] as? String == "ios")
        #expect(parameters["marketing_version"] as? String == "26.2")
    }

    @Test func test_loadConfig_when_config_has_mixed_types_then_keeps_supported_types_and_drops_the_rest_alone() async throws {
        // Given
        let remote = RemoteConfigRemote(network: network)
        network.simulateResponse(requestUrlSuffix: path, filename: "remote-config-success")

        // When
        let config = try await remote.loadConfig(identifier: "com.automattic.woocommerce", marketingVersion: "26.2")

        // Then
        #expect(config == [
            "known_string": .string("10.9.2"),
            "known_int": .int(5),
            "known_double": .double(1.5),
            "known_bool": .bool(true),
        ])
    }

    @Test func test_loadConfig_when_config_is_empty_then_returns_no_values() async throws {
        // Given
        let remote = RemoteConfigRemote(network: network)
        network.simulateResponse(requestUrlSuffix: path, filename: "remote-config-empty")

        // When
        let config = try await remote.loadConfig(identifier: "com.automattic.woocommerce", marketingVersion: "26.2")

        // Then
        #expect(config.isEmpty)
    }

    /// The service type-checks keys by these cases, so a bool must never pass as a number.
    @Test(arguments: [
        ("true", RemoteConfigValue.bool(true)),
        ("1", .int(1)),
        ("5.0", .int(5)),
        ("5.5", .double(5.5)),
        ("3000000000", .int(3_000_000_000)),
        (#""5""#, .string("5")),
    ])
    func test_RemoteConfigValue_when_decoded_then_keeps_the_JSON_type(json: String, expected: RemoteConfigValue) throws {
        // When
        let value = try JSONDecoder().decode(RemoteConfigValue.self, from: Data(json.utf8))

        // Then
        #expect(value == expected)
    }

    @Test func test_loadConfig_when_config_is_missing_then_throws_missingConfig() async throws {
        // Given
        let remote = RemoteConfigRemote(network: network)
        network.simulateResponse(requestUrlSuffix: path, filename: "remote-config-missing-config")

        // When / Then
        await #expect(throws: RemoteConfigRemoteError.missingConfig) {
            _ = try await remote.loadConfig(identifier: "com.automattic.woocommerce", marketingVersion: "26.2")
        }
    }

    @Test func test_loadConfig_when_identifier_is_unknown_then_throws_unknown_identifier_error() async throws {
        // Given
        let remote = RemoteConfigRemote(network: network)
        network.simulateResponse(requestUrlSuffix: path, filename: "remote-config-unknown-identifier")

        // When / Then
        await #expect(throws: WordPressApiError.unknown(code: "unknown_identifier", message: "Unknown app identifier.")) {
            _ = try await remote.loadConfig(identifier: "org.wordpress", marketingVersion: "26.2")
        }
    }
}
