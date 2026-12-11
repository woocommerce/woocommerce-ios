import struct Yosemite.Order

/// Handles the "mark order as paid with cash" step during cash payment.
@MainActor
protocol POSCashPaymentHandling {
    /// Returns the paid order from the server.
    func completeCashPayment(for order: Order, changeDueAmount: String?) async throws -> Order
}
