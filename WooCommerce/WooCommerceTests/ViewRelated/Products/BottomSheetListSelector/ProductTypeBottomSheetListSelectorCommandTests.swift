import XCTest
@testable import WooCommerce
@testable import Yosemite

final class ProductTypeBottomSheetListSelectorCommandTests: XCTestCase {

    func test_data_contains_subscription_types_if_eligible_for_creation_form() {
        // Given
        let subscriptionEligibilityChecker = MockWooSubscriptionProductsEligibilityChecker(isEligible: true)

        // When
        let command = ProductTypeBottomSheetListSelectorCommand(
            source: .creationForm,
            subscriptionProductsEligibilityChecker: subscriptionEligibilityChecker
        ) { _ in }

        // Then
        let expectedTypes: [BottomSheetProductType] = [
            .simple(isVirtual: false),
            .simple(isVirtual: true),
            .subscription,
            .variable,
            .variableSubscription,
            .grouped,
            .affiliate
        ]
        assertEqual(expectedTypes, command.data)
    }

    func test_data_does_not_contain_subscription_types_if_ineligible_for_creation_form() {
        // Given
        let subscriptionEligibilityChecker = MockWooSubscriptionProductsEligibilityChecker(isEligible: false)

        // When
        let command = ProductTypeBottomSheetListSelectorCommand(
            source: .creationForm,
            subscriptionProductsEligibilityChecker: subscriptionEligibilityChecker
        ) { _ in }

        // Then
        let expectedTypes: [BottomSheetProductType] = [
            .simple(isVirtual: false),
            .simple(isVirtual: true),
            .variable,
            .grouped,
            .affiliate
        ]
        assertEqual(expectedTypes, command.data)
    }

    func test_data_contains_subscription_types_if_eligible_for_edit_form() {
        // Given
        let subscriptionEligibilityChecker = MockWooSubscriptionProductsEligibilityChecker(isEligible: true)

        // When
        let command = ProductTypeBottomSheetListSelectorCommand(
            source: .editForm(selected: .variable),
            subscriptionProductsEligibilityChecker: subscriptionEligibilityChecker
        ) { _ in }

        // Then
        let expectedTypes: [BottomSheetProductType] = [
            .simple(isVirtual: false),
            .simple(isVirtual: true),
            .subscription,
            .variableSubscription,
            .grouped,
            .affiliate
        ]
        assertEqual(expectedTypes, command.data)
    }

    func test_data_does_not_contain_subscription_types_if_ineligible_for_edit_form() {
        // Given
        let subscriptionEligibilityChecker = MockWooSubscriptionProductsEligibilityChecker(isEligible: false)

        // When
        let command = ProductTypeBottomSheetListSelectorCommand(
            source: .editForm(selected: .variable),
            subscriptionProductsEligibilityChecker: subscriptionEligibilityChecker
        ) { _ in }

        // Then
        let expectedTypes: [BottomSheetProductType] = [
            .simple(isVirtual: false),
            .simple(isVirtual: true),
            .grouped,
            .affiliate
        ]
        assertEqual(expectedTypes, command.data)
    }

    func test_data_when_only_simple_subscription_can_be_created_then_creation_form_excludes_variable_subscription() {
        // Given
        let subscriptionEligibilityChecker = MockWooSubscriptionProductsEligibilityChecker(isEligible: true,
                                                                                           canCreateSimpleSubscription: true,
                                                                                           canCreateVariableSubscription: false)

        // When
        let command = ProductTypeBottomSheetListSelectorCommand(
            source: .creationForm,
            subscriptionProductsEligibilityChecker: subscriptionEligibilityChecker
        ) { _ in }

        // Then
        let expectedTypes: [BottomSheetProductType] = [
            .simple(isVirtual: false),
            .simple(isVirtual: true),
            .subscription,
            .variable,
            .grouped,
            .affiliate
        ]
        assertEqual(expectedTypes, command.data)
    }

