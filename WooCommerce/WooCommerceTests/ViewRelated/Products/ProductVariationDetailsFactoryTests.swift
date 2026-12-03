import XCTest
import Yosemite
import Fakes
import SwiftUI
import WooFoundation
@testable import WooCommerce

@MainActor
final class ProductVariationDetailsFactoryTests: XCTestCase {
    func test_factory_creates_product_variation_form() throws {
        // Arrange
        let productVariation = MockProductVariation().productVariation()
        let parentProduct = Product.fake()

        // Action
        let viewController = waitFor { promise in
            ProductVariationDetailsFactory.productVariationDetails(productVariation: productVariation,
                                                                   parentProduct: parentProduct,
                                                                   presentationStyle: .navigationStack,
                                                                   forceReadOnly: false) { viewController in
                                                    promise(viewController)
            }
        }

        // Assert
        XCTAssertTrue(viewController is ProductFormViewController<ProductVariationFormViewModel>)
    }

    func test_factory_names_the_variation_only_from_attributes_used_for_variations() throws {
        // Given
        let productVariation = ProductVariation.fake().copy(attributes: [.init(id: 1, name: "Color", option: "Red")])
        let parentProduct = Product.fake().copy(attributes: [
            ProductAttribute.fake().copy(attributeID: 1, name: "Color", variation: true, options: ["Red", "Blue"]),
            ProductAttribute.fake().copy(attributeID: 0, name: "Material", variation: false, options: ["Cotton"])
        ])

        // When
        let viewController = waitFor { promise in
            ProductVariationDetailsFactory.productVariationDetails(productVariation: productVariation,
                                                                   parentProduct: parentProduct,
                                                                   presentationStyle: .navigationStack,
                                                                   forceReadOnly: false) { viewController in
                                                    promise(viewController)
            }
        }
        viewController.loadViewIfNeeded()

        // Then
        XCTAssertEqual(viewController.navigationItem.backButtonTitle, "Red")
    }

    func test_factory_selects_renderer_for_explicit_form_types() throws {
        let featureFlagService = MockFeatureFlagService()
        let formTypes: [ProductFormType] = [.edit, .readonly, .add]

        for isFlagEnabled in [true, false] {
            for formType in formTypes {
                // Given
                featureFlagService.isFeatureFlagEnabledReturnValue[.storeDesignSystem] = isFlagEnabled

                // When
                let controller = try makeViewController(formType: formType, featureFlagService: featureFlagService)
                controller.loadViewIfNeeded()

                // Then
                XCTAssertEqual(renderer(in: controller) != nil, isFlagEnabled && formType != .add,
                               "Form type \(formType), flag enabled \(isFlagEnabled)")
            }
        }
    }

    func test_factory_selects_renderer_and_preserves_read_only_mode_for_contained_variations() throws {
        let featureFlagService = MockFeatureFlagService()
        let variation = ProductVariation.fake().copy(status: .published, regularPrice: "",
                                                     minAllowedQuantity: "2", overrideProductQuantities: true)
        let parent = Product.fake().copy(combineVariationQuantities: false)
        let container = UIViewController()

        for isFlagEnabled in [true, false] {
            // Given
            featureFlagService.isFeatureFlagEnabledReturnValue[.storeDesignSystem] = isFlagEnabled

            // When
            let controller = waitFor { promise in
                ProductVariationDetailsFactory.productVariationDetails(productVariation: variation,
                                                                       parentProduct: parent,
                                                                       presentationStyle: .contained(containerViewController: { container }),
                                                                       forceReadOnly: true,
                                                                       productImageUploader: MockProductImageUploader(),
                                                                       featureFlagService: featureFlagService) { promise($0) }
            }
            controller.loadViewIfNeeded()

            // Then
            XCTAssertEqual(renderer(in: controller) != nil, isFlagEnabled)
            XCTAssertFalse(container.navigationItem.rightBarButtonItems?.contains { $0.accessibilityIdentifier == "save-product-button" } ?? false)
            if isFlagEnabled {
                let store = try XCTUnwrap(renderer(in: controller))
                let status = try statusRow(in: store)
                let quantityRules = try XCTUnwrap(store.settingsRows.first { $0.id == "quantity-rules" })
                XCTAssertTrue(status.isSwitchOn)
                XCTAssertFalse(status.isActionable)
                XCTAssertFalse(quantityRules.isActionable)
                XCTAssertFalse(try XCTUnwrap(store.settingsRows.first { $0.id == "no-price-warning" }).isActionable)
                XCTAssertTrue(store.moreDetailsActions.isEmpty)
            }
        }
    }

    func test_toggling_unpriced_variation_rebuilds_warning_and_save_state() throws {
        // Given
        let featureFlagService = MockFeatureFlagService()
        featureFlagService.isFeatureFlagEnabledReturnValue[.storeDesignSystem] = true
        let variation = ProductVariation.fake().copy(status: .published, regularPrice: "")
        let controller = try makeViewController(productVariation: variation, featureFlagService: featureFlagService)
        controller.loadViewIfNeeded()
        let store = try XCTUnwrap(renderer(in: controller))
        XCTAssertTrue(try statusRow(in: store).isActionable)
        XCTAssertTrue(store.settingsRows.contains { $0.id == "no-price-warning" })

        // When
        store.onInlineAction(.statusChanged(false))

        // Then
        XCTAssertFalse(try statusRow(in: store).isSwitchOn)
        XCTAssertFalse(store.settingsRows.contains { $0.id == "no-price-warning" })
        XCTAssertTrue(controller.navigationItem.rightBarButtonItems?.contains { $0.accessibilityIdentifier == "save-product-button" } ?? false)

        // When
        store.onInlineAction(.statusChanged(true))

        // Then
        XCTAssertTrue(try statusRow(in: store).isSwitchOn)
        XCTAssertTrue(store.settingsRows.contains { $0.id == "no-price-warning" })
        XCTAssertFalse(controller.navigationItem.rightBarButtonItems?.contains { $0.accessibilityIdentifier == "save-product-button" } ?? false)
    }

