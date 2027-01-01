import Foundation
import Networking
import class WooFoundation.CurrencyFormatter
import enum WooFoundation.CurrencyCode
import struct Combine.AnyPublisher
import struct NetworkingCore.JetpackSite
import enum Alamofire.AFError

public protocol POSOrderServiceProtocol: Sendable {
    /// Syncs order based on the cart.
    /// - Parameters:
    ///   - cart: Cart with different types of items and quantities.
    /// - Returns: Order from the remote sync.
    func syncOrder(cart: POSCart, currency: CurrencyCode) async throws -> Order
    func loadOrder(orderID: Int64) async throws -> Order
    func updatePOSOrder(orderID: Int64, recipientEmail: String) async throws
    /// Returns the updated order from the server, with its payment method title.
    @discardableResult
    func markOrderAsCompletedWithCashPayment(order: Order, changeDueAmount: String?) async throws -> Order
    /// Marks an order as completed when payment was collected out-of-band (external reader,
    /// gift card, account credit, etc.) and the merchant confirms it via the "Mark order as
    /// paid" flow. The order's `paymentMethodID` is set to `"other"` so reporting can
    /// distinguish it from cash and card-present payments. Returns the updated order from the server.
    @discardableResult
    func markOrderAsCompletedManually(order: Order) async throws -> Order
    /// Completes an order with a zero total. Sends only the status, so the order gets no payment method.
    /// Returns the updated order from the server.
    func completeFreeOrder(order: Order) async throws -> Order
    /// Promotes an `autoDraft` order to `.pending` so the WC backend will populate `paymentURL`
    /// (the order becomes payable via the gateway's customer-facing checkout page). Used by the
    /// Scan to Pay flow to obtain a QR-encodeable URL for the order. Idempotent: if the order
    /// is already past `autoDraft` it returns the existing order without a network call.
    func promoteOrderToPending(order: Order) async throws -> Order
    /// Adds a note to the order. Used to record an audit trail when the merchant confirms a
    /// scan-to-pay payment was received.
    func addOrderNote(orderID: Int64, isCustomerNote: Bool, note: String) async throws
    /// Completes an order that the customer already paid through Scan to Pay. The caller must check that it is paid.
    /// Sends the status only when the order is not completed yet, and the "Scan to Pay" title only when
    /// `setsPaymentMethodTitle` is true. Never sends the payment method ID, because the gateway owns it and refunds need it.
    /// Returns the updated order from the server.
    @discardableResult
    func completeScanToPayOrder(order: Order, setsPaymentMethodTitle: Bool) async throws -> Order

    /// Saves the cart as a new `checkout-draft` order with `pos_parked*` meta, in a single request.
    func parkCart(_ cart: POSCart, currency: CurrencyCode, name: String?, parkedAt: Date, snapshot: POSParkedCartSnapshot) async throws -> POSParkedCart
    /// Loads up to 100 parked carts, newest first.
    func loadParkedCarts() async throws -> [POSParkedCart]
    /// Returns nil when the order no longer exists (HTTP 404) or is not a parked cart.
    func loadParkedCart(orderID: Int64) async throws -> POSParkedCart?
    /// Permanently deletes the order (`force: true`).
    /// Throws `POSParkedCartServiceError.orderNotFound` when the order is already gone.
    func deleteOrder(orderID: Int64) async throws
    /// Moves the order to the trash (`force: false`). Used only for a held Scan to Pay order.
    func trashOrder(orderID: Int64) async throws
}

public enum POSParkedCartServiceError: Error, Equatable {
    case unexpectedResponse
    case orderNotFound
}

public final class POSOrderService: POSOrderServiceProtocol {
    private let siteID: Int64
    private let ordersRemote: POSOrdersRemoteProtocol

    public convenience init?(siteID: Int64,
                             credentials: Credentials?,
                             selectedSite: AnyPublisher<JetpackSite?, Never>,
                             appPasswordSupportState: AnyPublisher<Bool, Never>) {
        guard let credentials else {
            DDLogError("⛔️ Could not create POSOrderService due to not finding credentials")
            return nil
        }
        let network = AlamofireNetwork(credentials: credentials,
                                       selectedSite: selectedSite,
                                       appPasswordSupportState: appPasswordSupportState)
        self.init(siteID: siteID,
                  ordersRemote: OrdersRemote(network: network))
    }

