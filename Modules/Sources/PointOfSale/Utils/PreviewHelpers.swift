#if DEBUG

import Foundation
import SwiftUI
import WooFoundation
import protocol Yosemite.PointOfSaleItemServiceProtocol
import enum Yosemite.POSItem
import struct Yosemite.POSSimpleProduct
import protocol Yosemite.POSOrderableItem
import protocol Yosemite.OrderSyncProductTypeProtocol
import struct Yosemite.OrderSyncProductInput
import enum Yosemite.ProductType
import struct Yosemite.PagedItems
import struct Yosemite.POSVariableParentProduct
import struct Yosemite.ProductBundleItem
import struct Yosemite.OrderItem
import protocol Yosemite.PointOfSalePurchasableItemFetchStrategy
import struct Yosemite.POSProduct
import struct Yosemite.POSProductVariation
import protocol Yosemite.POSSearchHistoryProviding
import enum Yosemite.POSItemType
import enum Yosemite.SearchDebounceStrategy
import protocol Yosemite.PointOfSaleBarcodeScanServiceProtocol
import enum Yosemite.PointOfSaleBarcodeScanError
import Combine
import struct Yosemite.PaymentIntent
import struct Yosemite.POSOrder
import struct Yosemite.POSOrderCustomAmount
import struct Yosemite.POSOrderItem
import struct Yosemite.POSOrderRefund
import struct Yosemite.POSRefund
import struct Yosemite.POSRefundsResult
import typealias Yosemite.OrderItemAttribute
import class Yosemite.POSOrderListService
import class Yosemite.POSOrderListFetchStrategyFactory
import protocol Yosemite.POSCatalogSyncCoordinatorProtocol
import enum Yosemite.POSCatalogSyncState
import class Yosemite.POSCatalogSyncStateModel
import protocol Yosemite.POSCatalogSettingsServiceProtocol
import struct Yosemite.POSCatalogInfo
import struct Yosemite.Site
import struct Yosemite.Order
import struct Yosemite.POSCart
import struct Yosemite.POSParkedCart
import struct Yosemite.POSParkedCartSnapshot
import struct Yosemite.POSReceiptInformation
import protocol Yosemite.POSOrderServiceProtocol
import protocol Yosemite.POSReceiptServiceProtocol
import protocol Yosemite.PointOfSaleCouponServiceProtocol
import protocol Yosemite.PointOfSaleCouponFetchStrategy
import protocol Yosemite.PointOfSaleSettingsServiceProtocol
import protocol Yosemite.PointOfSaleItemFetchStrategyFactoryProtocol
import protocol Yosemite.POSItemFetchAnalyticsTracking
import protocol Yosemite.POSOrderListFetchStrategyFactoryProtocol
import protocol Yosemite.POSOrderListFetchStrategy
import protocol Yosemite.PointOfSaleCouponFetchStrategyFactoryProtocol
import protocol Yosemite.POSRefundsServiceProtocol
import struct Yosemite.POSItemIdentifier
import protocol Yosemite.ReceiptPrinterServiceProtocol
import enum Yosemite.PrinterConnectionStatus
import enum Yosemite.BluetoothRadioState
import struct Yosemite.PrinterDevice
import struct Yosemite.PrinterStatus
import struct Yosemite.ReceiptContent
import struct Yosemite.ReceiptStoreInformation
import struct Yosemite.CardPresentTransactionDetails

// MARK: - PreviewProvider helpers
//
struct POSProductPreview: POSOrderableItem, Equatable {
    let id: POSItemIdentifier
    let name: String
    let formattedPrice: String
    var productImageSource: String?

    struct POSProductPreviewType: OrderSyncProductTypeProtocol {
        var price: String = ""
        var productID: Int64 = 0
        var productType: Yosemite.ProductType = .simple
        var bundledItems: [Yosemite.ProductBundleItem] = []
    }

    func toOrderSyncProductInput(quantity: Decimal) -> OrderSyncProductInput {
        OrderSyncProductInput(product: .product(POSProductPreviewType()), quantity: 1)
    }

    func matches(orderItem: OrderItem) -> Bool {
        return false
    }
}

final class PointOfSalePreviewItemService: PointOfSaleItemServiceProtocol {
    func providePointOfSaleItems(pageNumber: Int,
                                 fetchStrategy: PointOfSalePurchasableItemFetchStrategy) async throws -> PagedItems<POSItem> {
        .init(items: [], hasMorePages: true, totalItems: nil)
    }

    func providePointOfSaleVariationItems(for parentProduct: POSVariableParentProduct,
                                          pageNumber: Int,
                                          fetchStrategy: PointOfSalePurchasableItemFetchStrategy) async throws -> PagedItems<POSItem> {
        .init(items: mockVariationItems, hasMorePages: true, totalItems: nil)
    }

    func providePointOfSaleItem() -> POSOrderableItem {
        POSProductPreview(id: POSItemIdentifier(underlyingType: .product, itemID: 1),
                          name: "Product 1",
                          formattedPrice: "$1.00")
    }
}

