import struct Yosemite.Order

/// Result of a scan-to-pay verification poll.
enum POSScanToPayVerificationResult: Equatable {
    /// The order has a paid date.
    case paid(Order)
    /// The order is on hold without a paid date. The customer may have authorized a card payment that the store has
    /// not captured yet, or chosen a method that they pay later, such as a bank transfer.
    case onHold
    /// The order has no paid date and is not on hold. The customer may have chosen cash on delivery.
    case pending
}

/// Abstracts the act of asking the backend whether a scan-to-pay payment has cleared.
/// Implementations typically reload the order and inspect `datePaid`.
@MainActor
protocol POSScanToPayVerifying {
    /// Returns the latest verification result, refreshing remote state.
    func checkPaymentStatus() async throws -> POSScanToPayVerificationResult
}