    public init(siteID: Int64,
                ordersRemote: POSOrdersRemoteProtocol) {
        self.siteID = siteID
        self.ordersRemote = ordersRemote
    }

    // MARK: - Protocol conformance

    public func loadOrder(orderID: Int64) async throws -> Order {
        do {
            return try await ordersRemote.loadPOSOrder(siteID: siteID, orderID: orderID)
        } catch {
            throw POSOrderServiceError.updateOrderFailed
        }
    }

    public func syncOrder(cart: POSCart,
                          currency: CurrencyCode) async throws -> Order {
        let order = newOrder(cart: cart, currency: currency)

        let createdOrder: Order
        do {
            createdOrder = try await ordersRemote.createPOSOrder(
                siteID: siteID,
                order: order,
                fields: Constants.newOrderFields
            )
        } catch {
            // Check if this is a server validation error about missing products
            if let missingItems = extractMissingProductsFromServerError(error, cart: cart) {
                throw POSOrderServiceError.missingProductsInOrder(missingItems)
            }
            throw error
        }

        if let mismatchError = mismatchError(between: cart, and: createdOrder) {
            throw mismatchError
        }

        return createdOrder
    }

    public func updatePOSOrder(orderID: Int64, recipientEmail: String) async throws {
        do {
            try await ordersRemote.updatePOSOrderEmail(siteID: siteID, orderID: orderID, emailAddress: recipientEmail)
        } catch {
            throw POSOrderServiceError.updateOrderFailed
        }
    }

    public func promoteOrderToPending(order: Order) async throws -> Order {
        // No-op when the order is already past auto-draft: the backend has already populated
        // `paymentURL`, no need for another round-trip.
        guard order.status == .autoDraft else {
            return order
        }
        let updatedOrder = order.copy(status: .pending)
        do {
            return try await ordersRemote.updatePOSOrder(
                siteID: siteID,
                order: updatedOrder,
                cashPaymentChangeDueAmount: nil,
                fields: [.status]
            )
        } catch {
            throw POSOrderServiceError.updateOrderFailed
        }
    }

    public func addOrderNote(orderID: Int64, isCustomerNote: Bool, note: String) async throws {
        do {
            _ = try await ordersRemote.addPOSOrderNote(siteID: siteID,
                                                       orderID: orderID,
                                                       isCustomerNote: isCustomerNote,
                                                       note: note)
        } catch {
            throw POSOrderServiceError.updateOrderFailed
        }
    }

    @discardableResult
    public func completeScanToPayOrder(order: Order, setsPaymentMethodTitle: Bool) async throws -> Order {
        var updatedOrder = order
        var fieldsToUpdate: [OrderUpdateField] = []
        if order.status != .completed {
            updatedOrder = updatedOrder.copy(status: .completed)
            fieldsToUpdate.append(.status)
        }
        if setsPaymentMethodTitle {
            updatedOrder = updatedOrder.copy(paymentMethodTitle: Localization.scanToPayPaymentMethodTitle)
            fieldsToUpdate.append(.paymentMethodTitle)
        }
        do {
            return try await ordersRemote.updatePOSOrder(
                siteID: siteID,
                order: updatedOrder,
                cashPaymentChangeDueAmount: nil,
                fields: fieldsToUpdate
            )
        } catch {
            throw POSOrderServiceError.updateOrderFailed
        }
    }

    public func parkCart(_ cart: POSCart,
                         currency: CurrencyCode,
                         name: String?,
                         parkedAt: Date,
                         snapshot: POSParkedCartSnapshot) async throws -> POSParkedCart {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let snapshotJSON = String(decoding: try encoder.encode(snapshot), as: UTF8.self)

        var metaData = [
            POSParkedCartMetaKey.parked: "1",
            POSParkedCartMetaKey.parkedAt: Self.parkedAtFormatter.string(from: parkedAt),
            POSParkedCartMetaKey.cart: snapshotJSON
        ]
        if let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines), trimmedName.isNotEmpty {
            metaData[POSParkedCartMetaKey.name] = trimmedName
        }

        let order: Order
        do {
            order = try await ordersRemote.createParkedPOSOrder(siteID: siteID,
                                                                    order: newOrder(cart: cart, currency: currency),
                                                                    fields: Constants.newOrderFields,
                                                                    metaData: metaData)
        } catch {
            if let missingItems = extractMissingProductsFromServerError(error, cart: cart) {
                throw POSOrderServiceError.missingProductsInOrder(missingItems)
            }
            throw error
        }