struct PointOfSalePreviewPurchasableItemFetchStrategy: PointOfSalePurchasableItemFetchStrategy {
    func fetchProducts(pageNumber: Int) async throws -> PagedItems<POSProduct> {
        return .init(items: [], hasMorePages: true, totalItems: nil)
    }

    func fetchVariations(parentProductID: Int64, pageNumber: Int) async throws -> PagedItems<POSProductVariation> {
        return .init(items: [], hasMorePages: true, totalItems: nil)
    }
}

final class PointOfSalePreviewCouponsController: PointOfSaleCouponsControllerProtocol {
    @Published var itemsViewState = ItemsViewState(containerState: .loading(),
                                                                   itemsStack: ItemsStackState(root: .loading([]),
                                                                                               itemStates: [:]))
    var currentDebounceStrategy: SearchDebounceStrategy { .immediate }
    var searchDebounceStrategy: SearchDebounceStrategy { .smart() }
    func enableCoupons() async { }
    func loadItems(base: ItemListBaseItem) async { }
    func refreshItems(base: ItemListBaseItem) async { }
    func loadNextItems(base: ItemListBaseItem) async { }
    func searchItems(searchTerm: String, baseItem: ItemListBaseItem) async { }
    func clearSearchItems(baseItem: ItemListBaseItem) { }
}

final class PointOfSalePreviewItemsController: PointOfSaleSearchingItemsControllerProtocol {
    @Published var itemsViewState = ItemsViewState(containerState: .loading(),
                                                                   itemsStack: ItemsStackState(root: .loading([]),
                                                                                               itemStates: [:]))

    var currentDebounceStrategy: SearchDebounceStrategy { .immediate }
    var searchDebounceStrategy: SearchDebounceStrategy { .smart() }

    func loadItems(base: ItemListBaseItem) async {
        switch base {
        case .root:
            itemsViewState = ItemsViewState(containerState: .content, itemsStack: ItemsStackState(root: .loaded(mockItems, hasMoreItems: true),
                                                                                                  itemStates: [:]))
        case .parent:
            // Set `itemsViewState` instead.
            break
        }
    }

    func searchItems(searchTerm: String, baseItem: ItemListBaseItem) async {}

    func clearSearchItems(baseItem: ItemListBaseItem) { }

    func refreshItems(base: ItemListBaseItem) async {
        await loadItems(base: base)
    }

    func loadNextItems(base: ItemListBaseItem) async {
        itemsViewState = ItemsViewState(containerState: .content, itemsStack: ItemsStackState(root: .loading(mockItems),
                                                                                              itemStates: [:]))
    }
}

final class PointOfSalePreviewItemActionHandler: POSItemActionHandler {
    func handleTap(_ item: Yosemite.POSItem, position: Int) { }

    func handleTapOnAppliedCoupon(_ item: Yosemite.POSItem) { }
}

final class PointOfSalePreviewHistoryService: POSSearchHistoryProviding {
    func saveSuccessfulSearch(term: String, for itemType: POSItemType) {}

    func searchHistory(for itemType: POSItemType) -> [String] {
        return []
    }
}

private var mockItems: [POSItem] {
    return [
        mockSimpleProductItem(id: 1, price: "1.00"),
        mockSimpleProductItem(id: 2, price: "2.00"),
        mockSimpleProductItem(id: 3, price: "3.00"),
        .variableParentProduct(
            .init(
                id: POSItemIdentifier(underlyingType: .product, itemID: 5),
                name: "Variable product 1",
                productImageSource: nil,
                productID: 5
            )
        ),
        mockSimpleProductItem(id: 4, price: "4.00")
    ]
}

private func mockSimpleProductItem(id: Int, price: String) -> POSItem {
    .simpleProduct(POSSimpleProduct(id: POSItemIdentifier(underlyingType: .product, itemID: Int64(id)),
                                    name: "Product \(id)",
                                    formattedPrice: "$\(price)",
                                    productID: Int64(id),
                                    price: price,
                                    manageStock: false,
                                    stockQuantity: nil,
                                    stockStatusKey: ""))
}

private var mockVariationItems: [POSItem] {
    [
        .variation(.init(id: POSItemIdentifier(underlyingType: .variation, itemID: 256),
                         name: "Variation 1",
                         formattedPrice: "$1.00",
                         price: "1.00",
                         productID: 134,
                         variationID: 256,
                         parentProductName: "Variable product")),
        .variation(.init(id: POSItemIdentifier(underlyingType: .variation, itemID: 257),
                         name: "Variation 2",
                         formattedPrice: "$2.00",
                         price: "2.00",
                         productID: 134,
                         variationID: 257,
                         parentProductName: "Variable product")),
    ]
}

