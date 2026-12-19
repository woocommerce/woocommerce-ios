import Testing
import Foundation

@testable import Yosemite
@testable import Storage
import class WooFoundation.CurrencySettings

@MainActor
struct POSCatalogItemResolverTests {
    private let siteID: Int64 = 1

    @Test func test_items_when_product_and_variation_exist_then_returns_simpleProduct_and_variation_items() async throws {
        // Given
        let grdbManager = try GRDBManager()
        try insertSite(into: grdbManager)
        try insertProduct(id: 42, price: "10.00", into: grdbManager)
        try insertVariableProductWithVariation(into: grdbManager)
        let sut = POSCatalogItemResolver(siteID: siteID, grdbManager: grdbManager, currencySettings: CurrencySettings())

        // When
        let items = try await sut.items(productIDs: [42], variationIDs: [1001])

        // Then
        #expect(items.count == 2)
        let simple = items.compactMap { item -> POSSimpleProduct? in
            if case .simpleProduct(let product) = item { return product }
            return nil
        }
        #expect(simple.map(\.productID) == [42])
        let variations = items.compactMap { item -> POSVariation? in
            if case .variation(let variation) = item { return variation }
            return nil
        }
        #expect(variations.map(\.productVariationID) == [1001])
    }

    @Test func test_items_when_id_not_in_catalog_then_leaves_it_out() async throws {
        // Given
        let grdbManager = try GRDBManager()
        try insertSite(into: grdbManager)
        try insertProduct(id: 42, price: "10.00", into: grdbManager)
        let sut = POSCatalogItemResolver(siteID: siteID, grdbManager: grdbManager, currencySettings: CurrencySettings())

        // When
        let items = try await sut.items(productIDs: [42, 999], variationIDs: [888])

        // Then
        #expect(items.count == 1)
        if case .simpleProduct(let product) = items.first {
            #expect(product.productID == 42)
        } else {
            Issue.record("Expected simpleProduct, got \(String(describing: items.first))")
        }
    }

    @Test func test_items_when_both_id_sets_empty_then_returns_empty() async throws {
        // Given
        let grdbManager = try GRDBManager()
        let sut = POSCatalogItemResolver(siteID: siteID, grdbManager: grdbManager, currencySettings: CurrencySettings())

        // When
        let items = try await sut.items(productIDs: [], variationIDs: [])

        // Then
        #expect(items.isEmpty)
    }
}

private extension POSCatalogItemResolverTests {
    func insertSite(into grdbManager: GRDBManager) throws {
        try grdbManager.databaseConnection.write { db in
            try PersistedSite(id: siteID).insert(db)
        }
    }

    func insertProduct(id: Int64, price: String, into grdbManager: GRDBManager) throws {
        try grdbManager.databaseConnection.write { db in
            let product = PersistedProduct(
                id: id,
                siteID: siteID,
                name: "Product \(id)",
                productTypeKey: "simple",
                fullDescription: nil,
                shortDescription: nil,
                sku: nil,
                globalUniqueID: nil,
                price: price,
                downloadable: false,
                parentID: 0,
                manageStock: false,
                stockQuantity: nil,
                stockStatusKey: "instock",
                statusKey: "publish"
            )
            try product.insert(db)
        }
    }

    func insertVariableProductWithVariation(into grdbManager: GRDBManager) throws {
        try grdbManager.databaseConnection.write { db in
            let product = PersistedProduct(
                id: 100,
                siteID: siteID,
                name: "Hoodie",
                productTypeKey: "variable",
                fullDescription: nil,
                shortDescription: nil,
                sku: nil,
                globalUniqueID: nil,
                price: "10.00",
                downloadable: false,
                parentID: 0,
                manageStock: false,
                stockQuantity: nil,
                stockStatusKey: "instock",
                statusKey: "publish"
            )
            try product.insert(db)

            var color = PersistedProductAttribute(id: nil, siteID: siteID, productID: 100, remoteAttributeID: 1, name: "Color",
                                                  position: 0, visible: true, variation: true, options: ["Red", "Blue"])
            try color.insert(db)

            let variation = PersistedProductVariation(
                id: 1001,
                siteID: siteID,
                productID: 100,
                sku: nil,
                globalUniqueID: nil,
                price: "10.00",
                downloadable: false,
                fullDescription: nil,
                manageStock: false,
                stockQuantity: nil,
                stockStatusKey: "instock"
            )
            try variation.insert(db)
            var variationColor = PersistedProductVariationAttribute(id: nil, siteID: siteID, productVariationID: 1001,
                                                                    remoteAttributeID: 1, name: "Color", option: "Red")
            try variationColor.insert(db)
        }
    }
}
