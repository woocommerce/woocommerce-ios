import struct Yosemite.Order

/// Handles the post-payment step for a scan-to-pay flow.
/// The customer pays externally via the QR-encoded payment URL; this is invoked once the
/// backend reports the order as paid.
@MainActor
protocol POSScanToPayHandling {
    /// Completes the paid order. Returns the latest order, or the given order when the update fails.
    func completeScanToPayOrder(_ order: Order) async -> Order
}
