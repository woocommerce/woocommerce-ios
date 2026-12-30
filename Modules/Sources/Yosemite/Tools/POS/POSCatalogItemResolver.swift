import Foundation
import Storage
import class WooFoundation.CurrencySettings

public protocol POSCatalogItemResolving: Sendable {
    /// Items found in the local catalog. IDs that are not in the catalog are left out.
    func items(productIDs: Set<Int64>, variationIDs: Set<Int64>) async throws -> [POSItem]
}

/// Resolves product and variation IDs to `POSItem`s from the local GRDB catalog once, without observing changes.
// Main-actor isolated because `PointOfSaleItemMapper` is; this also makes the class `Sendable` without `@unchecked`.
@MainActor
public final class POSCatalogItemResolver: POSCatalogItemResolving {
    private let siteID: Int64
    private let grdbManager: GRDBManagerProtocol
    private let itemMapper: PointOfSaleItemMapperProtocol

    public init(siteID: Int64, grdbManager: GRDBManagerProtocol, currencySettings: CurrencySettings) {
        self.siteID = siteID
        self.grdbManager = grdbManager
        self.itemMapper = PointOfSaleItemMapper(currencySettings: currencySettings)
    }

    public func items(productIDs: Set<Int64>, variationIDs: Set<Int64>) async throws -> [POSItem] {
        guard !productIDs.isEmpty || !variationIDs.isEmpty else { return [] }

        let siteID = self.siteID
        let result = try await grdbManager.databaseConnection.read { database in
            try POSCatalogItemFetch.fetch(in: database, productIDs: productIDs, variationIDs: variationIDs, siteID: siteID)
        }
        return POSCatalogItemFetch.mapItems(result, itemMapper: itemMapper)
    }
}