        if let mismatchError = mismatchError(between: cart, and: order) {
            // A parked order that does not match its cart must not be left behind.
            do {
                try await ordersRemote.deletePOSOrder(siteID: siteID, orderID: order.orderID, force: true)
            } catch {
                DDLogError("⛔️ Failed to delete parked order \(order.orderID) that does not match its cart: \(error)")
            }
            throw mismatchError
        }

        guard let parkedCart = POSParkedCart(order: order) else {
            throw POSParkedCartServiceError.unexpectedResponse
        }
        return parkedCart
    }

    public func loadParkedCarts() async throws -> [POSParkedCart] {
        let orders = try await ordersRemote.loadParkedPOSOrders(siteID: siteID, pageSize: Constants.parkedCartsPageSize)
        return orders
            .compactMap(parkedCart(from:))
            .sorted { $0.parkedAt > $1.parkedAt }
    }

    public func loadParkedCart(orderID: Int64) async throws -> POSParkedCart? {
        do {
            let order = try await ordersRemote.loadPOSOrder(siteID: siteID, orderID: orderID)
            return parkedCart(from: order)
        } catch where Self.isOrderNotFound(error) {
            return nil
        }
    }

    public func deleteOrder(orderID: Int64) async throws {
        do {
            try await ordersRemote.deletePOSOrder(siteID: siteID, orderID: orderID, force: true)
        } catch where Self.isOrderNotFound(error) {
            throw POSParkedCartServiceError.orderNotFound
        }
    }

    public func trashOrder(orderID: Int64) async throws {
        try await ordersRemote.deletePOSOrder(siteID: siteID, orderID: orderID, force: false)
    }

    @discardableResult
    public func markOrderAsCompletedManually(order: Order) async throws -> Order {
        let fieldsToUpdate: [OrderUpdateField] = [
            .status,
            .paymentMethodID,
            .paymentMethodTitle
        ]
        let updatedOrder = order.copy(status: .completed,
                                      paymentMethodID: PaymentGateway.Constants.manualPaymentMethodID,
                                      paymentMethodTitle: Localization.manualPaymentMethodTitle)
        do {
            return try await ordersRemote.updatePOSOrder(
                siteID: siteID,
                order: updatedOrder,
                cashPaymentChangeDueAmount: nil,
                fields: fieldsToUpdate
            )
        } catch {
            throw POSOrderServiceError.updateOrderFailed
        }
    }

    public func completeFreeOrder(order: Order) async throws -> Order {
        do {
            return try await ordersRemote.updatePOSOrder(
                siteID: siteID,
                order: order.copy(status: .completed),
                cashPaymentChangeDueAmount: nil,
                fields: [.status]
            )
        } catch {
            throw POSOrderServiceError.updateOrderFailed
        }
    }

    @discardableResult
    public func markOrderAsCompletedWithCashPayment(order: Order, changeDueAmount: String?) async throws -> Order {
        let fieldsToUpdate: [OrderUpdateField] = [
            .status,
            .paymentMethodID,
            .paymentMethodTitle
        ]
        let updatedOrder = order.copy(status: .completed,
                                      paymentMethodID: PaymentGateway.Constants.cashOnDeliveryGatewayID,
                                      paymentMethodTitle: Localization.cashPaymentMethodTitle)
        do {
            return try await ordersRemote.updatePOSOrder(
                siteID: siteID,
                order: updatedOrder,
                cashPaymentChangeDueAmount: changeDueAmount,
                fields: fieldsToUpdate
            )
        } catch {
            throw POSOrderServiceError.updateOrderFailed
        }
    }
}

private extension POSOrderService {
    enum Constants {
        static let parkedCartsPageSize = 100
        static let posCreatedVia = "pos-rest-api"
        static let orderInvalidIDCode = "woocommerce_rest_shop_order_invalid_id"
        static let newOrderFields: [OrdersRemote.CreateOrderField] = [.items, .status, .currency, .couponLines, .feeLines]
    }

