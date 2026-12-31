import Testing
import Foundation
import Fakes
@testable import PointOfSale
import protocol WooFoundation.Analytics
import protocol Yosemite.PointOfSaleBarcodeScanServiceProtocol
import protocol Yosemite.POSOrderableItem
import enum Yosemite.POSItem
import struct Yosemite.POSCustomAmount
import struct Yosemite.POSItemIdentifier
@testable import struct Yosemite.POSSimpleProduct
import struct Yosemite.Order
import struct Yosemite.POSParkedCart
import struct Yosemite.POSParkedCartSnapshot
import struct Yosemite.OrderItem
import struct Yosemite.POSReceiptInformation
import struct Yosemite.ReceiptCashDetails
import protocol Yosemite.PointOfSaleSettingsServiceProtocol
import protocol Yosemite.POSSearchHistoryProviding
import enum Hardware.HIDBarcodeParserError
import protocol Yosemite.POSCatalogSyncCoordinatorProtocol
import enum Yosemite.POSCatalogSyncState
import protocol Yosemite.ReceiptPrinterServiceProtocol
import struct Yosemite.PrinterDevice
import enum Yosemite.PrinterError
import enum Yosemite.POSItemType
import enum WooFoundationCore.WooAnalyticsStat
import Combine

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct PointOfSaleAggregateModelTests {
    @MainActor struct OrderStageTests {
        @Test func inits_with_building_order_stage() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel()
            // Then
            #expect(sut.orderStage == .building)
        }

        @Test func startNewCart_removes_all_items_from_cart_and_moves_back_to_building() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel()
            sut.addToCart(makePurchasableItem())
            await sut.checkOut()
            try #require(sut.orderStage == .finalizing)
            try #require(!sut.cart.isEmpty)

            // When
            sut.startNewCart()

            // Then
            #expect(sut.orderStage == .building)
            #expect(sut.cart.isEmpty)
        }

        @Test func test_start_new_cart_when_called_then_requests_checkout_timing_reset() throws {
            // Given
            let tracker = MockPOSCollectOrderPaymentAnalyticsTracker()
            let sut = makePointOfSaleAggregateModel(collectOrderPaymentAnalyticsTracker: tracker)
            try #require(!tracker.didResetCheckoutTiming)

            // When
            sut.startNewCart()

            // Then
            #expect(tracker.didResetCheckoutTiming)
        }

        @Test func checkOut_moves_to_finalizing_order_stage() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel()
            sut.addToCart(makePurchasableItem())

            // When
            await sut.checkOut()

            // Then
            #expect(sut.orderStage == .finalizing)
        }

        @Test func addMoreToCart_moves_to_building_order_stage() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel()
            sut.addToCart(makePurchasableItem())
            await sut.checkOut()
            try #require(sut.orderStage == .finalizing)

            // When
            sut.addMoreToCart()

            // Then
            #expect(sut.orderStage == .building)
        }
    }

    @MainActor struct CartTests {
        private let analytics: MockPOSAnalytics

        init() {
            analytics = MockPOSAnalytics()
        }

        @Test func addLoadingItem_adds_loading_item_to_cart() async throws {
            // Given
            var cart = Cart()
            try #require(cart.purchasableItems.isEmpty)

            // When
            let loadingItem = cart.addLoadingItem()

            // Then
            #expect(cart.purchasableItems.count == 1)
            #expect(cart.latestScannedItemID == loadingItem.id)
            let item = try #require(cart.purchasableItems.first)
            #expect(item.id == loadingItem.id)
            guard case .loading = item.state else {
                throw CartTestError.unexpectedItemStateInCart
            }
        }

        @Test func updateLoadingItem_updates_loading_item_with_simple_product() async throws {
            // Given
            var cart = Cart()
            let loadingItem = cart.addLoadingItem()
            let purchasableItem = makePurchasableItem(name: "Test Product")

            // When
            cart.updateLoadingItem(id: loadingItem.id, with: purchasableItem)

            // Then
            #expect(cart.purchasableItems.count == 1)
            let item = try #require(cart.purchasableItems.first)
            #expect(item.id == loadingItem.id)
            guard case .loaded(let loadedItem) = item.state else {
                throw CartTestError.unexpectedItemStateInCart
            }
            #expect(loadedItem.name == "Test Product")
        }

        @Test func addItem_results_in_a_non_empty_cart() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            try #require(sut.cart.isEmpty)
            let item = makePurchasableItem()

            // When
            sut.addToCart(item)

            // Then
            #expect(!sut.cart.isEmpty)
        }

        @Test func addItem_puts_new_items_first_in_the_cart() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            let items = [makePurchasableItem(), makePurchasableItem(), makePurchasableItem()]

            // When
            items.forEach(sut.addToCart(_:))

            // Then
            let cartItemIDs = try sut.cart.purchasableItems.map { purchasableItem in
                guard case let .loaded(item) = purchasableItem.state else {
                    throw CartTestError.unexpectedItemStateInCart
                }
                return item.id
            }
            #expect(cartItemIDs == items.reversed().map(\.id))
        }

        @Test func removeItem_after_adding_two_items_removes_item_correctly() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            let item = makePurchasableItem(name: "Item 1")
            let anotherItem = makePurchasableItem(name: "Item 2")

            sut.addToCart(item)
            sut.addToCart(anotherItem)
            try #require(sut.cart.purchasableItems.count == 2)

            // When
            let firstItem = try #require(sut.cart.purchasableItems.first)
            sut.remove(cartItem: firstItem)

            // Then
            #expect(sut.cart.purchasableItems.count == 1)
            #expect(sut.cart.purchasableItems.first?.title == "Item 1")
        }

        @Test func removeAllItemsFromCart_removes_everything() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            let item = makePurchasableItem(name: "Item 1")
            let anotherItem = makePurchasableItem(name: "Item 2")

            sut.addToCart(item)
            sut.addToCart(anotherItem)
            try #require(sut.cart.purchasableItems.count == 2)

            // When
            sut.removeAllItemsFromCart()

            // Then
            #expect(sut.cart.isEmpty)
        }

        @Test(arguments: [true, false])
        func test_upsertCustomAmount_when_confirmed_then_saves_tax_choice_for_current_store(isTaxable: Bool) {
            // Given
            let preferences = MockPOSCustomAmountTaxPreferences()
            let sut = makePointOfSaleAggregateModel(siteID: 123, customAmountTaxPreferences: preferences)
            let original = POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: !isTaxable)
            sut.upsertCustomAmount(original, mode: .add)
            #expect(preferences.values[123] == !isTaxable)

            // When
            let updated = POSCustomAmount(id: original.id, name: original.name, amount: "25.00", isTaxable: isTaxable)
            sut.upsertCustomAmount(updated, mode: .edit)

            // Then
            #expect(preferences.savedSiteIDs == [123, 123])
            #expect(preferences.values[123] == isTaxable)
            #expect(sut.defaultCustomAmountIsTaxable == isTaxable)
            #expect(sut.cart.customAmounts == [updated])
        }

        @Test func test_defaultCustomAmountIsTaxable_when_stores_differ_then_reads_each_stores_preference() {
            // Given
            let preferences = MockPOSCustomAmountTaxPreferences()
            preferences.values[123] = true
            let firstStore = makePointOfSaleAggregateModel(siteID: 123, customAmountTaxPreferences: preferences)
            let secondStore = makePointOfSaleAggregateModel(siteID: 456, customAmountTaxPreferences: preferences)

            // When, Then
            #expect(firstStore.defaultCustomAmountIsTaxable)
            #expect(secondStore.defaultCustomAmountIsTaxable == false)
            #expect(preferences.savedSiteIDs.isEmpty)
        }

        @Test func test_customAmountFlow_when_cancelled_then_does_not_save_tax_preference() {
            // Given
            let preferences = MockPOSCustomAmountTaxPreferences()
            preferences.values[123] = true
            let sut = makePointOfSaleAggregateModel(siteID: 123, customAmountTaxPreferences: preferences)
            sut.customAmountFlow = .add

            // When
            sut.customAmountFlow = nil

            // Then
            #expect(preferences.savedSiteIDs.isEmpty)
            #expect(sut.defaultCustomAmountIsTaxable)
            #expect(sut.cart.customAmounts.isEmpty)
        }

        @Test func test_startAddingCustomAmount_when_entry_row_is_tapped_then_tracks_once_and_opens_empty_draft() throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)

            // When
            sut.startAddingCustomAmount()
            sut.startAddingCustomAmount()

            // Then
            let events = analytics.events.filter { $0.eventName == "custom_amount_entry_row_tapped" }
            #expect(events.count == 1)
            #expect(try #require(events.first).properties.isEmpty)
            #expect(sut.customAmountFlow == .add)
            #expect(sut.cart.customAmounts.isEmpty)
            #expect(analytics.events.contains { $0.eventName == "custom_amount_submitted" } == false)
        }

        @Test func test_startAddingCustomAmount_when_reopened_after_cancelling_then_tracks_each_entry_without_submission() {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            sut.startAddingCustomAmount()
            sut.customAmountFlow = nil

            // When
            sut.startAddingCustomAmount()
            sut.customAmountFlow = nil

            // Then
            #expect(analytics.events.filter { $0.eventName == "custom_amount_entry_row_tapped" }.count == 2)
            #expect(analytics.events.contains { $0.eventName == "custom_amount_submitted" } == false)
            #expect(analytics.events.contains { $0.eventName == "item_removed_from_cart" } == false)
            #expect(sut.cart.customAmounts.isEmpty)
        }

        @Test func test_customAmountFlow_when_editing_cart_item_then_does_not_track_entry_row_tap() {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            let item = POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: true)
            sut.upsertCustomAmount(item, mode: .add)

            // When
            sut.customAmountFlow = .edit(item)
            sut.customAmountFlow = nil

            // Then
            #expect(analytics.events.contains { $0.eventName == "custom_amount_entry_row_tapped" } == false)
            #expect(analytics.events.filter { $0.eventName == "custom_amount_submitted" }.count == 1)
        }

        @Test func upsertCustomAmount_adds_a_new_custom_amount_to_cart() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            try #require(sut.cart.customAmounts.isEmpty)
            let customAmount = POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: true)

            // When
            sut.upsertCustomAmount(customAmount, mode: .add)

            // Then
            #expect(sut.cart.customAmounts.count == 1)
            #expect(sut.cart.customAmounts.first == customAmount)
        }

        @Test(arguments: [true, false])
        func upsertCustomAmount_with_add_mode_tracks_pointOfSaleCustomAmountSubmitted(isTaxable: Bool) async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            let customAmount = POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: isTaxable)

            // When
            sut.upsertCustomAmount(customAmount, mode: .add)

            // Then
            let submissions = analytics.events.filter { $0.eventName == "custom_amount_submitted" }
            #expect(submissions.count == 1)
            let event = try #require(submissions.first)
            #expect(event.properties["mode"] as? String == "add")
            #expect(event.properties["is_taxable"] as? Bool == isTaxable)
            #expect(event.properties.count == 2)
        }

        @Test(arguments: [true, false])
        func upsertCustomAmount_with_edit_mode_tracks_pointOfSaleCustomAmountSubmitted(isTaxable: Bool) async throws {
            // Given - first add, then edit
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            let original = POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: !isTaxable)
            sut.upsertCustomAmount(original, mode: .add)

            // When
            let updated = POSCustomAmount(id: original.id, name: "Tip", amount: "12.50", isTaxable: isTaxable)
            sut.upsertCustomAmount(updated, mode: .edit)

            // Then
            let submissions = analytics.events.filter { $0.eventName == "custom_amount_submitted" }
            #expect(submissions.count == 2)
            #expect(submissions.filter { $0.properties["mode"] as? String == "edit" }.count == 1)
            let editEvent = try #require(submissions.last)
            #expect(editEvent.properties["mode"] as? String == "edit")
            #expect(editEvent.properties["is_taxable"] as? Bool == isTaxable)
            #expect(editEvent.properties.count == 2)
        }

        @Test func upsertCustomAmount_replaces_existing_custom_amount_by_id() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            let id = UUID()
            let original = POSCustomAmount(id: id, name: "Service fee", amount: "10.00", isTaxable: true)
            sut.upsertCustomAmount(original, mode: .add)
            try #require(sut.cart.customAmounts.count == 1)

            // When
            let updated = POSCustomAmount(id: id, name: "Tip", amount: "12.50", isTaxable: false)
            sut.upsertCustomAmount(updated, mode: .edit)

            // Then
            #expect(sut.cart.customAmounts.count == 1)
            #expect(sut.cart.customAmounts.first == updated)
        }

        @Test func removeCustomAmount_removes_the_matching_custom_amount() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            let first = POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: true)
            let second = POSCustomAmount(name: "Delivery", amount: "5.00", isTaxable: false)
            sut.upsertCustomAmount(first, mode: .add)
            sut.upsertCustomAmount(second, mode: .add)
            try #require(sut.cart.customAmounts.count == 2)

            // When
            sut.removeCustomAmount(id: first.id)

            // Then
            #expect(sut.cart.customAmounts.count == 1)
            #expect(sut.cart.customAmounts.first?.id == second.id)
        }

        @Test func customAmountFlow_starts_nil() async throws {
            let sut = makePointOfSaleAggregateModel(analytics: analytics)

            #expect(sut.customAmountFlow == nil)
        }

        @Test func customAmountFlow_set_to_add_then_nil_drives_cover_lifecycle() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)

            // When set to a value
            sut.customAmountFlow = .add

            // Then
            #expect(sut.customAmountFlow == .add)

            // When cleared
            sut.customAmountFlow = nil

            // Then
            #expect(sut.customAmountFlow == nil)
        }

        @Test func customAmountFlow_set_to_edit_then_nil_drives_cover_lifecycle() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            let customAmount = POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: false)

            // When set to a value
            sut.customAmountFlow = .edit(customAmount)

            // Then
            #expect(sut.customAmountFlow == .edit(customAmount))

            // When cleared
            sut.customAmountFlow = nil

            // Then
            #expect(sut.customAmountFlow == nil)
        }

        @Test func upsertCustomAmount_does_not_mutate_customAmountFlow() async throws {
            // Given - the edit flow is open on one entry
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            let original = POSCustomAmount(name: "Service fee", amount: "10.00", isTaxable: false)
            sut.upsertCustomAmount(original, mode: .add)
            sut.customAmountFlow = .edit(original)

            // When the merchant submits an updated value
            let updated = POSCustomAmount(id: original.id, name: "Service fee", amount: "12.00", isTaxable: false)
            sut.upsertCustomAmount(updated, mode: .edit)

            // Then upsert leaves the flow alone — dismissal is the caller's responsibility
            #expect(sut.customAmountFlow == .edit(original))
        }

        @Test func removeAllItemsFromCart_clears_custom_amounts_too() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            sut.addToCart(makePurchasableItem())
            sut.upsertCustomAmount(POSCustomAmount(name: "Tip", amount: "5.00", isTaxable: false), mode: .add)
            try #require(!sut.cart.isEmpty)

            // When
            sut.removeAllItemsFromCart()

            // Then
            #expect(sut.cart.isEmpty)
            #expect(sut.cart.customAmounts.isEmpty)
        }

        @Test func removeAllItemsFromCartOfCouponType_removes_coupons() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)
            let item = makePurchasableItem(name: "Item 1")
            let anotherItem = makePurchasableItem(name: "Item 2")
            let couponItem = makeCouponItem(code: "VALID")
            sut.addToCart(item)
            sut.addToCart(anotherItem)
            sut.addToCart(couponItem)
            try #require(sut.cart.purchasableItems.count == 2)
            try #require(sut.cart.coupons.count == 1)

            // When
            sut.removeAllItemsFromCart(types: [.coupon])

            // Then
            #expect(sut.cart.purchasableItems.count == 2)
            #expect(sut.cart.coupons.isEmpty)
        }

        enum CartTestError: Error {
            case unexpectedItemStateInCart
        }
    }

    @MainActor struct OrderTests {
        private let cardPresentPaymentService = MockCardPresentPaymentService()
        private let orderController = MockPointOfSaleOrderController()

        init() {
            orderController.orderStateToReturn = makeLoadedOrderState(cartTotal: "$0.00")
        }

        @Test func startNewCart_calls_clearOrder() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
            )

            sut.addToCart(makePurchasableItem())

            // When
            sut.startNewCart()

            // Then
            #expect(orderController.clearOrderWasCalled == true)
        }

        @Test func checkout_with_items_calls_sync_order() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
            )

            sut.addToCart(makePurchasableItem())
            sut.addToCart(makePurchasableItem())
            let item = try #require(sut.cart.purchasableItems.first)

            // When
            await sut.checkOut()

            let passedItem = try #require(orderController.spyCartProducts?.first)
            #expect(passedItem.id == item.id)
        }

        // The UI prevents no-item checkouts, but it's the controller's responsibility to handle this.
        @Test func checkOut_without_items_calls_sync_order() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
            )

            sut.addToCart(makePurchasableItem())
            sut.removeAllItemsFromCart()

            // When
            await sut.checkOut()

            // Then
            #expect(orderController.syncOrderWasCalled == true)
            #expect(orderController.spyCartProducts?.isEmpty == true)
        }

        @Test func when_collectPayment_is_called_channel_is_set_to_pos() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            sut.addToCart(makePurchasableItem())
            cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)
            orderController.orderStateToReturn = makeLoadedOrderState(orderTotal: "$1.00", orderTotalDecimal: 1)

            // When
            await sut.checkOut()
            #expect(cardPresentPaymentService.collectPaymentWasCalled)

            // Then
            #expect(cardPresentPaymentService.collectPaymentChannel == .pos)
        }

        private func makeCheckoutWithReader() -> PointOfSaleAggregateModel {
            let sut = makePointOfSaleAggregateModel(cardPresentPaymentService: cardPresentPaymentService,
                                                    orderController: orderController)
            let order = Order.fake().copy(siteID: 123, orderID: 456, orderKey: "key", status: .autoDraft,
                                          currency: "USD", total: "10.00")
            orderController.orderStateToReturn = makeLoadedOrderState(orderTotal: "$10.00", orderTotalDecimal: 10, order: order)
            cardPresentPaymentService.connectedReader = .init(name: "Reader", batteryLevel: 0.7)
            sut.addToCart(makePurchasableItem())
            return sut
        }

        @Test func test_checkOut_when_new_order_and_reader_connected_then_first_attempt_can_skip_fetch() async throws {
            // Given
            let sut = makeCheckoutWithReader()

            // When
            await sut.checkOut()

            // Then
            let payment = try #require(cardPresentPaymentService.spyCardPaymentOrders.first)
            #expect(payment.canSkipFetch())
        }

        @Test func test_checkOut_when_payment_auto_resumes_before_order_is_created_then_first_attempt_can_skip_fetch() async throws {
            // Given
            let sut = makeCheckoutWithReader()
            orderController.onSyncOrderCalled = { [weak sut] in await sut?.paymentModel.startPayment() }

            // When
            await sut.checkOut()

            // Then
            #expect(cardPresentPaymentService.spyCardPaymentOrders.count == 1)
            let payment = try #require(cardPresentPaymentService.spyCardPaymentOrders.first)
            #expect(payment.canSkipFetch())
        }

        @Test func test_checkOut_when_switching_to_scan_to_pay_during_reader_setup_then_requires_fetch() async throws {
            // Given
            let sut = makeCheckoutWithReader()
            cardPresentPaymentService.collectPaymentOverride = { .cancellation }
            await sut.checkOut()
            let payment = try #require(cardPresentPaymentService.spyCardPaymentOrders.first)
            try #require(payment.canSkipFetch())

            // When
            await sut.paymentModel.startScanToPayPayment()

            // Then
            #expect(!payment.canSkipFetch())
        }

        @Test func test_checkOut_when_retry_overlaps_reader_setup_then_both_attempts_require_fetch() async throws {
            // Given
            let sut = makeCheckoutWithReader()
            cardPresentPaymentService.collectPaymentOverride = { .cancellation }
            await sut.checkOut()
            let payment = try #require(cardPresentPaymentService.spyCardPaymentOrders.first)
            try #require(payment.canSkipFetch())

            // When
            await sut.cancelThenCollectPayment()

            // Then
            #expect(cardPresentPaymentService.spyCardPaymentOrders.count == 2)
            #expect(cardPresentPaymentService.spyCardPaymentOrders.allSatisfy { !$0.canSkipFetch() })
        }

        @Test func test_checkOut_when_leaving_and_returning_to_checkout_then_requires_fetch() async throws {
            // Given
            let sut = makeCheckoutWithReader()
            cardPresentPaymentService.collectPaymentOverride = { .cancellation }
            await sut.checkOut()

            // When
            sut.leaveCheckout()
            orderController.syncOrderResultToReturn = .success(.orderNotChanged)
            await sut.checkOut()

            // Then
            #expect(cardPresentPaymentService.spyCardPaymentOrders.count == 2)
            #expect(cardPresentPaymentService.spyCardPaymentOrders.allSatisfy { !$0.canSkipFetch() })
        }

        @Test func test_checkOut_when_another_order_is_created_then_its_first_attempt_can_skip_fetch() async throws {
            // Given
            let sut = makeCheckoutWithReader()
            cardPresentPaymentService.collectPaymentOverride = { .cancellation }
            await sut.checkOut()

            // When
            sut.leaveCheckout()
            await sut.checkOut()

            // Then
            try #require(cardPresentPaymentService.spyCardPaymentOrders.count == 2)
            #expect(!cardPresentPaymentService.spyCardPaymentOrders[0].canSkipFetch())
            #expect(cardPresentPaymentService.spyCardPaymentOrders[1].canSkipFetch())
        }

        @Test func test_checkOut_when_order_creation_is_slow_then_skip_window_starts_at_the_response() async throws {
            // Given
            let sut = makeCheckoutWithReader()
            var respondedAt = ContinuousClock.now
            orderController.onSyncOrderCalled = {
                try? await Task.sleep(for: .milliseconds(20))
                respondedAt = .now
            }

            // When
            await sut.checkOut()

            // Then
            let payment = try #require(cardPresentPaymentService.spyCardPaymentOrders.first)
            #expect(payment.canSkipFetch(at: respondedAt.advanced(by: .seconds(10))))
        }

        @Test func test_checkOut_when_reader_connects_after_checkout_then_requires_fetch() async throws {
            // Given
            let sut = makeCheckoutWithReader()
            cardPresentPaymentService.connectedReader = nil
            await sut.checkOut()

            // When
            await fireOnce { fire in
                cardPresentPaymentService.onCollectPaymentCalled = { fire() }
                cardPresentPaymentService.connectedReader = .init(name: "Reader", batteryLevel: 0.7)
            }

            // Then
            let payment = try #require(cardPresentPaymentService.spyCardPaymentOrders.first)
            #expect(!payment.canSkipFetch())
        }

        @Test func leaveCheckout_whileSyncing_prevents_card_collection_when_sync_finishes() async throws {
            // Given
            let cardPresentPaymentService = MockCardPresentPaymentService()
            let orderController = MockPointOfSaleOrderController()
            let itemsController = MockPointOfSaleItemsController()
            let tracker = MockPOSCollectOrderPaymentAnalyticsTracker()
            var releaseSyncOrder: (() -> Void)?
            var checkoutTask: Task<Void, Never>?
            cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)
            orderController.orderStateToReturn = makeLoadedOrderState(orderTotal: "$1.00", orderTotalDecimal: 1)
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                collectOrderPaymentAnalyticsTracker: tracker)
            sut.addToCart(makePurchasableItem())

            // When
            await fireOnce { fire in
                orderController.onSyncOrderCalled = {
                    await withCheckedContinuation { continuation in
                        releaseSyncOrder = {
                            continuation.resume()
                        }
                        fire()
                    }
                }
                checkoutTask = Task { @MainActor in
                    await sut.checkOut()
                }
            }

            sut.leaveCheckout()
            releaseSyncOrder?()
            await checkoutTask?.value

            // Then
            #expect(sut.orderStage == .building)
            #expect(cardPresentPaymentService.collectPaymentWasCalled == false)
            #expect(tracker.orderSyncSuccessCount == 0)
        }

        @Test(arguments: [
            PointOfSalePaymentState(card: .cardPaymentSuccessful, cash: .idle),
            PointOfSalePaymentState(card: .idle, cash: .paymentSuccess),
            PointOfSalePaymentState(card: .idle, cash: .idle, scanToPay: .paymentSuccess),
            PointOfSalePaymentState(card: .idle, cash: .idle, markAsPaid: .paymentSuccess)
        ])
        func leaveCheckout_when_payment_succeeded_then_starts_new_cart(paymentState: PointOfSalePaymentState) async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            sut.addToCart(makePurchasableItem())
            await sut.checkOut()
            sut.setPreviewState(paymentState: paymentState, inlineMessage: nil)
            try #require(sut.orderStage == .finalizing)

            // When
            sut.leaveCheckout()

            // Then
            #expect(sut.cart.isEmpty)
            #expect(orderController.clearOrderWasCalled)
            #expect(sut.orderStage == .building)
            #expect(sut.paymentState == .idle)
        }

        @Test func leaveCheckout_when_payment_not_completed_then_keeps_cart_and_order() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            sut.addToCart(makePurchasableItem())
            await sut.checkOut()
            sut.setPreviewState(paymentState: PointOfSalePaymentState(card: .acceptingCard, cash: .idle), inlineMessage: nil)
            try #require(sut.orderStage == .finalizing)

            // When
            sut.leaveCheckout()

            // Then
            #expect(!sut.cart.isEmpty)
            #expect(!orderController.clearOrderWasCalled)
            #expect(sut.orderStage == .building)
            #expect(sut.paymentState == .idle)
        }

        @Test func sendReceipt_when_invoked_then_calls_receiptSender() async throws {
            // Given
            let receiptSender = MockPOSReceiptSender()
            let order = Order.fake().copy(orderID: 42)
            orderController.orderStateToReturn = makeLoadedOrderState(
                orderTotal: "$10.00",
                orderTotalDecimal: 10,
                order: order)
            cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)

            let sut = makePointOfSaleAggregateModel(
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                receiptSender: receiptSender)

            // Trigger checkout to set currentOrder in the payment controller
            await sut.checkOut()

            // When
            try await sut.sendReceipt(to: "test@example.com")

            // Then
            #expect(receiptSender.sendReceiptWasCalled == true)
            #expect(receiptSender.sendReceiptCalledWithOrderID == 42)
            #expect(receiptSender.sendReceiptCalledWithEmail == "test@example.com")
        }

        @Test func sendReceipt_when_invoked_with_error_then_returns_error() async throws {
            // Given
            let receiptSender = MockPOSReceiptSender()
            let expectedError = NSError(domain: "some error", code: -1)
            receiptSender.sendReceiptErrorToThrow = expectedError
            let order = Order.fake().copy(orderID: 42)
            orderController.orderStateToReturn = makeLoadedOrderState(
                orderTotal: "$10.00",
                orderTotalDecimal: 10,
                order: order)
            cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)

            let sut = makePointOfSaleAggregateModel(
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                receiptSender: receiptSender)

            // Trigger checkout to set currentOrder in the payment controller
            await sut.checkOut()

            do {
                // When
                try await sut.sendReceipt(to: "test@example.com")
                Issue.record("Expected error to be thrown")
            } catch {
                // Then
                let nsError = error as NSError
                #expect(nsError.domain == expectedError.domain)
                #expect(nsError.code == expectedError.code)
            }
        }

        @Test func printReceipt_when_invoked_then_prints_current_order_on_printer() async throws {
            // Given
            let printer = MockReceiptPrinterService()
            let order = Order.fake().copy(orderID: 42)
            orderController.orderStateToReturn = makeLoadedOrderState(
                orderTotal: "$10.00",
                orderTotalDecimal: 10,
                order: order)
            cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)

            let sut = makePointOfSaleAggregateModel(
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                receiptPrinter: printer)

            // Trigger checkout to set currentOrder in the payment controller
            await sut.checkOut()

            // When
            try await sut.printReceipt(#require(sut.printableReceipt))

            // Then
            #expect(printer.printedOrder?.orderID == 42)
            #expect(printer.printedStoreInformation != nil)
        }

        @Test func printReceipt_after_refreshReceiptStoreInformation_prints_fresh_store_information() async throws {
            // Given a connected printer, a current order, and store settings that changed this session
            let printer = MockReceiptPrinterService()
            let order = Order.fake().copy(orderID: 42)
            orderController.orderStateToReturn = makeLoadedOrderState(
                orderTotal: "$10.00",
                orderTotalDecimal: 10,
                order: order)
            cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)

            let settingsService = MockPointOfSaleSettingsService()
            settingsService.retrievePointOfSaleSettingsResult = .success(
                POSReceiptInformation(storeName: nil,
                                      storeAddress: nil,
                                      phone: "555-0100",
                                      email: nil,
                                      refundReturnsPolicy: nil))
            let pluginsService = MockPluginsService()
            pluginsService.setMockPlugin(.wooCommerce, systemPlugin: .fake().copy(version: "99.0.0", active: true))
            let settingsController = MockPOSSettingsController()
            settingsController.storeViewModel = POSSettingsStoreViewModel(
                siteID: 123,
                settingsService: settingsService,
                pluginsService: pluginsService,
                defaultSiteName: "Sample Store",
                siteSettings: [],
                receiptSettingsAdminURL: "")

            let sut = makePointOfSaleAggregateModel(
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                settingsController: settingsController,
                receiptPrinter: printer)

            // Trigger checkout to set currentOrder in the payment controller
            await sut.checkOut()

            // When
            await sut.refreshReceiptStoreInformation()
            try await sut.printReceipt(#require(sut.printableReceipt))

            // Then the settings are re-fetched and the fresh values reach the printout
            #expect(settingsService.retrievePointOfSaleSettingsWasCalled == true)
            #expect(printer.printedStoreInformation?.phone == "555-0100")
        }

        @Test func when_pointOfSaleClosed_then_order_is_cleared_up() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            sut.addToCart(makePurchasableItem())

            // When
            sut.pointOfSaleClosed()

            // Then
            #expect(orderController.clearOrderWasCalled == true)
            #expect(cardPresentPaymentService.cancelPaymentCalled == true)
        }
    }

    @MainActor struct PaymentTests {
        private let cardPresentPaymentService = MockCardPresentPaymentService()
        private let orderController = MockPointOfSaleOrderController()

        @Test func init_sets_card_paymentState_to_idle() async throws {
            // Given that we don't specify a payment state
            // When we init
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            // Then
            #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .idle))
            #expect(sut.paymentState.activePaymentMethod == .card)
        }

        @Test func activePaymentMethod_returns_card_when_cash_is_idle() async throws {
            // Given
            let paymentState = PointOfSalePaymentState(card: .acceptingCard, cash: .idle)

            // Then
            #expect(paymentState.activePaymentMethod == .card)
        }

        @Test func activePaymentMethod_returns_cash_when_cash_is_not_idle() async throws {
            // Given
            let paymentState = PointOfSalePaymentState(card: .acceptingCard, cash: .collectingCash)

            // Then
            #expect(paymentState.activePaymentMethod == .cash)
        }

        @Test func activePaymentMethod_returns_cash_when_cash_is_paymentSuccess() async throws {
            // Given
            let paymentState = PointOfSalePaymentState(card: .idle, cash: .paymentSuccess)

            // Then
            #expect(paymentState.activePaymentMethod == .cash)
        }

        @Test func startNewCart_sets_card_payment_state_to_idle() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                paymentState: PointOfSalePaymentState(card: .cardPaymentSuccessful, cash: .idle))

            // When
            sut.startNewCart()

            // Then
            #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .idle))
        }

        @Test func startNewCart_sets_payment_message_to_nil() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            // Activate session subscriptions via checkout
            await sut.checkOut()
            cardPresentPaymentService.paymentEvent = .show(eventDetails: .paymentSuccess(done: {}))
            try #require(sut.cardPresentPaymentInlineMessage != nil)

            // When
            sut.startNewCart()

            // Then
            #expect(sut.cardPresentPaymentInlineMessage == nil)
        }

        @Test func addMoreToCart_sets_card_payment_state_to_idle() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                paymentState: PointOfSalePaymentState(card: .cardPaymentSuccessful, cash: .idle))

            // When
            sut.addMoreToCart()

            // Then
            #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .idle))
        }

        @Test func addMoreToCart_sets_payment_message_to_nil() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            // Activate session subscriptions via checkout
            await sut.checkOut()
            cardPresentPaymentService.paymentEvent = .show(
                eventDetails: .tapSwipeOrInsertCard(
                    inputMethods: [.tap, .swipe, .insert],
                    cancelPayment: {})
            )
            try #require(sut.cardPresentPaymentInlineMessage != nil)

            // When
            sut.addMoreToCart()

            // Then
            #expect(sut.cardPresentPaymentInlineMessage == nil)
        }

        @Test func startCashPayment_calls_for_ongoing_card_payment_cancellation() async {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            // When / Then
            await fireOnce { fire in
                cardPresentPaymentService.onCancelPaymentCalled = {
                    fire()
                }
                sut.startCashPayment()

                #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .collectingCash))
            }
            #expect(cardPresentPaymentService.cancelPaymentCalled == true)
        }

        @Test func startCashPayment_sets_payment_state_to_collectingCash() {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            // When
            sut.startCashPayment()

            // Then
            #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .collectingCash))
        }

        @Test func cancelCashPayment_resets_payment_state_to_idle() async {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            sut.startCashPayment()
            #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .collectingCash))

            // When
            await sut.cancelCashPayment()

            // Then
            #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .idle))
        }

        @Test func cancelCashPayment_maintains_order_stage_as_finalizing() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            #expect(sut.orderStage == .building)

            await sut.checkOut()
            #expect(sut.orderStage == .finalizing)

            sut.startCashPayment()
            #expect(sut.paymentState == PointOfSalePaymentState(card: .idle, cash: .collectingCash))

            // When
            await sut.cancelCashPayment()

            // Then
            #expect(sut.orderStage == .finalizing)
        }

        @Test func cardPresentPaymentInlineMessage_when_paymentSuccess_then_total_set() async throws {
            // Given order totals:
            // Note that orderTotal is used, but the Order values are given for test robustness.
            orderController.orderStateToReturn = makeLoadedOrderState(
                orderTotal: "$52.30",
                orderTotalDecimal: 52.3,
                order: Order.fake().copy(currency: "$", total: "52.30"))
            cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            // Trigger checkout to populate formattedOrderTotalPrice in the payment controller
            await sut.checkOut()

            // Then — the payment success event is fired by the mock's collectPayment
            guard case .paymentSuccess(let viewModel) = sut.cardPresentPaymentInlineMessage else {
                Issue.record("Expected cardPresentPaymentInlineMessage to be paymentSuccess")
                return
            }
            #expect(viewModel.message == "A card payment of $52.30 was successfully made.")
        }

        @Test func paymentIntentCreationErrorMessage_when_paymentIntentCreationError_tryAgain_cancels_payment() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            struct TestError: Error {}

            // Activate session subscriptions via checkout
            await sut.checkOut()

            // When paymentIntentCreationError event is received
            cardPresentPaymentService.paymentEvent = .show(
                eventDetails: .paymentIntentCreationError(error: TestError(), cancelPayment: {})
            )

            // Then
            guard case .paymentIntentCreationError(let viewModel) = sut.cardPresentPaymentInlineMessage else {
                Issue.record("Expected cardPresentPaymentInlineMessage to be paymentIntentCreationError")
                return
            }
            let tryAgainAction = viewModel.tryAgainButtonViewModel.actionHandler

            tryAgainAction()
            #expect(cardPresentPaymentService.cancelPaymentCalled == true)
        }

        @Test func paymentIntentCreationErrorMessage_when_paymentIntentCreationError_editOrder_moves_back_to_building() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            struct TestError: Error {}
            await sut.checkOut()

            // When paymentIntentCreationError event is received
            cardPresentPaymentService.paymentEvent = .show(
                eventDetails: .paymentIntentCreationError(error: TestError(), cancelPayment: {})
            )

            // Then
            guard case .paymentIntentCreationError(let viewModel) = sut.cardPresentPaymentInlineMessage,
                  let editOrderAction = viewModel.editOrderButtonViewModel?.actionHandler
            else {
                Issue.record("Expected cardPresentPaymentInlineMessage to be paymentIntentCreationError")
                return
            }

            try #require(sut.orderStage == .finalizing)
            editOrderAction()
            #expect(sut.orderStage == .building)
        }

        @Test func checkOut_when_reader_connects_collectPayment_called() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            cardPresentPaymentService.connectedReader = nil

            orderController.orderStateToReturn = makeLoadedOrderState(orderTotal: "$1.00", orderTotalDecimal: 1)

            await sut.checkOut()
            #expect(cardPresentPaymentService.collectPaymentWasCalled == false)

            await fireOnce { fire in
                cardPresentPaymentService.onCollectPaymentCalled = { fire() }

                // When: the card reader connects
                cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)
            }

            // Then
            #expect(cardPresentPaymentService.collectPaymentWasCalled == true)
        }

        @Test(.disabled("Flaky: see #16675"))
        func checkOut_when_reader_is_already_connected_and_order_more_than_zero_collectPayment_called() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)
            orderController.orderStateToReturn = makeLoadedOrderState(orderTotal: "$0.01", orderTotalDecimal: 0.01)

            // When
            await sut.checkOut()

            // Then
            #expect(cardPresentPaymentService.collectPaymentWasCalled)
        }

        @Test func checkOut_when_reader_is_already_connected_and_order_is_free_collectPayment_is_not_called() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)
            orderController.orderStateToReturn = makeLoadedOrderState(orderTotal: "$0.00", orderTotalDecimal: 0.0)

            // When
            await sut.checkOut()

            // Then
            #expect(!cardPresentPaymentService.collectPaymentWasCalled)
        }

        @Test(.disabled("Flaky: concurrent startPayment() can double-resume CheckedContinuation. See #16675"))
        func after_disconnection_when_reader_reconnects_collectPayment_called() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            cardPresentPaymentService.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)

            orderController.orderStateToReturn = makeLoadedOrderState(orderTotal: "$1.00", orderTotalDecimal: 1)
            await sut.checkOut()
            #expect(cardPresentPaymentService.collectPaymentWasCalled == true)
            await cardPresentPaymentService.disconnectReader()
            cardPresentPaymentService.collectPaymentWasCalled = false

            await fireOnce { fire in
                cardPresentPaymentService.onCollectPaymentCalled = { fire() }

                // When: the card reader is reconnected
                cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)
            }

            // Then
            #expect(cardPresentPaymentService.collectPaymentWasCalled == true)
        }

        @Test func cancelThenCollectPayment_still_collects_payment_when_cancellation_fails() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            cardPresentPaymentService.connectedReader = .init(name: "Test Reader", batteryLevel: 0.5)
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            orderController.orderStateToReturn = makeLoadedOrderState(orderTotal: "$1.00", orderTotalDecimal: 1)
            await orderController.syncOrder(for: .init(), retryHandler: {})

            struct TestError: Error {}
            cardPresentPaymentService.onCancelPaymentCalled = {
                throw TestError()
            }

            // When
            await sut.cancelThenCollectPayment()

            // Then
            #expect(cardPresentPaymentService.collectPaymentWasCalled)
        }

        @Test func cancelThenCollectPayment_cancels_reconnection_first_when_reconnecting() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let reader = CardPresentPaymentCardReader(name: "Test Reader", batteryLevel: 0.5)
            cardPresentPaymentService.connectionStatus = .reconnecting(reader)
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            // When
            await sut.cancelThenCollectPayment()

            // Then
            #expect(cardPresentPaymentService.cancelReconnectionCalled == true)
            #expect(cardPresentPaymentService.cancelPaymentCalled == true)
        }

        @Test func cancelThenCollectPayment_does_not_cancel_reconnection_when_not_reconnecting() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let reader = CardPresentPaymentCardReader(name: "Test Reader", batteryLevel: 0.5)
            cardPresentPaymentService.connectionStatus = .connected(reader)
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            // When
            await sut.cancelThenCollectPayment()

            // Then
            #expect(cardPresentPaymentService.cancelReconnectionCalled == false)
            #expect(cardPresentPaymentService.cancelPaymentCalled == true)
        }

        // MARK: Onboarding
        @Test func cardPresentPaymentOnboardingViewContainer_is_non_nil_when_onboarding_is_required() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)
            let configuration = MockOnboardingViewContainerConfiguration()
            configuration.state = .pluginNotActivated(plugin: .stripe)
            let factory = CardPresentPaymentOnboardingViewContainer(configuration: configuration)
            cardPresentPaymentService.paymentEvent = .idle
            try #require(sut.cardPresentPaymentOnboardingViewContainer == nil)

            // When
            cardPresentPaymentService.paymentEvent = .showOnboarding(factory: factory, onCancel: {})

            // Then
            #expect(sut.cardPresentPaymentOnboardingViewContainer?.configuration.state == .pluginNotActivated(plugin: .stripe))
        }

        @Test func connectionSuccessAlert_is_filtered_when_waiting_to_start_payment_on_card_reader_connection() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            // Add item to cart and checkout to trigger payment waiting state
            sut.addToCart(makePurchasableItem())
            await sut.checkOut()

            // Verify we're in finalizing stage and no alert is currently shown
            try #require(sut.orderStage == .finalizing)
            try #require(sut.cardPresentPaymentAlertViewModel == nil)

            // When
            // Simulate connection success event while waiting for payment
            cardPresentPaymentService.paymentEvent = .show(eventDetails: .connectionSuccess(done: {}))

            // Then
            // The connection success alert should be filtered out and not shown
            #expect(sut.cardPresentPaymentAlertViewModel == nil)
        }

        @Test func connectionSuccessAlert_is_shown_when_not_waiting_to_start_payment() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController)

            // Verify we're in building stage and no alert is currently shown
            try #require(sut.orderStage == .building)
            try #require(sut.cardPresentPaymentAlertViewModel == nil)

            // When
            // Simulate connection success event when not waiting for payment
            cardPresentPaymentService.paymentEvent = .show(eventDetails: .connectionSuccess(done: {}))

            // Then
            // The connection success alert should be shown
            guard case .connectionSuccess = sut.cardPresentPaymentAlertViewModel else {
                Issue.record("Expected cardPresentPaymentAlertViewModel to be connectionSuccess")
                return
            }
        }

        @Test func when_payment_succeeds_then_triggers_incremental_sync() async throws {
            // Given
            let coordinator = MockPOSCatalogSyncCoordinator()
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                siteID: 456,
                catalogSyncCoordinator: coordinator)
            sut.addToCart(makePurchasableItem())
            cardPresentPaymentService.connectedReader = .init(name: "Test reader", batteryLevel: 0.7)
            orderController.orderStateToReturn = makeLoadedOrderState(orderTotal: "$1.00", orderTotalDecimal: 1)

            // When card payment succeeds
            await fireOnce { fire in
                coordinator.onPerformIncrementalSyncCalled = { fire() }
                Task { @MainActor in
                    await sut.checkOut()
                }
            }

            // Then
            #expect(coordinator.performIncrementalSyncSiteID == 456)

            // Given
            coordinator.performIncrementalSyncSiteID = 0

            // When cash payment succeeds
            await fireOnce { fire in
                coordinator.onPerformIncrementalSyncCalled = { fire() }
                Task { @MainActor in
                    do {
                        try await sut.collectCashPayment(changeDueAmount: "0.00")
                    } catch {
                        Issue.record(error)
                    }
                }
            }

            // Then
            #expect(coordinator.performIncrementalSyncSiteID == 456)
        }
    }

    @MainActor struct AnalyticsTests {
        private let analytics: MockPOSAnalytics
        private let cardPresentPaymentService = MockCardPresentPaymentService()
        private let orderController = MockPointOfSaleOrderController()

        init() {
            analytics = MockPOSAnalytics()
            orderController.orderState = makeLoadedOrderState()
        }

        @Test func paymentsOnboardingDismissed_event_is_tracked_with_state_when_cancelOnboarding_is_invoked() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                analytics: analytics)

            sut.addToCart(makePurchasableItem())

            let configuration = MockOnboardingViewContainerConfiguration()
            configuration.state = .noConnectionError
            let factory = CardPresentPaymentOnboardingViewContainer(configuration: configuration)

            cardPresentPaymentService.paymentEvent = .showOnboarding(factory: factory, onCancel: {})

            // When
            sut.cancelCardPaymentsOnboarding()

            // Then
            #expect(analytics.events.contains(where: { $0.eventName == "payments_onboarding_dismissed" }))
            let eventProperties = try #require(analytics.events.map(\.properties).first(where: { $0.keys.contains("onboarding_state")
            }))
            #expect(eventProperties["onboarding_state"] as? String == "no_connection_error")
        }

        @Test func pointOfSalePaymentsOnboardingShown_event_is_tracked_when_trackOnboardingShown_is_invoked() async throws {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                analytics: analytics)

            sut.addToCart(makePurchasableItem())

            // When
            sut.trackCardPaymentsOnboardingShown()

            // Then
            #expect(analytics.events.contains(where: { $0.eventName == "payments_onboarding_shown" }))
        }

        @Test func connectCardReader_when_tapped_then_tracks_discovery_tapped_event() {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                analytics: analytics)

            //When
            sut.connectCardReader()

            // Then
            #expect(analytics.events.contains(where: { $0.eventName == "card_reader_discovery_tapped" }))
        }

        @Test func disconnectCardReader_when_tapped_then_tracks_event() {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                analytics: analytics)

            //When
            sut.disconnectCardReader()

            // Then
            #expect(analytics.events.contains(where: { $0.eventName == "card_reader_disconnect_tapped" }))
        }

        @Test func cancelReconnection_calls_cardPresentPaymentService_cancelReconnection() async {
            // Given
            let itemsController = MockPointOfSaleItemsController()
            let sut = makePointOfSaleAggregateModel(
                itemsController: itemsController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                analytics: analytics)

            // When
            await fireOnce { fire in
                cardPresentPaymentService.onCancelReconnectionCalled = {
                    fire()
                }
                sut.cancelReconnection()
            }

            // Then
            #expect(cardPresentPaymentService.cancelReconnectionCalled == true)
        }

        @Test func checkout_when_invoked_then_tracks_trackCheckoutTapped() async throws {
            // Given
            let analyticsTracker = MockPOSCollectOrderPaymentAnalyticsTracker()
            let sut = makePointOfSaleAggregateModel(
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                collectOrderPaymentAnalyticsTracker: analyticsTracker)

            // When
            await sut.checkOut()

            // Then
            #expect(analyticsTracker.didCallTrackCheckoutTapped == true)
        }

        @Test func cancelCashPayment_when_invoked_then_tracks_expected_event() async throws {
            // Given
            let analyticsTracker = MockPOSCollectOrderPaymentAnalyticsTracker()
            let sut = makePointOfSaleAggregateModel(
                analytics: analytics,
                collectOrderPaymentAnalyticsTracker: analyticsTracker)
            // When
            await sut.cancelCashPayment()

            // Then
            #expect(analytics.events.contains(where: { $0.eventName == "back_to_checkout_from_cash" }))
        }

        @Test func startCashPayment_when_invoked_tracks_expected_event() throws {
            // Given
            let sut = makePointOfSaleAggregateModel(analytics: analytics)

            // When
            sut.startCashPayment()

            // Then
            #expect(analytics.events.contains(where: { $0.eventName == "checkout_cash_payment_tapped" }))
        }

        @Test func collectCashPayment_when_invoked_tracks_expected_event() async throws {
            // Given
            let analyticsTracker = MockPOSCollectOrderPaymentAnalyticsTracker()
            let sut = makePointOfSaleAggregateModel(orderController: orderController,
                                                    collectOrderPaymentAnalyticsTracker: analyticsTracker)

            // When
            try await sut.collectCashPayment(changeDueAmount: "0.00")

            // Then
            #expect(analyticsTracker.didCallTrackSuccessfulCashPayment == true)
        }
    }

    @MainActor struct BarcodeTests {
        @Test(arguments: [true, false])
        func test_barcode_when_queued_before_checkout_then_does_not_change_checkout_cart(isSuccess: Bool) async throws {
            // Given
            let analytics = MockPOSAnalytics()
            let sut = makePointOfSaleAggregateModel(analytics: analytics,
                                                     barcodeScanService: MockPointOfSaleBarcodeScanService())
            sut.addToCart(makePurchasableItem())
            let originalItems = sut.cart.purchasableItems.map(\.id)
            let result: Result<String, HIDBarcodeParserError> = isSuccess ? .success("123456") : .failure(.scanTooShort(barcode: "1"))

            // When: the task cannot run until this actor yields; checkout changes its stage first.
            let pendingScan = sut.barcodeScanned(result)
            await sut.checkOut()
            await pendingScan.value

            // Then
            #expect(sut.orderStage == .finalizing)
            #expect(sut.cart.purchasableItems.map(\.id) == originalItems)
            #expect(sut.cart.latestScannedItemID == nil)
            #expect(!analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleAddItemToCart.rawValue })

            // Returning to the product list must restore scanning.
            sut.addMoreToCart()
            await sut.barcodeScanned(.success("123456")).value
            #expect(sut.cart.latestScannedItemID != nil)
            #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleAddItemToCart.rawValue })
        }

        @Test(arguments: [true, false])
        func test_barcode_when_cart_resets_before_queued_work_then_does_not_add_to_new_cart(isSuccess: Bool) async {
            // Given
            let analytics = MockPOSAnalytics()
            let sut = makePointOfSaleAggregateModel(analytics: analytics,
                                                     barcodeScanService: MockPointOfSaleBarcodeScanService())

            let result: Result<String, HIDBarcodeParserError> = isSuccess ? .success("123456") : .failure(.scanTooShort(barcode: "1"))

            // When: both stages are building, but the queued result belongs to the previous cart.
            let pendingScan = sut.barcodeScanned(result)
            sut.startNewCart()
            await pendingScan.value

            // Then
            #expect(sut.cart.isEmpty)
            #expect(!analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleAddItemToCart.rawValue })
        }

        @Test(arguments: [true, false], [true, false])
        func test_barcode_when_products_clear_before_queued_work_then_does_not_repopulate_cart(isSuccess: Bool, productsOnly: Bool) async {
            // Given
            let analytics = MockPOSAnalytics()
            let sut = makePointOfSaleAggregateModel(analytics: analytics,
                                                     barcodeScanService: MockPointOfSaleBarcodeScanService())
            sut.addToCart(makePurchasableItem())
            let result: Result<String, HIDBarcodeParserError> = isSuccess ? .success("123456") : .failure(.scanTooShort(barcode: "1"))

            // When
            let pendingScan = sut.barcodeScanned(result)
            sut.removeAllItemsFromCart(types: productsOnly ? [.purchasableItem] : CartItemType.allCases)
            await pendingScan.value

            // Then
            #expect(sut.cart.isEmpty)
            #expect(!analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleAddItemToCart.rawValue })

            // Clearing the cart must still allow a new scan.
            await sut.barcodeScanned(.success("123456")).value
            #expect(sut.cart.latestScannedItemID != nil)
            #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleAddItemToCart.rawValue })
        }

        @Test(arguments: [true, false])
        func test_barcode_when_only_coupons_clear_before_queued_work_then_accepts_scan(isSuccess: Bool) async {
            // Given
            let analytics = MockPOSAnalytics()
            let sut = makePointOfSaleAggregateModel(analytics: analytics,
                                                     barcodeScanService: MockPointOfSaleBarcodeScanService())
            let result: Result<String, HIDBarcodeParserError> = isSuccess ? .success("123456") : .failure(.scanTooShort(barcode: "1"))

            // When
            let pendingScan = sut.barcodeScanned(result)
            sut.removeAllItemsFromCart(types: [.coupon])
            await pendingScan.value

            // Then
            #expect(sut.cart.latestScannedItemID != nil)
            #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleAddItemToCart.rawValue })
        }

        @Test
        func test_barcode_when_received_on_success_screen_then_starts_new_cart_and_scans() async throws {
            // Given
            let sut = makePointOfSaleAggregateModel(barcodeScanService: MockPointOfSaleBarcodeScanService())
            sut.addToCart(makePurchasableItem())
            await sut.checkOut()
            try #require(sut.orderStage == .finalizing)
            let onScan = try #require(sut.paymentModel.configuration.onSuccessScreenBarcodeScanned)

            // When
            await waitForScannedItemChange(on: sut) {
                onScan(.success("123456"))
            }

            // Then
            #expect(sut.orderStage == .building)
            #expect(sut.cart.purchasableItems.count == 1)
            #expect(sut.cart.latestScannedItemID != nil)
        }

        @Test func barcodeScanned_when_fails_then_plays_sound() async {
            // Given
            let soundPlayer = MockPointOfSaleSoundPlayer()
            let barcodeScanService = MockPointOfSaleBarcodeScanService()
            let sut = makePointOfSaleAggregateModel(
                barcodeScanService: barcodeScanService,
                soundPlayer: soundPlayer)
            barcodeScanService.errorToThrow = .notFound(scannedCode: "123456")

            // When & Then
            await fireOnce { fire in
                soundPlayer.onPlaySound = { sound in
                    #expect(sound == .barcodeScanFailure)
                    fire()
                }
                sut.barcodeScanned(.success("123456"))
            }
        }

        @Test func barcodeScanned_when_scan_succeeds_then_updates_latest_scanned_item_id() async {
            // Given
            let sut = makePointOfSaleAggregateModel(barcodeScanService: MockPointOfSaleBarcodeScanService())
            #expect(sut.cart.latestScannedItemID == nil)

            // When
            await waitForScannedItemChange(on: sut) {
                sut.barcodeScanned(.success("123456"))
            }

            // Then
            #expect(sut.cart.latestScannedItemID != nil)
        }

        @Test func barcodeScanned_when_parse_fails_then_updates_latest_scanned_item_id() async {
            // Given
            let sut = makePointOfSaleAggregateModel(barcodeScanService: MockPointOfSaleBarcodeScanService())
            #expect(sut.cart.latestScannedItemID == nil)

            // When
            await waitForScannedItemChange(on: sut) {
                sut.barcodeScanned(.failure(.scanTooShort(barcode: "1")))
            }

            // Then
            #expect(sut.cart.latestScannedItemID != nil)
        }

        @Test func barcodeScanned_when_scanned_twice_then_sets_distinct_latest_scanned_item_ids() async {
            // Given
            let sut = makePointOfSaleAggregateModel(barcodeScanService: MockPointOfSaleBarcodeScanService())

            // When: two scans of the same barcode.
            await waitForScannedItemChange(on: sut) {
                sut.barcodeScanned(.success("123456"))
            }
            let firstScannedItemID = sut.cart.latestScannedItemID
            await waitForScannedItemChange(on: sut) {
                sut.barcodeScanned(.success("123456"))
            }
            let secondScannedItemID = sut.cart.latestScannedItemID

            // Then
            #expect(firstScannedItemID != nil)
            #expect(secondScannedItemID != nil)
            #expect(firstScannedItemID != secondScannedItemID)
        }

        @Test func barcodeScanned_when_lookup_fails_then_preserves_latest_scanned_item_id() async {
            // Given
            let soundPlayer = MockPointOfSaleSoundPlayer()
            let barcodeScanService = MockPointOfSaleBarcodeScanService()
            barcodeScanService.errorToThrow = .notFound(scannedCode: "123456")
            let sut = makePointOfSaleAggregateModel(
                barcodeScanService: barcodeScanService,
                soundPlayer: soundPlayer)

            // When: capture the loading item's ID, then wait for the failed lookup to complete
            // (the failure sound is the last step of that path).
            var loadingItemID: UUID?
            await fireOnce { fire in
                withObservationTracking {
                    _ = sut.cart.latestScannedItemID
                } onChange: {
                    Task { @MainActor in
                        loadingItemID = sut.cart.latestScannedItemID
                    }
                }
                soundPlayer.onPlaySound = { _ in
                    fire()
                }
                sut.barcodeScanned(.success("123456"))
            }

            // Then
            #expect(loadingItemID != nil)
            #expect(sut.cart.latestScannedItemID == loadingItemID)
        }

        private func waitForScannedItemChange(on sut: PointOfSaleAggregateModel, when action: () -> Void) async {
            await withCheckedContinuation { continuation in
                withObservationTracking {
                    _ = sut.cart.latestScannedItemID
                } onChange: {
                    Task { @MainActor in
                        // Task needed because onChange fires with willSet semantics.
                        continuation.resume()
                    }
                }
                action()
            }
        }
    }

    @MainActor struct PriceChangeDetectionTests {
        private let orderController = MockPointOfSaleOrderController()

        @Test func checkOut_when_price_change_detected_then_triggers_incremental_sync() async throws {
            // Given: cart price $10 but order subtotal $8 (price changed)
            let catalogSyncCoordinator = MockPOSCatalogSyncCoordinator()
            let orderItem = OrderItem.fake().copy(productID: 1, quantity: 1, subtotal: "8.00", subtotalTax: "0.00")
            orderController.orderStateToReturn = makeLoadedOrderState(order: Order.fake().copy(items: [orderItem]))
            let siteID: Int64 = 777
            let sut = makePointOfSaleAggregateModel(
                orderController: orderController,
                siteID: siteID,
                catalogSyncCoordinator: catalogSyncCoordinator
            )
            sut.addToCart(makePurchasableItem(price: "10.00"))

            // Then: set the callback before checkOut so it fires when the fire-and-forget Task runs
            await fireOnce { fire in
                catalogSyncCoordinator.onPerformIncrementalSyncCalled = { fire() }

                // When
                Task { @MainActor in await sut.checkOut() }
            }
            #expect(catalogSyncCoordinator.performIncrementalSyncInvocationCount >= 1)
            #expect(catalogSyncCoordinator.performIncrementalSyncSiteID == siteID)
        }

        @Test func checkOut_when_no_price_change_then_does_not_trigger_incremental_sync() async throws {
            // Given: cart price $10 matches order subtotal $10 (no change)
            let catalogSyncCoordinator = MockPOSCatalogSyncCoordinator()
            let orderItem = OrderItem.fake().copy(productID: 1, quantity: 1, subtotal: "10.00", subtotalTax: "0.00")
            orderController.orderStateToReturn = makeLoadedOrderState(order: Order.fake().copy(items: [orderItem]))
            let sut = makePointOfSaleAggregateModel(
                orderController: orderController,
                catalogSyncCoordinator: catalogSyncCoordinator
            )
            sut.addToCart(makePurchasableItem(price: "10.00"))

            // When
            await sut.checkOut()

            // Then: give any hypothetical async work a chance to run, then verify no sync occurred
            await Task.yield()
            #expect(catalogSyncCoordinator.performIncrementalSyncInvocationCount == 0)
        }
    }

    @MainActor struct StaleSyncWarningTests {
        @Test func checkStaleSyncStatus_when_called_concurrently_then_tracks_shown_event_once() async {
            // Given
            let analytics = MockPOSAnalytics()
            let coordinator = MockPOSCatalogSyncCoordinator()
            coordinator.lastSyncDate = Date().addingTimeInterval(-8 * 24 * 60 * 60)
            let sut = makePointOfSaleAggregateModel(analytics: analytics,
                                                    catalogSyncCoordinator: coordinator,
                                                    isLocalCatalogEligible: true)

            // When - both tab views drive this check concurrently; it must only track once
            async let firstCheck: Void = sut.checkStaleSyncStatus()
            async let secondCheck: Void = sut.checkStaleSyncStatus()
            _ = await (firstCheck, secondCheck)

            // Then
            let shownEvents = analytics.events.filter {
                $0.eventName == WooAnalyticsStat.pointOfSaleLocalCatalogStaleWarningShown.rawValue
            }
            #expect(shownEvents.count == 1)
        }

        @Test func checkStaleSyncStatus_when_warning_is_dismissed_then_does_not_track_shown_event() async {
            // Given
            let analytics = MockPOSAnalytics()
            let coordinator = MockPOSCatalogSyncCoordinator()
            coordinator.lastSyncDate = Date().addingTimeInterval(-8 * 24 * 60 * 60)
            let sut = makePointOfSaleAggregateModel(analytics: analytics,
                                                    catalogSyncCoordinator: coordinator,
                                                    isLocalCatalogEligible: true)
            sut.dismissStaleSyncWarning()

            // When
            await sut.checkStaleSyncStatus()

            // Then
            let shownEvents = analytics.events.filter {
                $0.eventName == WooAnalyticsStat.pointOfSaleLocalCatalogStaleWarningShown.rawValue
            }
            #expect(shownEvents.isEmpty)
        }

        @Test func staleSyncWarning_when_full_sync_completes_then_hides_warning() async {
            // Given
            let siteID: Int64 = 123
            let coordinator = MockPOSCatalogSyncCoordinator()
            coordinator.lastSyncDate = Date().addingTimeInterval(-8 * 24 * 60 * 60)
            let sut = makePointOfSaleAggregateModel(siteID: siteID,
                                                    catalogSyncCoordinator: coordinator,
                                                    isLocalCatalogEligible: true)

            await sut.checkStaleSyncStatus()
            #expect(sut.showStaleSyncWarning == true)

            // When
            coordinator.fullSyncStateModel.updateState(.syncCompleted(siteID: siteID, syncDate: Date()), for: siteID)

            // Then
            #expect(sut.showStaleSyncWarning == false)
        }

        @Test func staleSyncWarning_when_full_sync_fails_then_keeps_warning() async {
            // Given
            let siteID: Int64 = 123
            let coordinator = MockPOSCatalogSyncCoordinator()
            coordinator.lastSyncDate = Date().addingTimeInterval(-8 * 24 * 60 * 60)
            let sut = makePointOfSaleAggregateModel(siteID: siteID,
                                                    catalogSyncCoordinator: coordinator,
                                                    isLocalCatalogEligible: true)

            await sut.checkStaleSyncStatus()
            #expect(sut.showStaleSyncWarning == true)

            // When
            coordinator.fullSyncStateModel.updateState(.syncFailed(siteID: siteID, error: NSError(domain: "test", code: 1)), for: siteID)

            // Then
            #expect(sut.showStaleSyncWarning == true)
        }

        @Test func staleSyncWarning_when_fresh_full_sync_fails_then_does_not_show_warning() async {
            // Given
            let siteID: Int64 = 123
            let coordinator = MockPOSCatalogSyncCoordinator()
            coordinator.lastSyncDate = Date()
            let sut = makePointOfSaleAggregateModel(siteID: siteID,
                                                    catalogSyncCoordinator: coordinator,
                                                    isLocalCatalogEligible: true)

            await sut.checkStaleSyncStatus()
            #expect(sut.showStaleSyncWarning == false)

            // When
            coordinator.fullSyncStateModel.updateState(.syncFailed(siteID: siteID, error: NSError(domain: "test", code: 1)), for: siteID)

            // Then
            #expect(sut.showStaleSyncWarning == false)
        }

        @Test func staleSyncWarning_when_never_synced_then_does_not_show_warning_or_track_shown_event() async {
            // Given - no full sync has ever completed (no sync date)
            let analytics = MockPOSAnalytics()
            let coordinator = MockPOSCatalogSyncCoordinator()
            coordinator.lastSyncDate = nil
            let sut = makePointOfSaleAggregateModel(analytics: analytics,
                                                    catalogSyncCoordinator: coordinator,
                                                    isLocalCatalogEligible: true)

            // When
            await sut.checkStaleSyncStatus()

            // Then
            #expect(sut.showStaleSyncWarning == false)
            let shownEvents = analytics.events.filter {
                $0.eventName == WooAnalyticsStat.pointOfSaleLocalCatalogStaleWarningShown.rawValue
            }
            #expect(shownEvents.isEmpty)
        }
    }

    @MainActor struct ReceiptPrinterTests {
        @Test func receiptPrinter_is_nil_by_default() async {
            // Given, When
            let sut = makePointOfSaleAggregateModel()

            // Then
            #expect(sut.receiptPrinter == nil)
        }

        @Test func receiptPrinter_exposes_the_injected_backend() async {
            // Given
            let printer = MockReceiptPrinterService()

            // When
            let sut = makePointOfSaleAggregateModel(receiptPrinter: printer)

            // Then
            #expect(sut.receiptPrinter === printer)
        }
    }

    @MainActor struct ReceiptPrinterConnectionTests {
        @Test func isReceiptPrinterConnected_when_no_printer_controller_then_false() async {
            // Given
            let settingsController = MockPOSSettingsController()

            // When
            let sut = makePointOfSaleAggregateModel(settingsController: settingsController)

            // Then
            #expect(sut.isReceiptPrinterConnected == false)
        }

        @Test func isReceiptPrinterConnected_when_printer_disconnected_then_false() async {
            // Given
            let settingsController = MockPOSSettingsController()
            settingsController.printerConnectionController = POSPrinterConnectionController(service: MockReceiptPrinterService(), analytics: MockPOSAnalytics())

            // When
            let sut = makePointOfSaleAggregateModel(settingsController: settingsController)

            // Then
            #expect(sut.isReceiptPrinterConnected == false)
        }

        @Test func isReceiptPrinterConnected_when_printer_connected_then_true() async {
            // Given
            let controller = POSPrinterConnectionController(service: MockReceiptPrinterService(), analytics: MockPOSAnalytics())
            controller.connect(to: PrinterDevice(id: "1", name: "Star TSP100"))
            await waitForConnection(of: controller)
            let settingsController = MockPOSSettingsController()
            settingsController.printerConnectionController = controller

            // When
            let sut = makePointOfSaleAggregateModel(settingsController: settingsController)

            // Then
            #expect(sut.isReceiptPrinterConnected == true)
        }
    }
}

