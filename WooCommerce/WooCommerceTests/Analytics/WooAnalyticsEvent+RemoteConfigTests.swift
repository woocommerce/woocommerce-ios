import Foundation
import Testing
import WooFoundationCore
import Yosemite
@testable import WooCommerce

struct WooAnalyticsEvent_RemoteConfigTests {
    @Test func test_fetchFailed_when_http_status_then_tracks_reason_and_status_code_only() throws {
        // When
        let event = try #require(WooAnalyticsEvent.RemoteConfig.fetchFailed(.httpStatus(503)))

        // Then
        #expect(event.statName == .remoteConfigFetchFailed)
        #expect(event.properties.keys.sorted() == ["reason", "status_code"])
        #expect(event.properties["reason"] as? String == "http_status")
        #expect(event.properties["status_code"] as? Int == 503)
    }

    @Test func test_fetchFailed_when_unknown_identifier_then_tracks_reason_only() throws {
        // When
        let event = try #require(WooAnalyticsEvent.RemoteConfig.fetchFailed(.unknownIdentifier))

        // Then
        #expect(event.statName == .remoteConfigFetchFailed)
        #expect(event.properties.keys.sorted() == ["reason"])
        #expect(event.properties["reason"] as? String == "unknown_identifier")
    }

    @Test func test_fetchFailed_when_api_error_then_tracks_reason_and_code_only() throws {
        // When
        let event = try #require(WooAnalyticsEvent.RemoteConfig.fetchFailed(.apiError(code: "rest_invalid_param")))

        // Then
        #expect(event.statName == .remoteConfigFetchFailed)
        #expect(event.properties.keys.sorted() == ["code", "reason"])
        #expect(event.properties["reason"] as? String == "api_error")
        #expect(event.properties["code"] as? String == "rest_invalid_param")
    }

    @Test func test_fetchFailed_when_decoding_then_tracks_reason_only() throws {
        // When
        let event = try #require(WooAnalyticsEvent.RemoteConfig.fetchFailed(.decoding))

        // Then
        #expect(event.statName == .remoteConfigFetchFailed)
        #expect(event.properties.keys.sorted() == ["reason"])
        #expect(event.properties["reason"] as? String == "decoding")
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
    }
}
