import struct Yosemite.Order

/// Handles scan-to-pay completion for the POS cart flow by recording the payment method title.
/// The actual order status flip happens via the gateway webhook on the WC backend.
struct POSCartScanToPayHandler: POSScanToPayHandling {
    let orderController: PointOfSaleOrderControllerProtocol

    func recordScanToPayPaymentMethod() async -> Order? {
        await orderController.recordScanToPayPaymentMethod()
    }
}