@MainActor
private func waitForConnection(of controller: POSPrinterConnectionController) async {
    while !controller.isConnected {
        await withCheckedContinuation { continuation in
            withObservationTracking {
                _ = controller.isConnected
                _ = controller.connectedPrinter
            } onChange: {
                Task { @MainActor in continuation.resume() }
            }
        }
    }
}

private func makePurchasableItem(name: String = "", price: String = "") -> POSItem {
    return .simpleProduct(POSSimpleProduct(
        id: POSItemIdentifier(underlyingType: .product, itemID: 1),
        name: name,
        formattedPrice: "$\(price)",
        productID: 1,
        price: price,
        manageStock: false,
        stockQuantity: nil,
        stockStatusKey: ""))
}

private func makeCouponItem(code: String = "") -> POSItem {
    return .coupon(.init(id: POSItemIdentifier(underlyingType: .product, itemID: 1), code: code))
}

private func makeLoadedOrderState(cartTotal: String = "",
                                  orderTotal: String = "",
                                  taxTotal: String = "",
                                  orderTotalDecimal: Decimal = 0,
                                  order: Order = .fake()) -> PointOfSaleInternalOrderState {
    PointOfSaleInternalOrderState.loaded(
        PointOfSaleOrderTotals(cartTotal: cartTotal, orderTotal: orderTotal, taxTotal: taxTotal, orderTotalDecimal: orderTotalDecimal),
        order
    )
}