struct POSPreviewHelpers {
    @MainActor
    static func makePreviewAggregateModel(
        itemsController: PointOfSaleItemsControllerProtocol? = nil,
        purchasableItemsSearchController: PointOfSaleSearchingItemsControllerProtocol? = nil,
        couponsController: PointOfSaleCouponsControllerProtocol? = nil,
        couponsSearchController: PointOfSaleCouponsControllerProtocol? = nil,
        cardPresentPaymentService: CardPresentPaymentFacade? = nil,
        orderController: PointOfSaleOrderControllerProtocol? = nil,
        settingsController: POSSettingsControllerProtocol? = nil,
        collectOrderPaymentAnalyticsTracker: POSCollectOrderPaymentAnalyticsTracking = POSCollectOrderPaymentPreviewAnalytics(),
        searchHistoryService: POSSearchHistoryProviding = PointOfSalePreviewHistoryService(),
        popularItemsController: PointOfSaleItemsControllerProtocol? = nil,
        barcodeScanService: PointOfSaleBarcodeScanServiceProtocol? = nil,
        receiptSender: POSReceiptSending = POSReceiptSenderPreview(),
        analytics: POSAnalyticsProviding = EmptyPOSAnalytics(),
        siteID: Int64 = 1,
        catalogSyncCoordinator: POSCatalogSyncCoordinatorProtocol? = nil,
        isLocalCatalogEligible: Bool = false,
        receiptPrinter: ReceiptPrinterServiceProtocol? = nil,
        parkedCartsController: POSParkedCartsControllerProtocol? = nil
    ) -> PointOfSaleAggregateModel {
        let cardPresentPaymentService = cardPresentPaymentService ?? CardPresentPaymentPreviewService()

        return PointOfSaleAggregateModel(
            entryPointController: POSEntryPointController(eligibilityChecker: PointOfSalePreviewTabEligibilityChecker()),
            itemsController: itemsController ?? PointOfSalePreviewItemsController(),
            purchasableItemsSearchController: purchasableItemsSearchController ?? PointOfSalePreviewItemsController(),
            couponsController: couponsController ?? PointOfSalePreviewCouponsController(),
            couponsSearchController: couponsSearchController ?? PointOfSalePreviewCouponsController(),
            cardPresentPaymentService: cardPresentPaymentService,
            orderController: orderController ?? PointOfSalePreviewOrderController(),
            settingsController: settingsController ?? POSSettingsPreviewController(),
            analytics: analytics,
            collectOrderPaymentAnalyticsTracker: collectOrderPaymentAnalyticsTracker,
            searchHistoryService: searchHistoryService,
            popularPurchasableItemsController: popularItemsController ?? PointOfSalePreviewItemsController(),
            barcodeScanService: barcodeScanService ?? PointOfSalePreviewBarcodeScanService(),
            receiptSender: receiptSender,
            siteID: siteID,
            catalogSyncCoordinator: catalogSyncCoordinator,
            isLocalCatalogEligible: isLocalCatalogEligible,
            receiptPrinter: receiptPrinter,
            parkedCartsController: parkedCartsController
        )
    }

    @MainActor
    static func makePreviewOrdersModel(state: POSOrderListState) -> POSOrderListModel {
        return POSOrderListModel(
            ordersController: POSConfigurablePreviewOrderListController(state: state),
            refundController: POSPreviewRefundController(),
            receiptSender: POSReceiptSenderPreview(),
            refundSubmissionModel: POSRefundSubmissionModel())
    }

    static func makePreviewOrders() -> [POSOrder] {
        return [
            makePreviewOrder(),
            makePreviewFailedOrder(),
            makePreviewOrderWithRefund(),
            makePreviewOrderWithoutEmail(),
            makePreviewOrderWithNetPayment()
        ]
    }

    static func loadedState() -> POSOrderListState {
        return .loaded(makePreviewOrders(), hasMoreItems: false)
    }

    static func makePreviewOrder() -> POSOrder {
        return POSOrder(
            id: 1,
            number: "1001",
            dateCreated: Date(),
            status: .completed,
            formattedTotal: "$45.75",
            formattedSubtotal: "$41.99",
            customerEmail: "customer@example.com",
            paymentMethodID: "cod",
            paymentMethodTitle: "Cash on Delivery",
            lineItems: [
                POSOrderItem(itemID: 1,
                             name: "Premium Coffee Beans",
                             quantity: 2.0,
                             price: 12.50,
                             total: 25.00,
                             totalTax: 2.50,
                             formattedPrice: "$12.50",
                             formattedTotal: "$25.00",
                             imageSrc: nil,
                             attributes: []),
                POSOrderItem(
                    itemID: 2,
                    name: "Organic Tea - Earl Grey",
                    quantity: 1.0,
                    price: 15.99,
                    total: 15.99,
                    totalTax: 1.26,
                    formattedPrice: "$15.99",
                    formattedTotal: "$15.99",
                    imageSrc: nil,
                    attributes: [
                        OrderItemAttribute(metaID: 1, name: "Size", value: "Large"),
                        OrderItemAttribute(metaID: 2, name: "Type", value: "Loose Leaf")
                    ]
                )
            ],
            customAmounts: [
                POSOrderCustomAmount(id: 1, name: "Service fee", formattedTotal: "$5.00")
            ],
            refunds: [],
            formattedDiscountTotal: "$0.00",
            formattedTotalTax: "$3.76",
            formattedPaymentTotal: "$45.75",
            formattedNetAmount: nil,
            datePaid: Date()
        )
    }

