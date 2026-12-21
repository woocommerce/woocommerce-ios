import Foundation
import Yosemite
import protocol Experiments.FeatureFlagService

/// Task to sync dashboard card data in the background.
///
struct DashboardSyncBackgroundTask {

    let siteID: Int64

    let siteTimezone: TimeZone

    let stores: StoresManager

    private let timestampStore: UserDefaults
    private let featureFlagService: FeatureFlagService
    private let remoteConfig: RemoteConfigProviding

    init(siteID: Int64,
         siteTimezone: TimeZone = .siteTimezone,
         stores: StoresManager = ServiceLocator.stores,
         timestampStore: UserDefaults = .standard,
         featureFlagService: FeatureFlagService = ServiceLocator.featureFlagService,
         remoteConfig: RemoteConfigProviding = ServiceLocator.remoteConfig) {
        self.siteID = siteID
        self.siteTimezone = siteTimezone
        self.stores = stores
        self.timestampStore = timestampStore
        self.featureFlagService = featureFlagService
        self.remoteConfig = remoteConfig
    }

    /// Runs the sync task.
    ///
    @MainActor
    func dispatch() async throws {
        DDLogInfo("📱 Synchronizing dashboard cards in the background...")
        let dashboardCards = await loadDashboardCardsFromStorage()
        let usesRedesignedAnalyticsCards = featureFlagService.usesRedesignedAnalyticsCards
        // `nil` lets each card use its own last range.
        let sharedTimeRange = usesRedesignedAnalyticsCards
            ? DashboardAnalyticsSettingsUseCase(siteID: siteID, stores: stores).loadAnalyticsTimeRange()
            : nil
        let topPerformersQuantity = TopPerformersCardDataSyncUseCase.itemLimit(
            isAnalyticsRedesignEnabled: usesRedesignedAnalyticsCards,
            remoteConfig: remoteConfig
        )

        try await withThrowingTaskGroup(of: Void.self) { group in

            for card in dashboardCards {

                switch card.type {
                case .performance:
                    group.addTask { try await performanceTask(timeRange: sharedTimeRange) }
                case .topPerformers:
                    group.addTask { try await topPerformersTask(timeRange: sharedTimeRange, quantity: topPerformersQuantity) }
                case .blaze, .coupons, .googleAds, .inbox, .lastOrders, .onboarding, .reviews, .stock:
                    DDLogInfo("⚠️ Synchronizing \(card.type.name) card in the background is not yet supported...")
                    continue
                case .inAppFeedback, .shareStore, .newCardsNotice, .connectWPCom, .aiAssistant:
                    // no syncing needed
                    continue
                }
            }

            // Rethrows any failure.
            for try await _ in group {
                // No-op
            }
        }

        DDLogInfo("📱 Finished synchronizing dashboard cards in the background...")
    }

    /// Run the performance card update task.
    ///
    @MainActor
    private func performanceTask(timeRange: StatsTimeRangeV4?) async throws {
        do {
            DDLogInfo("📱 Synchronizing Performance card in the background...")
            let useCase = PerformanceCardDataSyncUseCase(siteID: siteID,
                                                         siteTimezone: siteTimezone,
                                                         timeRange: timeRange,
                                                         stores: stores,
                                                         timestampStore: timestampStore)
            try await useCase.sync()
            DDLogInfo("📱 Successfully synchronized Performance card in the background")
        } catch {
            DDLogError("⛔️ Error synchronizing Performance card in the background: \(error)")
            throw error
        }
    }

    /// Run the top performers card update task.
    ///
    @MainActor
    private func topPerformersTask(timeRange: StatsTimeRangeV4?, quantity: Int) async throws {
        do {
            DDLogInfo("📱 Synchronizing Top Performers card in the background...")
            let useCase = TopPerformersCardDataSyncUseCase(siteID: siteID,
                                                           siteTimezone: siteTimezone,
                                                           timeRange: timeRange,
                                                           quantity: quantity,
                                                           stores: stores,
                                                           timestampStore: timestampStore)
            try await useCase.sync()
            DDLogInfo("📱 Successfully synchronized Top Performers card in the background")
        } catch {
            DDLogError("⛔️ Error synchronizing Top Performers card in the background: \(error)")
            throw error
        }
    }

    /// Load the supposed visible cards from storage.
    ///
    @MainActor
    private func loadDashboardCardsFromStorage() async -> [DashboardCard] {
        await withCheckedContinuation { continuation in
            stores.dispatch(AppSettingsAction.loadDashboardCards(siteID: siteID, onCompletion: { cards in
                let visibleCards = cards?.filter { $0.enabled && $0.availability == .show }
                continuation.resume(returning: visibleCards ?? [])
            }))
        }
    }
}
