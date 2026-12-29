import struct Yosemite.Order

/// Handles the post-payment confirmation step for a scan-to-pay flow.
/// The customer pays externally via the QR-encoded payment URL; this is invoked once the
/// merchant confirms the payment was received (or polling detects it server-side).
@MainActor
protocol POSScanToPayHandling {
    /// Returns the latest order with its payment method title, or `nil` when there is no order.
    func completeScanToPayPayment() async throws -> Order?
    /// Returns the latest order with its payment method title, or `nil` when there is no order.
    func recordScanToPayPaymentMethod() async -> Order?
}
