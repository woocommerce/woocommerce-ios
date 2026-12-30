import Foundation
import UIKit
import Yosemite
import protocol Storage.StorageManagerType


// MARK: - View Model for the Refunded Products view controller
//
@MainActor
final class RefundedProductsViewModel {
    /// Order we're observing.
    ///
    private(set) var order: Order

    /// Aggregate data for all OrderItemRefund.
    ///
    private var refundedProducts: [AggregateOrderItem]

    /// StorageManager to fetch products and product variations
    ///
    private let storageManager: StorageManagerType

    /// The datasource that will be used to render the Refunded Products screen.
    ///
    private(set) lazy var dataSource: RefundedProductsDataSource = {
        RefundedProductsDataSource(order: order, refundedProducts: refundedProducts, storageManager: storageManager)
    }()

    /// Designated initializer.
    ///
    init(order: Order,
         refundedProducts: [AggregateOrderItem],
         storageManager: StorageManagerType) {
        self.order = order
        self.refundedProducts = refundedProducts
        self.storageManager = storageManager
    }

    /// Update the view model's order when notified
    ///
    func update(order newOrder: Order) {
        self.order = newOrder
    }
}

// MARK: - Configuring results controllers
//
extension RefundedProductsViewModel {
    func configureResultsControllers(onReload: @escaping () -> Void) {
        dataSource.configureResultsControllers(onReload: onReload)
    }

    func updateOrderStatus(order: Order) {
        update(order: order)
        dataSource.update(order: order)
    }
}


// MARK: - Register table view cells
//
extension RefundedProductsViewModel {
    /// Registers all of the available TableViewCells
    ///
    func registerTableViewCells(_ tableView: UITableView) {
        tableView.registerNib(for: ProductDetailsTableViewCell.self)
    }

    /// Registers all of the available TableViewHeaderFooters
    ///
    func registerTableViewHeaderFooters(_ tableView: UITableView) {
        let headersAndFooters = [
            TwoColumnSectionHeaderView.self
        ]

        for kind in headersAndFooters {
            tableView.register(kind.loadNib(), forHeaderFooterViewReuseIdentifier: kind.reuseIdentifier)
        }
    }
}


// MARK: - Sections
extension RefundedProductsViewModel {
    /// Reload section data
    ///
    func reloadSections() {
        dataSource.reloadSections()
    }
}


// MARK: - UITableViewDelegate methods
//
extension RefundedProductsViewModel {
    /// Handle taps on cells
    ///
    func tableView(_ tableView: UITableView,
                   in viewController: UIViewController,
                   didSelectRowAt indexPath: IndexPath) {
        switch dataSource.sections[indexPath.section].rows[indexPath.row] {
        case .orderItemRefunded:
            let item = dataSource.refundedProducts[indexPath.row]
            let loaderViewController = ProductLoaderViewController(model: .init(aggregateOrderItem: item),
                                                                   siteID: order.siteID,
                                                                   forceReadOnly: true)
            let navController = WooNavigationController(rootViewController: loaderViewController)
            viewController.present(navController, animated: true, completion: nil)
        }
    }
}