    static func makePreviewOrderWithRefund() -> POSOrder {
        return POSOrder(
            id: 3,
            number: "1003",
            dateCreated: Date().addingTimeInterval(-7200),
            status: .refunded,
            formattedTotal: "$89.50",
            formattedSubtotal: "$89.96",
            customerEmail: "very.long.customer.email@withverylongdomainname.com",
            paymentMethodID: "woocommerce_payments",
            paymentMethodTitle: "WooCommerce In-Person Payments",
            lineItems: [
                POSOrderItem(
                    itemID: 4,
                    name: "Artisan Chocolate Box",
                    quantity: 3.0,
                    price: 19.99,
                    total: 59.97,
                    totalTax: 5.99,
                    formattedPrice: "$19.99",
                    formattedTotal: "$59.97",
                    imageSrc: nil,
                    attributes: []
                ),
                POSOrderItem(
                    itemID: 5,
                    name: "Gourmet Cookie Set - Mixed",
                    quantity: 1.0,
                    price: 29.99,
                    total: 29.99,
                    totalTax: 2.96,
                    formattedPrice: "$29.99",
                    formattedTotal: "$29.99",
                    imageSrc: nil,
                    attributes: [
                        OrderItemAttribute(metaID: 4, name: "Flavor", value: "Mixed"),
                        OrderItemAttribute(metaID: 5, name: "Packaging", value: "Gift Box")
                    ]
                )
            ],
            refunds: [
                POSOrderRefund(
                    refundID: 1,
                    formattedTotal: "-$19.99",
                    reason: "Customer requested partial refund"
                )
            ],
            formattedDiscountTotal: "-$15.00",
            formattedTotalTax: "$8.95",
            formattedPaymentTotal: "$89.50",
            formattedNetAmount: "$69.51",
            datePaid: Date().addingTimeInterval(-7200)
        )
    }

    static func makePreviewFailedOrder() -> POSOrder {
        return POSOrder(
            id: 2,
            number: "1002",
            dateCreated: Date().addingTimeInterval(-3600),
            status: .failed,
            formattedTotal: "$129.99",
            formattedSubtotal: "$120.00",
            customerEmail: nil,
            paymentMethodID: "woocommerce_payments",
            paymentMethodTitle: "WooCommerce In-Person Payments",
            lineItems: [
                POSOrderItem(
                    itemID: 3,
                    name: "Wireless Headphones",
                    quantity: 1.0,
                    price: 120.00,
                    total: 120.00,
                    totalTax: 9.99,
                    formattedPrice: "$120.00",
                    formattedTotal: "$120.00",
                    imageSrc: nil,
                    attributes: [
                        OrderItemAttribute(metaID: 3, name: "Color", value: "Black")
                    ]
                )
            ],
            refunds: [],
            formattedDiscountTotal: "$0.00",
            formattedTotalTax: "$9.99",
            formattedPaymentTotal: "$0.00",
            formattedNetAmount: nil
        )
    }

    static func makePreviewOrderWithoutEmail() -> POSOrder {
        return POSOrder(
            id: 4,
            number: "1004",
            dateCreated: Date().addingTimeInterval(-10800),
            status: .completed,
            formattedTotal: "$24.99",
            formattedSubtotal: "$22.99",
            customerEmail: nil,
            paymentMethodID: "cod",
            paymentMethodTitle: "Cash on Delivery",
            lineItems: [
                POSOrderItem(
                    itemID: 6,
                    name: "Coffee Mug",
                    quantity: 1.0,
                    price: 22.99,
                    total: 22.99,
                    totalTax: 2.00,
                    formattedPrice: "$22.99",
                    formattedTotal: "$22.99",
                    imageSrc: nil,
                    attributes: []
                )
            ],
            refunds: [],
            formattedDiscountTotal: "$0.00",
            formattedTotalTax: "$2.00",
            formattedPaymentTotal: "$24.99",
            formattedNetAmount: nil,
            datePaid: Date().addingTimeInterval(-10800)
        )
    }

