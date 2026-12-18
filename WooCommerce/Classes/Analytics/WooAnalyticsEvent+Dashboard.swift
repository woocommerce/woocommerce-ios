import Foundation
import protocol WooFoundation.WooAnalyticsEventPropertyType
import enum Yosemite.StatsGranularityV4
import enum Yosemite.StatsTimeRangeV4
import enum Yosemite.AnalyticsOrderDateType
import enum Yosemite.DashboardRevenueStatsType
import struct Yosemite.Site

extension WooAnalyticsEvent {
    enum Dashboard {
        /// Common event keys.
        private enum Keys {
            static let range = "range"
            static let localTimezone = "local_timezone"
            static let storeTimezone = "store_timezone"
            static let siteConnectionType = "site_connection_type"
            static let type = "type"
            static let option = "option"
            static let date = "date"
            static let granularity = "granularity"
        }

        /// Shared `type` value for all stats card events. Mirrors the Android
        /// `trackEventForStatsCard` helper so the iOS and Android pipelines emit
        /// the same `type` discriminator for dashboard stats events.
        private static let statsCardType = "dashboard_stats"

        /// Leaves `range` out for ranges that have no agreed value yet.
        private static func rangeProperties(_ timeRange: StatsTimeRangeV4) -> [String: WooAnalyticsEventPropertyType] {
            timeRange.analyticsValue.map { [Keys.range: $0] } ?? [:]
        }

        /// Tracked once per session when the site connection type is identified on the dashboard.
        /// - Parameter siteConnectionType: the type of connection for the site.
        static func siteConnectionTypeIdentified(siteConnectionType: SiteConnectionType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .siteConnectionTypeIdentified, properties: [
                Keys.siteConnectionType: siteConnectionType.analyticsValue
            ])
        }

