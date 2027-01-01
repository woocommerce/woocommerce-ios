import struct Yosemite.Order
import enum Yosemite.OrderStatusEnum

/// Polls the backend for the cart order to determine whether scan-to-pay completed.
///
/// Only a paid date counts as payment. The status is not enough: cash on delivery moves the order to
/// `processing`, and bank transfers, checks and uncaptured authorizations move it to `on-hold`, all before
/// the store receives any money. WooCommerce sets the paid date when the payment is complete.
struct POSCartScanToPayVerifier: POSScanToPayVerifying {
    let orderController: PointOfSaleOrderControllerProtocol

    func checkPaymentStatus() async throws -> POSScanToPayVerificationResult {
        let order = try await orderController.reloadCurrentOrder()
        guard order.datePaid == nil else { return .paid(order) }
        return order.status == .onHold ? .onHold : .pending
    }
}
