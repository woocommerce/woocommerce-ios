import TestKit
import XCTest
@testable import Yosemite

final class StatsTimeRangeTests: XCTestCase {

    func testVisitStatsQuantityOnFebInLeapYear() {
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let date = Date(timeIntervalSince1970: 1580516969)
        let timezone = TimeZone(identifier: "GMT")!
        let quantity = StatsTimeRangeV4.thisMonth.siteVisitStatsQuantity(date: date,
                                                                         siteTimezone: timezone)
        XCTAssertEqual(quantity, 29)
    }

    // MARK: `intervalGranularity` for custom range

    func test_intervalGranularity_for_dates_with_days_difference_greater_than_3_years() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(365*3+1)

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.intervalGranularity, .yearly)
    }

    func test_intervalGranularity_for_dates_with_days_difference_from_91_to_3_years() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 91...365*3))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.intervalGranularity, .monthly)
    }

    func test_intervalGranularity_for_dates_with_days_difference_from_29_to_90() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 29...90))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.intervalGranularity, .weekly)
    }

    func test_intervalGranularity_for_dates_with_days_difference_from_1_to_28() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 1...28))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.intervalGranularity, .daily)
    }

    func test_intervalGranularity_for_a_same_day_range() {
        // Given
        // GMT: March 4 2024 00:00:00
        let startDate = Date(timeIntervalSince1970: 1709510400)
        // GMT: March 4 2024 23:59:59
        let endDate = Date(timeIntervalSince1970: 1709596799)

        // When
        let range: StatsTimeRangeV4 = .custom(from: startDate, to: endDate)

        // Then
        XCTAssertEqual(range.intervalGranularity, .hourly)
    }

    // MARK: `siteVisitStatsGranularity` for custom range

    func test_siteVisitStatsGranularity_for_dates_with_days_difference_greater_than_3_years() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(365*3+1)

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.siteVisitStatsGranularity, .year)
    }

    func test_siteVisitStatsGranularity_for_dates_with_days_difference_from_91_to_3_years() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 91...365*3))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.siteVisitStatsGranularity, .month)
    }

    func test_siteVisitStatsGranularity_for_dates_with_days_difference_from_29_to_90() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 29...90))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.siteVisitStatsGranularity, .week)
    }

    func test_siteVisitStatsGranularity_for_dates_with_days_difference_from_1_to_28() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 1...28))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.siteVisitStatsGranularity, .day)
    }

    func test_siteVisitStatsGranularity_for_a_same_day_range() {
        // Given
        // GMT: March 4 2024 00:00:00
        let startDate = Date(timeIntervalSince1970: 1709510400)
        // GMT: March 4 2024 23:59:59
        let endDate = Date(timeIntervalSince1970: 1709596799)

        // When
        let range: StatsTimeRangeV4 = .custom(from: startDate, to: endDate)

        // Then
        XCTAssertEqual(range.siteVisitStatsGranularity, .day)
    }

    // MARK: `topEarnerStatsGranularity` for custom range

    func test_topEarnerStatsGranularity_for_dates_with_days_difference_greater_than_3_years() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(365*3+1)

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.topEarnerStatsGranularity, .year)
    }

    func test_topEarnerStatsGranularity_for_dates_with_days_difference_from_91_to_3_years() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 91...365*3))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.topEarnerStatsGranularity, .month)
    }

    func test_topEarnerStatsGranularity_for_dates_with_days_difference_from_29_to_90() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 29...90))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.topEarnerStatsGranularity, .week)
    }

    func test_topEarnerStatsGranularity_for_dates_with_days_difference_from_2_to_28() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 2...28))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.topEarnerStatsGranularity, .day)
    }

    func test_topEarnerStatsGranularity_for_dates_with_days_difference_less_than_2() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(1)

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.topEarnerStatsGranularity, .day)
    }

    // MARK: `summaryStatsGranularity` for custom range

    func test_summaryStatsGranularity_for_dates_with_days_difference_greater_than_3_years() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(365*3+1)

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.summaryStatsGranularity, .year)
    }

    func test_summaryStatsGranularity_for_dates_with_days_difference_from_91_to_3_years() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 91...365*3))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.summaryStatsGranularity, .month)
    }

    func test_summaryStatsGranularity_for_dates_with_days_difference_from_29_to_90() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 29...90))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.summaryStatsGranularity, .week)
    }

    func test_summaryStatsGranularity_for_dates_with_days_difference_from_2_to_28() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(Int.random(in: 2...28))

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.summaryStatsGranularity, .day)
    }

    func test_summaryStatsGranularity_for_dates_with_days_difference_less_than_2() {
        // Given
        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let toDate = fromDate.addingDays(1)

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.summaryStatsGranularity, .day)
    }
    // MARK: Custom range

    func test_initializing_custom_range_from_rawValue() {
        // Given

        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let fromDateString = DateFormatter.Defaults.yearMonthDayDateFormatter.string(from: fromDate)

        // GMT: Tuesday, February 13, 2024 2:47:04 AM
        let toDate = Date(timeIntervalSince1970: 1707792424)
        let toDateString = DateFormatter.Defaults.yearMonthDayDateFormatter.string(from: toDate)

        // When
        let range = StatsTimeRangeV4(rawValue: "custom_\(fromDateString)_\(toDateString)")

        // Then
        XCTAssertEqual(range, .custom(from: fromDate, to: toDate))
    }

    func test_getting_rawValue_from_custom_range() {
        // Given

        // GMT: Saturday, February 1, 2020 12:29:29 AM
        let fromDate = Date(timeIntervalSince1970: 1580516969)
        let fromDateString = DateFormatter.Defaults.yearMonthDayDateFormatter.string(from: fromDate)

        // GMT: Tuesday, February 13, 2024 2:47:04 AM
        let toDate = Date(timeIntervalSince1970: 1707792424)
        let toDateString = DateFormatter.Defaults.yearMonthDayDateFormatter.string(from: toDate)

        // When
        let range: StatsTimeRangeV4 = .custom(from: fromDate, to: toDate)

        // Then
        XCTAssertEqual(range.rawValue, "custom_\(fromDateString)_\(toDateString)")
    }

    // MARK: Options shared with the Analytics Hub

    func test_rawValue_when_restored_then_returns_the_same_option_for_every_option() {
        // Given
        let ranges: [StatsTimeRangeV4] = [.today, .yesterday, .thisWeek, .lastWeek, .thisMonth, .lastMonth,
                                          .quarterToDate, .lastQuarter, .thisYear, .lastYear]

        // When
        let restored = ranges.map { StatsTimeRangeV4(rawValue: $0.rawValue) }

        // Then
        XCTAssertEqual(restored, ranges)
        XCTAssertEqual(Set(ranges.map(\.rawValue)).count, ranges.count)
        // Selections saved by earlier versions must still load after the to-date options were relabelled.
        XCTAssertEqual(ranges.prefix(5).map(\.rawValue), ["today", "yesterday", "thisWeek", "lastWeek", "thisMonth"])
        XCTAssertEqual(StatsTimeRangeV4.thisYear.rawValue, "thisYear")
    }

    func test_dates_when_option_is_a_whole_period_then_spans_that_whole_period() throws {
        // Given
        let timezone = try XCTUnwrap(TimeZone(identifier: "GMT"))
        let currentDate = Date(timeIntervalSince1970: 1_771_156_800) // 15 Feb 2026, 12:00 GMT
        let expectedDates: [(range: StatsTimeRangeV4, earliest: String, latest: String)] = [
            (.yesterday, "2026-02-14T00:00:00", "2026-02-14T23:59:59"),
            (.lastMonth, "2026-01-01T00:00:00", "2026-01-31T23:59:59"),
            (.quarterToDate, "2026-01-01T00:00:00", "2026-03-31T23:59:59"),
            (.lastQuarter, "2025-10-01T00:00:00", "2025-12-31T23:59:59"),
            (.lastYear, "2025-01-01T00:00:00", "2025-12-31T23:59:59")
        ]

        for expected in expectedDates {
            // When
            let dates = dates(for: expected.range, currentDate: currentDate, timezone: timezone)

            // Then
            XCTAssertEqual(dates.earliest, DateFormatter.dateFromString(with: expected.earliest), expected.range.rawValue)
            XCTAssertEqual(dates.latest, DateFormatter.dateFromString(with: expected.latest), expected.range.rawValue)
        }
    }

    func test_dates_when_option_is_lastWeek_then_spans_the_week_before_this_week() throws {
        // Given
        let timezone = try XCTUnwrap(TimeZone(identifier: "GMT"))
        let currentDate = Date(timeIntervalSince1970: 1_771_156_800) // 15 Feb 2026, 12:00 GMT
        let thisWeek = dates(for: .thisWeek, currentDate: currentDate, timezone: timezone)

        // When
        let lastWeek = dates(for: .lastWeek, currentDate: currentDate, timezone: timezone)

        // Then
        XCTAssertEqual(lastWeek.earliest, thisWeek.earliest.addingDays(-7))
        XCTAssertEqual(lastWeek.latest, thisWeek.earliest.addingTimeInterval(-1))
    }

    func test_siteVisitStatsQuantity_when_option_is_new_then_covers_every_interval_of_the_period() throws {
        // Given
        let timezone = try XCTUnwrap(TimeZone(identifier: "GMT"))
        let currentDate = Date(timeIntervalSince1970: 1_710_504_000) // 15 Mar 2024, 12:00 GMT, after a leap February
        let expectedQuantities: [(range: StatsTimeRangeV4, quantity: Int)] = [
            (.yesterday, 1), (.lastWeek, 7), (.lastMonth, 29), (.lastYear, 12),
            // A quarter can touch 14 weeks; the card drops a leading extra week when it touches 13.
            (.quarterToDate, 14),
            (.lastQuarter, 14)
        ]

        for expected in expectedQuantities {
            // When
            let latestDate = expected.range.latestDate(currentDate: currentDate, siteTimezone: timezone)
            let quantity = expected.range.siteVisitStatsQuantity(date: latestDate, siteTimezone: timezone)

            // Then
            XCTAssertEqual(quantity, expected.quantity, expected.range.rawValue)
        }
    }

    func test_buildDateString_when_option_is_a_quarter_then_differs_from_the_month_ending_on_the_same_day() {
        // Given
        let endOfQuarter = DateFormatter.dateFromString(with: "2025-12-31T23:59:59")

        // When
        let quarterDates = [StatsTimeRangeV4.quarterToDate, .lastQuarter].map { StatsStoreV4.buildDateString(from: endOfQuarter, timeRange: $0) }
        let monthDates = [StatsTimeRangeV4.thisMonth, .lastMonth].map { StatsStoreV4.buildDateString(from: endOfQuarter, timeRange: $0) }

        // Then
        // Top performers are stored by granularity and date, so a shared key would show a month's products for a quarter.
        XCTAssertEqual(StatsTimeRangeV4.quarterToDate.topEarnerStatsGranularity, StatsTimeRangeV4.thisMonth.topEarnerStatsGranularity)
        XCTAssertTrue(Set(quarterDates).isDisjoint(with: monthDates))
    }
}

private extension StatsTimeRangeTests {
    func dates(for range: StatsTimeRangeV4, currentDate: Date, timezone: TimeZone) -> (earliest: Date, latest: Date) {
        let latest = range.latestDate(currentDate: currentDate, siteTimezone: timezone)
        return (range.earliestDate(latestDate: latest, siteTimezone: timezone), latest)
    }
}
