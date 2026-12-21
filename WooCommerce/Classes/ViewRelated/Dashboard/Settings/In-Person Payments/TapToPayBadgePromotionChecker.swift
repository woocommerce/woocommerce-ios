import Foundation
import Yosemite
import Experiments
import Combine

@MainActor
final class TapToPayBadgePromotionChecker {
    private let stores: StoresManager
    private let supportDeterminerFactory: @MainActor (Int64) -> CardReaderSupportDetermining

    @Published private(set) var shouldShowTapToPayBadges: Bool = false

    private var cancellables: Set<AnyCancellable> = []
    private var visibilityCheck: Task<Void, Never>?

    init(stores: StoresManager = ServiceLocator.stores,
         supportDeterminerFactory: @escaping @MainActor (Int64) -> CardReaderSupportDetermining = { CardReaderSupportDeterminer(siteID: $0) }) {
        self.stores = stores
        self.supportDeterminerFactory = supportDeterminerFactory

        listenToTapToPayBadgeReloadRequired()
        listenToStoreChange()
        refreshBadgeVisibility()
    }

    func hideTapToPayBadge() {
        guard shouldShowTapToPayBadges else {
            return
        }
        let action = AppSettingsAction.setFeatureAnnouncementDismissed(campaign: .tapToPayHubMenuBadge, remindAfterDays: nil, onCompletion: nil)
        stores.dispatch(action)
        shouldShowTapToPayBadges = false
    }

    private func checkTapToPayBadgeVisibility() async {
        guard let siteID = stores.sessionManager.defaultStoreID else {
            return updateBadgeVisibility(false)
        }

        let supportDeterminer = supportDeterminerFactory(siteID)
        guard await !isSetupNoticeDismissed(siteID: siteID),
              supportDeterminer.siteSupportsTapToPayReader(),
              await supportDeterminer.deviceSupportsTapToPayReader(),
              await !supportDeterminer.hasPreviousTapToPayUsage() else {
            return updateBadgeVisibility(false)
        }

        do {
            let visible = try await withCheckedThrowingContinuation({ [weak self] continuation in
                let action = AppSettingsAction.getFeatureAnnouncementVisibility(campaign: .tapToPayHubMenuBadge) { result in
                    continuation.resume(with: result)
                }
                self?.stores.dispatch(action)
            })
            updateBadgeVisibility(visible)
        } catch {
            DDLogError("Could not fetch feature announcement visibility \(error)")
        }
    }

    private func updateBadgeVisibility(_ isVisible: Bool) {
        guard !Task.isCancelled else {
            return
        }
        shouldShowTapToPayBadges = isVisible
    }

    private func listenToStoreChange() {
        stores.siteID
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                self?.shouldShowTapToPayBadges = false
                self?.refreshBadgeVisibility()
            }
            .store(in: &cancellables)
    }

    private func isSetupNoticeDismissed(siteID: Int64) async -> Bool {
        await withCheckedContinuation { continuation in
            let action = AppSettingsAction.getInPersonPaymentsSetupNoticeDismissed(siteID: siteID) { isDismissed in
                continuation.resume(returning: isDismissed)
            }
            stores.dispatch(action)
        }
    }

    private func listenToTapToPayBadgeReloadRequired() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(setUpTapToPayViewDidAppear),
                                               name: .setUpTapToPayViewDidAppear,
                                               object: nil)
        // It's not ideal that we need this, and the notification should be removed when we remove this badge.
        // Changing the store recreates this class, so we check for support again... however, the store country is
        // fetched by the CardPresentPaymentsConfigurationLoader, from the `ServiceLocator.selectedSiteSettings`.
        // The site settings are not updated until slightly later, so we need to refresh the badge logic when they are.
        // Ideally, we would improve the CardPresentConfigurationLoader to accurately get the current country.
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(refreshBadgeVisibility),
                                               name: .selectedSiteSettingsRefreshed,
                                               object: nil)
    }

    @objc private func setUpTapToPayViewDidAppear() {
        hideTapToPayBadge()
    }

    @objc func refreshBadgeVisibility() {
        visibilityCheck?.cancel()
        visibilityCheck = Task {
            await checkTapToPayBadgeVisibility()
        }
    }
}
