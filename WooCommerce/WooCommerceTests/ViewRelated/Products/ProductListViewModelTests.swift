import XCTest
import Yosemite
import Fakes
import YosemiteTestHelpers
import protocol WooFoundation.Analytics
@testable import WooCommerce

@MainActor
final class ProductListViewModelTests: XCTestCase {
    private let sampleSiteID: Int64 = 123
    private let sampleCategory = ProductCategory.fake().copy(categoryID: 7)
    private var storesManager: MockStoresManager!
    private var upsertedSettings: [UpsertedSettings] = []
    private var productSyncs: [ProductSync] = []

    override func setUp() {
        super.setUp()
        storesManager = MockStoresManager(sessionManager: .makeForTesting())
    }

    override func tearDown() {
        storesManager = nil
        super.tearDown()
    }

    func test_selecting_and_deselecting_product_and_checking_its_state_works() {
        // Given
        let viewModel = ProductListViewModel(siteID: sampleSiteID, stores: storesManager)
        let sampleProduct1 = Product.fake().copy(productID: 1)
        XCTAssertFalse(viewModel.productIsSelected(sampleProduct1))

        // When
        viewModel.selectProduct(sampleProduct1)

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 1)
        XCTAssertTrue(viewModel.productIsSelected(sampleProduct1))

