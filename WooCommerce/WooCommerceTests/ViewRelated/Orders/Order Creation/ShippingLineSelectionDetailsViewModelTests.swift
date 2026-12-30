import XCTest
import Combine
import WooFoundation
import Yosemite
import Storage
import struct SwiftUI.Color
import YosemiteTestHelpers
import TestKit
@testable import WooCommerce

final class ShippingLineSelectionDetailsViewModelTests: XCTestCase {

    private let sampleSiteID: Int64 = 12345
    private let usLocale = Locale(identifier: "en_US")
    private let usStoreSettings = CurrencySettings() // Default is US settings

    private var storageManager: StorageManagerType!
    private var storage: StorageType {
        storageManager.viewStorage
    }

    override func setUp() {
        super.setUp()
        storageManager = MockStorageManager()
    }

    func test_view_model_formats_amount_correctly() {
        // Given
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })

        // When
        viewModel.formattableAmountViewModel.updateAmount("hi:11.3005.02-")

        // Then
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "11.30")
        XCTAssertTrue(viewModel.enableDoneButton)
    }

    func test_view_model_formats_negative_amount_correctly() {
        // Given
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })

        // When
        viewModel.formattableAmountViewModel.updateAmount("-hi:11.3005.02-")

        // Then
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "-11.30")
        XCTAssertTrue(viewModel.enableDoneButton)
    }

    func test_view_model_formats_amount_with_custom_currency_settings() {
        // Given
        let customSettings = CurrencySettings(currencyCode: .GBP,
                                              currencyPosition: .rightSpace,
                                              thousandSeparator: ".",
                                              decimalSeparator: ",",
                                              numberOfDecimals: 3)

        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: customSettings,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })

        // When
        viewModel.formattableAmountViewModel.updateAmount("12.203")

        // Then
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "12,203")
        XCTAssertTrue(viewModel.formattableAmountViewModel.formattedAmount.contains("12,203"))
        XCTAssertEqual(viewModel.formattableAmountViewModel.formattedAmount.last, "£")
    }

    func test_view_model_prefills_input_data_correctly() {
        // Given
        let shippingMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(shippingMethod)
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "Flat Rate", methodID: shippingMethod.methodID, total: "$11.30")
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: shippingLine,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              storageManager: storageManager,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })

        // Then
        XCTAssertTrue(viewModel.isExistingShippingLine)
        XCTAssertEqual(viewModel.selectedMethod, shippingMethod)
        XCTAssertEqual(viewModel.selectedMethodColor, Color(.text))
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "11.30")
        XCTAssertEqual(viewModel.methodTitle, shippingLine.methodTitle)
    }

    func test_view_model_prefills_negative_input_data_correctly() {
        // Given
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "Flat Rate", methodID: "", total: "-$11.30")
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: shippingLine,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })

        // Then
        XCTAssertTrue(viewModel.isExistingShippingLine)
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "-11.30")
        XCTAssertEqual(viewModel.methodTitle, "Flat Rate")
    }

    func test_view_model_does_not_prefill_zero_amount_without_existing_shipping_line() {
        // Given
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingID: nil,
                                                              initialMethodID: "",
                                                              initialMethodTitle: "",
                                                              shippingTotal: "0",
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })

        // Then
        XCTAssertTrue(viewModel.formattableAmountViewModel.amount.isEmpty)
    }

    func test_view_model_disables_done_button_for_empty_state_and_enables_with_amount_input() {
        // Given
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })
        XCTAssertFalse(viewModel.enableDoneButton)

        // When
        viewModel.formattableAmountViewModel.updateAmount("11.30")

        // Then
        XCTAssertTrue(viewModel.enableDoneButton)

        // When
        viewModel.formattableAmountViewModel.updateAmount("")

        // Then
        XCTAssertFalse(viewModel.enableDoneButton)
    }

    func test_view_model_when_method_is_picked_without_an_amount_then_enables_done_button_and_saves_zero() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let localPickupMethod = ShippingMethod(siteID: sampleSiteID, methodID: "local_pickup", title: "Local pickup")
        insert(localPickupMethod)
        let viewModel = makeZoneViewModel(shippingLine: nil, didSelectSave: { savedShippingLine = $0 })
        XCTAssertFalse(viewModel.enableDoneButton)

        // When
        viewModel.selectMethod(localPickupMethod)
        viewModel.saveData()

        // Then
        XCTAssertTrue(viewModel.enableDoneButton)
        XCTAssertEqual(savedShippingLine?.methodID, "local_pickup")
        XCTAssertEqual(savedShippingLine?.total, "0")
    }

    func test_view_model_when_only_the_name_is_entered_then_enables_done_button_and_saves_zero() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let viewModel = makeZoneViewModel(shippingLine: nil, didSelectSave: { savedShippingLine = $0 })

        // When
        viewModel.methodTitle = "Courier"
        viewModel.saveData()

        // Then
        XCTAssertTrue(viewModel.enableDoneButton)
        XCTAssertEqual(savedShippingLine?.total, "0")
    }

    func test_view_model_when_existing_amount_is_cleared_then_enables_done_button_and_saves_zero() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "Flat Rate", methodID: "", total: "11.30")
        let viewModel = makeZoneViewModel(shippingLine: shippingLine, didSelectSave: { savedShippingLine = $0 })

        // When
        viewModel.formattableAmountViewModel.updateAmount("")
        viewModel.saveData()

        // Then
        XCTAssertTrue(viewModel.enableDoneButton)
        XCTAssertEqual(savedShippingLine?.total, "0")
    }

    func test_view_model_when_existing_zero_amount_is_cleared_then_keeps_done_button_disabled() {
        // Given
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "Flat Rate", methodID: "", total: "0.00")
        let viewModel = makeZoneViewModel(shippingLine: shippingLine)

        // When
        viewModel.formattableAmountViewModel.updateAmount("")

        // Then
        XCTAssertFalse(viewModel.enableDoneButton)
    }

    func test_view_model_disables_done_button_for_prefilled_data_and_enables_with_amount_changes() {
        // Given
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "Flat Rate", methodID: "", total: "$11.30")
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: shippingLine,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })
        XCTAssertFalse(viewModel.enableDoneButton)

        // When
        viewModel.formattableAmountViewModel.updateAmount("11.50")

        // Then
        XCTAssertTrue(viewModel.enableDoneButton)

        // When
        viewModel.formattableAmountViewModel.updateAmount("11.30")

        // Then
        XCTAssertFalse(viewModel.enableDoneButton)
    }

    func test_view_model_disables_done_button_for_prefilled_data_and_enables_with_method_title_changes() {
        // Given
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "Flat Rate", methodID: "", total: "$11.30")
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: shippingLine,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })
        XCTAssertFalse(viewModel.enableDoneButton)

        // When
        viewModel.methodTitle = "Shipping"

        // Then
        XCTAssertTrue(viewModel.enableDoneButton)

        // When
        viewModel.methodTitle = shippingLine.methodTitle

        // Then
        XCTAssertFalse(viewModel.enableDoneButton)
    }

    func test_view_model_disables_done_button_for_prefilled_data_and_enables_with_method_changes() {
        // Given
        let flatRateMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        let localPickupMethod = ShippingMethod(siteID: sampleSiteID, methodID: "local_pickup", title: "Local pickup")
        insert([flatRateMethod, localPickupMethod])
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "Flat Rate", methodID: flatRateMethod.methodID, total: "$11.30")
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: shippingLine,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              storageManager: storageManager,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })
        XCTAssertFalse(viewModel.enableDoneButton)

        // When
        viewModel.selectedMethod = localPickupMethod

        // Then
        XCTAssertTrue(viewModel.enableDoneButton)

        // When
        viewModel.selectedMethod = flatRateMethod

        // Then
        XCTAssertFalse(viewModel.enableDoneButton)
    }

    func test_view_model_creates_shippping_line_with_data_from_fields() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let shippingMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(shippingMethod)
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { newShippingLine in
            savedShippingLine = newShippingLine
        },
                                                              didSelectRemove: { _ in })

        // When
        viewModel.formattableAmountViewModel.updateAmount("$11.30")
        viewModel.methodTitle = "Flat Rate"
        viewModel.selectedMethod = shippingMethod
        viewModel.saveData()

        // Then
        XCTAssertEqual(savedShippingLine?.total, "11.30")
        XCTAssertEqual(savedShippingLine?.methodTitle, "Flat Rate")
        XCTAssertEqual(savedShippingLine?.methodID, shippingMethod.methodID)
    }

    func test_view_model_creates_shippping_line_with_negative_data_from_fields() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { newShippingLine in
            savedShippingLine = newShippingLine
        },
                                                              didSelectRemove: { _ in })

        // When
        viewModel.formattableAmountViewModel.updateAmount("-11.30")
        viewModel.methodTitle = "Flat Rate"
        viewModel.saveData()

        // Then
        XCTAssertEqual(savedShippingLine?.total, "-11.30")
        XCTAssertEqual(savedShippingLine?.methodTitle, "Flat Rate")
    }

    func test_view_model_allows_saving_zero_amount_and_creates_correct_shippping_line() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { newShippingLine in
            savedShippingLine = newShippingLine
        },
                                                              didSelectRemove: { _ in })

        // When
        viewModel.formattableAmountViewModel.updateAmount("0")
        viewModel.saveData()

        // Then
        XCTAssertTrue(viewModel.enableDoneButton)
        XCTAssertEqual(savedShippingLine?.total, "0")
    }

    func test_view_model_creates_shippping_line_with_placeholder_for_method_title() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { newShippingLine in
            savedShippingLine = newShippingLine
        },
                                                              didSelectRemove: { _ in })

        // When
        viewModel.formattableAmountViewModel.updateAmount("$11.30")
        viewModel.methodTitle = ""

        // Then
        viewModel.saveData()
        XCTAssertEqual(savedShippingLine?.total, "11.30")
        XCTAssertNotEqual(savedShippingLine?.methodTitle, "") // "Shipping" placeholder string is localized -> not reliable for comparison here.
        XCTAssertEqual(savedShippingLine?.methodID, "")
    }

    func test_view_model_amount_placeholder_has_expected_value() {
        // Given
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })

        // Then
        XCTAssertEqual(viewModel.formattableAmountViewModel.formattedAmount, "$0.00")
    }

    func test_view_model_initializes_correctly_with_no_existing_shipping_line() {
        // Given
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })

        // Then
        XCTAssertFalse(viewModel.isExistingShippingLine)
        XCTAssertEqual(viewModel.selectedMethod.methodID, "")
        XCTAssertEqual(viewModel.selectedMethodColor, Color(.placeholderText))
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "")
        XCTAssertEqual(viewModel.methodTitle, "")
    }

    func test_view_model_sets_expected_shipping_methods() {
        // Given
        let shippingMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(shippingMethod)
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              storageManager: storageManager,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })

        // Then
        XCTAssertEqual(viewModel.shippingMethods.count, 3) // Placeholder method + provided method + "Other"
        XCTAssertTrue(viewModel.shippingMethods.contains(shippingMethod))
    }

    func test_view_model_tracks_selected_shipping_method() {
        // Given
        let analytics = MockAnalyticsProvider()
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              analytics: WooAnalytics(analyticsProvider: analytics),
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { _ in })

        // When
        let shippingMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        viewModel.trackShippingMethodSelected(shippingMethod)

        // Then
        XCTAssertEqual(analytics.receivedEvents, [WooAnalyticsStat.orderShippingMethodSelected.rawValue])
        assertEqual(shippingMethod.methodID, analytics.receivedProperties.first?["shipping_method"] as? String)
    }

    func test_removeShippingLine_returns_shipping_line_with_expected_shipping_id() {
        // Given
        var removedShippingLine: Yosemite.ShippingLine?
        let existingShippingLine = ShippingLine.fake().copy(shippingID: 1)
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: existingShippingLine,
                                                              didSelectSave: { _ in },
                                                              didSelectRemove: { shippingLine in
            removedShippingLine = shippingLine
        })

        // When
        viewModel.removeShippingLine()

        // Then
        assertEqual(existingShippingLine.shippingID, removedShippingLine?.shippingID)
    }

    func test_saveData_when_amount_has_eastern_arabic_digits_then_saves_ascii_digits() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: Locale(identifier: "ar_SA"),
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { savedShippingLine = $0 },
                                                              didSelectRemove: { _ in })
        // ar_SA types "٫" as the decimal separator; the field swaps it for the store's ".".
        viewModel.formattableAmountViewModel.updateAmount("١٠٫٥٠")

        // When
        viewModel.saveData()

        // Then
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "١٠.٥٠")
        XCTAssertEqual(savedShippingLine?.total, "10.50")
    }

    func test_saveData_when_amount_has_persian_digits_then_saves_ascii_digits() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: Locale(identifier: "fa_IR"),
                                                              storeCurrencySettings: usStoreSettings,
                                                              didSelectSave: { savedShippingLine = $0 },
                                                              didSelectRemove: { _ in })
        viewModel.formattableAmountViewModel.updateAmount("۱۰")

        // When
        viewModel.saveData()

        // Then
        XCTAssertEqual(savedShippingLine?.total, "10")
    }

    func test_saveData_when_store_uses_comma_decimal_separator_then_saves_dot_decimal_total() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let commaStoreSettings = CurrencySettings(currencyCode: .EUR,
                                                  currencyPosition: .rightSpace,
                                                  thousandSeparator: ".",
                                                  decimalSeparator: ",",
                                                  numberOfDecimals: 2)
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: nil,
                                                              locale: usLocale,
                                                              storeCurrencySettings: commaStoreSettings,
                                                              didSelectSave: { savedShippingLine = $0 },
                                                              didSelectRemove: { _ in })
        viewModel.formattableAmountViewModel.updateAmount("10.50")

        // When
        viewModel.saveData()

        // Then
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "10,50")
        XCTAssertEqual(savedShippingLine?.total, "10.50")
    }

    // MARK: Zone methods

    func test_zoneSections_when_zones_are_stored_then_lists_them_by_order_with_uncovered_locations_zone_last() {
        // Given
        insert(makeZone(zoneID: 0, name: "Locations not covered", order: 0, methods: [makeMethod(zoneID: 0, instanceID: 1)]))
        insert(makeZone(zoneID: 2, name: "Europe", order: 2, methods: [makeMethod(zoneID: 2, instanceID: 2)]))
        insert(makeZone(zoneID: 1, name: "US", order: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day", cost: "35")]))
        insert(makeZone(siteID: 999, zoneID: 3, name: "Other site", order: 3, methods: [makeMethod(siteID: 999, zoneID: 3, instanceID: 4)]))

        // When
        let viewModel = makeZoneViewModel(shippingLine: nil)

        // Then
        XCTAssertEqual(viewModel.zoneSections.map(\.title), ["US", "Europe", "Locations not covered"])
        XCTAssertEqual(viewModel.zoneSections.first?.options,
                       [.init(methodID: "flat_rate", instanceID: "3", title: "2-Day", cost: "35")])
    }

    func test_zoneSections_when_zones_share_order_then_lists_them_by_zoneID_with_uncovered_locations_zone_last() {
        // Given
        insert(makeZone(zoneID: 3, name: "Asia", order: 0, methods: [makeMethod(zoneID: 3, instanceID: 1)]))
        insert(makeZone(zoneID: 0, name: "Locations not covered", order: 0, methods: [makeMethod(zoneID: 0, instanceID: 2)]))
        insert(makeZone(zoneID: 1, name: "US", order: 0, methods: [makeMethod(zoneID: 1, instanceID: 3)]))
        insert(makeZone(zoneID: 2, name: "Europe", order: 0, methods: [makeMethod(zoneID: 2, instanceID: 4)]))

        // When
        let viewModel = makeZoneViewModel(shippingLine: nil)

        // Then
        XCTAssertEqual(viewModel.zoneSections.map(\.title), ["US", "Europe", "Asia", "Locations not covered"])
    }

    func test_selectZoneMethod_then_fills_name_and_amount_and_saves_instanceID() throws {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day", cost: "35")]))
        let viewModel = makeZoneViewModel(shippingLine: nil, didSelectSave: { savedShippingLine = $0 })
        let option = try XCTUnwrap(viewModel.zoneSections.first?.options.first)

        // When
        viewModel.selectZoneMethod(option)
        viewModel.saveData()

        // Then
        XCTAssertEqual(viewModel.selectedMethod.methodID, "flat_rate")
        XCTAssertEqual(viewModel.selectedMethod.title, "2-Day")
        XCTAssertEqual(viewModel.selectedMethodKey, option.key)
        XCTAssertEqual(viewModel.methodTitle, "2-Day")
        XCTAssertEqual(savedShippingLine?.methodID, "flat_rate")
        XCTAssertEqual(savedShippingLine?.methodTitle, "2-Day")
        XCTAssertEqual(savedShippingLine?.total, "35.00")
        XCTAssertEqual(savedShippingLine?.instanceID, "3")
    }

    func test_selectZoneMethod_when_cost_is_a_formula_and_no_amount_was_entered_then_saves_zero() throws {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "Standard", cost: "10 * [qty]")]))
        let viewModel = makeZoneViewModel(shippingLine: nil, didSelectSave: { savedShippingLine = $0 })
        let option = try XCTUnwrap(viewModel.zoneSections.first?.options.first)

        // When
        viewModel.selectZoneMethod(option)
        viewModel.saveData()

        // Then
        XCTAssertTrue(viewModel.formattableAmountViewModel.amount.isEmpty)
        XCTAssertEqual(viewModel.methodTitle, "Standard")
        XCTAssertTrue(viewModel.enableDoneButton)
        XCTAssertEqual(savedShippingLine?.total, "0")
    }

    func test_selectZoneMethod_when_cost_is_a_formula_and_an_amount_was_entered_then_keeps_amount() throws {
        // Given
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "Standard", cost: "10 * [qty]")]))
        let viewModel = makeZoneViewModel(shippingLine: nil)
        viewModel.formattableAmountViewModel.updateAmount("12")
        let option = try XCTUnwrap(viewModel.zoneSections.first?.options.first)

        // When
        viewModel.selectZoneMethod(option)

        // Then
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "12")
        XCTAssertTrue(viewModel.enableDoneButton)
    }

    func test_selectZoneMethod_when_cost_is_empty_then_keeps_amount_not_filled_by_a_zone_method() throws {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "Standard", cost: "")]))
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "2-Day", methodID: "flat_rate", instanceID: "9", total: "35")
        let viewModel = makeZoneViewModel(shippingLine: shippingLine, didSelectSave: { savedShippingLine = $0 })
        let option = try XCTUnwrap(viewModel.zoneSections.first?.options.first)

        // When
        viewModel.selectZoneMethod(option)
        viewModel.saveData()

        // Then
        XCTAssertTrue(viewModel.enableDoneButton)
        XCTAssertEqual(savedShippingLine?.total, "35.00")
    }

    func test_selectZoneMethod_when_previous_zone_method_filled_the_amount_then_clears_amount() throws {
        // Given
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day", cost: "35"),
                                             makeMethod(zoneID: 1, instanceID: 4, title: "Pickup", cost: "", order: 1)]))
        let viewModel = makeZoneViewModel(shippingLine: nil)
        let options = try XCTUnwrap(viewModel.zoneSections.first?.options)
        viewModel.selectZoneMethod(try XCTUnwrap(options.first))

        // When
        viewModel.selectZoneMethod(try XCTUnwrap(options.last))

        // Then
        XCTAssertTrue(viewModel.formattableAmountViewModel.amount.isEmpty)
        XCTAssertEqual(viewModel.methodTitle, "Pickup")
        XCTAssertTrue(viewModel.enableDoneButton)
    }

    func test_selectZoneMethod_then_tracks_selected_shipping_method() throws {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, methodID: "local_pickup", title: "Pickup")]))
        let viewModel = makeZoneViewModel(shippingLine: nil, analytics: WooAnalytics(analyticsProvider: analyticsProvider))
        let option = try XCTUnwrap(viewModel.zoneSections.first?.options.first)

        // When
        viewModel.selectZoneMethod(option)

        // Then
        XCTAssertEqual(analyticsProvider.receivedEvents, [WooAnalyticsStat.orderShippingMethodSelected.rawValue])
        XCTAssertEqual(analyticsProvider.receivedProperties.first?["shipping_method"] as? String, "local_pickup")
    }

    func test_selectZoneMethod_when_free_shipping_then_sets_zero_amount() throws {
        // Given
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, methodID: "free_shipping", title: "Free", cost: nil)]))
        let viewModel = makeZoneViewModel(shippingLine: nil)
        viewModel.formattableAmountViewModel.updateAmount("12")
        let option = try XCTUnwrap(viewModel.zoneSections.first?.options.first)

        // When
        viewModel.selectZoneMethod(option)

        // Then
        XCTAssertEqual(viewModel.formattableAmountViewModel.normalizedAmount, "0.00")
    }

    func test_selectZoneMethod_when_store_uses_comma_decimal_separator_then_presets_amount() throws {
        // Given
        let commaStoreSettings = CurrencySettings(currencyCode: .EUR,
                                                  currencyPosition: .rightSpace,
                                                  thousandSeparator: ".",
                                                  decimalSeparator: ",",
                                                  numberOfDecimals: 2)
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, cost: "12,50")]))
        let viewModel = makeZoneViewModel(shippingLine: nil, storeCurrencySettings: commaStoreSettings)
        let option = try XCTUnwrap(viewModel.zoneSections.first?.options.first)

        // When
        viewModel.selectZoneMethod(option)

        // Then
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "12,50")
    }

    func test_selectMethod_when_line_had_an_instanceID_then_saves_instanceID_zero() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let flatRateMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(flatRateMethod)
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day")]))
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "2-Day", methodID: "flat_rate", instanceID: "3", total: "35")
        let viewModel = makeZoneViewModel(shippingLine: shippingLine, didSelectSave: { savedShippingLine = $0 })

        // When
        viewModel.selectMethod(flatRateMethod)
        viewModel.saveData()

        // Then
        XCTAssertEqual(viewModel.selectedMethodKey, .init(methodID: "flat_rate", instanceID: nil))
        XCTAssertEqual(savedShippingLine?.instanceID, "0")
    }

    func test_selectMethod_when_line_had_no_instanceID_then_saves_nil_instanceID() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let flatRateMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(flatRateMethod)
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3)]))
        let viewModel = makeZoneViewModel(shippingLine: nil, didSelectSave: { savedShippingLine = $0 })

        // When
        viewModel.selectMethod(flatRateMethod)
        viewModel.saveData()

        // Then
        XCTAssertEqual(savedShippingLine?.methodID, "flat_rate")
        XCTAssertNil(savedShippingLine?.instanceID)
    }

    func test_selectMethod_when_zone_method_was_picked_then_clears_name_and_amount() throws {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let flatRateMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(flatRateMethod)
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day", cost: "35")]))
        let viewModel = makeZoneViewModel(shippingLine: nil, didSelectSave: { savedShippingLine = $0 })
        viewModel.selectZoneMethod(try XCTUnwrap(viewModel.zoneSections.first?.options.first))

        // When
        viewModel.selectMethod(flatRateMethod)
        viewModel.saveData()

        // Then
        XCTAssertEqual(viewModel.methodTitle, "")
        XCTAssertTrue(viewModel.formattableAmountViewModel.amount.isEmpty)
        XCTAssertTrue(viewModel.enableDoneButton)
        XCTAssertEqual(savedShippingLine?.methodID, "flat_rate")
        XCTAssertNil(savedShippingLine?.instanceID)
        XCTAssertEqual(savedShippingLine?.total, "0")
    }

    func test_selectMethod_when_name_was_edited_after_picking_a_zone_method_then_keeps_name_and_clears_amount() throws {
        // Given
        let flatRateMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(flatRateMethod)
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day", cost: "35")]))
        let viewModel = makeZoneViewModel(shippingLine: nil)
        viewModel.selectZoneMethod(try XCTUnwrap(viewModel.zoneSections.first?.options.first))
        viewModel.methodTitle = "Express"

        // When
        viewModel.selectMethod(flatRateMethod)

        // Then
        XCTAssertEqual(viewModel.methodTitle, "Express")
        XCTAssertTrue(viewModel.formattableAmountViewModel.amount.isEmpty)
    }

    func test_selectMethod_when_amount_was_edited_after_picking_a_zone_method_then_keeps_amount_and_clears_name() throws {
        // Given
        let flatRateMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(flatRateMethod)
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day", cost: "35")]))
        let viewModel = makeZoneViewModel(shippingLine: nil)
        viewModel.selectZoneMethod(try XCTUnwrap(viewModel.zoneSections.first?.options.first))
        viewModel.formattableAmountViewModel.updateAmount("4")
        viewModel.formattableAmountViewModel.updateAmount("40")

        // When
        viewModel.selectMethod(flatRateMethod)

        // Then
        XCTAssertEqual(viewModel.methodTitle, "")
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "40")
    }

    func test_selectMethod_when_existing_line_has_a_preselected_zone_method_then_clears_name_and_amount() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let flatRateMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(flatRateMethod)
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day", cost: "35")]))
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "2-Day", methodID: "flat_rate", instanceID: "3", total: "35")
        let viewModel = makeZoneViewModel(shippingLine: shippingLine, didSelectSave: { savedShippingLine = $0 })

        // When
        viewModel.selectMethod(flatRateMethod)
        viewModel.saveData()

        // Then
        XCTAssertEqual(viewModel.methodTitle, "")
        XCTAssertTrue(viewModel.formattableAmountViewModel.amount.isEmpty)
        XCTAssertEqual(savedShippingLine?.instanceID, "0")
    }

    func test_selectMethod_when_no_zone_method_was_selected_then_keeps_name_and_amount() {
        // Given
        let flatRateMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(flatRateMethod)
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day", cost: "35")]))
        let viewModel = makeZoneViewModel(shippingLine: nil)
        viewModel.methodTitle = "2-Day"
        viewModel.formattableAmountViewModel.updateAmount("35")

        // When
        viewModel.selectMethod(flatRateMethod)

        // Then
        XCTAssertEqual(viewModel.methodTitle, "2-Day")
        XCTAssertEqual(viewModel.formattableAmountViewModel.amount, "35")
    }

    func test_init_when_line_has_an_instanceID_then_preselects_the_zone_method() {
        // Given
        insert(ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate"))
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day"),
                                             makeMethod(zoneID: 1, instanceID: 4, title: "Next day", order: 1)]))
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "Express", methodID: "flat_rate", instanceID: "4", total: "50")

        // When
        let viewModel = makeZoneViewModel(shippingLine: shippingLine)

        // Then
        XCTAssertEqual(viewModel.selectedMethodKey, .init(methodID: "flat_rate", instanceID: "4"))
        XCTAssertEqual(viewModel.selectedMethod.title, "Next day")
        XCTAssertEqual(viewModel.methodTitle, "Express")
        XCTAssertFalse(viewModel.enableDoneButton)
    }

    func test_init_when_line_instanceID_is_not_stored_then_preselects_the_method_type() {
        // Given
        let flatRateMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(flatRateMethod)
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3)]))
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "Old", methodID: "flat_rate", instanceID: "9", total: "50")

        // When
        let viewModel = makeZoneViewModel(shippingLine: shippingLine)

        // Then
        XCTAssertEqual(viewModel.selectedMethod, flatRateMethod)
        XCTAssertEqual(viewModel.selectedMethodKey, .init(methodID: "flat_rate", instanceID: nil))
    }

    func test_zoneSections_when_zones_are_stored_after_init_then_lists_them_and_preselects_the_zone_method() {
        // Given
        insert(ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate"))
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "Express", methodID: "flat_rate", instanceID: "4", total: "50")
        let viewModel = makeZoneViewModel(shippingLine: shippingLine)
        XCTAssertTrue(viewModel.zoneSections.isEmpty)

        // When
        insert(makeZone(zoneID: 1, name: "US", methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day"),
                                                         makeMethod(zoneID: 1, instanceID: 4, title: "Next day", order: 1)]))

        // Then
        waitUntil {
            viewModel.zoneSections.isNotEmpty
        }
        XCTAssertEqual(viewModel.zoneSections.map(\.title), ["US"])
        XCTAssertEqual(viewModel.selectedMethodKey, .init(methodID: "flat_rate", instanceID: "4"))
        XCTAssertEqual(viewModel.selectedMethod.title, "Next day")
        XCTAssertFalse(viewModel.enableDoneButton)
    }

    func test_zoneSections_when_zones_are_stored_after_the_merchant_picks_a_method_then_keeps_their_choice() {
        // Given
        let localPickupMethod = ShippingMethod(siteID: sampleSiteID, methodID: "local_pickup", title: "Local pickup")
        insert(localPickupMethod)
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "Express", methodID: "flat_rate", instanceID: "4", total: "50")
        let viewModel = makeZoneViewModel(shippingLine: shippingLine)
        viewModel.selectMethod(localPickupMethod)

        // When
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 4, title: "Next day")]))

        // Then
        waitUntil {
            viewModel.zoneSections.isNotEmpty
        }
        XCTAssertEqual(viewModel.selectedMethod, localPickupMethod)
        XCTAssertEqual(viewModel.selectedMethodKey, .init(methodID: "local_pickup", instanceID: nil))
    }

    func test_enableDoneButton_when_only_the_zone_method_instance_changes_then_returns_true() throws {
        // Given
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3, title: "2-Day", cost: "35"),
                                             makeMethod(zoneID: 1, instanceID: 4, title: "2-Day", cost: "35", order: 1)]))
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "2-Day", methodID: "flat_rate", instanceID: "3", total: "35")
        let viewModel = makeZoneViewModel(shippingLine: shippingLine)
        XCTAssertFalse(viewModel.enableDoneButton)
        let options = try XCTUnwrap(viewModel.zoneSections.first?.options)

        // When
        viewModel.selectZoneMethod(options[1])

        // Then
        XCTAssertTrue(viewModel.enableDoneButton)

        // When
        viewModel.selectZoneMethod(options[0])

        // Then
        XCTAssertFalse(viewModel.enableDoneButton)
    }

    func test_init_when_showsZoneMethods_is_false_then_has_no_zone_sections_and_saves_nil_instanceID() {
        // Given
        var savedShippingLine: Yosemite.ShippingLine?
        let flatRateMethod = ShippingMethod(siteID: sampleSiteID, methodID: "flat_rate", title: "Flat rate")
        insert(flatRateMethod)
        insert(makeZone(zoneID: 1, methods: [makeMethod(zoneID: 1, instanceID: 3)]))
        let shippingLine = ShippingLine.fake().copy(shippingID: 1, methodTitle: "2-Day", methodID: "flat_rate", instanceID: "3", total: "35")
        let viewModel = ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                                              shippingLine: shippingLine,
                                                              showsZoneMethods: false,
                                                              locale: usLocale,
                                                              storeCurrencySettings: usStoreSettings,
                                                              storageManager: storageManager,
                                                              didSelectSave: { savedShippingLine = $0 },
                                                              didSelectRemove: { _ in })

        // When
        viewModel.selectMethod(flatRateMethod)
        viewModel.saveData()

        // Then
        XCTAssertTrue(viewModel.zoneSections.isEmpty)
        XCTAssertEqual(viewModel.selectedMethod, flatRateMethod)
        XCTAssertNil(savedShippingLine?.instanceID)
    }
}

