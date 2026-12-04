import Combine
import Foundation
import StoreDesignSystem
import SwiftUI
import UIKit
import Yosemite
import protocol Experiments.FeatureFlagService
import protocol WooFoundation.Analytics

/// Implementation of `SearchUICommand` for Product search.
final class ProductSearchUICommand: SearchUICommand {
    typealias Model = Product
    typealias CellViewModel = ProductsTabProductViewModel
    typealias ResultsControllerModel = StorageProduct

    let searchBarPlaceholder = NSLocalizedString("Search products", comment: "Products Search Placeholder")

    let returnKeyType = UIReturnKeyType.done

    let searchBarAccessibilityIdentifier = "product-search-screen-search-field"

    let cancelButtonAccessibilityIdentifier = "product-search-screen-cancel-button"

    /// The split-view coordinator owns the primary navigation bar because it can coordinate visibility with the collapsed
    /// split-view transition that presents the secondary navigation controller from the primary navigation stack.
    let hideNavigationBar = false

    var reloadUIRequests: AnyPublisher<Void, Never> {
        reloadUINeeded.eraseToAnyPublisher()
    }

    var resynchronizeModels: (() -> Void) = {}

    private static let filters: [ProductSearchFilter] = [.all, .sku]

    private var lastSearchQueryByFilter: [ProductSearchFilter: String] = [:]
    private var filter: ProductSearchFilter = .all

    private let siteID: Int64
    private let stores: StoresManager
    private let analytics: Analytics
    private let usesStoreDesignSystem: Bool
    private let onProductSelection: (Product) -> Void
    private let onCancel: () -> Void

    private let imageUploader = ServiceLocator.productImageUploader
    private var activeUploadIds: [Int64] = []
    private var activeUploadSubscription: AnyCancellable?

    private let reloadUINeeded = PassthroughSubject<Void, Never>()

    // `createHeaderView()` hands out only the view, so the command keeps its hosting controller alive.
    private var storeHeaderHostingController: UIHostingController<ProductSearchFilterHeader>?

    init(siteID: Int64,
         stores: StoresManager = ServiceLocator.stores,
         analytics: Analytics = ServiceLocator.analytics,
         featureFlagService: FeatureFlagService = ServiceLocator.featureFlagService,
         onProductSelection: @escaping (Product) -> Void,
         onCancel: @escaping () -> Void) {
        self.siteID = siteID
        self.stores = stores
        self.analytics = analytics
        self.usesStoreDesignSystem = featureFlagService.usesStoreDesignSystem
        self.onProductSelection = onProductSelection
        self.onCancel = onCancel

        observePendingImageUploads()
    }

    func createResultsController() -> ResultsController<ResultsControllerModel> {
        let storageManager = ServiceLocator.storageManager
        let predicate = NSPredicate(format: "siteID == %lld", siteID)
        let descriptor = NSSortDescriptor(key: "name", ascending: true)

        return ResultsController<StorageProduct>(storageManager: storageManager, matching: predicate, sortedBy: [descriptor])
    }

    func createStarterViewController() -> UIViewController? {
        nil
    }

    func createHeaderView() -> UIView? {
        if usesStoreDesignSystem {
            return createStoreHeaderView()
        }

        let segmentedControl: UISegmentedControl = {
            let segmentedControl = UISegmentedControl()

            let filters = Self.filters
            for (index, filter) in filters.enumerated() {
                segmentedControl.insertSegment(withTitle: filter.title, at: index, animated: false)
                if filter == self.filter {
                    segmentedControl.selectedSegmentIndex = index
                }
            }
            segmentedControl.on(.valueChanged) { [weak self] sender in
                let index = sender.selectedSegmentIndex
                guard let filter = filters[safe: index] else {
                    return
                }
                self?.showResults(filter: filter)
            }
            return segmentedControl
        }()

        let containerView = UIView(frame: .zero)
        containerView.addSubview(segmentedControl)
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        containerView.pinSubviewToAllEdges(segmentedControl, insets: .init(top: 8, left: 16, bottom: 16, right: 16))
        return containerView
    }

    func configureEmptyStateViewControllerBeforeDisplay(viewController: EmptyStateViewController,
                                                        searchKeyword: String) {
        let boldSearchKeyword = NSAttributedString(string: searchKeyword,
                                                   attributes: [.font: EmptyStateViewController.Config.messageFont.bold])

        let format = NSLocalizedString("We're sorry, we couldn't find results for “%@”",
                                       comment: "Message for empty Products search results. The %@ is a placeholder for the text entered by the user.")
        let message = NSMutableAttributedString(string: format)
        message.replaceFirstOccurrence(of: "%@", with: boldSearchKeyword)

        viewController.configure(.simple(message: message, image: .magnifyingGlassNotFound))
    }

