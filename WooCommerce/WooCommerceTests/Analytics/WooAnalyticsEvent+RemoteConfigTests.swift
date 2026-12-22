import Foundation
import Testing
import WooFoundationCore
import Yosemite
@testable import WooCommerce

struct WooAnalyticsEvent_RemoteConfigTests {
    @Test(arguments: [
        (.httpStatus(503), ["reason": "http_status", "status_code": 503]),
        (.unknownIdentifier, ["reason": "unknown_identifier"]),
        (.apiError(code: "rest_invalid_param"), ["reason": "api_error", "code": "rest_invalid_param"]),
        (.decoding, ["reason": "decoding"])
    ] as [(RemoteConfigFetchFailure, [String: any Sendable])])
    func test_fetchFailed_when_failure_is_tracked_then_sends_its_reason_and_only_its_own_details(
        failure: RemoteConfigFetchFailure,
        expectedProperties: [String: any Sendable]
    ) throws {
        // When
        let event = try #require(WooAnalyticsEvent.RemoteConfig.fetchFailed(failure))

        // Then
        #expect(event.statName == .remoteConfigFetchFailed)
        #expect(event.properties as NSDictionary == expectedProperties as NSDictionary)
    }

    @Test func test_fetchFailed_when_given_the_feature_flags_stat_then_sends_it_with_the_same_reason() throws {
        // When
        let event = try #require(WooAnalyticsEvent.RemoteConfig.fetchFailed(.httpStatus(500), statName: .featureFlagsFetchFailed))

        // Then
        #expect(event.statName == .featureFlagsFetchFailed)
        #expect(event.properties as NSDictionary == ["reason": "http_status", "status_code": 500] as NSDictionary)
    }

    @Test func test_fetchFailed_when_other_then_not_tracked() {
        // When
        let event = WooAnalyticsEvent.RemoteConfig.fetchFailed(.other)

        // Then
        #expect(event == nil)
    }

    @Test func test_remoteConfigFetchFailed_when_tracked_then_uses_agreed_event_name() {
        // Then
        #expect(WooAnalyticsStat.remoteConfigFetchFailed.rawValue == "remote_config_fetch_failed")
        #expect(WooAnalyticsStat.featureFlagsFetchFailed.rawValue == "feature_flags_fetch_failed")
    }
}