    func test_factory_configures_requested_form_type_event_logger_and_injected_dependencies() throws {
        // Given
        let productVariation = ProductVariation.fake()
        let parentProduct = Product.fake()
        let eventLogger = MockProductFormEventLogger()
        let currencySettings = CurrencySettings(currencyCode: .EUR,
                                                currencyPosition: .right,
                                                thousandSeparator: ",",
                                                decimalSeparator: ".",
                                                numberOfDecimals: 2)
        let productImageUploader = MockProductImageUploader()

        // When
        let viewController = try makeViewController(productVariation: productVariation,
                                                    parentProduct: parentProduct,
                                                    formType: .readonly,
                                                    eventLogger: eventLogger,
                                                    currencySettings: currencySettings,
                                                    productImageUploader: productImageUploader)
        let productForm = try XCTUnwrap(viewController as? ProductFormViewController<ProductVariationFormViewModel>)
        let viewModel: ProductVariationFormViewModel = try XCTUnwrap(property(named: "viewModel", in: productForm))
        let injectedEventLogger: MockProductFormEventLogger = try XCTUnwrap(property(named: "eventLogger", in: productForm))
        let injectedUploader: MockProductImageUploader = try XCTUnwrap(property(named: "productImageUploader", in: productForm))
        let currency: String = try XCTUnwrap(property(named: "currency", in: productForm))

        // Then
        guard case .readonly = viewModel.formType else {
            return XCTFail("Expected a read-only variation form")
        }
        XCTAssertTrue(injectedEventLogger === eventLogger)
        XCTAssertTrue(injectedUploader === productImageUploader)
        XCTAssertEqual(currency, currencySettings.symbol(from: currencySettings.currencyCode))
    }

    func test_factory_forwards_variation_deletion_callback() throws {
        // Given
        let productVariation = ProductVariation.fake().copy(productVariationID: 123)
        var deletedVariation: ProductVariation?

        // When
        let viewController = try makeViewController(productVariation: productVariation,
                                                    onVariationDeletion: { variation in
                                                        deletedVariation = variation
                                                    })
        let productForm = try XCTUnwrap(viewController as? ProductFormViewController<ProductVariationFormViewModel>)
        let viewModel: ProductVariationFormViewModel = try XCTUnwrap(property(named: "viewModel", in: productForm))
        viewModel.onVariationDeletion?(productVariation)

        // Then
        XCTAssertEqual(deletedVariation?.productVariationID, productVariation.productVariationID)
    }

    private func makeViewController(productVariation: ProductVariation = .fake(),
                                    parentProduct: Product = .fake(),
                                    formType: ProductFormType = .edit,
                                    eventLogger: ProductFormEventLoggerProtocol = MockProductFormEventLogger(),
                                    currencySettings: CurrencySettings = .init(),
                                    productImageUploader: ProductImageUploaderProtocol = MockProductImageUploader(),
                                    featureFlagService: MockFeatureFlagService = MockFeatureFlagService(),
                                    onVariationDeletion: @escaping (ProductVariation) -> Void = { _ in }) throws -> UIViewController {
        var result: UIViewController?
        ProductVariationDetailsFactory.productVariationDetails(productVariation: productVariation,
                                                                parentProduct: parentProduct,
                                                                presentationStyle: .navigationStack,
                                                                formType: formType,
                                                                eventLogger: eventLogger,
                                                                currencySettings: currencySettings,
                                                                productImageUploader: productImageUploader,
                                                                featureFlagService: featureFlagService,
                                                                onVariationDeletion: onVariationDeletion) { viewController in
            result = viewController
        }
        return try XCTUnwrap(result)
    }

    private func renderer(in controller: UIViewController) -> StoreProductFormRendererStore? {
        controller.children.compactMap { $0 as? UIHostingController<StoreProductFormScreen> }.first?.rootView.store
    }

    private func statusRow(in store: StoreProductFormRendererStore) throws -> ProductFormSection.SettingsRow.SwitchableViewModel {
        let statusRows = store.settingsRows.compactMap { item -> ProductFormSection.SettingsRow.SwitchableViewModel? in
            guard case .status(let model, _) = item.row else { return nil }
            return model
        }
        return try XCTUnwrap(statusRows.first)
    }

    private func property<T>(named name: String, in object: Any) -> T? {
        Mirror(reflecting: object).children.first { $0.label == name }?.value as? T
    }
}

private final class MockProductFormEventLogger: ProductFormEventLoggerProtocol {
    func logDescriptionTapped() {}
    func logImageTapped() {}
    func logPriceSettingsTapped() {}
    func logInventorySettingsTapped() {}
    func logShippingSettingsTapped() {}
    func logUpdateButtonTapped() {}
    func logQuantityRulesTapped() {}
    func logSubscriptionsFreeTrialTapped() {}
    func logSubscriptionsExpirationDateTapped() {}
    func logQuantityRulesDoneButtonTapped(hasUnsavedChanges: Bool) {}
}
