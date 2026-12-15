import Foundation
import Testing
import enum Yosemite.StatsTimeRangeV4
@testable import WooCommerce

@MainActor
struct StoreDashboardDateRangePickerTests {
    private let customStart = Date(timeIntervalSince1970: 1_764_547_200) // Dec 1, 2025 00:00:00 GMT
    private let customEnd = Date(timeIntervalSince1970: 1_765_411_199) // Dec 10, 2025 23:59:59 GMT
    private var customRange: StatsTimeRangeV4 {
        .custom(from: customStart, to: customEnd)
    }

    @Test(arguments: [
        (StatsTimeRangeV4.today, "Today"),
        (.yesterday, "Yesterday"),
        (.lastWeek, "Last Week"),
        (.lastMonth, "Last Month"),
        (.lastQuarter, "Last Quarter"),
        (.lastYear, "Last Year"),
        (.thisWeek, "Week to Date"),
        (.thisMonth, "Month to Date"),
        (.quarterToDate, "Quarter to Date"),
        (.thisYear, "Year to Date"),
        (.custom(from: .now, to: .now), "Custom")
    ])
    func test_title_when_range_selected_then_returns_short_name_without_dates(range: StatsTimeRangeV4, expected: String) {
        // When
        let title = StoreDashboardDateRangePicker.title(for: range)

        // Then
        #expect(title == expected)
    }

    @Test(arguments: [
        (StatsTimeRangeV4.lastMonth, StatsTimeRangeV4.lastMonth, true),
        (.lastMonth, .thisMonth, false),
        (.today, .custom(from: .now, to: .now), false),
        (.custom(from: .now, to: .now), .today, false),
        (.custom(from: .now, to: .now), .custom(from: .distantPast, to: .distantPast), true)
    ])
    func test_rangeMatchesSelection_when_comparing_options_then_ticks_only_the_selected_one(range: StatsTimeRangeV4,
                                                                                          selection: StatsTimeRangeV4,
                                                                                          expected: Bool) {
        // When
        let matches = StoreDashboardDateRangePicker.rangeMatchesSelection(range, selection: selection)

        // Then
        #expect(matches == expected)
    }

    @Test func test_accessibilityValue_when_preset_range_then_reads_only_the_short_name() throws {
        // Given
        let timezone = try #require(TimeZone(identifier: "GMT"))

        // When
        let value = StoreDashboardDateRangePicker.accessibilityValue(for: .lastMonth, siteTimezone: timezone)

        // Then
        #expect(value == "Last Month")
    }

    @Test func test_accessibilityValue_when_custom_range_then_reads_the_dates_in_the_site_time_zone() throws {
        // Given
        let timezone = try #require(TimeZone(identifier: "Asia/Tokyo")) // GMT+9: the range ends on Dec 11 there
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.timeZone = timezone

        // When
        let value = StoreDashboardDateRangePicker.accessibilityValue(for: customRange, siteTimezone: timezone)

        // Then
        #expect(value == "Custom, \(formatter.string(from: customStart)) – \(formatter.string(from: customEnd))")
    }

    @Test func test_customRangePicker_when_custom_range_selected_then_prefills_its_dates_with_the_default_button() {
        // When
        let prefill = StoreDashboardDateRangePicker.customRangePrefill(for: customRange, now: .now)
        let buttonTitle = StoreDashboardDateRangePicker.customApplyButtonTitle(for: customRange)

        // Then
        #expect(prefill.start == customStart)
        #expect(prefill.end == customEnd)
        #expect(buttonTitle == nil)
    }

    @Test func test_customRangePicker_when_preset_range_selected_then_prefills_the_30_days_up_to_now_with_Add() {
        // Given
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // When
        let prefill = StoreDashboardDateRangePicker.customRangePrefill(for: .today, now: now)
        let buttonTitle = StoreDashboardDateRangePicker.customApplyButtonTitle(for: .today)

        // Then
        #expect(prefill.start == now.addingTimeInterval(-30 * 86400))
        #expect(prefill.end == now)
        #expect(buttonTitle == "Add")
    }
}
