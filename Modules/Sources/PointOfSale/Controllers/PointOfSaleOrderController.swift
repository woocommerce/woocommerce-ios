import CocoaLumberjackSwift
import Foundation
import Observation
import class WooFoundation.VersionHelpers
import protocol Yosemite.POSOrderServiceProtocol
import class Yosemite.POSOrderService
import protocol Yosemite.POSReceiptServiceProtocol
import protocol Yosemite.PluginsServiceProtocol
import struct Yosemite.Order
import struct Yosemite.OrderItem
import struct Yosemite.POSCart
import struct Yosemite.POSCartItem
import struct Yosemite.POSCustomAmount
import struct Yosemite.POSCoupon
import struct Yosemite.POSVariation
import struct Yosemite.CouponsError
import enum Yosemite.OrderAction
import enum Yosemite.OrderUpdateField
import enum Yosemite.Plugin
import class WooFoundation.CurrencyFormatter
import class WooFoundation.CurrencySettings
import class Yosemite.PluginsService
import enum WooFoundation.CurrencyCode
import protocol WooFoundation.Analytics
import class Yosemite.OrderTotalsCalculator
import struct WooFoundation.WooAnalyticsEvent
import protocol WooFoundationCore.WooAnalyticsEventPropertyType

enum SyncOrderState {
    case newOrder
    case orderNotChanged
}

enum SyncOrderStateError: Error {
    case syncFailure
}

@MainActor
protocol PointOfSaleOrderControllerProtocol {
    var orderState: PointOfSaleInternalOrderState { get }

    @discardableResult
    func syncOrder(for cart: Cart, retryHandler: @escaping () async -> Void) async -> Result<SyncOrderState, Error>
    func sendReceipt(recipientEmail: String) async throws
    func clearOrder()
    /// Returns the paid order from the server, so the printed receipt shows its payment method.
    @discardableResult
    func collectCashPayment(changeDueAmount: String?) async throws -> Order
    /// Marks the order as paid manually.
    ///
    /// - Parameter note: Optional merchant-supplied free-form note (e.g. "Bank transfer from
    ///   Maria"). When non-nil/non-empty it is appended to the order as a private note via
    ///   `addOrderNote`, separately from the order completion call.
    /// - Returns: The paid order from the server, so the printed receipt shows its payment method.
    @discardableResult
    func markOrderAsPaidManually(note: String?) async throws -> Order
    /// Records the payment method title on the cached order and adds the "Paid via Scan to Pay"
    /// note, so the merchant has an audit trail in WP-Admin even if the gateway webhook hasn't
    /// flipped the status yet. The note is best-effort: only a missing order throws.
    /// Returns the cached order with its payment method title, as `recordScanToPayPaymentMethod()` does.
    @discardableResult
    func confirmScanToPayPayment() async throws -> Order?
    /// Records Scan to Pay as the cached order's visible payment method title, but only when the
    /// order does not already carry a gateway-supplied title. This is best-effort display
    /// metadata: neither its failures nor its latency should block payment success, so callers
    /// run it after the success transition rather than before it.
    /// Returns the cached order, with the recorded title when one was recorded, or `nil` when there is no order.
    @discardableResult
    func recordScanToPayPaymentMethod() async -> Order?
    /// Reloads the cached order from the server. Used by the Scan to Pay verifier to detect
    /// when the gateway webhook has flipped the order to `.processing`/`.completed`.
    func reloadCurrentOrder() async throws -> Order
    /// Promotes the cached `autoDraft` order to `.pending`. The returned order has
    /// `paymentURL` populated by the WC backend. Idempotent.
    func promoteCurrentOrderToPending() async throws -> Order
}

@MainActor
@Observable final class PointOfSaleOrderController: PointOfSaleOrderControllerProtocol {
    init(orderService: POSOrderServiceProtocol,
         receiptSender: POSReceiptSending,
         currencySettingsProvider: POSCurrencySettingsProviding,
         analytics: POSAnalyticsProviding) {
        self.orderService = orderService
        self.receiptSender = receiptSender
        self.currencySettingsProvider = currencySettingsProvider
        self.analytics = analytics
    }

    private let orderService: POSOrderServiceProtocol
    private let receiptSender: POSReceiptSending
    private let currencySettingsProvider: POSCurrencySettingsProviding
    private let analytics: POSAnalyticsProviding