// MARK: - Printing a receipt after New order
@MainActor
struct PointOfSaleAggregateModelReceiptAfterNewOrderTests {
    private let analytics = MockPOSAnalytics()
    private let printer = MockReceiptPrinterService()
    private let orderController = MockPointOfSaleOrderController()
    private let effects = Effects()

    @Test func test_print_when_merchant_stays_on_success_screen_then_prints_completed_order() async throws {
        // Given
        let sut = try await makeModelWithPaidOrder()
        let receipt = try #require(sut.printableReceipt)

        // When
        await makeCoordinator(for: receipt, model: sut).printButtonTapped(isPrinterConnected: true)

        // Then
        #expect(printer.printedOrder?.orderID == Constants.completedOrderID)
        #expect(printer.printedCashDetails == Constants.completedOrderCash)
        #expect(sut.isCurrentOrder(receipt))
        #expect(effects.failures.isEmpty)
        #expect(analytics.events.map(\.eventName) == ["receipt_print_tapped", "receipt_print_success"])
    }

    @Test func test_print_when_new_order_starts_during_settings_refresh_then_prints_completed_order() async throws {
        // Given
        let sut = try await makeModelWithPaidOrder()
        let receipt = try #require(sut.printableReceipt)
        let coordinator = makeCoordinator(for: receipt, model: sut, duringRefresh: { sut.startNewCart() })

        // When
        await coordinator.printButtonTapped(isPrinterConnected: true)

        // Then
        #expect(sut.printableReceipt == nil)
        #expect(printer.printedOrder?.orderID == Constants.completedOrderID)
        #expect(printer.printedCashDetails == Constants.completedOrderCash)
        #expect(effects.failures.isEmpty)
    }