        // When
        viewModel.deselectProduct(sampleProduct1)

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 0)
        XCTAssertFalse(viewModel.productIsSelected(sampleProduct1))
    }

    func test_selecting_multiple_products_works() {
        // Given
        let viewModel = ProductListViewModel(siteID: sampleSiteID, stores: storesManager)
        let sampleProduct1 = Product.fake().copy(productID: 1)
        let sampleProduct2 = Product.fake().copy(productID: 2)
        let sampleProduct3 = Product.fake().copy(productID: 3)
        XCTAssertEqual(viewModel.selectedProductsCount, 0)

        // When
        viewModel.selectProduct(sampleProduct1)
        viewModel.selectProducts([sampleProduct2, sampleProduct3])

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 3)
        XCTAssertTrue(viewModel.productIsSelected(sampleProduct1))
        XCTAssertTrue(viewModel.productIsSelected(sampleProduct2))
        XCTAssertTrue(viewModel.productIsSelected(sampleProduct3))
    }

    func test_deselecting_not_selected_product_does_nothing() {
        // Given
        let viewModel = ProductListViewModel(siteID: sampleSiteID, stores: storesManager)
        let sampleProduct1 = Product.fake().copy(productID: 1)
        let sampleProduct2 = Product.fake().copy(productID: 2)
        XCTAssertEqual(viewModel.selectedProductsCount, 0)

        // When
        viewModel.deselectProduct(sampleProduct1)
        viewModel.selectProduct(sampleProduct2)

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 1)
        XCTAssertFalse(viewModel.productIsSelected(sampleProduct1))
        XCTAssertTrue(viewModel.productIsSelected(sampleProduct2))
    }

    func test_selecting_and_deselecting_product_twice_is_ignored() {
        // Given
        let viewModel = ProductListViewModel(siteID: sampleSiteID, stores: storesManager)
        let sampleProduct1 = Product.fake().copy(productID: 1)
        XCTAssertEqual(viewModel.selectedProductsCount, 0)

        // When
        viewModel.selectProduct(sampleProduct1)
        viewModel.selectProduct(sampleProduct1)

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 1)
        XCTAssertTrue(viewModel.productIsSelected(sampleProduct1))

        // When
        viewModel.deselectProduct(sampleProduct1)
        viewModel.deselectProduct(sampleProduct1)

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 0)
        XCTAssertFalse(viewModel.productIsSelected(sampleProduct1))
    }

    func test_deselectProduct_when_copy_differs_in_a_field_then_count_is_zero() {
        // Given
        let viewModel = ProductListViewModel(siteID: sampleSiteID, stores: storesManager)
        let product = Product.fake().copy(productID: 1, regularPrice: "10")
        viewModel.selectProduct(product)

        // When
        viewModel.deselectProduct(product.copy(regularPrice: "12"))

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 0, "Each tap fetches a fresh copy, so the title count must follow the ticked rows")
        XCTAssertFalse(viewModel.productIsSelected(product))
    }

    func test_selectProduct_when_changed_copy_of_selected_product_then_count_stays_one() {
        // Given
        let viewModel = ProductListViewModel(siteID: sampleSiteID, stores: storesManager)
        let product = Product.fake().copy(productID: 1, regularPrice: "10")
        viewModel.selectProduct(product)

        // When
        viewModel.selectProduct(product.copy(regularPrice: "12"))

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 1, "One product must not count twice in bulk update")
        XCTAssertTrue(viewModel.productIsSelected(product))
    }

    func test_updateSelectedProducts_when_product_changed_after_selection_then_sends_stored_values() throws {
        // Given
        let storage = MockStorageManager()
        let storedProduct = Product.fake().copy(siteID: sampleSiteID, productID: 1, name: "Edited", statusKey: "draft")
        insert([storedProduct], into: storage)
        let viewModel = makeViewModel(storage: storage)
        viewModel.selectProduct(storedProduct.copy(name: "Original"))
        var sentProducts: [Product] = []
        storesManager.whenReceivingAction(ofType: ProductAction.self) { action in
            if case let .updateProducts(_, products, completion) = action {
                sentProducts = products
                completion(.success(products))
            }
        }

        // When
        _ = waitFor { promise in
            viewModel.updateSelectedProducts(with: .published) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertEqual(sentProducts.map(\.name), ["Edited"], "The batch request sends every field, so a stale copy would undo the edit")
        XCTAssertEqual(sentProducts.map(\.statusKey), ["publish"])
    }

    func test_updateSelectedProducts_when_product_left_the_filtered_list_then_sends_stored_values() throws {
        // Given
        let storage = MockStorageManager()
        let storedProduct = Product.fake().copy(siteID: sampleSiteID, productID: 1, statusKey: "draft", regularPrice: "10")
        insert([storedProduct], into: storage)
        let publishedOnly = ResultsController<StorageProduct>(storageManager: storage,
                                                              matching: NSPredicate(format: "siteID == %lld AND statusKey == %@", sampleSiteID, "publish"),
                                                              sortOrder: .nameAscending)
        let viewModel = ProductListViewModel(siteID: sampleSiteID, stores: storesManager, storageManager: storage, resultsController: publishedOnly)
        viewModel.loadProducts()
        viewModel.selectProduct(storedProduct.copy(statusKey: "publish"))
        var sentProducts: [Product] = []
        storesManager.whenReceivingAction(ofType: ProductAction.self) { action in
            if case let .updateProducts(_, products, completion) = action {
                sentProducts = products
                completion(.success(products))
            }
        }

        // When
        _ = waitFor { promise in
            viewModel.updateSelectedProducts(with: "12") { result in
                promise(result)
            }
        }

        // Then
        XCTAssertEqual(sentProducts.map(\.statusKey), ["draft"], "An edit that moves the product out of the filtered list must not be undone")
        XCTAssertEqual(sentProducts.map(\.regularPrice), ["12"])
    }

    func test_updateSelectedProducts_when_selected_product_was_deleted_then_does_not_send_it() {
        // Given
        let viewModel = makeViewModel()
        viewModel.selectProduct(Product.fake().copy(siteID: sampleSiteID, productID: 1))
        var didSendUpdate = false
        storesManager.whenReceivingAction(ofType: ProductAction.self) { action in
            if case let .updateProducts(_, products, completion) = action {
                didSendUpdate = true
                completion(.success(products))
            }
        }

        // When
        let result = waitFor { promise in
            viewModel.updateSelectedProducts(with: .published) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertFalse(didSendUpdate, "A deleted product's old copy would set a status on a trashed product")
        XCTAssertTrue(result.isFailure)
    }

    func test_bulk_edit_bool_is_set_correctly() {
        // Given
        let viewModel = ProductListViewModel(siteID: sampleSiteID, stores: storesManager)
        let sampleProduct1 = Product.fake().copy(productID: 1)
        XCTAssertFalse(viewModel.bulkEditActionIsEnabled)

        // When
        viewModel.selectProduct(sampleProduct1)

        // Then
        XCTAssertTrue(viewModel.bulkEditActionIsEnabled)

        // When
        viewModel.deselectProduct(sampleProduct1)

        // Then
        XCTAssertFalse(viewModel.bulkEditActionIsEnabled)
    }

    func test_deselect_all_works_correctly() {
        // Given
        let viewModel = ProductListViewModel(siteID: sampleSiteID, stores: storesManager)
        let sampleProduct1 = Product.fake().copy(productID: 1)
        let sampleProduct2 = Product.fake().copy(productID: 2)

        viewModel.selectProduct(sampleProduct1)
        viewModel.selectProduct(sampleProduct2)
        XCTAssertEqual(viewModel.selectedProductsCount, 2)

        // When
        viewModel.deselectAll()

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 0)

        // When - Duplicated call
        viewModel.deselectAll()

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 0)
    }

    func test_variation_helpers_work_correctly() {
        // Given
        let sampleProduct1 = Product.fake().copy(productID: 1, productTypeKey: "simple")
        let sampleProduct2 = Product.fake().copy(productID: 2, productTypeKey: "variable")
        let viewModel = makeViewModel(storing: [sampleProduct1, sampleProduct2])

        // When
        viewModel.selectProduct(sampleProduct1)
        viewModel.selectProduct(sampleProduct2)

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 2)
        XCTAssertEqual(viewModel.selectedVariableProductsCount, 1)
        XCTAssertFalse(viewModel.onlyPriceIncompatibleProductsSelected)

        // When
        viewModel.deselectProduct(sampleProduct1)

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 1)
        XCTAssertEqual(viewModel.selectedVariableProductsCount, 1)
        XCTAssertTrue(viewModel.onlyPriceIncompatibleProductsSelected)
    }

    func test_product_type_helpers_work_correctly() {
        // Given

        // products compatible with bulk price update
        let sampleProduct1 = Product.fake().copy(productID: 1, productTypeKey: "simple")
        let sampleProduct2 = Product.fake().copy(productID: 2, productTypeKey: "affiliate")
        let sampleProduct3 = Product.fake().copy(productID: 3, productTypeKey: "custom-unknown")

        // products incompatible with bulk price update
        let sampleProduct4 = Product.fake().copy(productID: 4, productTypeKey: "variable")
        let sampleProduct5 = Product.fake().copy(productID: 5, productTypeKey: "grouped")
        let sampleProduct6 = Product.fake().copy(productID: 6, productTypeKey: "booking")
        let viewModel = makeViewModel(storing: [sampleProduct1, sampleProduct2, sampleProduct3, sampleProduct4, sampleProduct5, sampleProduct6])

        // When
        viewModel.selectProduct(sampleProduct1)
        viewModel.selectProduct(sampleProduct2)
        viewModel.selectProduct(sampleProduct3)
        viewModel.selectProduct(sampleProduct4)
        viewModel.selectProduct(sampleProduct5)
        viewModel.selectProduct(sampleProduct6)

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 6)
        XCTAssertEqual(viewModel.selectedPriceIncompatibleProductsCount, 3)
        XCTAssertFalse(viewModel.onlyPriceIncompatibleProductsSelected)

        // When
        viewModel.deselectProduct(sampleProduct1)
        viewModel.deselectProduct(sampleProduct2)
        viewModel.deselectProduct(sampleProduct3)

        // Then
        XCTAssertEqual(viewModel.selectedProductsCount, 3)
        XCTAssertEqual(viewModel.selectedPriceIncompatibleProductsCount, 3)
        XCTAssertTrue(viewModel.onlyPriceIncompatibleProductsSelected)
    }

    func test_common_status_works_correctly() {
        // Given
        let sampleProduct1 = Product.fake().copy(productID: 1, statusKey: "draft")
        let sampleProduct2 = Product.fake().copy(productID: 2, statusKey: "draft")
        let sampleProduct3 = Product.fake().copy(productID: 3, statusKey: "publish")
        let viewModel = makeViewModel(storing: [sampleProduct1, sampleProduct2, sampleProduct3])
        XCTAssertNil(viewModel.commonStatusForSelectedProducts)

        // When
        viewModel.selectProduct(sampleProduct1)
        viewModel.selectProduct(sampleProduct2)

        // Then
        XCTAssertEqual(viewModel.commonStatusForSelectedProducts, .draft)

        // When
        viewModel.selectProduct(sampleProduct3)

        // Then
        XCTAssertNil(viewModel.commonStatusForSelectedProducts)
    }

    func test_common_price_works_correctly() {
        // Given
        let sampleProduct1 = Product.fake().copy(productID: 1, regularPrice: "100")
        let sampleProduct2 = Product.fake().copy(productID: 2, regularPrice: "100")
        let sampleProduct3 = Product.fake().copy(productID: 3, regularPrice: "200")
        let viewModel = makeViewModel(storing: [sampleProduct1, sampleProduct2, sampleProduct3])
        XCTAssertEqual(viewModel.commonPriceForSelectedProducts, .none)

        // When
        viewModel.selectProduct(sampleProduct1)
        viewModel.selectProduct(sampleProduct2)

        // Then
        XCTAssertEqual(viewModel.commonPriceForSelectedProducts, .value("100"))

        // When
        viewModel.selectProduct(sampleProduct3)

        // Then
        XCTAssertEqual(viewModel.commonPriceForSelectedProducts, .mixed)
    }

    func test_updating_products_with_status_sets_correct_status() throws {
        // Given
        let sampleProduct1 = Product.fake().copy(productID: 1, statusKey: "draft")
        let sampleProduct2 = Product.fake().copy(productID: 2, statusKey: "draft")
        let sampleProduct3 = Product.fake().copy(productID: 3, statusKey: "publish")
        let viewModel = makeViewModel(storing: [sampleProduct1, sampleProduct2, sampleProduct3])

        storesManager.whenReceivingAction(ofType: ProductAction.self) { action in
            switch action {
            case let .updateProducts(_, products, completion):
                XCTAssertTrue(products.allSatisfy { $0.statusKey == "publish" })
                completion(.success(products))
            default:
                break
            }
        }

        // When
        viewModel.selectProduct(sampleProduct1)
        viewModel.selectProduct(sampleProduct2)
        viewModel.selectProduct(sampleProduct3)
        let result = waitFor { promise in
            viewModel.updateSelectedProducts(with: .published) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
    }

    func test_updating_products_with_price_sets_correct_price_and_filters_simple_products() throws {
        // Given
        let sampleProduct1 = Product.fake().copy(productID: 1, productTypeKey: "simple", regularPrice: "100")
        let sampleProduct2 = Product.fake().copy(productID: 2, productTypeKey: "affiliate", regularPrice: "200")
        let sampleProduct3 = Product.fake().copy(productID: 3, productTypeKey: "variable", regularPrice: "200")
        let viewModel = makeViewModel(storing: [sampleProduct1, sampleProduct2, sampleProduct3])

        storesManager.whenReceivingAction(ofType: ProductAction.self) { action in
            switch action {
            case let .updateProducts(_, products, completion):
                XCTAssertEqual(products.count, 2)
                XCTAssertTrue(products.allSatisfy { $0.regularPrice == "150" })
                completion(.success(products))
            default:
                break
            }
        }

        // When
        viewModel.selectProduct(sampleProduct1)
        viewModel.selectProduct(sampleProduct2)
        viewModel.selectProduct(sampleProduct3)
        let result = waitFor { promise in
            viewModel.updateSelectedProducts(with: "150") { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
    }

    func test_scanToUpdateInventoryButton_when_square_plugin_is_active_then_should_not_be_visible() {
        // Given
        let pluginsService = MockPluginsService()
        pluginsService.setMockPlugin(.wooSquare, systemPlugin: .fake().copy(
            siteID: sampleSiteID,
            plugin: "woocommerce-square/woocommerce-square.php",
            active: true
        ))

        let viewModel = ProductListViewModel(
            siteID: sampleSiteID,
            stores: storesManager,
            pluginsService: pluginsService
        )

        // When
        let result = waitFor { promise in
            viewModel.scanToUpdateInventoryButtonShouldBeVisible(isCameraAvailable: true) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertFalse(result)
    }

    func test_scanToUpdateInventoryButton_when_square_plugin_is_inactive_then_should_be_visible() {
        // Given
        let pluginsService = MockPluginsService()
        pluginsService.setMockPlugin(.wooSquare, systemPlugin: .fake().copy(
            siteID: sampleSiteID,
            plugin: "woocommerce-square/woocommerce-square.php",
            active: false
        ))

        let viewModel = ProductListViewModel(
            siteID: sampleSiteID,
            stores: storesManager,
            pluginsService: pluginsService
        )

        // When
        let result = waitFor { promise in
            viewModel.scanToUpdateInventoryButtonShouldBeVisible(isCameraAvailable: true) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result)
    }

    func test_scanToUpdateInventoryButton_when_square_plugin_is_not_installed_then_should_be_visible() {
        // Given
        let pluginsService = MockPluginsService()
        pluginsService.pluginsToReturnForLoadPluginInStorageByPlugin = [:]

        let viewModel = ProductListViewModel(
            siteID: sampleSiteID,
            stores: storesManager,
            pluginsService: pluginsService
        )

        // When
        let result = waitFor { promise in
            viewModel.scanToUpdateInventoryButtonShouldBeVisible(isCameraAvailable: true) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertTrue(result)
    }

    // MARK: Favorite products
    //
    func test_it_loads_favorite_products_on_init() {
        // Given
        let favoriteProductsUseCase = MockFavoriteProductsUseCase()
        let viewModel = ProductListViewModel(siteID: sampleSiteID,
                                             stores: storesManager,
                                             favoriteProductsUseCase: favoriteProductsUseCase)

        // Then
        waitUntil {
            favoriteProductsUseCase.favoriteProductIDsCalled == true
        }
    }

    func test_it_loads_and_sets_favorite_product_IDs_correctly() async {
        // Given
        let favoriteProductsUseCase = MockFavoriteProductsUseCase()
        let viewModel = ProductListViewModel(siteID: sampleSiteID,
                                             stores: storesManager,
                                             favoriteProductsUseCase: favoriteProductsUseCase)

        XCTAssertTrue(viewModel.favoriteProductIDs.isEmpty)

        // When
        let sampleProductIDs: [Int64] = [1, 2, 3]
        favoriteProductsUseCase.favoriteProductIDsValue = sampleProductIDs
        await viewModel.loadFavoriteProductIDs()

        // Then
        XCTAssertEqual(viewModel.favoriteProductIDs, sampleProductIDs)
    }

    // MARK: - Products settings

    func test_sortOrder_when_changed_then_persists_sort_with_current_filters_and_notifies() throws {
        // Given
        let viewModel = makeViewModel()
        viewModel.filters = makeFilters(stockStatus: .outOfStock, category: sampleCategory)
        waitUntil { self.productSyncs.isNotEmpty }
        upsertedSettings = []
        productSyncs = []

        // When
        viewModel.sortOrder = .dateDescending

        // Then
        XCTAssertEqual(productSyncs.map(\.sortOrder), [.dateDescending])
        let upserted = try XCTUnwrap(upsertedSettings.last)
        XCTAssertEqual(upsertedSettings.count, 1)
        XCTAssertEqual(upserted.sort, ProductsSortOrder.dateDescending.rawValue)
        XCTAssertEqual(upserted.stockStatus, .outOfStock, "Saving a new sort must not drop the saved filters")
        XCTAssertEqual(upserted.category, sampleCategory)
    }

    func test_sortOrder_when_set_to_same_value_then_does_not_persist_or_notify() {
        // Given
        let viewModel = makeViewModel()

        // When
        viewModel.sortOrder = .default

        // Then
        XCTAssertTrue(productSyncs.isEmpty, "Re-picking the current sort must not reset the list pages")
        XCTAssertTrue(upsertedSettings.isEmpty)
    }

    func test_filters_when_changed_then_persists_and_notifies_after_main_actor_hop() throws {
        // Given
        let viewModel = makeViewModel()
        let filters = makeFilters(stockStatus: .outOfStock, productStatus: .draft, category: sampleCategory, favorite: true)

        // When
        viewModel.filters = filters

        // Then
        XCTAssertTrue(productSyncs.isEmpty, "Restoring settings relies on `onDataReloaded` being sent before the filters side effects run")
        XCTAssertTrue(upsertedSettings.isEmpty)
        waitUntil { self.productSyncs.isNotEmpty }
        XCTAssertEqual(productSyncs.map(\.filters), [filters])
        let upserted = try XCTUnwrap(upsertedSettings.last)
        XCTAssertEqual(upserted.stockStatus, .outOfStock)
        XCTAssertEqual(upserted.productStatus, .draft)
        XCTAssertEqual(upserted.category, sampleCategory)
        XCTAssertTrue(upserted.favoriteProduct)
    }

    func test_filters_when_set_to_equal_value_then_does_not_persist_or_notify() async {
        // Given
        let viewModel = makeViewModel()

        // When
        viewModel.filters = FilterProductListViewModel.Filters()
        // Queued behind the didSet task on the main actor, so it runs once that task has finished.
        await Task { @MainActor in }.value

        // Then
        XCTAssertTrue(productSyncs.isEmpty, "Re-applying the current filters must not reset the list pages")
        XCTAssertTrue(upsertedSettings.isEmpty)
    }

    func test_syncLocalProductsSettings_when_settings_stored_then_restores_sort_and_filters_before_completion() {
        // Given
        let viewModel = makeViewModel()
        recordProductsSettings(loading: .success(storedSettings(sort: ProductsSortOrder.dateAscending.rawValue, stockStatus: .inStock)))

        // When
        let (result, sortOrder, filters, resyncedSortOrders) = waitFor { promise in
            viewModel.syncLocalProductsSettings { result in
                promise((result, viewModel.sortOrder, viewModel.filters, self.productSyncs.map(\.sortOrder)))
            }
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(sortOrder, .dateAscending)
        XCTAssertEqual(resyncedSortOrders, [.dateAscending], "The list must be re-sorted before it reports the settings as loaded")
        XCTAssertEqual(filters.stockStatus, .inStock)
        XCTAssertEqual(filters.numberOfActiveFilters, 1)
    }

    func test_syncLocalProductsSettings_when_stored_category_was_deleted_remotely_then_clears_category_and_notifies() {
        // Given
        let viewModel = makeViewModel()
        recordProductsSettings(loading: .success(storedSettings(category: sampleCategory)))
        stubCategorySync(result: .failure(ProductCategoryActionError.categoryDoesNotExistRemotely))

        // When
        viewModel.syncLocalProductsSettings { _ in }

        // Then
        waitUntil { self.productSyncs.isNotEmpty }
        XCTAssertNil(viewModel.filters.productCategory)
        XCTAssertEqual(productSyncs.map(\.filters), [makeFilters()], "Restored filters equal the defaults, so only the remote change reloads")
        XCTAssertEqual(upsertedSettings.count, 1)
        XCTAssertNil(upsertedSettings.first?.category, "A deleted category must not stay saved and pin the list to no results")
    }

    func test_syncLocalProductsSettings_when_stored_category_was_renamed_remotely_then_saves_and_applies_the_updated_category() {
        // Given
        let viewModel = makeViewModel()
        let category = ProductCategory.fake().copy(categoryID: 7, name: "Shoes")
        let renamedCategory = category.copy(name: "Sneakers")
        recordProductsSettings(loading: .success(storedSettings(category: category)))
        stubCategorySync(result: .success(renamedCategory))

        // When
        viewModel.syncLocalProductsSettings { _ in }

        // Then
        waitUntil { self.productSyncs.isNotEmpty }
        XCTAssertEqual(viewModel.filters.productCategory, renamedCategory, "The filter must show the category's current name")
        XCTAssertEqual(productSyncs.last?.filters.productCategory, renamedCategory)
        XCTAssertEqual(upsertedSettings.last?.category, renamedCategory, "The saved filter must not keep the old name")
    }

    func test_syncLocalProductsSettings_when_category_sync_fails_for_other_reasons_then_keeps_stored_category() {
        // Given
        let viewModel = makeViewModel()
        recordProductsSettings(loading: .success(storedSettings(category: sampleCategory)))
        stubCategorySync(result: .failure(NSError(domain: "network", code: 0)))

        // When
        let filters = waitFor { promise in
            viewModel.syncLocalProductsSettings { _ in
                promise(viewModel.filters)
            }
        }

        // Then
        XCTAssertEqual(filters.productCategory, sampleCategory, "Being offline must not drop the user's category filter")
    }

    func test_syncLocalProductsSettings_when_loading_fails_then_completes_with_failure_and_keeps_defaults() {
        // Given
        let viewModel = makeViewModel()
        recordProductsSettings(loading: .failure(NSError(domain: "storage", code: 0)))

        // When
        let result = waitFor { promise in
            viewModel.syncLocalProductsSettings { promise($0) }
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(viewModel.sortOrder, .default)
        XCTAssertEqual(viewModel.filters, FilterProductListViewModel.Filters())
        XCTAssertTrue(productSyncs.isEmpty)
        XCTAssertTrue(upsertedSettings.isEmpty)
    }

    // MARK: - Products data

    func test_products_when_storage_changes_after_load_then_lists_stored_products_in_local_order() {
        // Given
        let storage = MockStorageManager()
        insert(makeProducts(["B", "A"]), into: storage)
        let viewModel = makeViewModel(storage: storage)

        // When
        insert([Product.fake().copy(siteID: sampleSiteID, productID: 3, name: "C")], into: storage)

        // Then
        XCTAssertEqual(viewModel.products.map(\.name), ["A", "B", "C"], "The list must show what search or other flows store")
    }

    func test_loadProducts_when_view_model_is_created_then_reads_storage_only_once_products_load() {
        // Given
        let storage = MockStorageManager()
        insert(makeProducts(["A"]), into: storage)

        // When
        let viewModel = makeViewModel(storage: storage, loadProducts: false)

        // Then
        XCTAssertTrue(viewModel.products.isEmpty, "The view model is created at app launch, before Products is opened")

        // When
        viewModel.loadProducts()

        // Then
        XCTAssertEqual(viewModel.products.map(\.name), ["A"])
    }

    func test_sortOrder_when_changed_then_reorders_products() {
        // Given
        let storage = MockStorageManager()
        insert([
            Product.fake().copy(siteID: sampleSiteID, productID: 1, name: "A", date: Date(timeIntervalSince1970: 1)),
            Product.fake().copy(siteID: sampleSiteID, productID: 2, name: "B", date: Date(timeIntervalSince1970: 2))
        ], into: storage)
        let viewModel = makeViewModel(storage: storage)

        // When
        viewModel.sortOrder = .dateDescending

        // Then
        XCTAssertEqual(viewModel.products.map(\.productID), [2, 1])
    }

    func test_filters_when_favorite_filter_is_applied_then_lists_only_favorite_products() {
        // Given
        let storage = MockStorageManager()
        let favoriteProductsUseCase = MockFavoriteProductsUseCase()
        favoriteProductsUseCase.favoriteProductIDsValue = [2]
        let viewModel = makeViewModel(storage: storage, favoriteProductsUseCase: favoriteProductsUseCase)
        insert(makeProducts(["A", "B"]), into: storage)

        // When
        viewModel.filters = makeFilters(favorite: true)

        // Then
        waitUntil { viewModel.products.map(\.productID) == [2] }
    }

    func test_refresh_when_favorites_changed_and_sync_fails_then_lists_only_current_favorites() throws {
        // Given
        let storage = MockStorageManager()
        let favoriteProductsUseCase = MockFavoriteProductsUseCase()
        favoriteProductsUseCase.favoriteProductIDsValue = [1, 2]
        let viewModel = makeViewModel(storage: storage, favoriteProductsUseCase: favoriteProductsUseCase)
        insert(makeProducts(["A", "B"]), into: storage)
        viewModel.filters = makeFilters(favorite: true)
        waitUntil { viewModel.products.map(\.productID) == [1, 2] }

        // When
        favoriteProductsUseCase.favoriteProductIDsValue = [2]
        waitForExpectation { expectation in
            Task {
                await viewModel.refresh {}
                expectation.fulfill()
            }
        }
        try XCTUnwrap(productSyncs.last).onCompletion(.failure(NSError(domain: "network", code: 0)))

        // Then
        XCTAssertEqual(viewModel.products.map(\.productID), [2], "Rows must match the products that taps resolve against")
    }

    func test_product_when_displayed_row_is_stale_then_returns_the_product_with_the_requested_ID() {
        // Given
        let storage = MockStorageManager()
        insert(makeProducts(["A", "B"]), into: storage)
        let viewModel = makeViewModel(storage: storage)

        // When
        let matchingRow = viewModel.product(withID: 1, at: 0)
        let reorderedRow = viewModel.product(withID: 2, at: 0)
        let removedRow = viewModel.product(withID: 2, at: 5)

        // Then
        XCTAssertEqual(matchingRow?.productID, 1)
        XCTAssertEqual(reorderedRow?.productID, 2, "Storage can reorder before the table reloads, so a tap must not open another product")
        XCTAssertEqual(removedRow?.productID, 2)
    }

    func test_sync_when_sort_and_filters_are_set_then_requests_them_with_favorite_product_IDs() throws {
        // Given
        let favoriteProductsUseCase = MockFavoriteProductsUseCase()
        favoriteProductsUseCase.favoriteProductIDsValue = [5]
        let viewModel = makeViewModel(favoriteProductsUseCase: favoriteProductsUseCase)

        // When
        viewModel.sortOrder = .dateAscending
        viewModel.filters = makeFilters(stockStatus: .inStock, category: sampleCategory, favorite: true)

        // Then
        waitUntil { self.productSyncs.count == 2 }
        let sync = try XCTUnwrap(productSyncs.last)
        XCTAssertEqual(sync.pageNumber, 1)
        XCTAssertEqual(sync.sortOrder, .dateAscending)
        XCTAssertEqual(sync.stockStatus, .inStock)
        XCTAssertEqual(sync.productCategory, sampleCategory)
        XCTAssertEqual(sync.productIDs, [5], "The favorites filter is applied remotely by product IDs")
    }

    func test_sync_when_request_fails_then_sets_dataLoadingError_until_the_next_sync() throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let viewModel = makeViewModel(analytics: WooAnalytics(analyticsProvider: analyticsProvider))

        // When
        viewModel.sync(pageNumber: 1, pageSize: 25, reason: nil, onCompletion: nil)
        XCTAssertEqual(viewModel.syncState, .syncing(pageNumber: 1))
        try XCTUnwrap(productSyncs.last).onCompletion(.failure(NSError(domain: "network", code: 0)))

        // Then
        XCTAssertNotNil(viewModel.dataLoadingError, "The error banner is shown from this error")
        XCTAssertEqual(viewModel.syncState, .idle)
        XCTAssertEqual(analyticsProvider.receivedEvents, ["product_list_load_error"])

        // When
        viewModel.sync(pageNumber: 1, pageSize: 25, reason: nil, onCompletion: nil)

        // Then
        XCTAssertNil(viewModel.dataLoadingError, "Retrying hides the error banner")
    }

    func test_sync_when_next_page_sorts_before_loaded_products_by_name_then_lists_it_after_them() throws {
        // Given
        let storage = MockStorageManager()
        let viewModel = makeViewModel(storage: storage)
        try loadPage(1, [Product.fake().copy(siteID: sampleSiteID, productID: 1, name: "B")], viewModel: viewModel, storage: storage)

        // When
        try loadPage(2, [Product.fake().copy(siteID: sampleSiteID, productID: 2, name: "A")], viewModel: viewModel, storage: storage)

        // Then
        XCTAssertEqual(viewModel.products.map(\.name), ["B", "A"], "The store's collation can sort a later page before the loaded products")
        XCTAssertNil(viewModel.syncingPageNumber)
    }

    func test_sync_when_next_page_sorts_before_loaded_products_by_date_then_lists_it_before_them() throws {
        // Given
        let storage = MockStorageManager()
        let viewModel = makeViewModel(storage: storage)
        viewModel.sortOrder = .dateAscending
        try loadPage(1, [Product.fake().copy(siteID: sampleSiteID, productID: 1, name: "B", date: Date(timeIntervalSince1970: 2))],
                     viewModel: viewModel, storage: storage)

        // When
        try loadPage(2, [Product.fake().copy(siteID: sampleSiteID, productID: 2, name: "A", date: Date(timeIntervalSince1970: 1))],
                     viewModel: viewModel, storage: storage)

        // Then
        XCTAssertEqual(viewModel.products.map(\.name), ["A", "B"], "Dates sort the same in the store and on the device")
    }

    func test_sync_when_first_page_succeeds_after_later_pages_then_publishes_products_in_local_order() throws {
        // Given
        let storage = MockStorageManager()
        let viewModel = makeViewModel(storage: storage)
        try loadPage(1, [Product.fake().copy(siteID: sampleSiteID, productID: 1, name: "B")], viewModel: viewModel, storage: storage)
        try loadPage(2, [Product.fake().copy(siteID: sampleSiteID, productID: 2, name: "A")], viewModel: viewModel, storage: storage)

        // When
        try loadPage(1, [], viewModel: viewModel, storage: storage)

        // Then
        XCTAssertEqual(viewModel.products.map(\.name), ["A", "B"], "The first page replaces the stored products, so earlier pages no longer apply")
    }

    func test_sync_when_first_page_succeeds_without_changing_the_order_then_does_not_publish_products() throws {
        // Given
        let storage = MockStorageManager()
        let viewModel = makeViewModel(storage: storage)
        try loadPage(1, makeProducts(["A", "B"]), viewModel: viewModel, storage: storage)
        var publishedProducts: [[ProductListItem]] = []
        let subscription = viewModel.$products.dropFirst().sink { publishedProducts.append($0) }

        // When
        try loadPage(1, [], viewModel: viewModel, storage: storage)

        // Then
        XCTAssertTrue(publishedProducts.isEmpty, "Reloading unchanged rows would reset the table during a refresh")
        subscription.cancel()
    }

    func test_reloadFavoriteProductsIfNeeded_when_favorite_filter_is_on_and_IDs_changed_then_resyncs_with_new_IDs() throws {
        // Given
        let favoriteProductsUseCase = MockFavoriteProductsUseCase()
        favoriteProductsUseCase.favoriteProductIDsValue = [5]
        let viewModel = makeViewModel(favoriteProductsUseCase: favoriteProductsUseCase)
        viewModel.filters = makeFilters(favorite: true)
        waitUntil { self.productSyncs.count == 1 }

        // When
        favoriteProductsUseCase.favoriteProductIDsValue = [9]
        reloadFavoriteProducts(viewModel)

        // Then
        XCTAssertEqual(productSyncs.map(\.productIDs), [[5], [9]])

        // When
        reloadFavoriteProducts(viewModel)

        // Then
        XCTAssertEqual(productSyncs.count, 2, "Unchanged favorites must not reset the list pages")
    }

    func test_reloadFavoriteProductsIfNeeded_when_favorite_filter_is_off_then_does_not_resync() {
        // Given
        let favoriteProductsUseCase = MockFavoriteProductsUseCase()
        let viewModel = makeViewModel(favoriteProductsUseCase: favoriteProductsUseCase)

        // When
        favoriteProductsUseCase.favoriteProductIDsValue = [9]
        reloadFavoriteProducts(viewModel)

        // Then
        XCTAssertTrue(productSyncs.isEmpty)
    }
}

private extension ProductListViewModelTests {
    struct UpsertedSettings {
        let sort: String?
        let stockStatus: ProductStockStatus?
        let productStatus: ProductStatus?
        let category: ProductCategory?
        let favoriteProduct: Bool
    }

    struct ProductSync {
        let pageNumber: Int
        let stockStatus: ProductStockStatus?
        let productCategory: ProductCategory?
        let sortOrder: ProductsSortOrder
        let filters: FilterProductListViewModel.Filters
        let productIDs: [Int64]
        let onCompletion: (Result<Bool, Error>) -> Void
    }

    func makeViewModel(storage: MockStorageManager = MockStorageManager(),
                       favoriteProductsUseCase: MockFavoriteProductsUseCase = MockFavoriteProductsUseCase(),
                       analytics: Analytics = WooAnalytics(analyticsProvider: MockAnalyticsProvider()),
                       loadProducts: Bool = true) -> ProductListViewModel {
        let resultsController = ResultsController<StorageProduct>(storageManager: storage,
                                                                  matching: NSPredicate(format: "siteID == %lld", sampleSiteID),
                                                                  sortOrder: .nameAscending)
        let viewModel = ProductListViewModel(siteID: sampleSiteID,
                                             stores: storesManager,
                                             analytics: analytics,
                                             favoriteProductsUseCase: favoriteProductsUseCase,
                                             storageManager: storage,
                                             resultsController: resultsController)
        recordProductsSettings()
        recordProductSyncs(of: viewModel)
        if loadProducts {
            viewModel.loadProducts()
        }
        return viewModel
    }

    /// Selection is read back from storage, so the products are stored for the sample site.
    func makeViewModel(storing products: [Product]) -> ProductListViewModel {
        let storage = MockStorageManager()
        insert(products.map { $0.copy(siteID: sampleSiteID) }, into: storage)
        return makeViewModel(storage: storage)
    }

    /// Counts each set argument as an active filter, like the filter screen.
    func makeFilters(stockStatus: ProductStockStatus? = nil,
                     productStatus: ProductStatus? = nil,
                     category: ProductCategory? = nil,
                     favorite: Bool = false) -> FilterProductListViewModel.Filters {
        let numberOfActiveFilters = [stockStatus != nil, productStatus != nil, category != nil, favorite].filter { $0 }.count
        return FilterProductListViewModel.Filters(stockStatus: stockStatus,
                                                  productStatus: productStatus,
                                                  promotableProductType: nil,
                                                  productCategory: category,
                                                  favoriteProduct: favorite ? FavoriteProductsFilter() : nil,
                                                  numberOfActiveFilters: numberOfActiveFilters)
    }

    func makeProducts(_ names: [String]) -> [Product] {
        names.enumerated().map { index, name in
            Product.fake().copy(siteID: sampleSiteID, productID: Int64(index + 1), name: name)
        }
    }

    /// `MockStorageManager` saves synchronously on the main queue.
    func insert(_ products: [Product], into storageManager: MockStorageManager) {
        storageManager.performAndSave({ storage in
            for product in products {
                storage.insertNewObject(ofType: StorageProduct.self).update(with: product)
            }
        }, completion: nil, on: .main)
    }

    func recordProductSyncs(of viewModel: ProductListViewModel) {
        storesManager.whenReceivingAction(ofType: ProductAction.self) { [weak self, weak viewModel] action in
            guard let viewModel,
                  case let .synchronizeProducts(_, pageNumber, _, stockStatus, _, _, productCategory, sortOrder, productIDs, _, _, onCompletion) = action else {
                return
            }
            self?.productSyncs.append(.init(pageNumber: pageNumber,
                                            stockStatus: stockStatus,
                                            productCategory: productCategory,
                                            sortOrder: sortOrder,
                                            filters: viewModel.filters,
                                            productIDs: productIDs,
                                            onCompletion: onCompletion))
        }
    }

    /// Stores the page while it syncs and then completes it, like `ProductStore` does.
    func loadPage(_ pageNumber: Int, _ products: [Product], viewModel: ProductListViewModel, storage: MockStorageManager) throws {
        viewModel.sync(pageNumber: pageNumber, pageSize: 25, reason: nil, onCompletion: nil)
        insert(products, into: storage)
        try XCTUnwrap(productSyncs.last).onCompletion(.success(true))
    }

    func reloadFavoriteProducts(_ viewModel: ProductListViewModel) {
        waitForExpectation { expectation in
            Task {
                await viewModel.reloadFavoriteProductsIfNeeded()
                expectation.fulfill()
            }
        }
    }

    func recordProductsSettings(loading loadResult: Result<StoredProductSettings.Setting, Error>? = nil) {
        storesManager.whenReceivingAction(ofType: AppSettingsAction.self) { [weak self] action in
            switch action {
            case let .upsertProductsSettings(_, sort, stockStatus, productStatus, _, category, favoriteProduct, onCompletion):
                self?.upsertedSettings.append(.init(sort: sort,
                                                    stockStatus: stockStatus,
                                                    productStatus: productStatus,
                                                    category: category,
                                                    favoriteProduct: favoriteProduct))
                onCompletion(nil)
            case let .loadProductsSettings(_, onCompletion):
                if let loadResult {
                    onCompletion(loadResult)
                }
            default:
                break
            }
        }
    }

    func stubCategorySync(result: Result<ProductCategory, Error>) {
        storesManager.whenReceivingAction(ofType: ProductCategoryAction.self) { action in
            if case let .synchronizeProductCategory(_, _, onCompletion) = action {
                onCompletion(result)
            }
        }
    }

    func storedSettings(sort: String? = nil,
                        stockStatus: ProductStockStatus? = nil,
                        category: ProductCategory? = nil) -> StoredProductSettings.Setting {
        StoredProductSettings.Setting(siteID: sampleSiteID,
                                      sort: sort,
                                      stockStatusFilter: stockStatus,
                                      productStatusFilter: nil,
                                      productTypeFilter: nil,
                                      productCategoryFilter: category,
                                      favoriteProduct: false)
    }
}
