import Combine
import Yosemite
import protocol Storage.StorageManagerType
import class AutomatticTracks.CrashLogging
import UIKit
import Experiments

enum CouponListState: Equatable {
    case initialized // ViewModel ready to receive actions
    case loading // View should show ghost cells
    case empty // View should display the empty state
    case emptySearchResults(query: String) // View should display the empty state for a search without matches
    case searchFailed // View should display the error state for a failed search
    case couponsDisabled // View should display the error state
    case coupons // View should display the contents of `couponViewModels`
    case refreshing // View should display the refresh control
    case loadingNextPage // View should display a bottom loading indicator and contents of `couponViewModels`

    var shouldShowTopBanner: Bool {
        switch self {
        case .initialized, .loading, .empty, .emptySearchResults, .searchFailed, .couponsDisabled:
            return false
        case .coupons, .refreshing, .loadingNextPage:
            return true
        }
    }
}

@MainActor
final class CouponListViewModel {

    typealias CellViewModel = CouponCellViewModel

    /// Active state
    ///
    @Published private(set) var state: CouponListState = .initialized

    /// couponViewModels: ViewModels for the cells representing Coupons
    ///
    @Published private(set) var couponViewModels: [CellViewModel] = []

    /// coupons: the Coupons behind `couponViewModels`, at the same indexes
    ///
    private var coupons: [Coupon] = []

    /// siteID: siteID of the currently active site, used for fetching and storing coupons
    ///
    private let siteID: Int64

    /// resultsController: provides the unfiltered coupons from storage
    ///
    private let resultsController: ResultsController<StorageCoupon>

    /// syncingCoordinator: Keeps tracks of which pages have been refreshed, and
    /// encapsulates the "What should we sync now" logic.
    ///
    private let syncingCoordinator: SyncingCoordinatorProtocol

    /// storesManager: provides the store for handling actions
    ///
    private let storesManager: StoresManager

    /// storageManager: provides the storage for the results controller to fetch from
    ///
    private let storageManager: StorageManagerType

    /// Delay between the last keystroke and the search request
    ///
    private let searchDebounceNanoseconds: UInt64

    private let noticeSubject = PassthroughSubject<Notice, Never>()

    /// Trimmed search keyword. Empty when browsing the unfiltered list.
    ///
    private var activeSearchQuery = ""

    /// In-memory results of the active search, kept out of storage.
    ///
    private var searchResults: [Coupon] = []
    private var searchPage = SyncingCoordinator.Defaults.pageFirstIndex
    private var searchHasMorePages = false

    /// The debounced, fresh, or next-page search in flight. Nil when idle.
    ///
    private var searchTask: Task<Void, Never>?

    /// Notices to show to the user, such as failed fetches or searches.
    ///
    var notice: AnyPublisher<Notice, Never> {
        noticeSubject.eraseToAnyPublisher()
    }

    // MARK: - Initialization and setup
    //
    init(siteID: Int64,
         syncingCoordinator: SyncingCoordinatorProtocol? = nil,
         storesManager: StoresManager = ServiceLocator.stores,
         storageManager: StorageManagerType = ServiceLocator.storageManager,
         featureFlags: FeatureFlagService = ServiceLocator.featureFlagService,
         searchDebounceNanoseconds: UInt64 = 500_000_000) {
        self.siteID = siteID
        self.syncingCoordinator = syncingCoordinator ?? SyncingCoordinator()
        self.storesManager = storesManager
        self.storageManager = storageManager
        self.searchDebounceNanoseconds = searchDebounceNanoseconds
        self.resultsController = Self.createResultsController(siteID: siteID,
                                                              storageManager: storageManager)

        configureSyncingCoordinator()
        configureResultsController()
    }

    func buildCouponViewModels() {
        applyCoupons(resultsController.fetchedObjects)
    }

    // MARK: - ViewController actions
    //
    /// The ViewController calls `viewDidLoad` to notify the view model it's ready to receive results
    ///
    func viewDidLoad() {
        syncingCoordinator.synchronizeFirstPage(reason: nil, onCompletion: nil)
    }

    /// The ViewController may use this method to retrieve a coupon for navigation purposes
    ///
    func coupon(at indexPath: IndexPath) -> Coupon? {
        coupons.indices.contains(indexPath.row) ? coupons[indexPath.row] : nil
    }

    /// Triggers a refresh of the active search, or of the unfiltered list when no search is active
    ///
    func refreshCoupons() {
        guard activeSearchQuery.isNotEmpty else {
            syncingCoordinator.resynchronize(reason: nil, onCompletion: nil)
            return
        }
        searchTask?.cancel()
        searchTask = nil
        state = couponViewModels.isNotEmpty ? .refreshing : .loading
        scheduleSearch(keyword: activeSearchQuery, pageNumber: SyncingCoordinator.Defaults.pageFirstIndex)
    }

