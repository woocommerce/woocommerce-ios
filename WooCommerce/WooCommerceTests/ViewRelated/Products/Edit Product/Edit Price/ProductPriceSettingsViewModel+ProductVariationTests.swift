import XCTest
@testable import WooCommerce
@testable import Yosemite

final class ProductPriceSettingsViewModel_ProductVariationTests: XCTestCase {
    // MARK: - Sections (where logic changes between `Product` and `ProductVariation`

    private typealias Section = ProductPriceSettingsViewModel.Section

    func test_unpriced_variation_when_inherited_tax_class_is_unresolved_then_only_price_edits_are_unsaved() {
        // Given
        let mockStores = MockTaxClassStoresManager(missingTaxClass: nil, sessionManager: SessionManager.testingInstance)
        let originalStores = ServiceLocator.stores
        ServiceLocator.setStores(mockStores)
        defer { ServiceLocator.setStores(originalStores) }
        let variation = MockProductVariation().productVariation().copy(regularPrice: "", taxClass: "parent")
        let viewModel = ProductPriceSettingsViewModel(product: EditableProductVariationModel(productVariation: variation))

        // When
        waitFor { promise in
            viewModel.retrieveProductTaxClass { promise(()) }
        }

        // Then
        XCTAssertEqual(viewModel.taxClass?.slug, "parent")
        XCTAssertFalse(viewModel.hasUnsavedChanges())

        // When
        viewModel.handleRegularPriceChange("12")

        // Then
        XCTAssertTrue(viewModel.hasUnsavedChanges())
    }

    func test_unpriced_variation_when_tax_settings_are_missing_then_editor_has_no_unsaved_changes() {
        // Given
        let variation = MockProductVariation().productVariation().copy(regularPrice: nil, taxStatusKey: "", taxClass: nil)

        // When
        let viewModel = ProductPriceSettingsViewModel(product: EditableProductVariationModel(productVariation: variation))

        // Then
        XCTAssertFalse(viewModel.hasUnsavedChanges())
    }

    func testInitialSectionsWithoutSaleDates() {
        // Arrange
        let saleStartDate: Date? = nil
        let saleEndDate: Date? = nil
        let productVariation = MockProductVariation().productVariation().copy(dateOnSaleStart: saleStartDate, dateOnSaleEnd: saleEndDate)
        let model = EditableProductVariationModel(productVariation: productVariation)
        let viewModel = ProductPriceSettingsViewModel(product: model)

        // Act
        let sections = viewModel.sections

        // Assert
        let initialSections: [Section] = [
            Section(title: ProductPriceSettingsViewModel.Strings.priceSectionTitle, rows: [.price]),
            Section(title: ProductPriceSettingsViewModel.Strings.saleSectionTitle, rows: [.salePrice, .scheduleSale]),
        ]
        XCTAssertEqual(sections, initialSections)
    }

    func test_price_section_contains_subscription_rows_if_variation_is_subscription_type() {
        // Arrange
        let saleStartDate: Date? = nil
        let saleEndDate: Date? = nil
        let productVariation = MockProductVariation().productVariation().copy(
            dateOnSaleStart: saleStartDate,
            dateOnSaleEnd: saleEndDate,
            subscription: .fake()
        )
        let model = EditableProductVariationModel(productVariation: productVariation,
                                                  parentProductType: .variableSubscription,
                                                  allAttributes: [],
                                                  parentProductSKU: nil,
                                                  parentProductDisablesQuantityRules: nil)
        let viewModel = ProductPriceSettingsViewModel(product: model)

        // Act
        let sections = viewModel.sections

        // Assert
        let initialSections: [Section] = [
            Section(title: ProductPriceSettingsViewModel.Strings.priceSectionTitle, rows: [.price, .subscriptionPeriod, .subscriptionSignupFee]),
            Section(title: ProductPriceSettingsViewModel.Strings.saleSectionTitle, rows: [.salePrice, .scheduleSale]),
        ]
        XCTAssertEqual(sections, initialSections)
    }