    func createCellViewModel(model: Product) -> ProductsTabProductViewModel {
        let hasPendingUploads = activeUploadIds.contains(where: { $0 ==  model.productID })
        return ProductsTabProductViewModel(product: model.toListItem(),
                                           hasPendingUploads: hasPendingUploads,
                                           isSKUShown: true,
                                           isPriceShown: true)
    }

    /// Synchronizes the Products matching a given Keyword
    ///
    func synchronizeModels(siteID: Int64, keyword: String, pageNumber: Int, pageSize: Int, onCompletion: ((Bool) -> Void)?) {
        // Returns early if the search query is the same for the given filter and for the first page to avoid duplicate API requests when
        // switching filter tabs.
        if let lastFilterSearchQuery = lastSearchQueryByFilter[filter],
           lastFilterSearchQuery == keyword,
           pageNumber == SyncingCoordinator.Defaults.pageFirstIndex {
            onCompletion?(true)
            return
        }
        // Skips the product search API request if the keyword is empty.
        guard keyword.isNotEmpty else {
            onCompletion?(true)
            return
        }
        lastSearchQueryByFilter[filter] = keyword

        let action = ProductAction.searchProducts(siteID: siteID,
                                                  keyword: keyword,
                                                  filter: filter,
                                                  pageNumber: pageNumber,
                                                  pageSize: pageSize) { result in
            if case let .failure(error) = result {
                DDLogError("☠️ Product Search Failure! \(error)")
            }

            onCompletion?(result.isSuccess)
        }

        stores.dispatch(action)

        analytics.track(.productListSearched, withProperties: ["filter": filter.analyticsValue])
    }

    func didSelectSearchResult(model: Product, from viewController: UIViewController, reloadData: () -> Void, updateActionButton: () -> Void) {
        viewController.view.endEditing(true)
        onProductSelection(model)
    }

    func shouldDeselectSearchResultOnSelection() -> Bool {
        return false
    }

    func searchResultsPredicate(keyword: String) -> NSPredicate? {
        guard keyword.isNotEmpty else {
            return nil
        }
        return NSPredicate(format: "SUBQUERY(searchResults, $result, $result.keyword = %@ AND $result.filterKey = %@).@count > 0",
                           keyword, filter.rawValue)
    }

    func cancel(from viewController: UIViewController) {
        onCancel()
    }
}

private extension ProductSearchUICommand {
    func observePendingImageUploads() {
        activeUploadSubscription = imageUploader.activeUploads
            .sink { [weak self] keys in
                guard let self else { return }
                activeUploadIds = keys
                    .filter { $0.siteID == self.siteID }
                    .map { $0.productOrVariationID.id }
                reloadUINeeded.send(())
            }
    }

    func createStoreHeaderView() -> UIView {
        let header = ProductSearchFilterHeader(selection: filter, options: Self.filters) { [weak self] filter in
            self?.showResults(filter: filter)
        }
        let hostingController = UIHostingController(rootView: header)
        hostingController.sizingOptions = .intrinsicContentSize
        hostingController.safeAreaRegions = []
        hostingController.view.backgroundColor = .clear
        storeHeaderHostingController = hostingController
        return hostingController.view
    }

    func showResults(filter: ProductSearchFilter) {
        guard filter != self.filter else {
            return
        }
        self.filter = filter
        resynchronizeModels()
    }
}

struct ProductSearchFilterHeader: View {
    @State private var selection: ProductSearchFilter
    let options: [ProductSearchFilter]
    let onSelect: (ProductSearchFilter) -> Void

    init(selection: ProductSearchFilter, options: [ProductSearchFilter], onSelect: @escaping (ProductSearchFilter) -> Void) {
        _selection = State(initialValue: selection)
        self.options = options
        self.onSelect = onSelect
    }

    var body: some View {
        StoreSegmentedControl(selection: $selection, options: options, title: \.title)
            .onChange(of: selection) { _, filter in
                onSelect(filter)
            }
            .padding(.horizontal, StorePadding.p7)
            .padding(.bottom, StorePadding.p4)
            .background(Color.storeSurfaceBright)
            // Stops growing with the search field above it, so the labels fit at the largest text sizes.
            .dynamicTypeSize(...StoreDynamicTypeScaling.chromeMaximum)
    }
}

extension ProductSearchFilter {
    /// The title of the option on the picker of product selector view.
    var title: String {
        switch self {
        case .all:
            return NSLocalizedString("All Products", comment: "Title of the product search filter to search for all products.")
        case .sku:
            return NSLocalizedString("SKU", comment: "Title of the product search filter to search for products that match the SKU.")
        case .name:
            fatalError("This option is not supported on the product selector UI")
        }
    }

    /// The value that is set in the analytics event property when selecting the option on the product selector view.
    var analyticsValue: String {
        switch self {
        case .all:
            return "all"
        case .sku:
            return "sku"
        case .name:
            fatalError("This option is not supported on the product selector UI")
        }
    }
}
