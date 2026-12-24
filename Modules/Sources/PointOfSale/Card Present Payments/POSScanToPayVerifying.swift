import struct Yosemite.Order

/// Result of a scan-to-pay verification poll.
enum POSScanToPayVerificationResult: Equatable {
    /// The order has a paid date.
    case paid(Order)
    /// The order has no paid date, even if the customer chose a method that they pay later.
    case pending
}

/// Abstracts the act of asking the backend whether a scan-to-pay payment has cleared.
/// Implementations typically reload the order and inspect `datePaid`.
@MainActor
protocol POSScanToPayVerifying {
    /// Returns the latest verification result, refreshing remote state.
    func checkPaymentStatus() async throws -> POSScanToPayVerificationResult
}