    @Test func test_print_when_new_order_starts_during_failing_print_then_failure_is_presented_and_retry_prints_completed_order() async throws {
        // Given
        let sut = try await makeModelWithPaidOrder()
        let receipt = try #require(sut.printableReceipt)
        let coordinator = makeCoordinator(for: receipt, model: sut)
        printer.printError = PrinterError.paperEmpty
        printer.onPrintReceipt = { sut.startNewCart() }

        // When
        await coordinator.printButtonTapped(isPrinterConnected: true)

        // Then
        #expect(effects.failures == [.paperEmpty])
        #expect(sut.isCurrentOrder(receipt) == false)

        // Given the next order is already paid when the merchant retries
        printer.printError = nil
        printer.onPrintReceipt = nil
        try await payForOrder(id: Constants.nextOrderID, cashDetails: Constants.nextOrderCash, in: sut)

        // When
        await coordinator.failureActionSelected(.retry, isPrinterConnected: true)

        // Then
        #expect(printer.printedOrder?.orderID == Constants.completedOrderID)
        #expect(printer.printedCashDetails == Constants.completedOrderCash)
        #expect(sut.printableReceipt?.order.orderID == Constants.nextOrderID)
        #expect(sut.printableReceipt?.cashDetails == Constants.nextOrderCash)
    }

