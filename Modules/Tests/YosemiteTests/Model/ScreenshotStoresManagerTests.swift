import Foundation
import Testing
import YosemiteTestHelpers
@testable import Storage
@testable import Yosemite

@MainActor
struct ScreenshotStoresManagerTests {
    @Test
    func test_synchronizeProducts_when_site_is_selected_then_products_are_saved_before_completion() async throws {
        // Given
        let storage = MockStorageManager()
        let stores = ScreenshotStoresManager(storageManager: storage)
        let siteID = try #require(stores.sessionManager.defaultStoreID)
        #expect(storage.viewStorage.loadProducts(siteID: siteID)?.isEmpty == true)

        // When
        let hasNextPage: Bool = try await withCheckedThrowingContinuation { continuation in
            stores.dispatch(ProductAction.synchronizeProducts(siteID: siteID,
                                                             pageNumber: 1,
                                                             stockStatus: nil,
                                                             productStatus: nil,
                                                             productType: nil,
                                                             productCategory: nil,
                                                             sortOrder: .default) { result in
                // Then
                #expect(Thread.isMainThread)
                #expect(storage.viewStorage.loadProducts(siteID: siteID)?.isEmpty == false)
                continuation.resume(with: result)
            })
        }
        #expect(!hasNextPage)
    }

    @Test
    func test_synchronizeEntities_when_site_is_selected_then_completes_after_all_three_saves() async throws {
        // Given
        let storage = MockStorageManager()
        let stores = ScreenshotStoresManager(storageManager: storage)
        let siteID = try #require(stores.sessionManager.defaultStoreID)

        // When
        await withCheckedContinuation { continuation in
            stores.synchronizeEntities {
                #expect(Thread.isMainThread)
                continuation.resume()
            }
        }

        // Then
        #expect(storage.viewStorage.loadAllSiteSettings(siteID: siteID)?.isEmpty == false)
        #expect(!storage.viewStorage.loadSystemPlugins(siteID: siteID).isEmpty)
        #expect(!storage.viewStorage.loadPaymentGatewayAccounts(siteID: siteID).isEmpty)
    }
}
