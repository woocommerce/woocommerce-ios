import Foundation

public protocol RemoteConfigRemoteProtocol: Sendable {
    /// Returns the JSON bytes of the response's `config` object.
    func loadConfig(identifier: String, marketingVersion: String) async throws -> Data
}

public enum RemoteConfigRemoteError: Error, Equatable {
    case missingConfig
}

public final class RemoteConfigRemote: Remote, RemoteConfigRemoteProtocol, @unchecked Sendable {
    public func loadConfig(identifier: String, marketingVersion: String) async throws -> Data {
        let parameters: [String: String] = [
            ParameterKeys.identifier: identifier,
            ParameterKeys.platform: "ios",
            ParameterKeys.marketingVersion: marketingVersion,
        ]
        // No auth needed: the request goes out without a token when the network has no credentials.
        let request = DotcomRequest(wordpressApiVersion: .wpcomMark2, method: .get, path: Paths.config, parameters: parameters)
        return try await enqueue(request, mapper: ConfigMapper())
    }
}

/// JSONSerialization keeps JSON booleans apart from numbers, so callers can type-check each value.
private struct ConfigMapper: Mapper {
    func map(response: Data) throws -> Data {
        let envelope = try JSONSerialization.jsonObject(with: response) as? [String: Any]
        guard let config = envelope?["config"] as? [String: Any] else {
            throw RemoteConfigRemoteError.missingConfig
        }
        return try JSONSerialization.data(withJSONObject: config)
    }
}

// MARK: - Constants
//
private extension RemoteConfigRemote {
    enum Paths {
        static let config = "mobile/config"
    }

    enum ParameterKeys {
        static let identifier = "identifier"
        static let platform = "platform"
        static let marketingVersion = "marketing_version"
    }
}