    static func makePreviewOrderWithNetPayment() -> POSOrder {
        return POSOrder(
            id: 5,
            number: "1005",
            dateCreated: Date().addingTimeInterval(-14400),
            status: .processing,
            formattedTotal: "$156.47",
            formattedSubtotal: "$145.00",
            customerEmail: "john.doe@example.com",
            paymentMethodID: "woocommerce_payments",
            paymentMethodTitle: "WooCommerce In-Person Payments",
            lineItems: [
                POSOrderItem(
                    itemID: 7,
                    name: "Leather Wallet",
                    quantity: 2.0,
                    price: 45.00,
                    total: 90.00,
                    totalTax: 7.20,
                    formattedPrice: "$45.00",
                    formattedTotal: "$90.00",
                    imageSrc: nil,
                    attributes: [
                        OrderItemAttribute(metaID: 6, name: "Material", value: "Genuine Leather")
                    ]
                ),
                POSOrderItem(
                    itemID: 8,
                    name: "Sunglasses",
                    quantity: 1.0,
                    price: 55.00,
                    total: 55.00,
                    totalTax: 4.27,
                    formattedPrice: "$55.00",
                    formattedTotal: "$55.00",
                    imageSrc: nil,
                    attributes: [
                        OrderItemAttribute(metaID: 7, name: "Frame", value: "Metal"),
                        OrderItemAttribute(metaID: 8, name: "Lens", value: "Polarized")
                    ]
                )
            ],
            refunds: [],
            formattedDiscountTotal: "-$10.00",
            formattedTotalTax: "$11.47",
            formattedPaymentTotal: "$156.47",
            formattedNetAmount: "$153.50",
            datePaid: Date().addingTimeInterval(-14400)
        )
    }
}


// MARK: - Preview Orders Controller
final class POSConfigurablePreviewOrderListController: POSSearchingOrderListControllerProtocol, POSOrderSelectionHandling {
    let ordersViewState: POSOrderListState

    init(state: POSOrderListState) {
        self.ordersViewState = state
    }

    var selectedOrder: POSOrder? {
        ordersViewState.orders.first
    }

    var isLoadingOrderRefunds = false
    var orderDetailsItemsState: POSOrderDetailsItemsState {
        .loaded(
            lineItems: displayedLineItems,
            customAmounts: displayedCustomAmounts,
            refundedItems: selectedOrder?.refunds.flatMap(\.items) ?? []
        )
    }
    var displayedLineItems: [POSOrderItem] { selectedOrder?.lineItems ?? [] }
    var displayedCustomAmounts: [POSOrderCustomAmount] { selectedOrder?.customAmounts ?? [] }

    func loadOrders() async {}
    func loadNextOrders() async {}
    func refreshOrders() async {}
    func selectOrder(_ order: POSOrder?) {}
    func updateOrder(orderID: Int64) async throws {}
    func searchOrders(searchTerm: String) async {}
    func clearSearchOrders() {}
    func loadOrderRefunds() async {}
}

final class POSPreviewRefundController: POSRefundControllerProtocol {
    var selectableItems: [POSRefundSelectableItem] = []
    var hasLoadedSelectableItems: Bool { !selectableItems.isEmpty }
    var hasModifiedSelection = false
    var reviewPreparationState: POSRefundReviewPreparationState = .idle
    var requiresCardPresentRefund = false

    func preloadRefund(for order: POSOrder) async {}
    func startRefundFlow(for order: POSOrder) async -> StartRefundFlowResult { .hasItemsToRefund }
    func refreshRefundableItems() async -> StartRefundFlowResult { .hasItemsToRefund }
    func toggleItemSelection(at index: Int) {}
    func toggleAllItemsSelection() {}
    func clearSelection() {}
    func reset() {}
    func prepareReview() async -> POSRefundReviewPreparationResult { .preparationError }
    func processRefund(reason: String?) async throws -> POSRefundSubmissionResult {
        POSRefundSubmissionResult(refundedOrderID: 0)
    }
}

// MARK: - Barcode Scan Service
final class PointOfSalePreviewBarcodeScanService: PointOfSaleBarcodeScanServiceProtocol {
    func getItem(barcode: String) async throws(PointOfSaleBarcodeScanError) -> POSItem {
        return mockSimpleProductItem(id: 5, price: "35.50")
    }
}

@MainActor
final class PointOfSalePreviewTabEligibilityChecker: POSEntryPointEligibilityCheckerProtocol {
    func checkEligibility(forceRemoteCheck: Bool) async -> POSEligibilityState { .eligible }
    func refreshEligibility(ineligibleReason: POSIneligibleReason) async throws -> POSEligibilityState { .eligible }
}

final class POSReceiptSenderPreview: POSReceiptSending {
    func sendReceipt(orderID: Int64, recipientEmail: String) async throws {}
}

final class POSCollectOrderPaymentPreviewAnalytics: POSCollectOrderPaymentAnalyticsTracking {
    func prepareForCardPayment(order: POSPaymentAnalyticsOrder) {}

    func trackCustomerInteractionStarted() {}

    func trackOrderSyncSuccess() {}

    func trackCardReaderReady() {}

    func trackCardReaderTapped() {}

    func trackCardReaderConnectionChanged(isConnected: Bool) {}

    func trackCardPaymentAttemptStarted() {}

    func resetCheckoutTiming() {}

    func trackCheckoutTapped() {}

    func trackSuccessfulCashPayment(order: POSPaymentAnalyticsOrder) {}

    func trackSuccessfulScanToPayPayment(order: POSPaymentAnalyticsOrder) {}

    func trackSuccessfulMarkAsPaidPayment(order: POSPaymentAnalyticsOrder) {}
}

final class POSOrderServicePreview: POSOrderServiceProtocol {
    func syncOrder(cart: POSCart, currency: CurrencyCode) async throws -> Order {
        .empty
    }

