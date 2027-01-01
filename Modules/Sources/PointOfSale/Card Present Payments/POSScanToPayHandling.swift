import struct Yosemite.Order

/// Handles the post-payment step for a scan-to-pay flow.
/// The customer pays externally via the QR-encoded payment URL; this is invoked once the
/// backend reports the order as paid.
@MainActor
protocol POSScanToPayHandling {
    /// Returns the latest order with its payment method title, or `nil` when there is no order.
    func recordScanToPayPaymentMethod() async -> Order?
}
