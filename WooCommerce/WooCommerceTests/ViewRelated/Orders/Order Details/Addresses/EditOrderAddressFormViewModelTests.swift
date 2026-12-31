import XCTest
import Yosemite
import TestKit
import Combine
import YosemiteTestHelpers
@testable import WooCommerce

@MainActor
final class EditOrderAddressFormViewModelTests: XCTestCase {

    let sampleSiteID: Int64 = 123

    let testingStorage = MockStorageManager()

    let testingStores = MockStoresManager(sessionManager: .testingInstance)

    var subscriptions = Set<AnyCancellable>()

    override func setUp() async throws {
        try await super.setUp()
        setUpFixtures()
    }

    @MainActor
    private func setUpFixtures() {

        testingStorage.reset()
        testingStorage.insertSampleCountries(readOnlyCountries: Self.sampleCountries)

        testingStores.reset()
        subscriptions.removeAll()
    }

    func test_creating_with_address_prefills_fields_with_correct_data() {
        // Given
        let address = sampleAddress()
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: address), type: .shipping, storageManager: testingStorage)

        // When
        viewModel.onLoadTrigger.send()

        // Then
        XCTAssertEqual(viewModel.fields.firstName, address.firstName)
        XCTAssertEqual(viewModel.fields.lastName, address.lastName)
        XCTAssertEqual(viewModel.fields.email, address.email ?? "")
        XCTAssertEqual(viewModel.fields.phone, address.phone ?? "")

        XCTAssertEqual(viewModel.fields.company, address.company ?? "")
        XCTAssertEqual(viewModel.fields.address1, address.address1)
        XCTAssertEqual(viewModel.fields.address2, address.address2 ?? "")
        XCTAssertEqual(viewModel.fields.city, address.city)
        XCTAssertEqual(viewModel.fields.postcode, address.postcode)

        let country = Self.sampleCountries.first { $0.code == address.country }
        XCTAssertEqual(viewModel.fields.country, country?.name)
        XCTAssertEqual(viewModel.fields.state, country?.states.first?.name) // Only one state supported in tests

        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))
    }

    func test_updating_fields_enables_done_button() {
        // Given
        let address = sampleAddress()
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: address), type: .shipping, storageManager: testingStorage)
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))

        // When
        viewModel.onLoadTrigger.send()
        viewModel.fields.firstName = "John"

        // Then
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: true))
    }

    func test_updating_fields_back_to_original_values_disables_done_button() {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: sampleAddress()), type: .shipping, storageManager: testingStorage)
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))

        // When
        viewModel.onLoadTrigger.send()
        viewModel.fields.firstName = "John"
        viewModel.fields.lastName = "Ipsum"
        viewModel.fields.firstName = "Johnny"
        viewModel.fields.lastName = "Appleseed"

        // Then
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))
    }

    func test_creating_without_address_disables_done_button() {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: nil), type: .shipping, storageManager: testingStorage)

        // When
        viewModel.onLoadTrigger.send()

        // Then
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))
    }

    func test_creating_with_address_with_empty_nullable_fields_disables_done_button() {
        // Given
        let address = sampleAddressWithEmptyNullableFields()
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: address), type: .shipping, storageManager: testingStorage)

        // When
        viewModel.onLoadTrigger.send()

        // Then
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))
    }

    func test_turning_on_use_as_toggle_enables_done_button() {
        // Given
        let address = sampleAddress()
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: address), type: .shipping, storageManager: testingStorage)
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))

        // When
        viewModel.onLoadTrigger.send()
        viewModel.fields.useAsToggle = true

        // Then
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: true))
    }

    func test_turning_off_use_as_toggle_disables_done_button() {
        // Given
        let address = sampleAddress()
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: address), type: .shipping, storageManager: testingStorage)
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))

        // When
        viewModel.onLoadTrigger.send()
        viewModel.fields.useAsToggle = true
        viewModel.fields.useAsToggle = false

        // Then
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))
    }

    func test_turning_off_use_as_toggle_when_address_is_edited_does_not_disable_done_button() {
        // Given
        let address = sampleAddress()
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: address), type: .shipping, storageManager: testingStorage)
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))

        // When
        viewModel.onLoadTrigger.send()
        viewModel.fields.useAsToggle = true
        viewModel.fields.firstName = "John"
        viewModel.fields.useAsToggle = false

        // Then
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: true))
    }

    func test_loading_indicator_gets_enabled_during_network_request() {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: sampleAddress()), type: .shipping, storageManager: testingStorage)

        // When
        viewModel.onLoadTrigger.send()
        viewModel.saveAddress { _ in }

        // Then
        assertEqual(viewModel.navigationTrailingItem, .loading)
    }

    func test_loading_indicator_gets_disabled_after_the_network_operation_completes() async throws {
        // Given
        let viewModel = EditOrderAddressFormViewModel(
            order: order(withShippingAddress: sampleAddress()),
            type: .shipping,
            storageManager: testingStorage,
            stores: testingStores
        )
        testingStores.whenReceivingAction(ofType: OrderAction.self) { action in
            switch action {
            case let .updateOrder(_, _, _, _, _, onCompletion):
                onCompletion(.failure(NSError(domain: "", code: 0)))
            default:
                XCTFail("Unsupported Action")
            }
        }

        // When
        viewModel.onLoadTrigger.send()
        let _: Bool = try await waitForCompletion { completion in
            viewModel.saveAddress(onFinish: completion)
        }
        let navigationItem = viewModel.navigationTrailingItem

        // Then
        assertEqual(navigationItem, .done(enabled: false))
    }

    func test_starting_view_model_without_stored_countries_fetches_them_remotely() {
        // Given
        testingStorage.reset()
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: sampleAddress()),
                                                 type: .shipping,
                                                 storageManager: testingStorage,
                                                 stores: testingStores)

        // When
        let countriesFetched: Bool = waitFor { promise in
            self.testingStores.whenReceivingAction(ofType: DataAction.self) { action in
                switch action {
                case .synchronizeCountries:
                    promise(true)
                }
            }

            viewModel.onLoadTrigger.send()
        }

        // Then
        XCTAssertTrue(countriesFetched)
    }

    func test_syncing_countries_correctly_sets_showPlaceholders_properties() {
        // Given
        testingStorage.reset()
        testingStores.whenReceivingAction(ofType: DataAction.self) { action in
            switch action {
            case .synchronizeCountries(_, let completion):
                completion(.success([])) // Sending an empty because we don't really care about countries on this test.
            }
        }

        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: sampleAddress()),
                                                 type: .shipping,
                                                 storageManager: testingStorage,
                                                 stores: testingStores)

        // When
        let showPlaceholdersStates: [Bool] = waitFor { promise in
            viewModel.showPlaceholdersPublisher
                .dropFirst() // Drop initial value
                .collect(2)  // Expect two state changes
                .sink { emittedValues in
                    promise(emittedValues)
                }
                .store(in: &self.subscriptions)

            viewModel.onLoadTrigger.send()
        }

        // Then
        assertEqual(showPlaceholdersStates, [true, false]) // true: showPlaceholders, false: hide placeholders
    }

    func test_selecting_country_updates_country_field() {
        // Given
        let newCountry = Self.sampleCountries[0]

        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: sampleAddress()), type: .shipping, storageManager: testingStorage)
        viewModel.onLoadTrigger.send()

        // When
        let countryViewModel = viewModel.createCountryViewModel()
        let viewController = ListSelectorViewController(command: countryViewModel.command, onDismiss: { _ in }) // Needed because of legacy UIKit ways
        countryViewModel.command.handleSelectedChange(selected: newCountry, viewController: viewController)

        // Then
        XCTAssertEqual(viewModel.fields.country, newCountry.name)
    }

    func test_view_model_only_updates_shipping_address_field() {
        // Given
        let stores = MockStoresManager(sessionManager: .testingInstance)
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: sampleAddress()), type: .shipping, stores: stores)

        // When
        viewModel.fields.firstName = "Tester"
        let update: (order: Order, fields: [OrderUpdateField]) = waitFor { promise in
            stores.whenReceivingAction(ofType: OrderAction.self) { action in
                switch action {
                case let .updateOrder(_, order, _, fields, _, _):
                    promise((order, fields))
                default:
                    XCTFail("Unsupported Action")
                }
            }
            viewModel.saveAddress { _ in }
        }

        // Then
        assertEqual(update.order.shippingAddress?.firstName, "Tester")
        assertEqual(update.fields, [.shippingAddress])
    }

    func test_view_model_updates_shipping_and_billing_address_fields_when_use_as_toggle_is_on() {
        // Given
        let stores = MockStoresManager(sessionManager: .testingInstance)
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: sampleAddress()), type: .shipping, stores: stores)

        // When
        viewModel.fields.firstName = "Tester"
        viewModel.fields.useAsToggle = true

        let update: (order: Order, fields: [OrderUpdateField]) = waitFor { promise in
            stores.whenReceivingAction(ofType: OrderAction.self) { action in
                switch action {
                case let .updateOrder(_, order, _, fields, _, _):
                    promise((order, fields))
                default:
                    XCTFail("Unsupported Action")
                }
            }
            viewModel.saveAddress { _ in }
        }

        // Then
        assertEqual(update.order.shippingAddress?.firstName, "Tester")
        assertEqual(update.order.billingAddress?.firstName, "Tester")
        assertEqual(update.fields, [.shippingAddress, .billingAddress])
    }

    func test_view_model_only_updates_billing_address_field() {
        // Given
        let stores = MockStoresManager(sessionManager: .testingInstance)
        let viewModel = EditOrderAddressFormViewModel(order: order(withBillingAddress: sampleAddress()), type: .billing, stores: stores)

        // When
        viewModel.fields.firstName = "Tester"
        let update: (order: Order, fields: [OrderUpdateField]) = waitFor { promise in
            stores.whenReceivingAction(ofType: OrderAction.self) { action in
                switch action {
                case let .updateOrder(_, order, _, fields, _, _):
                    promise((order, fields))
                default:
                    XCTFail("Unsupported Action")
                }
            }
            viewModel.saveAddress { _ in }
        }

        // Then
        assertEqual(update.order.billingAddress?.firstName, "Tester")
        assertEqual(update.fields, [.billingAddress])
    }

    func test_selecting_state_updates_state_field() {
        // Given
        let newState = StateOfACountry(code: "CA", name: "California")

        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: sampleAddress()), type: .shipping, storageManager: testingStorage)
        viewModel.onLoadTrigger.send()

        // When
        let stateViewModel = viewModel.createStateViewModel()
        let viewController = ListSelectorViewController(command: stateViewModel.command, onDismiss: { _ in }) // Needed because of legacy UIKit ways
        stateViewModel.command.handleSelectedChange(selected: newState, viewController: viewController)

        // Then
        XCTAssertEqual(viewModel.fields.state, newState.name)
    }

    func test_changing_selectedCountry_to_a_country_without_states_clears_the_state_text() {
        // Given
        var fields = AddressFormFields()
        fields.selectedCountry = Country(code: "US",
                                         name: "United States",
                                         states: [StateOfACountry(code: "NY", name: "New York")])
        fields.selectedState = StateOfACountry(code: "NY", name: "New York")
        XCTAssertEqual(fields.state, "New York")

        // When
        fields.selectedCountry = Country(code: "GB", name: "United Kingdom", states: [])

        // Then
        XCTAssertEqual(fields.state, "")
        XCTAssertNil(fields.selectedState)
    }

    func test_re_setting_selectedCountry_to_same_country_preserves_state_text() {
        // Given
        var fields = AddressFormFields()
        let unitedKingdom = Country(code: "GB", name: "United Kingdom", states: [])
        fields.selectedCountry = unitedKingdom
        fields.state = "Greater London"

        // When
        fields.selectedCountry = unitedKingdom

        // Then
        XCTAssertEqual(fields.state, "Greater London")
    }

    func test_refreshCountryAndStateObjects_when_address_country_is_not_stored_then_keeps_country_and_state() {
        // Given
        var fields = AddressFormFields(with: sampleAddress())

        // When
        fields.refreshCountryAndStateObjects(with: [])

        // Then
        XCTAssertNil(fields.selectedCountry)
        XCTAssertEqual(fields.country, "US")
        XCTAssertEqual(fields.state, "NY")
    }

    func test_refreshCountryAndStateObjects_when_address_country_has_no_states_then_keeps_free_text_state() {
        // Given
        let unitedKingdom = Country(code: "GB", name: "United Kingdom", states: [])
        var fields = AddressFormFields(with: sampleAddress().copy(state: "Greater London", country: "GB"))

        // When
        fields.refreshCountryAndStateObjects(with: [unitedKingdom])

        // Then
        XCTAssertEqual(fields.selectedCountry?.code, "GB")
        XCTAssertEqual(fields.country, "United Kingdom")
        XCTAssertEqual(fields.state, "Greater London")
    }

    func test_onLoadTrigger_when_countries_are_synced_after_load_then_selects_address_country_and_state() {
        // Given
        testingStorage.reset()
        testingStores.whenReceivingAction(ofType: DataAction.self) { action in
            switch action {
            case .synchronizeCountries(_, let completion):
                // Stores the countries asynchronously, like the remote sync does, so they arrive after the initial form refresh.
                DispatchQueue.main.async {
                    self.testingStorage.insertSampleCountries(readOnlyCountries: Self.sampleCountries)
                    completion(.success(Self.sampleCountries))
                }
            }
        }

        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: sampleAddress()),
                                                      type: .shipping,
                                                      storageManager: testingStorage,
                                                      stores: testingStores)

        // When
        viewModel.onLoadTrigger.send()

        // Then
        waitUntil {
            viewModel.fields.selectedCountry != nil
        }
        let unitedStates = Self.sampleCountries.first { $0.code == "US" }
        XCTAssertEqual(viewModel.fields.country, unitedStates?.name)
        XCTAssertEqual(viewModel.fields.state, "New York")
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))
    }

    func test_view_model_updates_billing_and_shipping_address_fields_when_use_as_toggle_is_on() {
        // Given
        let stores = MockStoresManager(sessionManager: .testingInstance)
        let viewModel = EditOrderAddressFormViewModel(order: order(withBillingAddress: sampleAddress()), type: .billing, stores: stores)

        // When
        viewModel.fields.firstName = "Tester"
        viewModel.fields.useAsToggle = true

        let update: (order: Order, fields: [OrderUpdateField]) = waitFor { promise in
            stores.whenReceivingAction(ofType: OrderAction.self) { action in
                switch action {
                case let .updateOrder(_, order, _, fields, _, _):
                    promise((order, fields))
                default:
                    XCTFail("Unsupported Action")
                }
            }
            viewModel.saveAddress { _ in }
        }

        // Then
        assertEqual(update.order.billingAddress?.firstName, "Tester")
        assertEqual(update.order.shippingAddress?.firstName, "Tester")
        assertEqual(update.fields, [.billingAddress, .shippingAddress])
    }

    func test_view_model_fires_success_notice_after_updating_address_successfully() async throws {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(), type: .shipping, stores: testingStores)
        testingStores.whenReceivingAction(ofType: OrderAction.self) { action in
            switch action {
            case let .updateOrder(_, order, _, _, _, onCompletion):
                onCompletion(.success(order))
            default:
                XCTFail("Unsupported Action")
            }
        }

        // When
        let _: Bool = try await waitForCompletion { completion in
            viewModel.saveAddress(onFinish: completion)
        }
        let noticeRequest = viewModel.notice

        // Then
        assertEqual(noticeRequest, EditOrderAddressFormViewModel.NoticeFactory.createSuccessNotice())
    }

    func test_view_model_fires_error_notice_after_failing_to_update_address() async throws {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(), type: .shipping, stores: testingStores)
        testingStores.whenReceivingAction(ofType: OrderAction.self) { action in
            switch action {
            case let .updateOrder(_, _, _, _, _, onCompletion):
                onCompletion(.failure(NSError(domain: "", code: 0)))
            default:
                XCTFail("Unsupported Action")
            }
        }

        // When
        let _: Bool = try await waitForCompletion { completion in
            viewModel.saveAddress(onFinish: completion)
        }
        let noticeRequest = viewModel.notice

        // Then
        assertEqual(noticeRequest, AddressFormViewModel.NoticeFactory.createErrorNotice(from: .unableToUpdateAddress))
    }

    func test_view_model_fires_error_notice_after_failing_to_fetch_countries() {
        // Given
        testingStorage.reset()
        testingStores.whenReceivingAction(ofType: DataAction.self) { action in
            switch action {
            case .synchronizeCountries(_, let completion):
                completion(.failure(NSError(domain: "", code: 0)))
            }
        }

        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(), type: .shipping, storageManager: testingStorage, stores: testingStores)
        viewModel.onLoadTrigger.send()

        // Then
        assertEqual(viewModel.notice, AddressFormViewModel.NoticeFactory.createErrorNotice(from: .unableToLoadCountries))
    }

    func test_copying_empty_shipping_address_for_billing_does_not_sends_an_empty_email_field() {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(), type: .shipping, storageManager: testingStorage, stores: testingStores)
        viewModel.onLoadTrigger.send()
        viewModel.fields.useAsToggle = true

        // When
        let billingAddress: Address? = waitFor { promise in
            self.testingStores.whenReceivingAction(ofType: OrderAction.self) { action in
                switch action {
                case let .updateOrder(_, order, _, _, _, _):
                    promise(order.billingAddress)
                default:
                    XCTFail("Unsupported Action")
                }
            }

            viewModel.saveAddress(onFinish: { _ in })
        }

        // Then
        XCTAssertNil(billingAddress?.email)
    }

    func test_copying_billing_address_for_shipping_does_not_sends_an_email_field() {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: order(withBillingAddress: sampleAddress()),
                                                      type: .billing,
                                                      storageManager: testingStorage,
                                                      stores: testingStores)
        viewModel.onLoadTrigger.send()
        viewModel.fields.useAsToggle = true

        // When
        let shippingAddress: Address? = waitFor { promise in
            self.testingStores.whenReceivingAction(ofType: OrderAction.self) { action in
                switch action {
                case let .updateOrder(_, order, _, _, _, _):
                    promise(order.shippingAddress)
                default:
                    XCTFail("Unsupported Action")
                }
            }

            viewModel.saveAddress(onFinish: { _ in })
        }

        // Then
        XCTAssertNil(shippingAddress?.email)
    }

    func test_sending_empty_email_billing_address_does_sends_an_empty_email_field() {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: order(withBillingAddress: sampleAddressWithEmptyNullableFields()),
                                                      type: .billing,
                                                      storageManager: testingStorage,
                                                      stores: testingStores)
        viewModel.onLoadTrigger.send()
        viewModel.fields.useAsToggle = true

        // When
        let billingAddress: Address? = waitFor { promise in
            self.testingStores.whenReceivingAction(ofType: OrderAction.self) { action in
                switch action {
                case let .updateOrder(_, order, _, _, _, _):
                    promise(order.billingAddress)
                default:
                    XCTFail("Unsupported Action")
                }
            }

            viewModel.saveAddress(onFinish: { _ in })
        }

        // Then
        XCTAssertEqual(billingAddress?.email, "")
    }

    func test_shipping_view_model_does_not_shows_email_field() {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(), type: .shipping)

        // When & Then
        XCTAssertFalse(viewModel.showEmailField)
    }

    func test_billing_view_model_does_shows_email_field() {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(), type: .billing)

        // When & Then
        XCTAssertTrue(viewModel.showEmailField)
    }

    func test_view_model_tracks_success_after_updating_shipping_address() async throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(),
                                                 type: .shipping,
                                                 stores: testingStores,
                                                 analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        testingStores.whenReceivingAction(ofType: OrderAction.self) { action in
            switch action {
            case let .updateOrder(_, order, _, _, _, onCompletion):
                onCompletion(.success(order))
            default:
                XCTFail("Unsupported Action")
            }
        }

        // When
        let _: Bool = try await waitForCompletion { completion in
            viewModel.saveAddress(onFinish: completion)
        }

        // Then
        assertEqual(analyticsProvider.receivedEvents, [WooAnalyticsStat.orderDetailEditFlowCompleted.rawValue])
        assertEqual(analyticsProvider.receivedProperties.first?["subject"] as? String, "shipping_address")
    }

    func test_view_model_tracks_success_after_updating_billing_address() async throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(),
                                                 type: .billing,
                                                 stores: testingStores,
                                                 analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        testingStores.whenReceivingAction(ofType: OrderAction.self) { action in
            switch action {
            case let .updateOrder(_, order, _, _, _, onCompletion):
                onCompletion(.success(order))
            default:
                XCTFail("Unsupported Action")
            }
        }

        // When
        let _: Bool = try await waitForCompletion { completion in
            viewModel.saveAddress(onFinish: completion)
        }

        // Then
        assertEqual(analyticsProvider.receivedEvents, [WooAnalyticsStat.orderDetailEditFlowCompleted.rawValue])
        assertEqual(analyticsProvider.receivedProperties.first?["subject"] as? String, "billing_address")
    }

    func test_view_model_tracks_failure_after_updating_shipping_address() async throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(),
                                                 type: .shipping,
                                                 stores: testingStores,
                                                 analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        testingStores.whenReceivingAction(ofType: OrderAction.self) { action in
            switch action {
            case let .updateOrder(_, _, _, _, _, onCompletion):
                onCompletion(.failure(NSError(domain: "", code: 0)))
            default:
                XCTFail("Unsupported Action")
            }
        }

        // When
        let _: Bool = try await waitForCompletion { completion in
            viewModel.saveAddress(onFinish: completion)
        }

        // Then
        assertEqual(analyticsProvider.receivedEvents, [WooAnalyticsStat.orderDetailEditFlowFailed.rawValue])
        assertEqual(analyticsProvider.receivedProperties.first?["subject"] as? String, "shipping_address")
    }

    func test_view_model_tracks_failure_after_updating_billing_address() async throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(),
                                                 type: .billing,
                                                 stores: testingStores,
                                                 analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        testingStores.whenReceivingAction(ofType: OrderAction.self) { action in
            switch action {
            case let .updateOrder(_, _, _, _, _, onCompletion):
                onCompletion(.failure(NSError(domain: "", code: 0)))
            default:
                XCTFail("Unsupported Action")
            }
        }

        // When
        let _: Bool = try await waitForCompletion { completion in
            viewModel.saveAddress(onFinish: completion)
        }

        // Then
        assertEqual(analyticsProvider.receivedEvents, [WooAnalyticsStat.orderDetailEditFlowFailed.rawValue])
        assertEqual(analyticsProvider.receivedProperties.first?["subject"] as? String, "billing_address")
    }

    func test_view_model_tracks_cancel_flow_for_shipping_address() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(), type: .shipping, analytics: WooAnalytics(analyticsProvider: analyticsProvider))

        // When
        viewModel.userDidCancelFlow()

        // Then
        assertEqual(analyticsProvider.receivedEvents, [WooAnalyticsStat.orderDetailEditFlowCanceled.rawValue])
        assertEqual(analyticsProvider.receivedProperties.first?["subject"] as? String, "shipping_address")
    }

    func test_view_model_tracks_cancel_flow_for_billing_address() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(), type: .billing, analytics: WooAnalytics(analyticsProvider: analyticsProvider))

        // When
        viewModel.userDidCancelFlow()

        // Then
        assertEqual(analyticsProvider.receivedEvents, [WooAnalyticsStat.orderDetailEditFlowCanceled.rawValue])
        assertEqual(analyticsProvider.receivedProperties.first?["subject"] as? String, "billing_address")
    }

    func test_view_model_tracks_started_flow_for_shipping_address() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(), type: .shipping, analytics: WooAnalytics(analyticsProvider: analyticsProvider))

        // When
        viewModel.onLoadTrigger.send()

        // Then
        assertEqual(analyticsProvider.receivedEvents, [WooAnalyticsStat.orderDetailEditFlowStarted.rawValue])
        assertEqual(analyticsProvider.receivedProperties.first?["subject"] as? String, "shipping_address")
    }

    func test_view_model_tracks_started_flow_for_billing_address() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(), type: .billing, analytics: WooAnalytics(analyticsProvider: analyticsProvider))

        // When
        viewModel.onLoadTrigger.send()

        // Then
        assertEqual(analyticsProvider.receivedEvents, [WooAnalyticsStat.orderDetailEditFlowStarted.rawValue])
        assertEqual(analyticsProvider.receivedProperties.first?["subject"] as? String, "billing_address")
    }

    func test_view_model_fires_error_notice_when_providing_an_invalid_email() async throws {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: Order.fake(), type: .billing)
        viewModel.fields.email = "invalid"

        // When
        let _: Bool = try await waitForCompletion { completion in
            viewModel.saveAddress(onFinish: completion)
        }
        let notice = viewModel.notice

        // Then
        XCTAssertEqual(notice, AddressFormViewModel.NoticeFactory.createInvalidEmailNotice())
    }
}