    private(set) var orderState: PointOfSaleInternalOrderState = .idle

    /// The custom amounts as they were on the last successful sync. Used to detect a "Charge
    /// taxes" toggle on an otherwise-unchanged amount, which `POSCart.matches(order:)` cannot
    /// see (it ignores `isTaxable`). Compared against the cart's intent — never the server's
    /// returned tax status — so a legitimate server/cart tax divergence won't cause a resync loop.
    private var lastSyncedCustomAmounts: [POSCustomAmount] = []

    private var pendingOrderSync: (cart: POSCart, task: Task<Result<SyncOrderState, Error>, Never>)?

    private var currencyFormatter: CurrencyFormatter {
        CurrencyFormatter(currencySettings: currencySettingsProvider.currencySettings)
    }

    private var storeCurrency: CurrencyCode {
        currencySettingsProvider.currencySettings.currencyCode
    }

    @discardableResult
    func syncOrder(for cart: Cart,
                   retryHandler: @escaping () async -> Void) async -> Result<SyncOrderState, Error> {
        let posCart = POSCart(cart: cart)

        if let pendingOrderSync, pendingOrderSync.cart == posCart {
            let result = await pendingOrderSync.task.value
            if case .success = result, case .loaded(_, let order, let generation) = orderState {
                orderState = .loaded(totals(for: order, cart: cart), order, generation: generation)
            }
            return result
        }
        pendingOrderSync?.task.cancel()
        pendingOrderSync = nil

        // `matches(order:)` ignores `isTaxable`, so a "Charge taxes" toggle on an otherwise-
        // unchanged amount would short-circuit and never re-sync. Force a sync when the cart's
        // taxable intent diverges from what we last synced.
        let taxableIntentChanged = !posCart.customAmounts.taxableIntentMatches(lastSyncedCustomAmounts)

        guard !posCart.matches(order: orderState.order) || taxableIntentChanged else {
            if let order = orderState.order, let generation = orderState.generation {
                orderState = .loaded(totals(for: order, cart: cart), order, generation: generation)
            } else if orderState.isSyncing {
                orderState = .idle
            }
            return .success(.orderNotChanged)
        }

        let generation = UUID()
        orderState = .syncing(generation: generation, previousOrder: orderState.order)

        let task = Task<Result<SyncOrderState, Error>, Never> {
            let result: Result<Order, Error>
            do {
                result = .success(try await orderService.syncOrder(cart: posCart, currency: storeCurrency))
            } catch {
                result = .failure(error)
            }
            switch result {
            case .success:
                analytics.track(.orderCreationSuccess)
            case .failure(let error):
                trackOrderCreationFailed(error: error)
            }
            guard !Task.isCancelled else {
                return .failure(CancellationError())
            }
            pendingOrderSync = nil

            switch result {
            case .success(let syncedOrder):
                self.lastSyncedCustomAmounts = posCart.customAmounts
                orderState = .loaded(totals(for: syncedOrder, cart: cart), syncedOrder, generation: generation)
                return .success(.newOrder)
            case .failure(let error):
                self.lastSyncedCustomAmounts = []
                setOrderStateToError(error, retryHandler: retryHandler)
                return .failure(SyncOrderStateError.syncFailure)
            }
        }
        pendingOrderSync = (posCart, task)
        return await task.value
    }

    private func setOrderStateToError(_ error: Error,
                                      retryHandler: @escaping () async -> Void) {
        orderState = .error(orderStateError(from: error), {
            Task {
                await retryHandler()
            }
        })
    }

    func sendReceipt(recipientEmail: String) async throws {
        guard let order = orderState.order else {
            throw PointOfSaleOrderControllerError.noOrder
        }

        try await receiptSender.sendReceipt(orderID: order.orderID, recipientEmail: recipientEmail)
    }

    func clearOrder() {
        pendingOrderSync?.task.cancel()
        pendingOrderSync = nil
        lastSyncedCustomAmounts = []
        orderState = .idle
    }

    @discardableResult
    func collectCashPayment(changeDueAmount: String?) async throws -> Order {
        guard let order = orderState.order else {
            throw PointOfSaleOrderControllerError.noOrder
        }

        do {
            return try await orderService.markOrderAsCompletedWithCashPayment(order: order, changeDueAmount: changeDueAmount)
        } catch {
            analytics.track(.pointOfSaleCashPaymentFailed)
            throw error
        }
    }

