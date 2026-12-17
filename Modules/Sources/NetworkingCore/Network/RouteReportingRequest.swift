import Alamofire
import Foundation
import os

/// A network that unwraps `RouteReportingRequest` and records the route of each response on it.
///
/// Only a network whose route can change after a request is sent needs this, as `AlamofireNetwork` does
/// when it falls back to the tunnel or swaps its converter. `Remote` sends the wrapper only to networks that
/// adopt it, so every other network keeps receiving the request it was built with.
///
protocol RouteReportingNetwork: Network {}

/// Wraps one call's request so the network can report the route its response actually took.
///
/// A Jetpack request's route can change between sending it and reading its response: a direct request
/// that fails is retried through the tunnel, and the request converter is swapped when the site changes
/// or is marked unsupported for application passwords. Asking the network about the route afterwards
/// answers for the next request rather than this one, so the network records the route on this object
/// as it delivers the response.
///
final class RouteReportingRequest: URLRequestConvertible {
    typealias ResponseTime = OSAllocatedUnfairLock<ContinuousClock.Instant?>

    let original: URLRequestConvertible
    let responseTime: ResponseTime?

    // The network writes before completion; `Remote` may read on a different queue.
    private let route = OSAllocatedUnfairLock<Bool?>(initialState: nil)

    init(_ original: URLRequestConvertible, responseTime: ResponseTime? = nil) {
        self.responseTime = responseTime
        self.original = original
    }

    /// Whether the response came through the Jetpack tunnel, or `nil` when the network did not say.
    ///
    var tunneled: Bool? {
        route.withLock { $0 }
    }

    func recordRoute(tunneled: Bool) {
        route.withLock { $0 = tunneled }
    }

    func asURLRequest() throws -> URLRequest {
        try original.asURLRequest()
    }

    /// Splits `request` into the request to send and the route report attached to it, if any.
    ///
    static func unwrap(_ request: URLRequestConvertible) -> (request: URLRequestConvertible, report: RouteReportingRequest?) {
        guard let report = request as? RouteReportingRequest else {
            return (request, nil)
        }
        return (report.original, report)
    }
}
