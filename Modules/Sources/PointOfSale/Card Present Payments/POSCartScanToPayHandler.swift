import struct Yosemite.Order

/// Handles scan-to-pay completion for the POS cart flow by setting the paid order to completed.
/// The gateway records the payment itself on the WC backend.
struct POSCartScanToPayHandler: POSScanToPayHandling {
    let orderController: PointOfSaleOrderControllerProtocol

    func completeScanToPayOrder(_ order: Order) async -> Order {
        await orderController.completeScanToPayOrder(order)
    }
}
