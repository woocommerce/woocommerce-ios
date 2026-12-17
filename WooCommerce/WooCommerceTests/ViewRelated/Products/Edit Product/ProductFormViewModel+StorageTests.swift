import Foundation
import Testing
import Yosemite
import YosemiteTestHelpers
import protocol Storage.StorageType
@testable import WooCommerce

/// Changes saved elsewhere (e.g. a bulk update) must reach an open form, or Save sends stale values back.
@MainActor
struct ProductFormViewModelStorageTests {
    private let product = Product.fake().copy(siteID: 123, productID: 22, name: "Album", regularPrice: "10")
    private let storageManager = MockStorageManager()

    @Test func test_stored_product_change_when_no_unsaved_edits_then_form_saves_the_new_value() async throws {
        // Given
        try await upsertStoredProduct(product)
        let viewModel = makeViewModel()

        // When
        try await upsertStoredProduct(product.copy(regularPrice: "25"))
        viewModel.updateName("Renamed album")

        // Then
        #expect(viewModel.productModel.product.regularPrice == "25")
        #expect(viewModel.productModel.name == "Renamed album")
    }

    @Test func test_stored_product_change_when_form_has_unsaved_edits_then_edits_are_kept() async throws {
        // Given
        try await upsertStoredProduct(product)
        let viewModel = makeViewModel()
        viewModel.updateName("Locally edited name")

        // When
        try await upsertStoredProduct(product.copy(regularPrice: "25"))

        // Then
        #expect(viewModel.productModel.name == "Locally edited name")
        #expect(viewModel.hasUnsavedChanges())
    }
}

private extension ProductFormViewModelStorageTests {
    func makeViewModel() -> ProductFormViewModel {
        let model = EditableProductModel(product: product)
        return ProductFormViewModel(product: model,
                                    formType: .edit,
                                    productImageActionHandler: ProductImageActionHandler(siteID: product.siteID, product: model),
                                    stores: MockStoresManager(sessionManager: .testingInstance),
                                    storageManager: storageManager)
    }

    /// Writes like `ProductStore` does, then waits until the change is merged into the view context.
    func upsertStoredProduct(_ product: Product) async throws {
        await withCheckedContinuation { continuation in
            storageManager.performAndSave({ storage in
                let storedProduct = storage.loadProduct(siteID: product.siteID, productID: product.productID)
                    ?? storage.insertNewObject(ofType: StorageProduct.self)
                storedProduct.update(with: product)
            }, completion: {
                continuation.resume()
            }, on: .main)
        }
        for _ in 0..<100 {
            if storageManager.viewStorage.loadProduct(siteID: product.siteID, productID: product.productID)?.regularPrice == product.regularPrice {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Stored product change never reached the view context")
    }
}