// MARK: - Customer account
extension EditOrderAddressFormViewModelTests {
    func test_customerAccount_when_order_is_guest_then_is_not_shown() {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: order(withShippingAddress: sampleAddress()), type: .shipping, stores: testingStores)

        // Then
        XCTAssertFalse(viewModel.showCustomerAccount)
        XCTAssertNil(viewModel.customerAccount)
    }

    func test_customerAccount_when_order_has_account_then_shows_name_and_email_of_the_account() {
        // Given
        testingStores.whenReceivingAction(ofType: CustomerAction.self) { action in
            guard case let .retrieveCustomer(_, customerID, onCompletion) = action else { return }
            onCompletion(.success(Customer.fake().copy(customerID: customerID, email: "ana@example.com", firstName: "Ana", lastName: "Diaz")))
        }

        // When
        let viewModel = EditOrderAddressFormViewModel(order: orderWithAccount(), type: .billing, stores: testingStores)

        // Then
        XCTAssertTrue(viewModel.showCustomerAccount)
        XCTAssertEqual(viewModel.customerAccount?.description, "Ana Diaz\nana@example.com")
        XCTAssertEqual(viewModel.navigationTrailingItem, .done(enabled: false))
    }

    func test_removeCustomerAccount_when_details_load_afterwards_then_account_stays_removed() throws {
        // Given
        var completion: ((Result<Customer, Error>) -> Void)?
        testingStores.whenReceivingAction(ofType: CustomerAction.self) { action in
            guard case let .retrieveCustomer(_, _, onCompletion) = action else { return }
            completion = onCompletion
        }
        let viewModel = EditOrderAddressFormViewModel(order: orderWithAccount(), type: .billing, stores: testingStores)

        // When
        viewModel.removeCustomerAccount()
        try XCTUnwrap(completion)(.success(Customer.fake().copy(customerID: 16, email: "ana@example.com")))

        // Then
        XCTAssertTrue(viewModel.showCustomerAccount)
        XCTAssertNil(viewModel.customerAccount)
        XCTAssertTrue(viewModel.hasPendingChanges)
    }

    func test_saveAddress_when_account_is_kept_then_does_not_update_the_customer() {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: orderWithAccount(), type: .shipping, stores: testingStores)

        // When
        viewModel.fields.firstName = "Tester"
        let update = saveAndWaitForUpdate(viewModel)

        // Then
        XCTAssertEqual(update.order.customerID, 16)
        XCTAssertEqual(update.fields, [.shippingAddress])
    }

    func test_saveAddress_when_account_is_removed_then_updates_the_customer_and_the_address() {
        // Given
        let viewModel = EditOrderAddressFormViewModel(order: orderWithAccount(), type: .billing, stores: testingStores)

        // When
        viewModel.fields.firstName = "Tester"
        viewModel.removeCustomerAccount()
        let update = saveAndWaitForUpdate(viewModel)

        // Then
        XCTAssertEqual(update.order.customerID, 0)
        XCTAssertEqual(update.order.billingAddress?.firstName, "Tester")
        XCTAssertEqual(update.fields, [.billingAddress, .customerID])
    }
}