    func test_data_when_only_variable_subscription_can_be_created_then_creation_form_excludes_simple_subscription() {
        // Given
        let subscriptionEligibilityChecker = MockWooSubscriptionProductsEligibilityChecker(isEligible: true,
                                                                                           canCreateSimpleSubscription: false,
                                                                                           canCreateVariableSubscription: true)

        // When
        let command = ProductTypeBottomSheetListSelectorCommand(
            source: .creationForm,
            subscriptionProductsEligibilityChecker: subscriptionEligibilityChecker
        ) { _ in }

        // Then
        let expectedTypes: [BottomSheetProductType] = [
            .simple(isVirtual: false),
            .simple(isVirtual: true),
            .variable,
            .variableSubscription,
            .grouped,
            .affiliate
        ]
        assertEqual(expectedTypes, command.data)
    }

    func test_data_when_site_is_eligible_but_creation_is_disabled_then_creation_form_excludes_subscription_types() {
        // Given
        let subscriptionEligibilityChecker = MockWooSubscriptionProductsEligibilityChecker(isEligible: true,
                                                                                           canCreateSimpleSubscription: false,
                                                                                           canCreateVariableSubscription: false)

        // When
        let command = ProductTypeBottomSheetListSelectorCommand(
            source: .creationForm,
            subscriptionProductsEligibilityChecker: subscriptionEligibilityChecker
        ) { _ in }

        // Then
        let expectedTypes: [BottomSheetProductType] = [
            .simple(isVirtual: false),
            .simple(isVirtual: true),
            .variable,
            .grouped,
            .affiliate
        ]
        assertEqual(expectedTypes, command.data)
    }

    func test_data_when_only_simple_subscription_can_be_created_then_edit_form_excludes_variable_subscription() {
        // Given
        let subscriptionEligibilityChecker = MockWooSubscriptionProductsEligibilityChecker(isEligible: true,
                                                                                           canCreateSimpleSubscription: true,
                                                                                           canCreateVariableSubscription: false)

        // When
        let command = ProductTypeBottomSheetListSelectorCommand(
            source: .editForm(selected: .variable),
            subscriptionProductsEligibilityChecker: subscriptionEligibilityChecker
        ) { _ in }

        // Then
        let expectedTypes: [BottomSheetProductType] = [
            .simple(isVirtual: false),
            .simple(isVirtual: true),
            .subscription,
            .grouped,
            .affiliate
        ]
        assertEqual(expectedTypes, command.data)
    }

    func test_data_when_editing_subscription_product_and_creation_is_disabled_then_edit_form_offers_non_subscription_types() {
        // Given
        let subscriptionEligibilityChecker = MockWooSubscriptionProductsEligibilityChecker(isEligible: true,
                                                                                           canCreateSimpleSubscription: false,
                                                                                           canCreateVariableSubscription: false)

        // When
        let command = ProductTypeBottomSheetListSelectorCommand(
            source: .editForm(selected: .subscription),
            subscriptionProductsEligibilityChecker: subscriptionEligibilityChecker
        ) { _ in }

        // Then
        let expectedTypes: [BottomSheetProductType] = [
            .simple(isVirtual: false),
            .simple(isVirtual: true),
            .variable,
            .grouped,
            .affiliate
        ]
        assertEqual(expectedTypes, command.data)
        XCTAssertEqual(command.selected, .subscription)
    }

    func test_callback_is_called_on_selection() {
        // Arrange
        let subscriptionEligibilityChecker = MockWooSubscriptionProductsEligibilityChecker(isEligible: true)
        var selectedActions = [BottomSheetProductType]()
        let command = ProductTypeBottomSheetListSelectorCommand(
            source: .editForm(selected: .simple(isVirtual: false)),
            subscriptionProductsEligibilityChecker: subscriptionEligibilityChecker
        ) { selected in
            selectedActions.append(selected)
        }

        // Action
        command.handleSelectedChange(selected: .simple(isVirtual: true))
        command.handleSelectedChange(selected: .grouped)
        command.handleSelectedChange(selected: .variable)
        command.handleSelectedChange(selected: .affiliate)
        command.handleSelectedChange(selected: .subscription)
        command.handleSelectedChange(selected: .variableSubscription)

        // Assert
        let expectedActions: [BottomSheetProductType] = [
            .simple(isVirtual: true),
            .grouped,
            .variable,
            .affiliate,
            .subscription,
            .variableSubscription
        ]
        XCTAssertEqual(selectedActions, expectedActions)
    }
}