    @Test func test_print_when_new_order_starts_during_printer_setup_then_prints_completed_order() async throws {
        // Given
        let sut = try await makeModelWithPaidOrder()
        let coordinator = makeCoordinator(for: try #require(sut.printableReceipt), model: sut)
        await coordinator.printButtonTapped(isPrinterConnected: false)
        #expect(printer.printedOrder == nil)

        // When
        sut.startNewCart()
        await coordinator.setupModalVisibilityChanged(isPresented: false, isPrinterConnected: true)

        // Then
        #expect(printer.printedOrder?.orderID == Constants.completedOrderID)
        #expect(printer.printedCashDetails == Constants.completedOrderCash)
    }
}

private extension PointOfSaleAggregateModelReceiptAfterNewOrderTests {
    enum Constants {
        static let completedOrderID: Int64 = 42
        static let nextOrderID: Int64 = 43
        static let completedOrderCash = ReceiptCashDetails(received: 20, changeDue: 10)
        static let nextOrderCash = ReceiptCashDetails(received: 10, changeDue: 0)
    }

    final class Effects {
        var failures: [POSPrintReceiptFailure] = []
    }

    func makeModelWithPaidOrder() async throws -> PointOfSaleAggregateModel {
        let model = makePointOfSaleAggregateModel(orderController: orderController, receiptPrinter: printer)
        try await payForOrder(id: Constants.completedOrderID, cashDetails: Constants.completedOrderCash, in: model)
        return model
    }

