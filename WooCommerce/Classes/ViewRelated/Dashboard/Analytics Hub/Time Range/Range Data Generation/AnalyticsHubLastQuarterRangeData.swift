import Foundation

/// Responsible for defining two ranges of data, one starting from the first day of the last quarter
/// until the final day of that same quarter, and the previous one as two quarters ago, also starting
/// from the first day until the final day of that quarter. E. g.
///
/// Today: 29 Jul 2022
/// Current range: Apr 1 until Jun 30, 2022
/// Previous range: Jan 1 until Mar 31, 2022
///
struct AnalyticsHubLastQuarterRangeData: AnalyticsHubTimeRangeData {
    let currentDateStart: Date?
    let currentDateEnd: Date?
    let formattedCurrentRange: String?

    let previousDateStart: Date?
    let previousDateEnd: Date?
    let formattedPreviousRange: String?

    init(referenceDate: Date, timezone: TimeZone, calendar: Calendar) {
        let oneQuarterAgo = referenceDate.startOfQuarter(timezone: timezone)?.addingTimeInterval(-1)
        self.currentDateEnd = oneQuarterAgo?.endOfQuarter(timezone: timezone)
        self.currentDateStart = oneQuarterAgo?.startOfQuarter(timezone: timezone)
        self.formattedCurrentRange = currentDateStart?.formatAsRange(with: currentDateEnd, timezone: timezone, calendar: calendar)

        let twoQuartersAgo = oneQuarterAgo?.startOfQuarter(timezone: timezone)?.addingTimeInterval(-1)
        self.previousDateEnd = twoQuartersAgo?.endOfQuarter(timezone: timezone)
        self.previousDateStart = twoQuartersAgo?.startOfQuarter(timezone: timezone)
        self.formattedPreviousRange = previousDateStart?.formatAsRange(with: previousDateEnd, timezone: timezone, calendar: calendar)
    }
}