        /// Tracked when the store stats are loaded with fresh data either via first load, event driven refresh, or manual refresh.
        /// - Parameter timeRange: the range of store stats (e.g. Today, This Week, This Month, This Year).
        static func dashboardMainStatsLoaded(timeRange: StatsTimeRangeV4) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .dashboardMainStatsLoaded, properties: rangeProperties(timeRange))
        }

        /// Tracked when a store returns a stats interval whose date can't be parsed, so it is dropped from the Store Performance chart.
        static func statsUnexpectedDateFormat(timeRange: StatsTimeRangeV4,
                                              granularity: StatsGranularityV4,
                                              dateStrings: [String]) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .dashboardStatsUnexpectedDateFormat,
                              properties: rangeProperties(timeRange).merging([Keys.granularity: granularity.rawValue,
                                                                              Keys.date: dateStrings.joined(separator: ", ")]) { $1 })
        }

        /// Tracked when the date range on the store stats view changes.
        /// - Parameter timeRange: the range of store stats (e.g. Today, This Week, This Month, This Year).
        static func dashboardMainStatsDate(timeRange: StatsTimeRangeV4) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .dashboardMainStatsDate, properties: rangeProperties(timeRange))
        }

        /// Tracked when the top performers are loaded with fresh data either via first load, event driven refresh, or manual refresh.
        /// - Parameter timeRange: the range of store stats (e.g. Today, This Week, This Month, This Year).
        static func dashboardTopPerformersLoaded(timeRange: StatsTimeRangeV4) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .dashboardTopPerformersLoaded, properties: rangeProperties(timeRange))
        }

        /// Tracked when the date range on the top performers view changes.
        /// - Parameter timeRange: the range of store stats (e.g. Today, This Week, This Month, This Year).
        static func dashboardTopPerformersDate(timeRange: StatsTimeRangeV4) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .dashboardTopPerformersDate, properties: rangeProperties(timeRange))
        }

        /// Tracked when the Analytics Hub button in the My store toolbar is tapped.
        /// - Parameter timeRange: the range the hub opens on, picked on the analytics cards.
        static func analyticsHubButtonTapped(timeRange: StatsTimeRangeV4) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .dashboardAnalyticsHubButtonTapped, properties: rangeProperties(timeRange))
        }

        /// Tracked when the dashboard is accessed with a device timezone different from the store timezone.
        /// - Parameter localTimezone: The current timezone offset in hours of the device running the app.
        /// - Parameter storeTimezone: The store timezone offset in hours defined by the API.
        static func dashboardTimezonesDiffers(localTimezone: Double, storeTimezone: Double) -> WooAnalyticsEvent {
            let localTimezoneText = String(format: "%g", localTimezone)
            let storeTimezoneText = String(format: "%g", storeTimezone)
            return WooAnalyticsEvent(statName: .dashboardStoreTimezoneDifferFromDevice,
                                     properties: [Keys.storeTimezone: storeTimezoneText,
                                                  Keys.localTimezone: localTimezoneText])
        }

        // MARK: Order date type bottom sheet

        /// Tracked when the merchant taps the order date type label / selector on the Performance card.
        static func performanceCardOrderDateTypeSelectorTapped() -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .dashboardStatsOrderDateTypeSelectorTapped,
                              properties: [Keys.type: statsCardType])
        }

        /// Tracked when the merchant picks an order date type and the API update succeeds.
        /// Only fire on successful save — Android emits this event on success only.
        /// - Parameter orderType: The newly applied order date type.
        static func performanceCardOrderDateTypeSelected(_ orderType: AnalyticsOrderDateType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .dashboardStatsOrderDateTypeSelected,
                              properties: [Keys.type: statsCardType,
                                           Keys.option: orderType.rawValue])
        }

        /// Tracked when updating the order date type setting fails. iOS-only: not part of the
        /// shared cross-platform plan, kept as a diagnostic counterpart to the success event.
        /// - Parameter error: The error reported by the data layer.
        static func performanceCardOrderDateTypeUpdateFailed(error: Error) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .dashboardStatsOrderDateTypeUpdateFailed,
                              properties: [Keys.type: statsCardType],
                              error: error)
        }

        // MARK: Revenue type segmented control

        /// Tracked when the merchant picks a revenue metric (Gross / Net / Total) on the Performance card.
        /// Mirrors Android's `DASHBOARD_STATS_REVENUE_TYPE_SELECTED` event so cross-platform telemetry
        /// can be aggregated by `option`.
        /// - Parameter revenueType: The newly selected revenue metric.
        static func dashboardStatsRevenueTypeSelected(revenueType: DashboardRevenueStatsType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .dashboardStatsRevenueTypeSelected,
                              properties: [Keys.type: statsCardType,
                                           Keys.option: revenueType.rawValue])
        }
    }
}

private extension StatsTimeRangeV4 {
    var analyticsValue: String? {
        switch self {
        case .today:
            return "days"
        case .thisWeek:
            return "weeks"
        case .thisMonth:
            return "months"
        case .thisYear:
            return "years"
        case .custom:
            return "custom"
        case .yesterday, .lastWeek, .lastMonth, .quarterToDate, .lastQuarter, .lastYear:
            // TODO: Send these ranges once their values are agreed with Android.
            return nil
        }
    }
}

/// The type of connection for a site, for analytics purposes.
enum SiteConnectionType {
    /// Site is not connected to Jetpack
    case nonJetpack
    /// Site is connected via Jetpack Connection Package (not the full plugin)
    case jetpackConnectionPackage
    /// Site has the full Jetpack plugin installed and connected
    case fullJetpack
    /// Unknown connection type
    case unknown

    /// Creates a `SiteConnectionType` from a `Site`.
    init(site: Site?) {
        guard let site else {
            self = .unknown
            return
        }

        if !site.isJetpackConnected {
            self = .nonJetpack
        } else if site.isJetpackCPConnected {
            self = .jetpackConnectionPackage
        } else if site.isJetpackThePluginInstalled {
            self = .fullJetpack
        } else {
            self = .unknown
        }
    }

    var analyticsValue: String {
        switch self {
        case .nonJetpack:
            return "non_jetpack"
        case .jetpackConnectionPackage:
            return "jetpack_connection_package"
        case .fullJetpack:
            return "full_jetpack"
        case .unknown:
            return "unknown"
        }
    }
}