    /// Nil when the created order matches the cart. Fee lines added on the server are allowed.
    func mismatchError(between cart: POSCart, and createdOrder: Order) -> POSOrderServiceError? {
        let comparison = cart.compareWithOrder(createdOrder)
        if comparison.hasDiscrepancies {
            DDLogWarn("""
                ⚠️ Order created but cart-order mismatch detected. \
                Missing items: \(comparison.missingItems.count), \
                Quantity mismatches: \(comparison.quantityMismatches.count), \
                Extra items: \(comparison.extraItemsCount), \
                Coupons match: \(comparison.couponsMatch), \
                Custom amounts match: \(comparison.customAmountsMatch), \
                Extra custom amounts: \(comparison.extraCustomAmountsCount)
                """)

            if !comparison.missingItems.isEmpty {
                return .missingProductsInOrder(comparison.missingItems)
            }
            return .orderDoesNotMatchCart
        }

        if comparison.hasRemoteAdditions {
            DDLogInfo("""
                ℹ️ POS order contains remote-added fee lines. \
                Extra fee lines: \(comparison.extraCustomAmountsCount)
                """)
        }
        return nil
    }

    func newOrder(cart: POSCart, currency: CurrencyCode) -> Order {
        OrderFactory
            .newOrder(currency: currency)
            .copy(siteID: siteID, status: .autoDraft)
            .addItems(cart.items)
            .addCoupons(cart.coupons)
            .addCustomAmounts(cart.customAmounts)
    }

    /// Nil unless the order is a POS-created parked cart.
    /// Direct REST reports a missing order as a 404; the Jetpack tunnel reports it as WooCommerce's error code.
    static func isOrderNotFound(_ error: Error) -> Bool {
        switch error {
        case NetworkError.notFound:
            return true
        case let DotcomError.unknown(code, _, _):
            return code == Constants.orderInvalidIDCode
        default:
            return false
        }
    }

    func parkedCart(from order: Order) -> POSParkedCart? {
        guard order.createdVia == Constants.posCreatedVia else {
            return nil
        }
        return POSParkedCart(order: order)
    }

    // ISO8601DateFormatter is thread-safe but not annotated Sendable.
    nonisolated(unsafe) static let parkedAtFormatter = ISO8601DateFormatter()
}

private extension Order {
    func addItems(_ cartItems: [POSCartItem]) -> Order {
        let itemsToAdd = Array(cartItems.createGroupedOrderSyncProductInputs().values)
        return ProductInputTransformer
            .updateMultipleItems(with: itemsToAdd, on: self)
            .sanitizingLocalItems()
    }

    func addCoupons(_ coupons: [POSCoupon]) -> Order {
        let newCoupons = coupons
            .map { OrderFactory.newOrderCouponLine(code: $0.code) }

        return self.copy(coupons: newCoupons)
    }

    func addCustomAmounts(_ customAmounts: [POSCustomAmount]) -> Order {
        customAmounts.reduce(self) { order, customAmount in
            FeesInputTransformer.append(input: customAmount.toOrderFeeLine(), on: order)
        }
    }
}

private extension POSCustomAmount {
    func toOrderFeeLine() -> OrderFeeLine {
        OrderFeeLine(feeID: 0,
                     name: name,
                     taxClass: "",
                     taxStatus: isTaxable ? .taxable : .none,
                     total: amount,
                     totalTax: "",
                     taxes: [],
                     attributes: [])
    }
}

public extension POSOrderService {
    enum POSOrderServiceError: Error, LocalizedError {
        case updateOrderFailed
        case missingProductsInOrder([CartOrderComparison.MissingCartItem])
        /// The localized description is shown in POS checkout when the created order does not match the cart contents.
        case orderDoesNotMatchCart

        public var errorDescription: String? {
            switch self {
            case .orderDoesNotMatchCart:
                return NSLocalizedString(
                    "pointOfSale.orderController.orderDoesNotMatchCart2",
                    value: "There was a problem creating this order, the items don't match your selection. Check the cart contents and try again.",
                    comment: "Error displayed in Point of Sale checkout when the created order does not match the cart contents."
                )
            default:
                return nil
            }
        }
    }
}

private extension POSOrderService {
    /// Extracts missing product information from server validation errors
    /// Handles cases where the server rejects order creation due to invalid product/variation IDs
    func extractMissingProductsFromServerError(
        _ error: Error,
        cart: POSCart
    ) -> [CartOrderComparison.MissingCartItem]? {
        let (code, data) = errorCodeAndData(from: error)
        guard let code, isProductValidationError(code: code) else {
            return nil
        }

        guard let variationID = extractVariationID(from: data) else {
            return unknownMissingProductsInCart()
        }
        return createMissingProductInfo(forVariationID: variationID, cart: cart)
    }