    @discardableResult
    func markOrderAsPaidManually(note: String?) async throws -> Order {
        guard let order = orderState.order else {
            throw PointOfSaleOrderControllerError.noOrder
        }

        // Failure analytics is fired from `POSPaymentModel.confirmMarkAsPaidPayment()` so all
        // mark-as-paid failure paths (this call, plus `orderProvider.provideOrder()`) funnel
        // through a single event. Re-throw so the model can roll back state.
        let paidOrder = try await orderService.markOrderAsCompletedManually(order: order)

        // Order note attaches separately from completion. We only attempt it if the merchant
        // supplied content; the order completion is the critical path, and a stale note can
        // be added manually in admin if this network call drops, so we log-and-move-on rather
        // than throwing the merchant back to a "retry" prompt.
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard trimmed.isEmpty == false else { return paidOrder }
        do {
            try await orderService.addOrderNote(orderID: order.orderID,
                                                isCustomerNote: false,
                                                note: trimmed)
        } catch {
            DDLogWarn("⚠️ [MarkAsPaid] Order completed but failed to attach merchant note: \(error)")
        }
        return paidOrder
    }

    @discardableResult
    func confirmScanToPayPayment() async throws -> Order? {
        guard let order = orderState.order else {
            throw PointOfSaleOrderControllerError.noOrder
        }

        let recordedOrder = await recordScanToPayPaymentMethod()

        do {
            try await orderService.addOrderNote(orderID: order.orderID,
                                                isCustomerNote: false,
                                                note: Localization.scanToPayNote)
        } catch {
            DDLogWarn("⚠️ [ScanToPay] Payment confirmed but failed to attach the audit-trail note: \(error)")
        }
        return recordedOrder
    }

    @discardableResult
    func recordScanToPayPaymentMethod() async -> Order? {
        guard let order = orderState.order else {
            DDLogWarn("⚠️ [ScanToPay] Could not record payment method title because there is no current order")
            return nil
        }

        guard order.hasReplaceablePaymentMethodTitle else {
            return order
        }

        do {
            return try await orderService.recordScanToPayPaymentMethod(order: order)
        } catch {
            DDLogWarn("⚠️ [ScanToPay] Failed to record payment method title: \(error)")
            return order
        }
    }

    func reloadCurrentOrder() async throws -> Order {
        guard let order = orderState.order, let generation = orderState.generation else {
            throw PointOfSaleOrderControllerError.noOrder
        }
        let refreshed = try await orderService.loadOrder(orderID: order.orderID)
        guard generation == orderState.generation, orderState.order?.orderID == order.orderID else {
            throw CancellationError()
        }
        orderState.updateOrder(refreshed)
        return refreshed
    }

    func promoteCurrentOrderToPending() async throws -> Order {
        guard let order = orderState.order, let generation = orderState.generation else {
            throw PointOfSaleOrderControllerError.noOrder
        }
        let promoted = try await orderService.promoteOrderToPending(order: order)
        guard generation == orderState.generation, orderState.order?.orderID == order.orderID else {
            throw CancellationError()
        }
        orderState.updateOrder(promoted)
        return promoted
    }
}

private extension Order {
    var hasReplaceablePaymentMethodTitle: Bool {
        let normalized = paymentMethodTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty || normalized == Constants.genericPaymentMethodTitle
    }

    enum Constants {
        static let genericPaymentMethodTitle = "other"
    }
}

private extension PointOfSaleOrderController {
    enum Localization {
        static let scanToPayNote = NSLocalizedString(
            "pointOfSale.scanToPay.orderNote.1",
            value: "Paid via Scan to Pay",
            comment: "Order note added when the merchant confirms a scan-to-pay payment was received in Point of Sale."
        )
    }
}

private extension PointOfSaleOrderController {
    func totals(for order: Order, cart: Cart) -> PointOfSaleOrderTotals {
        let totalsCalculator = OrderTotalsCalculator(for: order,
                                                     using: currencyFormatter)
        return PointOfSaleOrderTotals(
            cartTotal: formattedPrice(totalsCalculator.itemsTotal,
                                      currency: order.currency) ?? "",
            orderTotal: formattedPrice(order.total, currency: order.currency) ?? "",
            taxTotal: formattedPrice(order.totalTax, currency: order.currency) ?? "",
            orderTotalDecimal: totalsCalculator.orderTotal.decimalValue,
            discountTotal: formattedDiscount(totalsCalculator.discountTotal,
                                             currency: order.currency),
            customAmountsTotal: formattedCustomAmounts(totalsCalculator.feesTotal,
                                                       currency: order.currency),
            couponsTotals: couponsTotals(order),
            discountedCartItemIDs: discountedCartItemIDs(in: cart, order: order))
    }

