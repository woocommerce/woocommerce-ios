import Combine
import Foundation
import UIKit
import Yosemite

/// Decides when to tell the merchant that the selected store can't be reached.
///
/// The store is flagged by the networking layer when it rejects our requests for a reason only the merchant
/// can fix, and unflagged as soon as it answers normally again. On top of that this view model
/// applies two rules: the warning only concerns the store the merchant is currently looking at, and
/// tapping Dismiss silences that store for the rest of the session only, so one that is still unreachable
/// the next time the app comes to the foreground says so again.
///
@MainActor
final class StoreConnectionErrorViewModel: ObservableObject {
    /// The error the warning is currently shown for, or `nil` when it isn't shown.
    ///
    /// Published with its store rather than as a flag so that dismissing can silence exactly what the
    /// merchant was looking at. Asking the monitor at the moment of the tap would sometimes get a
    /// different store, since it can move on before the change this view model is showing is processed.
    ///
    @Published private(set) var presentedError: StoreConnectionError?

    /// The store the merchant dismissed the warning for, if any.
    ///
    /// Keyed by store rather than a plain flag so it silences that store and nothing else: a second store
    /// failing is news the merchant hasn't seen yet, and looking at a healthy store in the meantime does
    /// not use the snooze up.
    ///
    private let snoozedSiteID = CurrentValueSubject<Int64?, Never>(nil)
    private let stores: StoresManager
    private var subscriptions: Set<AnyCancellable> = []

    init(monitor: StoreConnectionErrorMonitoring = StoreConnectionErrorMonitor.shared,
         stores: StoresManager = ServiceLocator.stores,
         notificationCenter: NotificationCenter = .default) {
        self.stores = stores
        monitor.connectionErrorPublisher
            .combineLatest(stores.siteID, snoozedSiteID)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] error, selectedSiteID, snoozedSiteID in
                guard let self else {
                    return
                }
                self.presentedError = error.flatMap { $0.siteID == selectedSiteID && $0.siteID != snoozedSiteID ? $0 : nil }

                // The snooze has done its job once the store it was taken for recovers or the merchant logs
                // out, so drop it and let a fresh failure speak up. Guarded on the current value because
                // this subject feeds the combine above, and re-sending the same value would loop.
                if error == nil || selectedSiteID == nil, self.snoozedSiteID.value != nil {
                    self.snoozedSiteID.send(nil)
                }
            }
            .store(in: &subscriptions)

        notificationCenter.publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, snoozedSiteID.value != nil else {
                    return
                }
                snoozedSiteID.send(nil)
            }
            .store(in: &subscriptions)
    }

    /// Silences the warning for the store it is being shown for, until the app is next brought to the
    /// foreground.
    ///
    func dismissTapped() {
        guard let presentedError else {
            return
        }
        snoozedSiteID.send(presentedError.siteID)
    }

    /// Signs out of a store that refuses the app, so the merchant can sign in again or use another store.
    ///
    func logOutTapped() {
        stores.deauthenticate()
    }
}
