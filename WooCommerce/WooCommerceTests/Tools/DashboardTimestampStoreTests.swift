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

    func test_timeRangeSelected_when_custom_range_then_clears_every_cards_custom_timestamp() throws {
        // Given
        let store = try XCTUnwrap(UserDefaults(suiteName: #function))
        defer { store.removePersistentDomain(forName: #function) }
        for card in DashboardTimestampStore.Card.allCases {
            DashboardTimestampStore.saveTimestamp(.now, for: card, at: .custom, store: store)
        }

        // When
        DashboardTimestampStore.timeRangeSelected(.custom(from: .distantPast, to: .now), store: store)

        // Then
        // Custom ranges share one timestamp, so a fresh one from another range would skip this range's fetch.
        for card in DashboardTimestampStore.Card.allCases {
            XCTAssertNil(DashboardTimestampStore.loadTimestamp(for: card, at: .custom, store: store))
        }
    }

    func test_timeRangeSelected_when_preset_range_then_keeps_timestamps() throws {
        // Given
        let store = try XCTUnwrap(UserDefaults(suiteName: #function))
        defer { store.removePersistentDomain(forName: #function) }
        for card in DashboardTimestampStore.Card.allCases {
            DashboardTimestampStore.saveTimestamp(.now, for: card, at: .today, store: store)
            DashboardTimestampStore.saveTimestamp(.now, for: card, at: .custom, store: store)
        }

        // When
        DashboardTimestampStore.timeRangeSelected(.today, store: store)

        // Then
        // Each preset owns its timestamp, so its cached data stays fresh.
        for card in DashboardTimestampStore.Card.allCases {
            XCTAssertNotNil(DashboardTimestampStore.loadTimestamp(for: card, at: .today, store: store))
            XCTAssertNotNil(DashboardTimestampStore.loadTimestamp(for: card, at: .custom, store: store))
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