    /// Marks the cart rows whose order line item came back discounted (`subtotal` above
    /// `total`). Matching is by product/variation ID, so all rows of a discounted product
    /// are marked — the order groups them into a single line item.
    func discountedCartItemIDs(in cart: Cart, order: Order) -> Set<UUID> {
        let discountedOrderItems = order.items.filter(\.hasLineDiscount)
        guard discountedOrderItems.isNotEmpty else {
            return []
        }

        let ids = cart.purchasableItems.compactMap { cartItem -> UUID? in
            guard case .loaded(let item) = cartItem.state,
                  discountedOrderItems.contains(where: { item.matches(orderItem: $0) }) else {
                return nil
            }
            return cartItem.id
        }
        return Set(ids)
    }

    func formattedPrice(_ price: String?, currency: String?, isNegative: Bool = false) -> String? {
        guard let price, let currency else {
            return nil
        }
        return currencyFormatter.formatAmount(price, with: currency, isNegative: isNegative)
    }

    func formattedPrice(_ price: NSDecimalNumber?, currency: String?, isNegative: Bool = false) -> String? {
        guard let price, let currency else {
            return nil
        }
        return currencyFormatter.formatAmount(price, with: currency, isNegative: isNegative)
    }

    func couponsTotals(_ order: Order) -> [PointOfSaleCouponTotal] {
        return order.coupons.compactMap { coupon in
            let discount = currencyFormatter.convertToDecimal(coupon.discount) ?? .zero
            return PointOfSaleCouponTotal(
                code: coupon.code,
                total: formattedPrice(discount, currency: order.currency, isNegative: true) ?? "",
                hasDiscount: discount.compare(NSDecimalNumber.zero) == .orderedDescending
            )
        }
    }

    func formattedDiscount(_ discount: NSDecimalNumber, currency: String) -> String? {
        guard !discount.isZero(),
              let formattedDiscount = formattedPrice(discount, currency: currency, isNegative: true) else {
            return nil
        }

        return formattedDiscount
    }

    /// Custom amounts are stored as order fees, so they are absent from the items subtotal
    /// (`cartTotal`). We surface them on their own line, returning `nil` when there are none.
    func formattedCustomAmounts(_ fees: NSDecimalNumber, currency: String) -> String? {
        guard !fees.isZero(),
              let formattedFees = formattedPrice(fees, currency: currency) else {
            return nil
        }

        return formattedFees
    }
}

private extension OrderItem {
    /// Whether the server discounted this line item: `subtotal` is the pre-discount line
    /// total and `total` the post-discount one. The half-cent tolerance absorbs server-side
    /// rounding, mirroring `POSOrderPriceChangeDetector`. The delta may come from a coupon
    /// or any other discounting plugin — this only reports that a discount was applied.
    var hasLineDiscount: Bool {
        guard let subtotal = Decimal(string: subtotal),
              let total = Decimal(string: total) else {
            return false
        }
        let halfCent = Decimal(5) / Decimal(1000)
        return subtotal - total > halfCent
    }
}

// MARK: - Error Handling

private extension PointOfSaleOrderController {
    func orderStateError(from error: Error) -> PointOfSaleOrderState.OrderStateError {
        // Check for missing products error first
        if case .missingProductsInOrder(let missingItems) = error as? POSOrderService.POSOrderServiceError {
            let missingProductInfo = missingItems.map {
                PointOfSaleOrderState.OrderStateError.MissingProductInfo(
                    productID: $0.productID,
                    variationID: $0.variationID,
                    name: $0.name
                )
            }
            return .missingProducts(missingProductInfo)
        }
        else if case .orderDoesNotMatchCart = error as? POSOrderService.POSOrderServiceError {
            return .orderDoesNotMatchCart
        }
        else if let couponsError = CouponsError(underlyingError: error) {
            return .invalidCoupon(couponsError.message)
        } else {
            return .other(error.localizedDescription)
        }
    }
}

