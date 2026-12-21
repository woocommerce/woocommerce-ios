import Foundation
import Yosemite

/// Abstracts the code needed to sync the information for the Dashboard performance card.
///
@MainActor
struct PerformanceCardDataSyncUseCase {

    let siteID: Int64
    let siteTimezone: TimeZone
    let timeRange: StatsTimeRangeV4?
    let stores: StoresManager
    let timestampStore: UserDefaults

    /// The provided `timeRange` will be used. If non is provided, the last used one(stored in settings) will be used.
    ///
    init(siteID: Int64,
         siteTimezone: TimeZone,
         timeRange: StatsTimeRangeV4? = nil,
         stores: StoresManager = ServiceLocator.stores,
         timestampStore: UserDefaults = .standard) {
        self.siteID = siteID
        self.siteTimezone = siteTimezone
        self.timeRange = timeRange
        self.stores = stores
        self.timestampStore = timestampStore
    }

    /// Sync all stats needed for the performance card.
    /// Returns the previous period's order stats only when asked; they are not saved to storage.
    ///
    @discardableResult
    func sync(includingPreviousPeriod: Bool = false, currentDate: Date = Date()) async throws -> OrderStatsV4? {
        let timeRange = await {
            guard let initialTimeRange = self.timeRange else {
                return await loadLastTimeRange()
            }
            return initialTimeRange
        }()

        guard includingPreviousPeriod else {
            try await syncAllStats(timeRange: timeRange, currentDate: currentDate)
            return nil
        }
        async let previousPeriodStats = retrievePreviousPeriodStats(timeRange: timeRange, currentDate: currentDate)
        try await syncAllStats(timeRange: timeRange, currentDate: currentDate)
        return await previousPeriodStats
    }

    /// Loads the last selected time range in any. If there isn't any returns the `.today` range.
    ///
    private func loadLastTimeRange() async -> StatsTimeRangeV4 {
        await withCheckedContinuation { continuation in
            let action = AppSettingsAction.loadLastSelectedPerformanceTimeRange(siteID: siteID) { timeRange in
                continuation.resume(returning: timeRange ?? .today)
            }
            stores.dispatch(action)
        }
    }

    /// Orchestrate all networks request needed for the performance card.
    ///
    private func syncAllStats(timeRange: StatsTimeRangeV4, currentDate: Date) async throws {
        let latestDateToInclude = timeRange.latestDate(currentDate: currentDate, siteTimezone: siteTimezone)

        async let siteVisitStats: Void = syncSiteVisitStats(timeRange: timeRange, latestDateToInclude: latestDateToInclude)
        async let siteSummaryStats: Void = syncSiteSummaryStats(timeRange: timeRange, latestDateToInclude: latestDateToInclude)

        // Revenue stats are awaited first so that their failure is the one reported when several requests fail:
        // the card can't show anything without them, while it only hides the visitor values when Jetpack stats fail.
        try await syncStats(timeRange: timeRange, latestDateToInclude: latestDateToInclude)
        do {
            try await siteVisitStats
            try await siteSummaryStats
        } catch {
            // The revenue stats were just replaced, so a timestamp from an earlier sync no longer describes the stored data.
            // Dropping it makes the next reload of this range sync again instead of showing visitor values from before the failure.
            DashboardTimestampStore.removeTimestamp(for: .performance, at: timeRange.timestampRange, store: timestampStore)
            throw error
        }

        DashboardTimestampStore.saveTimestamp(.now, for: .performance, at: timeRange.timestampRange, store: timestampStore)
    }

    /// Syncs store stats for dashboard UI.
    func syncStats(timeRange: StatsTimeRangeV4, latestDateToInclude: Date) async throws {
        let earliestDateToInclude = timeRange.earliestDate(latestDate: latestDateToInclude, siteTimezone: siteTimezone)
        try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(StatsActionV4.retrieveStats(siteID: siteID,
                                                        timeRange: timeRange,
                                                        timeZone: siteTimezone,
                                                        earliestDateToInclude: earliestDateToInclude,
                                                        latestDateToInclude: latestDateToInclude,
                                                        quantity: timeRange.maxNumberOfIntervals,
                                                        forceRefresh: true,
                                                        onCompletion: { result in
                continuation.resume(with: result)
            }))
        }
    }

    /// Uses the Analytics Hub's previous period, e.g. yesterday up to the same time for `.today`.
    /// Returns `nil` on failure so a missing comparison doesn't fail the current stats.
    private func retrievePreviousPeriodStats(timeRange: StatsTimeRangeV4, currentDate: Date) async -> OrderStatsV4? {
        do {
            let selection = AnalyticsHubTimeRangeSelection(selectionType: .init(timeRange), currentDate: currentDate, timezone: siteTimezone)
            let previousPeriod = try selection.unwrapPreviousTimeRange()
            return try await withCheckedThrowingContinuation { continuation in
                stores.dispatch(StatsActionV4.retrieveCustomStats(siteID: siteID,
                                                                  unit: timeRange.intervalGranularity,
                                                                  timeZone: siteTimezone,
                                                                  earliestDateToInclude: previousPeriod.start,
                                                                  latestDateToInclude: previousPeriod.end,
                                                                  quantity: timeRange.maxNumberOfIntervals,
                                                                  forceRefresh: true) { result in
                    continuation.resume(with: result)
                })
            }
        } catch {
            // Cancelled when the sync failed or its caller was cancelled; nobody reads the result then.
            if !Task.isCancelled {
                DDLogError("⛔️ Error synchronizing previous period stats: \(error)")
            }
            return nil
        }
    }

    /// Syncs visitor stats for dashboard UI.
    func syncSiteVisitStats(timeRange: StatsTimeRangeV4, latestDateToInclude: Date) async throws {
        guard stores.isAuthenticatedWithoutWPCom == false else { // Visit stats are only available for stores connected to WPCom
            return
        }

        try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(StatsActionV4.retrieveSiteVisitStats(siteID: siteID,
                                                                 siteTimezone: siteTimezone,
                                                                 timeRange: timeRange,
                                                                 latestDateToInclude: latestDateToInclude,
                                                                 onCompletion: { result in
                if case let .failure(error) = result {
                    DDLogError("⛔️ Error synchronizing visitor stats: \(error)")
                }
                continuation.resume(with: result)
            }))
        }
    }

    /// Syncs summary stats for dashboard UI.
    func syncSiteSummaryStats(timeRange: StatsTimeRangeV4, latestDateToInclude: Date) async throws {
        guard stores.isAuthenticatedWithoutWPCom == false else { // Summary stats are only available for stores connected to WPCom
            return
        }

        try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(StatsActionV4.retrieveSiteSummaryStats(siteID: siteID,
                                                                   siteTimezone: siteTimezone,
                                                                   period: timeRange.summaryStatsGranularity,
                                                                   quantity: timeRange.summaryStatsQuantity,
                                                                   latestDateToInclude: latestDateToInclude,
                                                                   saveInStorage: true) { result in
                if case let .failure(error) = result {
                    DDLogError("⛔️ Error synchronizing summary stats: \(error)")
                }

                let voidResult = result.map { _ in () } // Caller expects no entity in the result.
                continuation.resume(with: voidResult)
            })
        }
    }
}
