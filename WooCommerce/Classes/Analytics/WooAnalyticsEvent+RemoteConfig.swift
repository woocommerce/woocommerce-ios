import Foundation
import Yosemite
import protocol WooFoundation.WooAnalyticsEventPropertyType

extension WooAnalyticsEvent {
    enum RemoteConfig {
        private enum Keys {
            static let reason = "reason"
            static let statusCode = "status_code"
            static let code = "code"
        }

        /// Returns `nil` for `.other`: connectivity failures are not worth tracking.
        static func fetchFailed(_ failure: RemoteConfigFetchFailure,
                                statName: WooAnalyticsStat = .remoteConfigFetchFailed) -> WooAnalyticsEvent? {
            let properties: [String: WooAnalyticsEventPropertyType]
            switch failure {
            case .httpStatus(let statusCode):
                properties = [Keys.reason: "http_status", Keys.statusCode: statusCode]
            case .unknownIdentifier:
                properties = [Keys.reason: "unknown_identifier"]
            case .apiError(let code):
                properties = [Keys.reason: "api_error", Keys.code: code]
            case .decoding:
                properties = [Keys.reason: "decoding"]
            case .other:
                return nil
            }
            return WooAnalyticsEvent(statName: statName, properties: properties)
        }
    }
}