// This is named to note that it is for use within the AggregateModel and OrderController.
// Conversely, PointOfSaleOrderState is available to the Views, as it doesn't include the Order.
enum PointOfSaleInternalOrderState {
    case idle
    case syncing(generation: UUID = UUID(), previousOrder: Order? = nil)
    case loaded(PointOfSaleOrderTotals, Order, generation: UUID = UUID())
    case error(PointOfSaleOrderState.OrderStateError, PointOfSaleOrderState.OrderStateRetryHandler)

    var order: Order? {
        switch self {
        case .syncing(_, let previousOrder):
            return previousOrder
        case .loaded(_, let order, _):
            return order
        case .idle, .error:
            return nil
        }
    }

    var generation: UUID? {
        switch self {
        case .syncing(let generation, _), .loaded(_, _, let generation):
            return generation
        case .idle, .error:
            return nil
        }
    }

    mutating func updateOrder(_ order: Order) {
        switch self {
        case .syncing(let generation, _):
            self = .syncing(generation: generation, previousOrder: order)
        case .loaded(let totals, _, let generation):
            self = .loaded(totals, order, generation: generation)
        case .idle, .error:
            break
        }
    }

    var isSyncing: Bool {
        switch self {
        case .syncing:
            return true
        default:
            return false
        }
    }

    var externalState: PointOfSaleOrderState {
        switch self {
        case .idle:
            return .idle
        case .error(let error, let handler):
            return .error(error, handler)
        case .loaded(let totals, _, _):
            return .loaded(totals)
        case .syncing:
            return .syncing
        }
    }
}

extension PointOfSaleInternalOrderState: Equatable {
    static func ==(lhs: PointOfSaleInternalOrderState, rhs: PointOfSaleInternalOrderState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle):
            return true
        case (.error(let lhsError, _), .error(let rhsError, _)):
            return lhsError == rhsError
        case (.syncing, .syncing):
            return true
        case (.loaded(let lhsTotals, let lhsOrder, _), .loaded(let rhsTotals, let rhsOrder, _)):
            return lhsTotals == rhsTotals &&
            lhsOrder == rhsOrder
        default:
            return false
        }
    }
}

extension PointOfSaleOrderController {
    enum PointOfSaleOrderControllerError: Error {
        case noOrder
    }
}


private extension PointOfSaleOrderController {
    func trackOrderCreationFailed(error: Error) {
        var errorType: WooAnalyticsEvent.Orders.OrderCreationErrorType?

        if let _ = CouponsError(underlyingError: error) {
            errorType = .invalidCoupon
        } else if case .missingProductsInOrder = error as? POSOrderService.POSOrderServiceError {
            errorType = .missingProducts
        }

        analytics.track(event: WooAnalyticsEvent.Orders.orderCreationFailed(
            usesGiftCard: false,
            errorContext: String(describing: error),
            errorDescription: error.localizedDescription,
            errorType: errorType
        ))
    }
}

// MARK: - Mapping

private extension POSCart {
    init(cart: Cart) {
        let items = cart.purchasableItems.compactMap { (purchasableItem: Cart.PurchasableItem) -> POSCartItem? in
            guard case let .loaded(item) = purchasableItem.state else { return nil }
            return POSCartItem(item: item, quantity: Decimal(purchasableItem.quantity))
        }
        let coupons = cart.coupons.map { POSCoupon(id: $0.posItemIdentifier, code: $0.code, summary: $0.summary) }
        self.init(items: items, coupons: coupons, customAmounts: cart.customAmounts)
    }
}

private extension WooAnalyticsEvent {
    struct Orders {
        // MARK: - Order Creation Events

        /// Matches errors on Android for consistency
        enum OrderCreationErrorType: String {
            case invalidCoupon = "INVALID_COUPON"
            case missingProducts = "MISSING_PRODUCTS"
        }

        static func orderCreationFailed(
            usesGiftCard: Bool,
            errorContext: String,
            errorDescription: String,
            errorType: OrderCreationErrorType? = nil
        ) -> WooAnalyticsEvent {
            var properties: [String: WooAnalyticsEventPropertyType] = [
                "use_gift_card": usesGiftCard,
                "error_context": errorContext,
                "error_description": errorDescription
            ]

            if let errorType {
                properties["error_type"] = errorType.rawValue
            }

            return WooAnalyticsEvent(statName: .orderCreationFailed, properties: properties)
        }
    }
}
