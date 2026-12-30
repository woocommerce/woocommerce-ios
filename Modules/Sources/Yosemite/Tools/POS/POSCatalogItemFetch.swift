import Foundation
import GRDB
import Storage

/// Raw catalog rows for a set of product and variation IDs, before mapping to `POSItem`.
struct POSCatalogFetchResult: Sendable {
    let products: [POSProduct]
    let variationResults: [(POSProductVariation, POSProduct)]
}

/// Shared by `POSCartProductObserver` (observed) and `POSCatalogItemResolver` (one-shot).
enum POSCatalogItemFetch {
    /// Fetches products and variations (with their parent products) from the local catalog.
    /// IDs that are not in the catalog are left out.
    static func fetch(in database: Database,
                      productIDs: Set<Int64>,
                      variationIDs: Set<Int64>,
                      siteID: Int64) throws -> POSCatalogFetchResult {
        let products: [POSProduct] = try productIDs.isEmpty ? [] : {
            struct ProductWithRelations: Decodable, FetchableRecord {
                let product: PersistedProduct
                let images: [PersistedImage]?
                let attributes: [PersistedProductAttribute]?
            }

            let records = try PersistedProduct
                .posProductsByIDs(productIDs, siteID: siteID)
                .including(all: PersistedProduct.images)
                .including(all: PersistedProduct.attributes)
                .asRequest(of: ProductWithRelations.self)
                .fetchAll(database)

            return records.map { record in
                record.product.toPOSProduct(
                    images: (record.images ?? []).map { $0.toProductImage() },
                    attributes: (record.attributes ?? []).map { $0.toProductAttribute(siteID: record.product.siteID) }
                )
            }
        }()

        let variationResults: [(POSProductVariation, POSProduct)] = try variationIDs.isEmpty ? [] : {
            struct VariationWithRelations: Decodable, FetchableRecord {
                let persistedProductVariation: PersistedProductVariation
                let attributes: [PersistedProductVariationAttribute]?
                let image: PersistedImage?
            }

            let records = try PersistedProductVariation
                .posVariationsByIDs(variationIDs, siteID: siteID)
                .including(all: PersistedProductVariation.attributes)
                .including(optional: PersistedProductVariation.image)
                .asRequest(of: VariationWithRelations.self)
                .fetchAll(database)

            return try records.compactMap { record in
                let parentProductID = record.persistedProductVariation.productID

                struct ParentProductWithAttributes: Decodable, FetchableRecord {
                    let product: PersistedProduct
                    let attributes: [PersistedProductAttribute]?
                }

                guard let parent = try PersistedProduct
                    .filter(PersistedProduct.Columns.siteID == siteID)
                    .filter(PersistedProduct.Columns.id == parentProductID)
                    .including(all: PersistedProduct.attributes)
                    .asRequest(of: ParentProductWithAttributes.self)
                    .fetchOne(database) else {
                    return nil
                }

                let variation = record.persistedProductVariation.toPOSProductVariation(
                    attributes: (record.attributes ?? []).map { $0.toProductVariationAttribute() },
                    image: record.image?.toProductImage()
                )

                let parentProduct = parent.product.toPOSProduct(
                    attributes: (parent.attributes ?? []).map { $0.toProductAttribute(siteID: parent.product.siteID) }
                )

                return (variation, parentProduct)
            }
        }()

        return POSCatalogFetchResult(products: products, variationResults: variationResults)
    }

    /// The mapper is main-actor isolated, so mapping happens after the fetch.
    @MainActor
    static func mapItems(_ result: POSCatalogFetchResult, itemMapper: PointOfSaleItemMapperProtocol) -> [POSItem] {
        var items: [POSItem] = []

        items.append(contentsOf: itemMapper.mapProductsToPOSItems(products: result.products))

        for (variation, parentProduct) in result.variationResults {
            let parentPOSProduct = POSVariableParentProduct(
                id: POSItemIdentifier(underlyingType: .product, itemID: parentProduct.productID),
                name: parentProduct.name,
                productImageSource: parentProduct.images.first?.src,
                productID: parentProduct.productID,
                allAttributes: parentProduct.attributesForVariations
            )

            let mapped = itemMapper.mapVariationsToPOSItems(
                variations: [variation],
                parentProduct: parentPOSProduct
            )
            items.append(contentsOf: mapped)
        }

        return items
    }
}
