import SwiftUI
import enum Yosemite.StatsTimeRangeV4

/// View for picking a time range for store stats.
///
struct StatsTimeRangePicker: View {
    let timeRanges: [StatsTimeRangeV4] = [.custom(from: Date(), to: Date().addingTimeInterval(1)), .thisYear, .thisMonth, .thisWeek, .today]
    let currentTimeRange: StatsTimeRangeV4
    let onSelect: (StatsTimeRangeV4) -> Void

    var body: some View {
        Menu {
            ForEach(timeRanges.reversed(), id: \.rawValue) { range in
                Button {
                    onSelect(range)
                } label: {
                    SelectableItemRow(title: range.tabTitle, selected: isTimeRangeSelected(range))
                }
                .accessibilityIdentifier(range.menuAccessibilityIdentifier)
            }
        } label: {
            Image(systemName: "calendar")
                .foregroundStyle(Color.secondary)
        }
    }

    private func isTimeRangeSelected(_ range: StatsTimeRangeV4) -> Bool {
        if range.isCustomTimeRange && currentTimeRange.isCustomTimeRange {
            return true
        }
        return range == currentTimeRange
    }
}

#Preview {
    StatsTimeRangePicker(currentTimeRange: .today, onSelect: { _ in })
}

extension StatsTimeRangeV4 {
    var menuAccessibilityIdentifier: String {
        switch self {
        case .today:
            "time-range-today"
        case .thisWeek:
            "time-range-this-week"
        case .thisMonth:
            "time-range-this-month"
        case .thisYear:
            "time-range-this-year"
        case .custom:
            "time-range-custom"
        case .yesterday:
            "time-range-yesterday"
        case .lastWeek:
            "time-range-last-week"
        case .lastMonth:
            "time-range-last-month"
        case .quarterToDate:
            "time-range-quarter-to-date"
        case .lastQuarter:
            "time-range-last-quarter"
        case .lastYear:
            "time-range-last-year"
        }
    }
}
