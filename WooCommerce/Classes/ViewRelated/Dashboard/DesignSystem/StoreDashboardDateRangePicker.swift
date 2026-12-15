import StoreDesignSystem
import SwiftUI
import enum Yosemite.StatsTimeRangeV4

/// Date range chip for the redesigned dashboard cards; Custom opens the custom range sheet.
struct StoreDashboardDateRangePicker: View {
    private let options: [StatsTimeRangeV4]
    @Binding private var timeRange: StatsTimeRangeV4
    private let accessibilityPrefix: String
    private let siteTimezone: TimeZone
    @State private var showingCustomRangePicker = false

    init(options: [StatsTimeRangeV4],
         timeRange: Binding<StatsTimeRangeV4>,
         accessibilityPrefix: String,
         siteTimezone: TimeZone = .siteTimezone) {
        self.options = options
        self._timeRange = timeRange
        self.accessibilityPrefix = accessibilityPrefix
        self.siteTimezone = siteTimezone
    }

    var body: some View {
        Menu {
            ForEach(options, id: \.rawValue) { range in
                Button {
                    select(range)
                } label: {
                    HStack {
                        Text(Self.title(for: range))
                        if Self.rangeMatchesSelection(range, selection: timeRange) {
                            StoreIcon.Check.solid.image(size: .small)
                        }
                    }
                }
                .accessibilityIdentifier(range.menuAccessibilityIdentifier)
            }
        } label: {
            StoreFilterChipLabel(Self.title(for: timeRange),
                                 icon: StoreIcon.CalendarDays.regular,
                                 isSelected: false,
                                 trailingIcon: StoreIcon.AngleDown.regular)
                .frame(minWidth: StoreSize.minimumTapTarget, minHeight: StoreSize.minimumTapTarget)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("\(accessibilityPrefix)-time-range-menu")
        .accessibilityLabel(AnalyticsHubTimeRangeSelection.Localization.selectionTitle)
        .accessibilityValue(Self.accessibilityValue(for: timeRange, siteTimezone: siteTimezone))
        .sheet(isPresented: $showingCustomRangePicker) {
            let dates = Self.customRangePrefill(for: timeRange, now: Date())
            RangedDatePicker(startDate: dates.start,
                             endDate: dates.end,
                             customApplyButtonTitle: Self.customApplyButtonTitle(for: timeRange)) { start, end in
                timeRange = .custom(from: start, to: end)
            }
        }
    }

    private func select(_ range: StatsTimeRangeV4) {
        if range.isCustomTimeRange {
            showingCustomRangePicker = true
        } else {
            timeRange = range
        }
    }
}

extension StoreDashboardDateRangePicker {
    static func title(for range: StatsTimeRangeV4) -> String {
        AnalyticsHubTimeRangeSelection.SelectionType(range).description
    }

    static func rangeMatchesSelection(_ range: StatsTimeRangeV4, selection: StatsTimeRangeV4) -> Bool {
        range.isCustomTimeRange && selection.isCustomTimeRange || range == selection
    }

    static func accessibilityValue(for range: StatsTimeRangeV4, siteTimezone: TimeZone) -> String {
        guard case let .custom(start, end) = range else {
            return title(for: range)
        }
        let dates = StatsTimeRangeBarViewModel(startDate: start, endDate: end, timeRange: range, timezone: siteTimezone).timeRangeText
        return [title(for: range), dates].joined(separator: ", ")
    }

    static func customRangePrefill(for range: StatsTimeRangeV4, now: Date) -> (start: Date, end: Date) {
        if case let .custom(start, end) = range {
            return (start, end)
        }
        return (Date(timeInterval: -Constants.thirtyDaysInSeconds, since: now), now)
    }

    static func customApplyButtonTitle(for range: StatsTimeRangeV4) -> String? {
        range.isCustomTimeRange ? nil : StorePerformanceViewModel.Localization.addCustomRange
    }
}

private extension StoreDashboardDateRangePicker {
    enum Constants {
        static let thirtyDaysInSeconds: TimeInterval = 86400*30
    }
}

#Preview("Date range picker") {
    VStack(alignment: .leading, spacing: StoreSpacing.s3) {
        StoreDashboardDateRangePicker(options: [.custom(from: .now, to: .now), .today, .lastMonth],
                                      timeRange: .constant(.lastMonth),
                                      accessibilityPrefix: "preview",
                                      siteTimezone: .current)
        StoreDashboardDateRangePicker(options: [.custom(from: .now, to: .now), .today, .lastMonth],
                                      timeRange: .constant(.custom(from: Date(timeIntervalSinceNow: -86400*9), to: .now)),
                                      accessibilityPrefix: "preview",
                                      siteTimezone: .current)
    }
    .padding(StorePadding.p7)
    .background(Color.storeSurface)
}
