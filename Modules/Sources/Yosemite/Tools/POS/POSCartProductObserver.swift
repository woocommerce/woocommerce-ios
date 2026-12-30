import CocoaLumberjackSwift
import Foundation
import GRDB
import Combine
import Storage
import class WooFoundation.CurrencySettings

/// Observes GRDB product/variation rows for items currently in a POS cart.
/// When observed rows change (e.g. after an incremental catalog sync), publishes
/// updated `POSItem` values so the cart can reflect current prices.
///
/// Caches the observed IDs internally — calling `observe` with the same IDs is a no-op.
@MainActor
public protocol POSCartProductObserving {
    /// Starts observing the given product and variation IDs in GRDB.
    /// Publishes updated `POSItem` values through the `items` publisher whenever the underlying rows change.
    /// Skips rebuilding the observation if the IDs haven't changed since the last call.
    func observe(productIDs: Set<Int64>, variationIDs: Set<Int64>)

    /// Publisher that emits updated `POSItem` values when observed GRDB rows change.
    var items: AnyPublisher<[POSItem], Never> { get }
}

@MainActor
public final class POSCartProductObserver: POSCartProductObserving {
    private let siteID: Int64
    private let grdbManager: GRDBManagerProtocol
    private let itemMapper: PointOfSaleItemMapperProtocol

    private var currentProductIDs: Set<Int64> = []
    private var currentVariationIDs: Set<Int64> = []
    private var observationCancellable: AnyCancellable?
    private let itemsSubject = PassthroughSubject<[POSItem], Never>()

    public var items: AnyPublisher<[POSItem], Never> {
        itemsSubject.eraseToAnyPublisher()
    }

    public init(siteID: Int64,
                grdbManager: GRDBManagerProtocol,
                currencySettings: CurrencySettings,
                itemMapper: PointOfSaleItemMapperProtocol? = nil) {
        self.siteID = siteID
        self.grdbManager = grdbManager
        self.itemMapper = itemMapper ?? PointOfSaleItemMapper(currencySettings: currencySettings)
    }

    public func observe(productIDs: Set<Int64>, variationIDs: Set<Int64>) {
        guard productIDs != currentProductIDs || variationIDs != currentVariationIDs else { return }
        currentProductIDs = productIDs
        currentVariationIDs = variationIDs

        guard !productIDs.isEmpty || !variationIDs.isEmpty else {
            observationCancellable = nil
            return
        }

        let siteID = self.siteID
        let itemMapper = self.itemMapper

        let observation = ValueObservation
            .tracking { database in
                try POSCatalogItemFetch.fetch(in: database, productIDs: productIDs, variationIDs: variationIDs, siteID: siteID)
            }

        observationCancellable = observation
            .publisher(in: grdbManager.databaseConnection)
            .map { result -> [POSItem] in
                POSCatalogItemFetch.mapItems(result, itemMapper: itemMapper)
            }
            .catch { [weak self] error -> Just<[POSItem]> in
                DDLogError("⛔️ POSCartProductObserver: GRDB observation error: \(error)")
                // Clear cached IDs so the next rebuildCartProductObservation() call
                // re-establishes the subscription instead of hitting the no-op guard.
                self?.currentProductIDs = []
                self?.currentVariationIDs = []
                return Just([])
            }
            .sink { [weak self] items in
                self?.itemsSubject.send(items)
            }
    }
}
