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

    @Test func test_loadConfig_when_config_has_mixed_types_then_returns_config_bytes_with_types_preserved() async throws {
        // Given
        let remote = RemoteConfigRemote(network: network)
        network.simulateResponse(requestUrlSuffix: path, filename: "remote-config-success")

        // When
        let data = try await remote.loadConfig(identifier: "com.automattic.woocommerce", marketingVersion: "26.2")

        // Then
        let values = try JSONDecoder().decode(KnownValues.self, from: data)
        #expect(values == KnownValues(known_string: "10.9.2", known_int: 5, known_double: 1.5, known_bool: true))
        let config = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(config.keys) == ["known_string", "known_int", "known_double", "known_bool", "null_value", "future_array", "future_object"])
        #expect(config["null_value"] is NSNull)
    }

    @Test func test_loadConfig_when_config_is_empty_then_returns_empty_object_bytes() async throws {
        // Given
        let remote = RemoteConfigRemote(network: network)
        network.simulateResponse(requestUrlSuffix: path, filename: "remote-config-empty")

        // When
        let data = try await remote.loadConfig(identifier: "com.automattic.woocommerce", marketingVersion: "26.2")

        // Then
        let config = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(config.isEmpty)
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

/// Typed fields fail to decode if a bool came back as a number or vice versa; Yosemite relies on that.
private struct KnownValues: Decodable, Equatable {
    let known_string: String
    let known_int: Int
    let known_double: Double
    let known_bool: Bool
}
