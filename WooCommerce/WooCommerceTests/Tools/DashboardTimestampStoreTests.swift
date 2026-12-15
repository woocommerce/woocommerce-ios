import XCTest
import enum Yosemite.StatsTimeRangeV4
@testable import WooCommerce

final class DashboardTimestampStoreTests: XCTestCase {

    func test_timestamps_are_stored_correctly() throws {
        // Given
        let store = try XCTUnwrap(UserDefaults(suiteName: "test-store"))

        // When
        for card in DashboardTimestampStore.Card.allCases {
            for range in DashboardTimestampStore.TimeRange.allCases {
                DashboardTimestampStore.saveTimestamp(.now, for: card, at: range, store: store)
            }
        }

        // Then
        for card in DashboardTimestampStore.Card.allCases {
            for range in DashboardTimestampStore.TimeRange.allCases {
                XCTAssertNotNil(DashboardTimestampStore.loadTimestamp(for: card, at: range, store: store))
            }
        }
    }

    func test_timestamps_are_deleted_correctly() throws {
        // Given
        let store = try XCTUnwrap(UserDefaults(suiteName: "test-store"))
        for card in DashboardTimestampStore.Card.allCases {
            for range in DashboardTimestampStore.TimeRange.allCases {
                DashboardTimestampStore.saveTimestamp(.now, for: card, at: range, store: store)
            }
        }

        // When
        DashboardTimestampStore.resetStore(store: store)

        // Then
        for card in DashboardTimestampStore.Card.allCases {
            for range in DashboardTimestampStore.TimeRange.allCases {
                XCTAssertNil(DashboardTimestampStore.loadTimestamp(for: card, at: range, store: store))
            }
        }
    }

    func test_timestampRange_when_options_differ_then_each_has_its_own_last_updated_time() {
        // Given
        let ranges: [StatsTimeRangeV4] = [.today, .yesterday, .thisWeek, .lastWeek, .thisMonth, .lastMonth,
                                          .quarterToDate, .lastQuarter, .thisYear, .lastYear, .custom(from: .now, to: .now)]

        // When
        let timestampRanges = Set(ranges.map(\.timestampRange))

        // Then
        // A shared timestamp would skip loading one option because another was refreshed recently.
        XCTAssertEqual(timestampRanges.count, ranges.count)
    }
}
