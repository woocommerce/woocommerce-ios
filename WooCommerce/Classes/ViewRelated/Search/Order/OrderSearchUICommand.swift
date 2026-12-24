import Combine
import Foundation
import UIKit
import Yosemite
import Networking
import protocol Storage.StorageManagerType
import protocol WooFoundation.Analytics

/// Implementation of `SearchUICommand` for Order search.
final class OrderSearchUICommand: SearchUICommand {
    typealias Model = Order
    typealias CellViewModel = OrderListCellViewModel
    typealias ResultsControllerModel = StorageOrder

    private lazy var featureFlagService = ServiceLocator.featureFlagService

    let searchBarPlaceholder = NSLocalizedString("Search all orders", comment: "Orders Search Placeholder")

    let returnKeyType = UIReturnKeyType.done

    let searchBarAccessibilityIdentifier = "order-search-screen-search-field"

    let cancelButtonAccessibilityIdentifier = "order-search-screen-cancel-button"

    var resynchronizeModels: (() -> Void) = {}

    /// Emits when the stored order statuses change, so the search results table can be reloaded.
    ///
    private let reloadUISubject = PassthroughSubject<Void, Never>()

    var reloadUIRequests: AnyPublisher<Void, Never> {
        reloadUISubject.eraseToAnyPublisher()
    }

    private let siteID: Int64
    private let storageManager: StorageManagerType
    private let analytics: Analytics
    private let stores: StoresManager

    private let onSelectSearchResult: ((Order, UIViewController) -> Void)

    /// Used for looking up the `OrderStatus` to show in the search result cells.
    ///
    private lazy var statusResultsController: ResultsController<StorageOrderStatus> = {
        let predicate = NSPredicate(format: "siteID == %lld", siteID)
        let descriptor = NSSortDescriptor(key: "slug", ascending: true)
        let resultsController = ResultsController<StorageOrderStatus>(storageManager: storageManager, matching: predicate, sortedBy: [descriptor])
        resultsController.onDidChangeContent = { [weak self] in
            self?.reloadUISubject.send()
        }
        resultsController.onDidResetContent = { [weak self] in
            self?.reloadUISubject.send()
        }
        do {
            try resultsController.performFetch()
        } catch {
            DDLogError("⛔️ OrderSearchUICommand: Unable to fetch Order Statuses: \(error)")
        }
        return resultsController
    }()

    init(siteID: Int64,
         onSelectSearchResult: @escaping ((Order, UIViewController) -> Void),
         storageManager: StorageManagerType = ServiceLocator.storageManager,
         analytics: Analytics = ServiceLocator.analytics,
         stores: StoresManager = ServiceLocator.stores) {
        self.siteID = siteID
        self.onSelectSearchResult = onSelectSearchResult
        self.storageManager = storageManager
        self.analytics = analytics
        self.stores = stores
    }

    func createResultsController() -> ResultsController<ResultsControllerModel> {
        let predicate = NSPredicate(format: "siteID == %lld", siteID)
        let descriptor = NSSortDescriptor(keyPath: \StorageOrder.dateCreated, ascending: false)
        return ResultsController<StorageOrder>(storageManager: storageManager, matching: predicate, sortedBy: [descriptor])
    }

    func createStarterViewController() -> UIViewController? {
        nil
    }

    func configureEmptyStateViewControllerBeforeDisplay(viewController: EmptyStateViewController,
                                                        searchKeyword: String) {
        let boldSearchKeyword = NSAttributedString(string: searchKeyword,
                                                   attributes: [.font: EmptyStateViewController.Config.messageFont.bold])

        let format = NSLocalizedString("We're sorry, we couldn't find results for “%@”",
                                       comment: "Message for empty Orders search results. The %@ is a placeholder for the text entered by the user.")
        let message = NSMutableAttributedString(string: format)
        message.replaceFirstOccurrence(of: "%@", with: boldSearchKeyword)

        viewController.configure(.simple(message: message, image: .magnifyingGlassNotFound))
    }

    func createCellViewModel(model: Order) -> OrderListCellViewModel {
        return OrderListCellViewModel(order: model,
                                      currencySettings: ServiceLocator.currencySettings,
                                      siteStatuses: statusResultsController.fetchedObjects)
    }

    /// Synchronizes the Orders matching a given Keyword
    ///
    func synchronizeModels(siteID: Int64, keyword: String, pageNumber: Int, pageSize: Int, onCompletion: ((Bool) -> Void)?) {
        let finish: @MainActor @Sendable (Bool) -> Void = { success in
            onCompletion?(success)
        }
        let action = OrderAction.searchOrders(siteID: siteID, keyword: keyword, pageNumber: pageNumber, pageSize: pageSize) { error in
            if let error {
                DDLogError("☠️ Order Search Failure! \(error)")
            }

            Task { @MainActor in
                finish(error == nil)
            }
        }

        stores.dispatch(action)
        analytics.track(.ordersListSearch, withProperties: ["search": "\(keyword)"])
    }

    func didSelectSearchResult(model: Order, from viewController: UIViewController, reloadData: () -> Void, updateActionButton: () -> Void) {
        viewController.view.endEditing(true)
        onSelectSearchResult(model, viewController)
    }

    /// Removes the `#` from the start of the search keyword, if present.
    ///
    /// This allows searching for an order with `#123` and getting the results for order `123`.
    /// See https://github.com/woocommerce/woocommerce-ios/issues/2506
    ///
    func sanitizeKeyword(_ keyword: String) -> String {
        if keyword.starts(with: "#") {
            return keyword.removing(at: keyword.startIndex)
        }
        return keyword
    }

    func searchResultsPredicate(keyword: String) -> NSPredicate? {
        NSPredicate(format: "ANY searchResults.keyword = %@", keyword)
    }
}