    func payForOrder(id: Int64, cashDetails: ReceiptCashDetails, in model: PointOfSaleAggregateModel) async throws {
        orderController.orderStateToReturn = makeLoadedOrderState(orderTotal: "$10.00",
                                                                  orderTotalDecimal: 10,
                                                                  order: Order.fake().copy(orderID: id))
        await model.checkOut()
        try await model.collectCashPayment(changeDueAmount: nil, cashDetails: cashDetails)
    }

    func makeCoordinator(for receipt: POSPrintableReceipt,
                         model: PointOfSaleAggregateModel,
                         duringRefresh: @escaping () -> Void = {}) -> POSPrintReceiptCoordinator {
        POSPrintReceiptCoordinator(analytics: analytics,
                                   refreshReceiptStoreInformation: duringRefresh,
                                   printReceipt: { try await model.printReceipt(receipt) },
                                   presentPrinterSetup: {},
                                   presentEmailReceipt: {},
                                   canPresentFailure: { true },
                                   presentFailure: { [effects] in effects.failures.append($0) },
                                   updateButtonState: { _ in })
    }
}

// MARK: - Parked carts
@MainActor
struct PointOfSaleAggregateModelParkedCartsTests {
    private let analytics = MockPOSAnalytics()
    private let controller = MockPOSParkedCartsController()
    private let orderController = MockPointOfSaleOrderController()

