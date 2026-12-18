import Foundation
import Yosemite

/// Loads and saves the store's analytics settings used by the dashboard stats cards.
///
@MainActor
struct DashboardAnalyticsSettingsUseCase {
    let siteID: Int64
    let stores: StoresManager
    var timestampStore: UserDefaults = .standard

    func loadOrderDateType() async throws -> AnalyticsOrderDateType {
        try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(SettingAction.retrieveAnalyticsOrderDateType(siteID: siteID) { result in
                continuation.resume(with: result)
            })
        }
    }

    func updateOrderDateType(_ orderDateType: AnalyticsOrderDateType) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            stores.dispatch(SettingAction.updateAnalyticsOrderDateType(siteID: siteID, value: orderDateType) { result in
                continuation.resume(with: result)
            })
        }
        Self.removePerformanceTimestamps(store: timestampStore)
    }

    /// The server counts stats by order date type, so a type change makes every range's cache stale.
    static func removePerformanceTimestamps(store: UserDefaults = .standard) {
        for range in DashboardTimestampStore.TimeRange.allCases {
            DashboardTimestampStore.removeTimestamp(for: .performance, at: range, store: store)
        }
    }

    func loadAnalyticsTimeRange() -> StatsTimeRangeV4 {
        var timeRange: StatsTimeRangeV4 = .today
        // The store answers synchronously; `.today` stays only if nothing answered.
        stores.dispatch(AppSettingsAction.loadLastSelectedAnalyticsTimeRange(siteID: siteID) { timeRange = $0 })
        return timeRange
    }

    func saveAnalyticsTimeRange(_ timeRange: StatsTimeRangeV4) {
        stores.dispatch(AppSettingsAction.setLastSelectedAnalyticsTimeRange(siteID: siteID, timeRange: timeRange))
        DashboardTimestampStore.timeRangeSelected(timeRange)
    }

    func loadUpdateMode() async throws -> AnalyticsImportUpdateMode {
        try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(SettingAction.retrieveAnalyticsImportUpdateMode(siteID: siteID) { result in
                continuation.resume(with: result)
            })
        }
    }

    func updateUpdateMode(_ mode: AnalyticsImportUpdateMode) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            stores.dispatch(SettingAction.updateAnalyticsImportUpdateMode(siteID: siteID, value: mode) { result in
                continuation.resume(with: result)
            })
        }
    }
}
