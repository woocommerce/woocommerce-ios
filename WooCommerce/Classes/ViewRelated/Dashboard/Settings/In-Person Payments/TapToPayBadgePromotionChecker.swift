import Combine
import Foundation
import Yosemite

@MainActor
final class TapToPayBadgePromotionChecker {
    private let stores: StoresManager
    private let supportDeterminerFactory: @MainActor (Int64) -> CardReaderSupportDetermining
    private let plugins: ResultsController<StorageSystemPlugin>

    @Published private(set) var shouldShowTapToPayBadges = false
    @Published private(set) var paymentPlugins: PaymentPlugins?

    enum PaymentPlugins: Equatable {
        case installed(Int64)
        case absent(Int64)
    }

    private var cancellables: Set<AnyCancellable> = []
    private var visibilityCheck: Task<Void, Never>?
    private var isCampaignEligible = false
    private var isSetupNoticeDismissed = false

    init(stores: StoresManager = ServiceLocator.stores,
         plugins: ResultsController<StorageSystemPlugin> = .init(storageManager: ServiceLocator.storageManager, sortedBy: []),
         siteSettings: SelectedSiteSettingsProtocol = ServiceLocator.selectedSiteSettings,
         notificationCenter: NotificationCenter = .default,
         supportDeterminerFactory: (@MainActor (Int64) -> CardReaderSupportDetermining)? = nil) {
        self.stores = stores
        self.plugins = plugins
        self.supportDeterminerFactory = supportDeterminerFactory ?? { siteID in
            let country = SiteAddress(siteSettings: siteSettings.siteSettings.filter { $0.siteID == siteID }).countryCode
            return CardReaderSupportDeterminer(siteID: siteID, configuration: .init(country: country), stores: stores)
        }

        notificationCenter.addObserver(self, selector: #selector(hideTapToPayBadge), name: .setUpTapToPayViewDidAppear, object: nil)
        notificationCenter.publisher(for: .firstInPersonPaymentsTransactionsWereUpdated)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshBadgeVisibility() }
            .store(in: &cancellables)
        plugins.onDidChangeContent = { [weak self] in self?.updatePaymentPlugins() }
        plugins.onDidResetContent = plugins.onDidChangeContent
        stores.siteID.removeDuplicates().sink { [weak self] siteID in
            guard let self else { return }
            resetEligibility()
            plugins.predicate = siteID.map { NSPredicate(format: "siteID == %lld", $0) } ?? NSPredicate(value: false)
            updatePaymentPlugins()
            refreshBadgeVisibility()
        }.store(in: &cancellables)

        // The new site's country can arrive after the site switch, or change during a settings sync.
        stores.siteID.removeDuplicates()
            .map { siteID in
                siteSettings.settingsStream
                    .filter { $0.siteID == siteID }
                    .map { SiteAddress(siteSettings: $0.settings.filter { $0.siteID == siteID }).countryCode }
                    .removeDuplicates()
            }
            .switchToLatest()
            .sink { [weak self] _ in
                self?.resetEligibility()
                self?.refreshBadgeVisibility()
            }.store(in: &cancellables)
    }

    @objc func hideTapToPayBadge() {
        guard isCampaignEligible else { return }
        visibilityCheck?.cancel()
        let action = AppSettingsAction.setFeatureAnnouncementDismissed(campaign: .tapToPayHubMenuBadge, remindAfterDays: nil, onCompletion: nil)
        stores.dispatch(action)
        resetEligibility()
    }

    private func resetEligibility() {
        isCampaignEligible = false
        shouldShowTapToPayBadges = false
    }

    private func updatePaymentPlugins() {
        let siteID = stores.sessionManager.defaultStoreID
        let installed = plugins.fetchedObjects.filter { $0.siteID == siteID }
        // An empty cache does not confirm absence. A synced list includes WooCommerce itself.
        let hasPaymentPlugin = installed.contains { plugin in
            let type = Plugin(systemPlugin: plugin)
            return type == .wooPayments || type == .stripe
        }
        let status = installed.first.map { hasPaymentPlugin ? PaymentPlugins.installed($0.siteID) : .absent($0.siteID) }
        guard paymentPlugins != status else { return }
        paymentPlugins = status
        updateBadgeVisibility()
    }

    private func updateBadgeVisibility() {
        if case .absent = paymentPlugins, isSetupNoticeDismissed {
            shouldShowTapToPayBadges = false
        } else {
            shouldShowTapToPayBadges = isCampaignEligible
        }
    }

    func refreshBadgeVisibility() {
        visibilityCheck?.cancel()
        visibilityCheck = Task {
            guard let siteID = stores.sessionManager.defaultStoreID, !Task.isCancelled else { return }
            let supportDeterminer = supportDeterminerFactory(siteID)
            let dismissed = await setupNoticeDismissed(siteID: siteID)
            let eligible = await campaignEligible(supportDeterminer)
            guard !Task.isCancelled, siteID == stores.sessionManager.defaultStoreID else { return }
            isSetupNoticeDismissed = dismissed
            isCampaignEligible = eligible
            updateBadgeVisibility()
        }
    }

    private func campaignEligible(_ supportDeterminer: CardReaderSupportDetermining) async -> Bool {
        guard !Task.isCancelled,
              supportDeterminer.siteSupportsTapToPayReader(),
              await supportDeterminer.deviceSupportsTapToPayReader(),
              await !supportDeterminer.hasPreviousTapToPayUsage() else {
            return false
        }

        do {
            return try await withCheckedThrowingContinuation { continuation in
                let action = AppSettingsAction.getFeatureAnnouncementVisibility(campaign: .tapToPayHubMenuBadge) { result in
                    continuation.resume(with: result)
                }
                stores.dispatch(action)
            }
        } catch {
            DDLogError("Could not fetch feature announcement visibility \(error)")
            return false
        }
    }

    private func setupNoticeDismissed(siteID: Int64) async -> Bool {
        await withCheckedContinuation { continuation in
            let action = AppSettingsAction.getInPersonPaymentsSetupNoticeDismissed(siteID: siteID) { isDismissed in
                continuation.resume(returning: isDismissed)
            }
            stores.dispatch(action)
        }
    }
}
