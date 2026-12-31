import Alamofire
import Foundation
@testable import Networking

/// Answers on a later main-queue turn, as a real network does, rather than before `responseData` returns.
/// Catches callers that let their remote be freed while a request is in flight.
///
final class MockAsynchronousNetwork: MockNetwork, @unchecked Sendable {
    override func responseData(for request: URLRequestConvertible, completion: @escaping (Swift.Result<Data, Error>) -> Void) {
        nonisolated(unsafe) let completion = completion
        DispatchQueue.main.async {
            super.responseData(for: request, completion: completion)
        }
    }
}