    /// The ViewController can trigger loading of the next page when the user scrolls to the bottom
    ///
    func tableWillDisplayCell(at indexPath: IndexPath) {
        guard activeSearchQuery.isNotEmpty else {
            syncingCoordinator.ensureNextPageIsSynchronized(lastVisibleIndex: indexPath.row)
            return
        }
        guard searchHasMorePages, searchTask == nil, indexPath.row == couponViewModels.count - 1 else { return }
        state = .loadingNextPage
        scheduleSearch(keyword: activeSearchQuery, pageNumber: searchPage + 1)
    }

    /// Called as the search text changes. Debounces the request; clearing the text restores the unfiltered list.
    ///
    func updateSearchQuery(_ query: String) {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedQuery != activeSearchQuery else { return }
        resetSearch(query: trimmedQuery)

        guard trimmedQuery.isNotEmpty else {
            // Show cached coupons directly, so the list doesn't flash empty before a resync.
            if resultsController.fetchedObjects.contains(where: { $0.couponID > 0 && $0.code.isNotEmpty }) {
                buildCouponViewModels()
            } else {
                coupons = []
                couponViewModels = []
                syncingCoordinator.resynchronize(reason: nil, onCompletion: nil)
            }
            return
        }
        scheduleSearch(keyword: trimmedQuery, pageNumber: SyncingCoordinator.Defaults.pageFirstIndex, delay: searchDebounceNanoseconds)
    }

    /// Searches immediately, skipping the debounce. Used when the user submits the search.
    ///
    func submitSearch(_ query: String) {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // An unchanged query is only searched again to skip a pending debounce or to retry a failure.
        guard trimmedQuery.isNotEmpty,
              trimmedQuery != activeSearchQuery || state == .loading || state == .searchFailed else { return }
        resetSearch(query: trimmedQuery)
        scheduleSearch(keyword: trimmedQuery, pageNumber: SyncingCoordinator.Defaults.pageFirstIndex)
    }

    /// Enable coupons for the store
    ///
    func enableCoupons() async {
        guard state != .loading else {
            return
        }
        ServiceLocator.analytics.track(.couponSettingEnabled)

        resetSearch(query: "")
        state = .loading
        let result: Result<Void, Error> = await withCheckedContinuation { continuation in
            storesManager.dispatch(SettingAction.enableCouponSetting(siteID: siteID) { result in
                continuation.resume(returning: result)
            })
        }
        guard activeSearchQuery.isEmpty else { return }
        switch result {
        case .success:
            syncingCoordinator.synchronizeFirstPage(reason: nil, onCompletion: nil)
        case .failure(let error):
            DDLogError("⛔️ Error enabling coupon setting: \(error)")
            state = .couponsDisabled
        }
    }
}

// MARK: - Setup view model
private extension CouponListViewModel {
    static func createResultsController(siteID: Int64,
                                        storageManager: StorageManagerType) -> ResultsController<StorageCoupon> {
        let predicate = NSPredicate(format: "siteID == %lld", siteID)
        let descriptor = NSSortDescriptor(keyPath: \StorageCoupon.dateCreated,
                                          ascending: false)

        return ResultsController<StorageCoupon>(storageManager: storageManager,
                                                matching: predicate,
                                                sortedBy: [descriptor])
    }

    /// Setup: Results Controller
    ///
    func configureResultsController() {
        // Storage only changes from the unfiltered sync, so storage changes don't apply while a search is active.
        let onStorageChange: () -> Void = { [weak self] in
            guard let self, self.activeSearchQuery.isEmpty, self.state != .couponsDisabled else { return }
            self.buildCouponViewModels()
        }
        resultsController.onDidChangeContent = onStorageChange
        resultsController.onDidResetContent = onStorageChange

        do {
            try resultsController.performFetch()
            buildCouponViewModels()
        } catch {
            ServiceLocator.crashLogging.logError(error)
        }
    }

    /// Setup: Syncing Coordinator
    ///
    func configureSyncingCoordinator() {
        syncingCoordinator.delegate = self
    }

    /// Check whether coupons are enabled for this store.
    ///
    func loadCouponSetting() async -> Result<Bool, Error> {
        let result: Result<Bool, Error> = await withCheckedContinuation { continuation in
            storesManager.dispatch(SettingAction.retrieveCouponSetting(siteID: siteID) { result in
                continuation.resume(returning: result)
            })
        }
        if let isEnabled = try? result.get(), !isEnabled {
            ServiceLocator.analytics.track(.couponSettingDisabled)
        }
        return result
    }

    /// Shows `rawCoupons` (already trimmed of duplicates and invalid entries) and updates the state.
    ///
    func applyCoupons(_ rawCoupons: [Coupon]) {
        var seenIdentifiers = Set<Int64>()
        coupons = rawCoupons.filter { coupon in
            coupon.couponID > 0 && coupon.code.isNotEmpty && seenIdentifiers.insert(coupon.couponID).inserted
        }
        couponViewModels = coupons.map { CouponCellViewModel.build(from: $0) }

        if coupons.isNotEmpty {
            state = .coupons
        } else if activeSearchQuery.isNotEmpty {
            state = .emptySearchResults(query: activeSearchQuery)
        } else {
            state = .empty
        }
    }
}