    func loadOrder(orderID: Int64) async throws -> Order {
        .empty
    }

    func updatePOSOrder(orderID: Int64, recipientEmail: String) async throws {}

    func markOrderAsCompletedWithCashPayment(order: Yosemite.Order, changeDueAmount: String?) async throws -> Yosemite.Order { order }

    func markOrderAsCompletedManually(order: Yosemite.Order) async throws -> Yosemite.Order { order }

    func completeFreeOrder(order: Yosemite.Order) async throws -> Yosemite.Order { order }

    func promoteOrderToPending(order: Yosemite.Order) async throws -> Yosemite.Order { order }

    func addOrderNote(orderID: Int64, isCustomerNote: Bool, note: String) async throws {}

    func completeScanToPayOrder(order: Yosemite.Order, setsPaymentMethodTitle: Bool) async throws -> Yosemite.Order { order }

    func parkCart(_ cart: POSCart, currency: CurrencyCode, name: String?, parkedAt: Date, snapshot: POSParkedCartSnapshot) async throws -> POSParkedCart {
        POSParkedCart(id: 1, name: name, parkedAt: parkedAt, total: "0", currency: "USD", itemNames: [], itemCount: 0, snapshot: .success(snapshot))
    }

    func loadParkedCarts() async throws -> [POSParkedCart] { [] }

    func loadParkedCart(orderID: Int64) async throws -> POSParkedCart? { nil }

    func deleteOrder(orderID: Int64) async throws {}

    func trashOrder(orderID: Int64) async throws {}
}

final class POSRefundsServicePreview: POSRefundsServiceProtocol {
    func providePointOfSaleRefunds(for order: Yosemite.POSOrder) async throws -> Yosemite.POSRefundsResult {
        POSRefundsResult(refunds: [], isFullyRefunded: false, supportsAutomaticRefund: true)
    }

    func loadOrderRefunds(for order: Yosemite.POSOrder) async throws -> [Yosemite.POSOrderRefund] { [] }
}

final class POSReceiptServicePreview: POSReceiptServiceProtocol {
    func sendReceipt(orderID: Int64, recipientEmail: String, isEligibleForPOSReceipt: Bool, templateID: String?) async throws {}
}

final class PointOfSaleCouponServicePreview: PointOfSaleCouponServiceProtocol {
    func provideLocalPointOfSaleCoupons(fetchStrategy: any PointOfSaleCouponFetchStrategy) async throws -> [POSItem] {
        []
    }

    func providePointOfSaleCoupons(pageNumber: Int, fetchStrategy: any Yosemite.PointOfSaleCouponFetchStrategy) async throws -> PagedItems<POSItem> {
        .init(items: [], hasMorePages: false, totalItems: 0)
    }

    func enableCoupons() async throws {}
}

final class PointOfSaleSettingsServicePreview: PointOfSaleSettingsServiceProtocol {
    func retrievePointOfSaleSettings() async throws -> POSReceiptInformation {
        .empty
    }
}

final class PointOfSaleItemFetchStrategyFactoryPreview: PointOfSaleItemFetchStrategyFactoryProtocol {
    func defaultStrategy(analytics: any POSItemFetchAnalyticsTracking) -> any PointOfSalePurchasableItemFetchStrategy {
        PointOfSalePreviewPurchasableItemFetchStrategy()
    }

    func searchStrategy(searchTerm: String, analytics: any POSItemFetchAnalyticsTracking) -> any PointOfSalePurchasableItemFetchStrategy {
        PointOfSalePreviewPurchasableItemFetchStrategy()
    }
}

final class POSOrderListFetchStrategyFactoryPreview: POSOrderListFetchStrategyFactoryProtocol {
    func defaultStrategy() -> any POSOrderListFetchStrategy {
        POSOrderListFetchStrategyPreview()
    }

    func searchStrategy(searchTerm: String) -> any Yosemite.POSOrderListFetchStrategy {
        POSOrderListFetchStrategyPreview()
    }
}

final class POSOrderListFetchStrategyPreview: POSOrderListFetchStrategy {
    func trackFetched(millisecondsSinceRequestSent: Int) {}

    func trackNextPageLoaded(pageNumber: Int) {}

    func loadOrder(orderID: Int64) async throws -> POSOrder {
        POSPreviewHelpers.makePreviewOrder()
    }

    var supportsCaching: Bool = true

    var showsCachedDataWhileLoading: Bool = false

    var id: String = ""

    func fetchOrders(pageNumber: Int) async throws -> PagedItems<POSOrder> {
        PagedItems(items: [], hasMorePages: false, totalItems: nil)
    }
}

final class PointOfSaleCouponFetchStrategyPreview: PointOfSaleCouponFetchStrategy {
    func fetchCoupons(pageNumber: Int) async throws -> PagedItems<POSItem> {
        .init(items: [], hasMorePages: false, totalItems: nil)
    }

    func fetchLocalCoupons() async throws -> [POSItem] {
        []
    }
}

