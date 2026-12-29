import Foundation

public protocol MobileConfigRemoteProtocol: Sendable {
    /// Returns the response's `config` values by wire name, without values of unsupported types.
    func loadConfig(identifier: String, marketingVersion: String) async throws -> RemoteConfigValues
}

public enum MobileConfigRemoteError: Error, Equatable {
    case missingConfig
}

public final class MobileConfigRemote: Remote, MobileConfigRemoteProtocol, @unchecked Sendable {
    public func loadConfig(identifier: String, marketingVersion: String) async throws -> RemoteConfigValues {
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

private struct ConfigMapper: Mapper {
    func map(response: Data) throws -> RemoteConfigValues {
        do {
            return try JSONDecoder().decode(Envelope.self, from: response).config.compactMapValues(\.value)
        } catch is DecodingError {
            throw MobileConfigRemoteError.missingConfig
        }
    }

    private struct Envelope: Decodable {
        let config: [String: LossyValue]
    }

    /// A null, array or object drops alone instead of failing the whole config.
    private struct LossyValue: Decodable {
        let value: RemoteConfigValue?

        init(from decoder: Decoder) throws {
            value = try? RemoteConfigValue(from: decoder)
        }
    }
}

// MARK: - Constants
//
private extension MobileConfigRemote {
    enum Paths {
        static let config = "mobile/config"
    }

    enum ParameterKeys {
        static let identifier = "identifier"
        static let platform = "platform"
        static let marketingVersion = "marketing_version"
    }
}
