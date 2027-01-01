import Foundation

enum PointOfSalePaymentMethod {
    case card
    case cash
    /// QR-code-based payment where the customer scans the order's gateway-hosted payment URL
    /// from their phone.
    case scanToPay
    /// Manually-confirmed payment for orders collected out-of-band (external reader, gift card,
    /// account credit, etc.).
    case markAsPaid
}