final class PointOfSaleCouponFetchStrategyFactoryPreview: PointOfSaleCouponFetchStrategyFactoryProtocol {
    let defaultStrategy: PointOfSaleCouponFetchStrategy = PointOfSaleCouponFetchStrategyPreview()

    func searchStrategy(searchTerm: String, analytics: POSItemFetchAnalyticsTracking) -> PointOfSaleCouponFetchStrategy {
        PointOfSaleCouponFetchStrategyPreview()
    }
}

final class POSPreviewServices: POSDependencyProviding {
    var analytics: POSAnalyticsProviding = EmptyPOSAnalytics()
    var currency: POSCurrencySettingsProviding = EmptyPOSCurrencySettings()
    var featureFlags: POSFeatureFlagProviding = EmptyPOSFeatureFlags()
    var connectivity: POSConnectivityProviding = EmptyPOSConnectivityProvider()
    var externalNavigation: POSExternalNavigationProviding = EmptyPOSExternalNavigation()
    var externalViews: POSExternalViewProviding = EmptyPOSExternalView()
    var pinRecovery: POSPINRecoveryProviding = EmptyPOSPINRecovery()

    /// Main actor isolated because `externalNavigation` and `externalViews` are main actor requirements.
    @MainActor init() {}
}

// MARK: - Preview Catalog Services

final class POSPreviewCatalogSettingsService: POSCatalogSettingsServiceProtocol {
    func loadCatalogInfo(for siteID: Int64) async throws -> POSCatalogInfo {
        let now = Date()
        let lastFullSync = now.addingTimeInterval(-2 * 60 * 60) // 2 hours ago
        let lastIncrementalSync = now.addingTimeInterval(-15 * 60) // 15 minutes ago
        return POSCatalogInfo(
            productCount: 247,
            variationCount: 89,
            lastFullSyncDate: lastFullSync,
            lastIncrementalSyncDate: lastIncrementalSync
        )
    }
}

final class POSPreviewCatalogSyncCoordinator: POSCatalogSyncCoordinatorProtocol {
    func performFullSyncIfApplicable(for siteID: Int64, maxAge: TimeInterval, regenerateCatalog: Bool, isBackgroundSync: Bool) async throws {
        // Simulates a full sync operation with a 1 second delay.
        try await Task.sleep(nanoseconds: 1_000_000_000)
    }

    func performIncrementalSyncIfApplicable(for siteID: Int64, maxAge: TimeInterval) async throws {
        // Simulates an incremental sync operation with a 0.5 second delay.
        try await Task.sleep(nanoseconds: 500_000_000)
    }

    func performSmartSync(for siteID: Int64, fullSyncMaxAge: TimeInterval, incrementalSyncMaxAge: TimeInterval, isBackgroundSync: Bool) async throws {
        // Simulates a smart sync operation with a 1 second delay.
        try await Task.sleep(nanoseconds: 1_000_000_000)
    }

    let fullSyncStateModel = POSCatalogSyncStateModel()

    func loadLastFullSyncState(for siteID: Int64) async -> POSCatalogSyncState {
        return await fullSyncStateModel.state[siteID] ?? .syncCompleted(siteID: siteID, syncDate: Date())
    }

    func stopOngoingSyncs(for siteID: Int64) async {
        // Preview implementation - no-op
    }

    func processBackgroundDownload(fileURL: URL, siteID: Int64, snapshotDate: Date) async throws {
        // no-op
    }

    func deleteProductsFromCatalog(_ productIDs: [Int64], variationIDs: [Int64], siteID: Int64) async throws {
        // no-op
    }

    func startBackgroundFTSRebuildIfNeeded(for siteID: Int64) async {
        // no-op
    }
}

final class POSReceiptPrinterPreviewService: ReceiptPrinterServiceProtocol {
    private let devices: [PrinterDevice]
    private let keepDiscovering: Bool
    private let failsToConnect: Bool
    private let failsDiscovery: Bool
    private let bluetoothRadioState: BluetoothRadioState

    /// - Parameters:
    ///   - devices: printers the discovery stream yields, so previews can land on the found states.
    ///   - keepDiscovering: when `true` the stream stays open after yielding, keeping the live
    ///     scanning indicator visible instead of ending the scan.
    ///   - failsToConnect: when `true`, `connect(to:)` throws so previews can land on the error state.
    ///   - failsDiscovery: when `true`, `discover()` throws so previews can land on the error state.
    ///   - bluetoothRadioState: reported after a failed search, so previews can land on Bluetooth unavailable.
    init(devices: [PrinterDevice] = [],
         keepDiscovering: Bool = false,
         failsToConnect: Bool = false,
         failsDiscovery: Bool = false,
         bluetoothRadioState: BluetoothRadioState = .poweredOn) {
        self.devices = devices
        self.keepDiscovering = keepDiscovering
        self.failsToConnect = failsToConnect
        self.failsDiscovery = failsDiscovery
        self.bluetoothRadioState = bluetoothRadioState
    }

