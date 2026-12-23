import Combine
import XCTest
@testable import WooCommerce
@testable import Yosemite

@MainActor
final class ProductInventorySettingsViewModel_VariationTests: XCTestCase {
    typealias Section = ProductInventorySettingsViewController.Section

    private var cancellable: AnyCancellable?

    override func tearDown() async throws {
        cancellable = nil
        try await super.tearDown()
    }

    // MARK: - Initialization

    func testReadonlyValuesAreAsExpectedAfterInitializingAProductVariationWithManageStockEnabled() {
        // Arrange
        let sku = "134"
        let productVariation = MockProductVariation().productVariation()
            .copy(sku: sku, manageStock: true, stockQuantity: 12, backordersKey: ProductBackordersSetting.allowed.rawValue)
        let model = EditableProductVariationModel(productVariation: productVariation)

        // Act
        let viewModel = ProductInventorySettingsViewModel(formType: .inventory, productModel: model)
        var sections: [Section] = []
        cancellable = viewModel.sections.sink { sectionsValue in
            sections = sectionsValue
        }

        // Assert
        let expectedSections: [Section] = [
            .init(rows: [.sku]),
            .init(rows: [.globalUniqueIdentifier]),
            .init(rows: [.manageStock, .stockQuantity, .backorders])
        ]
        XCTAssertEqual(sections, expectedSections)
        XCTAssertEqual(viewModel.sku, sku)
        XCTAssertTrue(viewModel.manageStockEnabled)
        XCTAssertEqual(viewModel.soldIndividually, nil)
        XCTAssertEqual(viewModel.stockQuantity, 12)
        XCTAssertEqual(viewModel.backordersSetting, .allowed)
        XCTAssertTrue(viewModel.isStockStatusEnabled)
    }

    func testReadonlyValuesAreAsExpectedAfterInitializingAProductVariationWithManageStockDisabled() {
        // Arrange
        let sku = "134"
        let productVariation = MockProductVariation().productVariation()
            .copy(sku: sku, manageStock: false, stockStatus: .onBackOrder)
        let model = EditableProductVariationModel(productVariation: productVariation)

        // Act
        let viewModel = ProductInventorySettingsViewModel(formType: .inventory, productModel: model)
        var sections: [Section] = []
        cancellable = viewModel.sections.sink { sectionsValue in
            sections = sectionsValue
        }

        // Assert
        let expectedSections: [Section] = [
            .init(rows: [.sku]),
            .init(rows: [.globalUniqueIdentifier]),
            .init(rows: [.manageStock, .stockStatus])
        ]
        XCTAssertEqual(sections, expectedSections)
        XCTAssertEqual(viewModel.sku, sku)
        XCTAssertFalse(viewModel.manageStockEnabled)
        XCTAssertEqual(viewModel.soldIndividually, nil)
        XCTAssertEqual(viewModel.stockStatus, .onBackOrder)
        XCTAssertTrue(viewModel.isStockStatusEnabled)
    }
}