    @Test func test_canParkCart_when_controller_nil_then_false() {
        // Given
        let sut = makePointOfSaleAggregateModel()
        sut.addToCart(makePurchasableItem())

        // Then
        #expect(sut.isParkingAvailable == false)
        #expect(sut.canParkCart == false)
    }

    @Test func test_canParkCart_when_only_error_rows_then_false() async throws {
        // Given
        let scanService = MockPointOfSaleBarcodeScanService()
        scanService.errorToThrow = .notFound(scannedCode: "123")
        let sut = makePointOfSaleAggregateModel(barcodeScanService: scanService, parkedCartsController: controller)

        // When
        await sut.barcodeScanned(.success("123")).value
        try #require(sut.cart.purchasableItems.count == 1)

        // Then
        #expect(sut.isParkingAvailable)
        #expect(sut.canParkCart == false)
    }

    @Test func test_canParkCart_when_controller_set_and_cart_has_loaded_item_then_true() {
        // Given
        let sut = makePointOfSaleAggregateModel(parkedCartsController: controller)

        // When
        sut.addToCart(makePurchasableItem())

        // Then
        #expect(sut.canParkCart)
    }

    @Test func test_parkCart_when_success_then_cart_is_empty_and_order_cleared() async throws {
        // Given
        let sut = makePointOfSaleAggregateModel(orderController: orderController,
                                                analytics: analytics,
                                                parkedCartsController: controller)
        sut.addToCart(makePurchasableItem())
        let heldOrder = Order.fake().copy(orderID: 99)
        orderController.orderState = .loaded(PointOfSaleOrderTotals(cartTotal: "1", orderTotal: "1", taxTotal: "0", orderTotalDecimal: 1, discountTotal: nil),
                                          heldOrder)

        // When
        try await sut.parkCart(name: "Table 4")

        // Then
        #expect(sut.cart.isEmpty)
        #expect(sut.orderStage == .building)
        #expect(orderController.clearOrderWasCalled)
        #expect(controller.parkCallCount == 1)
        #expect(controller.spyParkName == "Table 4")
        #expect(controller.spyParkHeldOrder?.orderID == 99)
        #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleCartParked.rawValue })
    }

    @Test func test_parkCart_when_failure_then_cart_unchanged() async throws {
        // Given
        controller.parkError = .parkFailed
        let sut = makePointOfSaleAggregateModel(orderController: orderController,
                                                analytics: analytics,
                                                parkedCartsController: controller)
        sut.addToCart(makePurchasableItem())

        // When
        var thrown: POSParkedCartsError?
        do throws(POSParkedCartsError) {
            try await sut.parkCart(name: nil)
        } catch {
            thrown = error
        }

        // Then
        #expect(thrown == .parkFailed)
        #expect(sut.cart.purchasableItems.count == 1)
        #expect(orderController.clearOrderWasCalled == false)
        #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleCartParked.rawValue } == false)
    }

    @Test func test_parkCart_when_cannot_park_then_throws_and_does_not_call_controller() async {
        // Given
        let sut = makePointOfSaleAggregateModel(parkedCartsController: controller)

        // When
        var thrown: POSParkedCartsError?
        do throws(POSParkedCartsError) {
            try await sut.parkCart(name: nil)
        } catch {
            thrown = error
        }

        // Then
        #expect(thrown == .parkFailed)
        #expect(controller.parkCallCount == 0)
    }

    @Test func test_resumeParkedCart_when_success_then_cart_replaced_and_saved_order_removed() async throws {
        // Given
        var resumedCart = Cart()
        resumedCart.add(makePurchasableItem(name: "Resumed"))
        controller.prepareResumeResult = .success(POSResumedCart(cart: resumedCart, missingCouponCodes: ["GONE"]))
        let sut = makePointOfSaleAggregateModel(orderController: orderController,
                                                analytics: analytics,
                                                parkedCartsController: controller)
        sut.addToCart(makePurchasableItem(name: "Old"))
        let parkedCart = makeParkedCart()

        // When
        let task = try await sut.resumeParkedCart(parkedCart)
        await task.value

        // Then
        #expect(sut.orderStage == .building)
        #expect(sut.cart.purchasableItems.count == 1)
        #expect(sut.cart.purchasableItems.first?.id == resumedCart.purchasableItems.first?.id)
        #expect(sut.unavailableResumedCouponCodes == ["GONE"])
        #expect(controller.spyFinishedParkedCarts == [parkedCart])
        #expect(controller.parkCallCount == 0)
        #expect(sut.resumedCartNotice == nil)
        #expect(orderController.clearOrderWasCalled)
        #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleParkedCartResumed.rawValue })
    }

    @Test func test_resumeParkedCart_when_prepare_fails_then_throws_and_cart_unchanged() async {
        // Given
        controller.prepareResumeResult = .failure(.unsupportedSnapshot)
        let sut = makePointOfSaleAggregateModel(orderController: orderController,
                                                analytics: analytics,
                                                parkedCartsController: controller)
        sut.addToCart(makePurchasableItem(name: "Old"))
        let originalID = sut.cart.purchasableItems.first?.id

        // When
        var thrown: POSParkedCartsError?
        do throws(POSParkedCartsError) {
            try await sut.resumeParkedCart(makeParkedCart())
        } catch {
            thrown = error
        }

        // Then
        #expect(thrown == .unsupportedSnapshot)
        #expect(sut.cart.purchasableItems.first?.id == originalID)
        #expect(controller.spyFinishedParkedCarts.isEmpty)
        #expect(orderController.clearOrderWasCalled == false)
        #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleParkedCartResumed.rawValue } == false)
    }