    func connectionStatusUpdates() -> AsyncStream<PrinterConnectionStatus> {
        AsyncStream { $0.yield(.idle) }
    }

    func printerStatusUpdates() -> AsyncStream<PrinterStatus?> {
        AsyncStream { $0.yield(nil) }
    }

    func bluetoothRadioStateUpdates() -> AsyncStream<BluetoothRadioState> {
        AsyncStream { $0.yield(bluetoothRadioState) }
    }

    func discover() -> AsyncThrowingStream<PrinterDevice, Error> {
        AsyncThrowingStream { continuation in
            if failsDiscovery {
                continuation.finish(throwing: NSError(domain: "POSReceiptPrinterPreviewService", code: 0))
                return
            }
            for device in devices {
                continuation.yield(device)
            }
            if !keepDiscovering {
                continuation.finish()
            }
        }
    }

    func stopDiscovery() async {}

    func connect(to printer: PrinterDevice) async throws {
        if failsToConnect {
            throw NSError(domain: "POSReceiptPrinterPreviewService", code: 0)
        }
    }

    func disconnect() async {}

    func printReceipt(content: ReceiptContent,
                      storeInformation: ReceiptStoreInformation,
                      cardDetails: CardPresentTransactionDetails?) async throws {}

    func printReceipt(order: Order,
                      storeInformation: ReceiptStoreInformation,
                      cardDetails: CardPresentTransactionDetails?) async throws {}
}

extension POSPreviewHelpers {
    /// iPad landscape space for POS modal content in previews, where no `POSRootModalViewModifier` measures it.
    static let modalParentSize = CGSize(width: 1192, height: 822)

    /// Portrait safe area of the iPhone SE, the smallest phone POS runs on.
    static let smallestPhoneSize = CGSize(width: 375, height: 647)
}

extension View {
    /// Gives modal content in a preview the space `POSRootModalViewModifier` measures at runtime.
    func posPreviewModalParentSize() -> some View {
        environment(\.posModalParentSize, POSPreviewHelpers.modalParentSize)
    }

    /// Lays the preview out as POS does on the smallest phone: compact width, phone type scale,
    /// and the modal space measured there.
    func posPreviewSmallestPhone() -> some View {
        frame(width: POSPreviewHelpers.smallestPhoneSize.width, height: POSPreviewHelpers.smallestPhoneSize.height)
            .environment(\.posModalParentSize, POSPreviewHelpers.smallestPhoneSize)
            .environment(\.horizontalSizeClass, .compact)
            .environment(\.posLayoutScale, .compact)
    }
}

@MainActor
final class POSParkedCartsPreviewController: POSParkedCartsControllerProtocol {
    static let previewNow = Date(timeIntervalSince1970: 1_800_000_000)

    static let sampleCarts: [POSParkedCart] = [
        POSParkedCart(id: 1, name: "Sam, blue jacket", parkedAt: previewNow.addingTimeInterval(-25 * 60), total: "84.50", currency: "USD",
                      itemNames: ["Denim jacket", "Scarf"], itemCount: 3, snapshot: .success(POSParkedCartSnapshot(rows: []))),
        POSParkedCart(id: 2, name: nil, parkedAt: previewNow.addingTimeInterval(-3 * 60 * 60), total: "23.97", currency: "USD",
                      itemNames: ["Apples", "Jam", "Bread", "Milk"], itemCount: 4, snapshot: .success(POSParkedCartSnapshot(rows: []))),
        POSParkedCart(id: 3, name: nil, parkedAt: previewNow.addingTimeInterval(-26 * 60 * 60), total: "9.00", currency: "USD",
                      itemNames: ["Mug"], itemCount: 1, snapshot: .success(POSParkedCartSnapshot(rows: [])))
    ]

    var listState: POSParkedCartsListState
    var isParking = false
    var deletingCartIDs: Set<Int64>
    private let resumedCart: Cart
    private let finishResumeError: POSParkedCartsError?

    init(listState: POSParkedCartsListState = .idle,
         deletingCartIDs: Set<Int64> = [],
         resumedCart: Cart = Cart(),
         finishResumeError: POSParkedCartsError? = nil) {
        self.listState = listState
        self.deletingCartIDs = deletingCartIDs
        self.resumedCart = resumedCart
        self.finishResumeError = finishResumeError
    }

    func park(cart: Cart, name: String?, heldOrder: Order?) async throws(POSParkedCartsError) {}

    func loadParkedCarts() async {}

    func delete(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) -> Bool { true }

    func prepareResume(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) -> POSResumedCart {
        POSResumedCart(cart: resumedCart, missingCouponCodes: [])
    }

    func finishResume(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) {
        if let finishResumeError {
            throw finishResumeError
        }
    }

    func thumbnailImageSources(for parkedCarts: [POSParkedCart]) async -> [Int64: [String?]] {
        // Placeholders only: previews and snapshots have no network for real images.
        [1: [nil, nil, nil], 2: [nil, nil, nil, nil], 3: [nil]]
    }
}

#endif