    func errorCodeAndData(from error: Error) -> (code: String?, data: [String: AnyDecodable]?) {
        // Unwrap AFError if present
        let underlyingError: Error = {
            if let afError = error as? AFError, let underlying = afError.underlyingError {
                return underlying
            }
            return error
        }()

        // Extract error code and data from either error type
        if case .unknown(let code, _, let data) = underlyingError as? DotcomError {
            return (code, data)
        }
        if let networkError = underlyingError as? NetworkError {
            return (networkError.errorCode, networkError.errorData)
        }
        return (nil, nil)
    }

    /// Extracts variation_id from error data dictionary
    func extractVariationID(from data: [String: AnyDecodable]?) -> Int64? {
        guard let data,
              let variationIDValue = data["variation_id"]?.value else {
            return nil
        }

        // Handle different number types
        if let intValue = variationIDValue as? Int {
            return Int64(intValue)
        } else if let int64Value = variationIDValue as? Int64 {
            return int64Value
        }
        return nil
    }

    /// Creates MissingCartItem for a specific variation ID
    /// Searches the cart to find the variation's name and parent product ID
    func createMissingProductInfo(
        forVariationID variationID: Int64,
        cart: POSCart
    ) -> [CartOrderComparison.MissingCartItem] {
        // Search the cart for the variation to get its name
        let cartItem = cart.items.first { item in
            if let variation = item.item as? POSVariation {
                return variation.productVariationID == variationID
            }
            return false
        }

        let productName: String
        let parentProductID: Int64

        if let cartItem,
           let variation = cartItem.item as? POSVariation {
            // Found the variation in the cart - use its parent product name and variation name
            productName = "\(variation.parentProductName) - \(variation.name)"
            parentProductID = variation.productID
        } else {
            // Couldn't find it in cart, use generic name
            productName = Localization.unknownProductName
            parentProductID = 0
        }

        return [
            CartOrderComparison.MissingCartItem(
                productID: parentProductID,
                variationID: variationID,
                name: productName
            )
        ]
    }

    /// Checks if an error code indicates a product validation error
    /// Currently only handles the confirmed error code from WooCommerce server responses
    func isProductValidationError(code: String) -> Bool {
        // Only check for the one confirmed error code we've observed
        // Additional codes can be added as they are discovered through testing
        return code == "order_item_product_invalid_variation_id"
    }

    /// Extracts missing products by trying to identify items in cart that might have caused the validation error
    /// Since server doesn't tell us which specific products failed, we return generic error info
    func unknownMissingProductsInCart() -> [CartOrderComparison.MissingCartItem] {
        // We can't determine which specific products are invalid from the server error
        // So we return a generic missing product message with 0 for both IDs (meaning unknown)
        // The user will need to remove all products and retry
        return [
            CartOrderComparison.MissingCartItem(
                productID: 0,
                variationID: 0,
                name: Localization.unknownProductName
            )
        ]
    }

    enum Localization {
        static let cashPaymentMethodTitle = NSLocalizedString(
            "pointOfSaleOrderController.collectCashPayment.paymentMethodTitle",
            value: "Pay in Person",
            comment: "Title for the payment method used when collecting cash payment in Point of Sale."
        )
        static let manualPaymentMethodTitle = NSLocalizedString(
            "pointOfSaleOrderController.markOrderAsPaid.paymentMethodTitle.2",
            value: "Other",
            comment: "Title for the payment method used when manually marking an order as paid in Point of Sale. " +
            "Matches the Other payment method in the WooCommerce admin order screen."
        )
        static let scanToPayPaymentMethodTitle = NSLocalizedString(
            "pointOfSaleOrderController.scanToPay.paymentMethodTitle",
            value: "Scan to Pay",
            comment: "Title for the payment method used when a Point of Sale order is paid through Scan to Pay."
        )
        static let unknownProductName = NSLocalizedString(
            "pointOfSale.orderController.unknownProduct",
            value: "One or more products",
            comment: "Fallback name for a product that couldn't be identified in error handling."
        )
    }
}