private extension ShippingLineSelectionDetailsViewModelTests {
    func insert(_ readOnlyShippingMethod: Yosemite.ShippingMethod) {
        let shippingMethod = storage.insertNewObject(ofType: StorageShippingMethod.self)
        shippingMethod.update(with: readOnlyShippingMethod)
    }

    func insert(_ readOnlyShippingMethods: [Yosemite.ShippingMethod]) {
        readOnlyShippingMethods.forEach { readOnlyShippingMethod in
            insert(readOnlyShippingMethod)
        }
    }

    func insert(_ zone: Yosemite.ShippingZone) {
        storageManager.performAndSave({ storage in
            let storageZone = storage.insertNewObject(ofType: StorageShippingZone.self)
            storageZone.update(with: zone)
            zone.methods.forEach { method in
                let storageMethod = storage.insertNewObject(ofType: StorageShippingZoneMethod.self)
                storageMethod.update(with: method)
                storageZone.addToMethods(storageMethod)
            }
        }, completion: nil, on: .main)
    }

    func makeZone(siteID: Int64? = nil,
                  zoneID: Int64,
                  name: String = "Zone",
                  order: Int64 = 0,
                  methods: [Yosemite.ShippingZoneMethod]) -> Yosemite.ShippingZone {
        ShippingZone(siteID: siteID ?? sampleSiteID, zoneID: zoneID, name: name, order: order, methods: methods)
    }