    @Test func test_resumeParkedCart_when_not_building_then_throws_and_does_not_call_controller() async {
        // Given
        let sut = makePointOfSaleAggregateModel(orderController: orderController, parkedCartsController: controller)
        sut.addToCart(makePurchasableItem())
        await sut.checkOut()
        #expect(sut.orderStage == .finalizing)

        // When
        var thrown: POSParkedCartsError?
        do throws(POSParkedCartsError) {
            try await sut.resumeParkedCart(makeParkedCart())
        } catch {
            thrown = error
        }

        // Then
        #expect(thrown == .resumeFailed)
        #expect(controller.prepareResumeCallCount == 0)
    }

    @Test(arguments: [(POSParkedCartsError.alreadyResumed, POSResumedCartNotice.alreadyGone),
                      (POSParkedCartsError.resumeFailed, POSResumedCartNotice.notRemoved)])
    func test_resumeParkedCart_when_finish_fails_then_keeps_resumed_cart_and_shows_notice(
        error: POSParkedCartsError, expectedNotice: POSResumedCartNotice) async throws {
        // Given
        var resumedCart = Cart()
        resumedCart.add(makePurchasableItem(name: "Resumed"))
        controller.prepareResumeResult = .success(POSResumedCart(cart: resumedCart, missingCouponCodes: []))
        controller.finishResumeError = error
        let sut = makePointOfSaleAggregateModel(orderController: orderController, parkedCartsController: controller)

        // When
        let task = try await sut.resumeParkedCart(makeParkedCart())
        await task.value

        // Then
        #expect(sut.cart.purchasableItems.first?.id == resumedCart.purchasableItems.first?.id)
        #expect(sut.resumedCartNotice == expectedNotice)

        // When
        sut.dismissResumedCartNotice()

        // Then
        #expect(sut.resumedCartNotice == nil)
    }

    @Test func test_resumeParkedCart_when_coupons_missing_then_exposes_codes_until_dismissed() async throws {
        // Given
        controller.prepareResumeResult = .success(POSResumedCart(cart: Cart(), missingCouponCodes: ["GONE", "OLD"]))
        let sut = makePointOfSaleAggregateModel(orderController: orderController, parkedCartsController: controller)

        // When
        try await sut.resumeParkedCart(makeParkedCart()).value

        // Then
        #expect(sut.unavailableResumedCouponCodes == ["GONE", "OLD"])

        // When
        sut.dismissUnavailableResumedCouponsNotice()

        // Then
        #expect(sut.unavailableResumedCouponCodes.isEmpty)
    }

    @Test func test_startNewCart_when_resume_notices_showing_then_clears_them() async throws {
        // Given
        controller.prepareResumeResult = .success(POSResumedCart(cart: Cart(), missingCouponCodes: ["GONE"]))
        controller.finishResumeError = .resumeFailed
        let sut = makePointOfSaleAggregateModel(orderController: orderController, parkedCartsController: controller)
        try await sut.resumeParkedCart(makeParkedCart()).value

        // When
        sut.startNewCart()

        // Then
        #expect(sut.unavailableResumedCouponCodes.isEmpty)
        #expect(sut.resumedCartNotice == nil)
    }

    @Test func test_resumeParkedCart_when_savingCurrentCart_then_saves_current_cart_unnamed_before_resuming() async throws {
        // Given
        var resumedCart = Cart()
        resumedCart.add(makePurchasableItem(name: "Resumed"))
        controller.prepareResumeResult = .success(POSResumedCart(cart: resumedCart, missingCouponCodes: []))
        let sut = makePointOfSaleAggregateModel(orderController: orderController,
                                                analytics: analytics,
                                                parkedCartsController: controller)
        sut.addToCart(makePurchasableItem(name: "Current"))
        let currentItemID = sut.cart.purchasableItems.first?.id

        // When
        let task = try await sut.resumeParkedCart(makeParkedCart(), savingCurrentCart: true)
        await task.value

        // Then
        #expect(controller.parkCallCount == 1)
        #expect(controller.spyParkName == nil)
        #expect(controller.spyParkCart?.purchasableItems.first?.id == currentItemID)
        #expect(sut.cart.purchasableItems.first?.id == resumedCart.purchasableItems.first?.id)
        #expect(sut.isSavingCartBeforeResume == false)
        #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleCartParked.rawValue })
        #expect(analytics.events.contains { $0.eventName == WooAnalyticsStat.pointOfSaleParkedCartResumed.rawValue })
    }

    @Test func test_resumeParkedCart_when_saving_current_cart_fails_then_keeps_current_cart_and_shows_notice() async throws {
        // Given
        controller.parkError = .parkFailed
        let sut = makePointOfSaleAggregateModel(orderController: orderController, parkedCartsController: controller)
        sut.addToCart(makePurchasableItem(name: "Current"))
        let currentItemID = sut.cart.purchasableItems.first?.id

        // When
        let task = try await sut.resumeParkedCart(makeParkedCart(), savingCurrentCart: true)
        await task.value

        // Then
        #expect(sut.resumedCartNotice == .saveCurrentCartFailed)
        #expect(sut.cart.purchasableItems.first?.id == currentItemID)
        #expect(controller.spyFinishedParkedCarts.isEmpty)
        #expect(sut.isSavingCartBeforeResume == false)
    }

    @Test func test_card_payment_when_cards_turn_off_in_settings_during_checkout_then_stops_waiting_for_card() async throws {
        // Given
        let service = MockCardPresentPaymentService()
        service.connectedReader = CardPresentPaymentCardReader(name: "Test", batteryLevel: 0.5)
        let preferences = POSPaymentMethodPreferencesModel(siteID: 123, paymentSettings: MockPOSPaymentSettingsService())
        let sut = makePointOfSaleAggregateModel(cardPresentPaymentService: service,
                                                isCardPaymentEnabled: { preferences.preferences.isCardEnabled })
        await sut.paymentModel.startPayment()
        service.paymentEvent = .show(eventDetails: .tapSwipeOrInsertCard(inputMethods: [.tap], cancelPayment: {}))
        try #require(sut.paymentState.card == .acceptingCard)

        // When
        try preferences.save(POSPaymentMethodPreferences(isCardEnabled: false))
        for _ in 0..<100 where sut.paymentState.card != .idle {
            await Task.yield()
        }

        // Then
        #expect(sut.paymentState.card == .idle)
    }

    private func makeParkedCart() -> POSParkedCart {
        POSParkedCart(id: 1,
                      name: nil,
                      parkedAt: Date(),
                      total: "1.00",
                      currency: "USD",
                      itemNames: ["Hat"],
                      itemCount: 1,
                      snapshot: .success(POSParkedCartSnapshot(rows: [])))
    }
}

@MainActor
private func makePointOfSaleAggregateModel(
    entryPointController: POSEntryPointController? = nil,
    itemsController: PointOfSaleItemsControllerProtocol? = nil,
    purchasableItemsSearchController: PointOfSaleSearchingItemsControllerProtocol? = nil,
    couponsController: PointOfSaleCouponsControllerProtocol? = nil,
    couponsSearchController: PointOfSaleSearchingItemsControllerProtocol? = nil,
    cardPresentPaymentService: CardPresentPaymentFacade? = nil,
    orderController: PointOfSaleOrderControllerProtocol? = nil,
    settingsController: POSSettingsControllerProtocol? = nil,
    analytics: POSAnalyticsProviding = MockPOSAnalytics(),
    collectOrderPaymentAnalyticsTracker: POSCollectOrderPaymentAnalyticsTracking = MockPOSCollectOrderPaymentAnalyticsTracker(),
    searchHistoryService: POSSearchHistoryProviding = MockPOSSearchHistoryService(),
    popularPurchasableItemsController: PointOfSaleItemsControllerProtocol? = nil,
    barcodeScanService: PointOfSaleBarcodeScanServiceProtocol? = nil,
    receiptSender: POSReceiptSending = MockPOSReceiptSender(),
    soundPlayer: PointOfSaleSoundPlayerProtocol = MockPointOfSaleSoundPlayer(),
    paymentState: PointOfSalePaymentState = .idle,
    siteID: Int64 = 123,
    catalogSyncCoordinator: POSCatalogSyncCoordinatorProtocol? = nil,
    isLocalCatalogEligible: Bool = false,
    receiptPrinter: ReceiptPrinterServiceProtocol? = nil,
    customAmountTaxPreferences: POSCustomAmountTaxPreferenceStoring = MockPOSCustomAmountTaxPreferences(),
    isCardPaymentEnabled: @escaping @MainActor () -> Bool = { true },
    parkedCartsController: POSParkedCartsControllerProtocol? = nil
) -> PointOfSaleAggregateModel {
    let cardPresentPaymentService = cardPresentPaymentService ?? MockCardPresentPaymentService()

    return PointOfSaleAggregateModel(
        entryPointController: entryPointController ?? POSEntryPointController(eligibilityChecker: MockPOSEligibilityChecker()),
        itemsController: itemsController ?? MockPointOfSaleItemsController(),
        purchasableItemsSearchController: purchasableItemsSearchController ?? MockPointOfSalePurchasableItemsSearchController(),
        couponsController: couponsController ?? MockPointOfSaleCouponsController(),
        couponsSearchController: couponsSearchController ?? MockPointOfSaleCouponsController(),
        cardPresentPaymentService: cardPresentPaymentService,
        orderController: orderController ?? MockPointOfSaleOrderController(),
        settingsController: settingsController ?? MockPOSSettingsController(),
        analytics: analytics,
        collectOrderPaymentAnalyticsTracker: collectOrderPaymentAnalyticsTracker,
        searchHistoryService: searchHistoryService,
        popularPurchasableItemsController: popularPurchasableItemsController ?? MockPointOfSaleItemsController(),
        barcodeScanService: barcodeScanService ?? MockPointOfSaleBarcodeScanService(),
        receiptSender: receiptSender,
        soundPlayer: soundPlayer,
        paymentState: paymentState,
        siteID: siteID,
        catalogSyncCoordinator: catalogSyncCoordinator,
        isLocalCatalogEligible: isLocalCatalogEligible,
        receiptPrinter: receiptPrinter,
        customAmountTaxPreferences: customAmountTaxPreferences,
        isCardPaymentEnabled: isCardPaymentEnabled,
        parkedCartsController: parkedCartsController
    )
}

@MainActor
private final class MockPointOfSaleSettingsService: PointOfSaleSettingsServiceProtocol {
    var retrievePointOfSaleSettingsWasCalled = false
    var retrievePointOfSaleSettingsResult: Result<POSReceiptInformation, Error> = .success(.empty)

    func retrievePointOfSaleSettings() async throws -> POSReceiptInformation {
        retrievePointOfSaleSettingsWasCalled = true
        switch retrievePointOfSaleSettingsResult {
        case .success(let receiptInfo):
            return receiptInfo
        case .failure(let error):
            throw error
        }
    }
}
