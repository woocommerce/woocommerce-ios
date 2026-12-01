import struct Yosemite.Order

/// Handles the post-payment confirmation step for a scan-to-pay flow.
/// The customer pays externally via the QR-encoded payment URL; this is invoked once the
/// merchant confirms the payment was received (or polling detects it server-side).
@MainActor
protocol POSScanToPayHandling {
    /// Returns the order with the recorded payment method title, or `nil` when it was not recorded.
    func completeScanToPayPayment() async throws -> Order?
    /// Returns the order with the recorded payment method title, or `nil` when it was not recorded.
    func recordScanToPayPaymentMethod() async -> Order?
}