    func makeMethod(siteID: Int64? = nil,
                    zoneID: Int64,
                    instanceID: Int64,
                    methodID: String = "flat_rate",
                    title: String = "Flat rate",
                    cost: String? = "10",
                    order: Int64 = 0) -> Yosemite.ShippingZoneMethod {
        ShippingZoneMethod(siteID: siteID ?? sampleSiteID,
                           zoneID: zoneID,
                           instanceID: instanceID,
                           methodID: methodID,
                           title: title,
                           order: order,
                           enabled: true,
                           cost: cost)
    }

    func makeZoneViewModel(shippingLine: Yosemite.ShippingLine?,
                           storeCurrencySettings: CurrencySettings? = nil,
                           analytics: Analytics = ServiceLocator.analytics,
                           didSelectSave: @escaping (Yosemite.ShippingLine) -> Void = { _ in }) -> ShippingLineSelectionDetailsViewModel {
        ShippingLineSelectionDetailsViewModel(siteID: sampleSiteID,
                                              shippingLine: shippingLine,
                                              showsZoneMethods: true,
                                              locale: usLocale,
                                              storeCurrencySettings: storeCurrencySettings ?? usStoreSettings,
                                              storageManager: storageManager,
                                              analytics: analytics,
                                              didSelectSave: didSelectSave,
                                              didSelectRemove: { _ in })
    }
}