private extension EditOrderAddressFormViewModelTests {
    func orderWithAccount() -> Order {
        Order.fake().copy(siteID: 123, orderID: 1234, customerID: 16, billingAddress: sampleAddress(), shippingAddress: sampleAddress())
    }

    func saveAndWaitForUpdate(_ viewModel: EditOrderAddressFormViewModel) -> (order: Order, fields: [OrderUpdateField]) {
        waitFor { promise in
            self.testingStores.whenReceivingAction(ofType: OrderAction.self) { action in
                guard case let .updateOrder(_, order, _, fields, _, _) = action else { return }
                promise((order, fields))
            }
            viewModel.saveAddress { _ in }
        }
    }

    func order(withShippingAddress shippingAddress: Address?) -> Order {
        Order.fake().copy(siteID: 123, orderID: 1234, shippingAddress: shippingAddress)
    }

    func order(withBillingAddress billingAddress: Address?) -> Order {
        Order.fake().copy(siteID: 123, orderID: 1234, billingAddress: billingAddress)
    }

    func sampleAddress() -> Address {
        return Address(firstName: "Johnny",
                       lastName: "Appleseed",
                       company: nil,
                       address1: "234 70th Street",
                       address2: nil,
                       city: "Niagara Falls",
                       state: "NY",
                       postcode: "14304",
                       country: "US",
                       phone: "333-333-3333",
                       email: "scrambled@scrambled.com")
    }

    func sampleAddressWithEmptyNullableFields() -> Address {
        return Address(firstName: "Johnny",
                       lastName: "Appleseed",
                       company: "",
                       address1: "234 70th Street",
                       address2: "",
                       city: "Niagara Falls",
                       state: "NY",
                       postcode: "14304",
                       country: "US",
                       phone: "",
                       email: "")
    }
}

private extension EditOrderAddressFormViewModelTests {
    static let sampleCountries: [Country] = {
        return Locale.isoRegionCodes.map { regionCode in
            let name = Locale.current.localizedString(forRegionCode: regionCode) ?? ""
            let states = regionCode == "US" ? [StateOfACountry(code: "NY", name: "New York")] : []
            return Country(code: regionCode, name: name, states: states)
        }.sorted { a, b in
            a.name <= b.name
        }
    }()
}
