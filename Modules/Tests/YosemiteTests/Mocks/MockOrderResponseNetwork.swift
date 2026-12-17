import Alamofire
import Foundation
@testable import Networking
@testable import NetworkingCore

final class MockOrderResponseNetwork: MockNetwork, RouteReportingNetwork, @unchecked Sendable {
    let receivedAt: ContinuousClock.Instant?

    init(receivedAt: ContinuousClock.Instant?) {
        self.receivedAt = receivedAt
        super.init()
    }

    override func responseData(for request: URLRequestConvertible, completion: @escaping (Result<Data, Error>) -> Void) {
        let (original, report) = RouteReportingRequest.unwrap(request)
        report?.responseTime?.withLock { $0 = receivedAt }
        super.responseData(for: original, completion: completion)
    }

    override func responseDataAndHeaders(for request: URLRequestConvertible,
                                         isolation: isolated (any Actor)?) async throws -> (Data, ResponseHeaders?) {
        let (original, _) = RouteReportingRequest.unwrap(request)
        return try await super.responseDataAndHeaders(for: original, isolation: isolation)
    }
}