    func test_price_section_excludes_subscription_rows_if_variation_parent_is_not_subscription_type() {
        // Arrange
        // A variation of a non-subscription variable product can retain `_subscription_*` metadata;
        // the price editor must not surface subscription rows for it.
        let productVariation = MockProductVariation().productVariation().copy(
            dateOnSaleStart: nil,
            dateOnSaleEnd: nil,
            subscription: .fake()
        )
        let model = EditableProductVariationModel(productVariation: productVariation,
                                                  parentProductType: .variable,
                                                  allAttributes: [],
                                                  parentProductSKU: nil,
                                                  parentProductDisablesQuantityRules: nil)
        let viewModel = ProductPriceSettingsViewModel(product: model)

        // Act
        let sections = viewModel.sections

        // Assert
        XCTAssertEqual(sections.first, Section(title: ProductPriceSettingsViewModel.Strings.priceSectionTitle, rows: [.price]))
    }

    func testTappingScheduleSaleToRowTogglesPickerRowInSalesSection() {
        // Arrange
        let saleStartDate: Date? = nil
        let saleEndDate = Date()
        let productVariation = MockProductVariation().productVariation().copy(dateOnSaleStart: saleStartDate, dateOnSaleEnd: saleEndDate)
        let model = EditableProductVariationModel(productVariation: productVariation)
        let viewModel = ProductPriceSettingsViewModel(product: model)
        let initialSections: [Section] = [
            Section(title: ProductPriceSettingsViewModel.Strings.priceSectionTitle, rows: [.price]),
            Section(title: ProductPriceSettingsViewModel.Strings.saleSectionTitle,
                    rows: [.salePrice, .scheduleSale, .scheduleSaleFrom, .scheduleSaleTo, .removeSaleTo]),
        ]
        XCTAssertEqual(viewModel.sections, initialSections)

        // Act
        viewModel.didTapScheduleSaleToRow()
        let sectionsAfterTheFirstTap = viewModel.sections
        viewModel.didTapScheduleSaleToRow()
        let sectionsAfterTheSecondTap = viewModel.sections

        // Assert
        XCTAssertEqual(sectionsAfterTheFirstTap, [
            Section(title: ProductPriceSettingsViewModel.Strings.priceSectionTitle, rows: [.price]),
            Section(title: ProductPriceSettingsViewModel.Strings.saleSectionTitle,
                    rows: [.salePrice, .scheduleSale, .scheduleSaleFrom, .scheduleSaleTo, .datePickerSaleTo, .removeSaleTo]),
        ])
        XCTAssertEqual(sectionsAfterTheSecondTap, initialSections)
    }

    func testRemovingSaleEndDateDeletesRemoveSaleToRow() {
        // Arrange
        let saleStartDate: Date? = nil
        let saleEndDate = Date()
        let productVariation = MockProductVariation().productVariation().copy(dateOnSaleStart: saleStartDate, dateOnSaleEnd: saleEndDate)
        let model = EditableProductVariationModel(productVariation: productVariation)
        let viewModel = ProductPriceSettingsViewModel(product: model)
        let initialSections: [Section] = [
            Section(title: ProductPriceSettingsViewModel.Strings.priceSectionTitle, rows: [.price]),
            Section(title: ProductPriceSettingsViewModel.Strings.saleSectionTitle,
                    rows: [.salePrice, .scheduleSale, .scheduleSaleFrom, .scheduleSaleTo, .removeSaleTo]),
        ]
        XCTAssertEqual(viewModel.sections, initialSections)

        // Act
        viewModel.handleSaleEndDateChange(nil)

        // Assert
        XCTAssertEqual(viewModel.sections, [
            Section(title: ProductPriceSettingsViewModel.Strings.priceSectionTitle, rows: [.price]),
            Section(title: ProductPriceSettingsViewModel.Strings.saleSectionTitle, rows: [.salePrice, .scheduleSale, .scheduleSaleFrom, .scheduleSaleTo]),
        ])
    }
}