// MARK: - Localization
//
extension CouponListViewModel {
    enum Localization {
        static let searchFailed = NSLocalizedString("couponList.search.error.failed",
                                                    value: "Searching coupons failed",
                                                    comment: "Message shown when searching coupons fails on the coupon list screen")
    }
}

// MARK: - Search
//
private extension CouponListViewModel {
    func resetSearch(query: String) {
        searchTask?.cancel()
        searchTask = nil
        activeSearchQuery = query
        searchResults = []
        searchPage = SyncingCoordinator.Defaults.pageFirstIndex
        searchHasMorePages = false
        if query.isNotEmpty {
            coupons = []
            couponViewModels = []
            state = .loading
        }
    }

    func scheduleSearch(keyword: String, pageNumber: Int, delay: UInt64 = 0) {
        searchTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled else { return }
            }
            await self?.performSearch(keyword: keyword, pageNumber: pageNumber)
        }
    }

    func performSearch(keyword: String, pageNumber: Int) async {
        guard !Task.isCancelled else { return }
        let pageSize = SyncingCoordinator.Defaults.pageSize
        let result: Result<[Coupon], Error> = await withCheckedContinuation { continuation in
            storesManager.dispatch(CouponAction.searchCoupons(siteID: siteID,
                                                              keyword: keyword,
                                                              pageNumber: pageNumber,
                                                              pageSize: pageSize,
                                                              shouldPersistResults: false) { continuation.resume(returning: $0) })
        }
        guard !Task.isCancelled else { return }
        searchTask = nil

        switch result {
        case .success(let fetchedCoupons):
            searchResults = pageNumber == SyncingCoordinator.Defaults.pageFirstIndex ? fetchedCoupons : searchResults + fetchedCoupons
            searchPage = pageNumber
            searchHasMorePages = fetchedCoupons.count == pageSize
            applyCoupons(searchResults)
        case .failure(let error):
            DDLogError("⛔️ Error searching coupons: \(error)")
            if couponViewModels.isEmpty {
                state = .searchFailed
            } else {
                state = .coupons
                noticeSubject.send(Notice(title: Localization.searchFailed, feedbackType: .error))
            }
        }
    }
}

// MARK: - SyncingCoordinatorDelegate
//
extension CouponListViewModel: SyncingCoordinatorDelegate {
    /// Syncs the specified page of coupons from the API
    /// - Parameters:
    ///   - pageNumber: 1-indexed page number
    ///   - pageSize: Number of coupons per page
    ///   - reason: A string originating from a call to the coordinator's sync request methods,
    ///   to identify the type of sync required
    ///   - onCompletion: Completion handler to call passing whether the sync was successful
    func sync(pageNumber: Int,
              pageSize: Int,
              reason: String?,
              onCompletion: ((Bool) -> Void)?) {
        transitionToSyncingState(pageNumber: pageNumber, hasData: couponViewModels.isNotEmpty)
        let action = CouponAction
            .synchronizeCoupons(siteID: siteID,
                                pageNumber: pageNumber,
                                pageSize: pageSize) { [weak self] result in
                guard let self else { return }
                self.handleCouponSyncResult(result: result, pageNumber: pageNumber)
                onCompletion?(result.isSuccess)
        }

        storesManager.dispatch(action)
    }

    func handleCouponSyncResult(result: Result<Bool, Error>, pageNumber: Int) {
        switch result {
        case .success:
            DDLogInfo("Synchronized coupons")
            ServiceLocator.analytics.track(.couponsLoaded,
                                           withProperties: ["is_loading_more": pageNumber != SyncingCoordinator.Defaults.pageFirstIndex])
            guard activeSearchQuery.isEmpty else { return }
            transitionToResultsUpdatedState(hasData: couponViewModels.isNotEmpty)
        case .failure(let error):
            DDLogError("⛔️ Error synchronizing coupons: \(error)")
            ServiceLocator.analytics.track(.couponsLoadedFailed, withError: error)
            Task { [weak self] in
                guard let self else { return }
                switch await loadCouponSetting() {
                case .success(let isEnabled):
                    if !isEnabled {
                        resetSearch(query: "")
                        coupons = []
                        couponViewModels = []
                        state = .couponsDisabled
                    } else if activeSearchQuery.isEmpty {
                        transitionToResultsUpdatedState(hasData: couponViewModels.isNotEmpty)
                    }
                case .failure(let error):
                    DDLogError("⛔️ Error retrieving coupon setting: \(error)")
                    guard activeSearchQuery.isEmpty else { return }
                    transitionToResultsUpdatedState(hasData: couponViewModels.isNotEmpty)
                }
            }
        }
    }
}

// MARK: - Pagination
//
private extension CouponListViewModel {
    func transitionToSyncingState(pageNumber: Int, hasData: Bool) {
        if pageNumber == 1 {
            state = hasData ? .refreshing : .loading
        } else {
            state = .loadingNextPage
        }
    }

    func transitionToResultsUpdatedState(hasData: Bool) {
        if hasData {
            state = .coupons
        } else {
            state = .empty
        }
    }
}
