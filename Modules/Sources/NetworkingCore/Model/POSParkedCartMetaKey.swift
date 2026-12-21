import Foundation

/// Order meta keys that mark a POS order as a parked cart and hold its details.
public enum POSParkedCartMetaKey {
    public static let parked = "pos_parked"
    public static let name = "pos_parked_name"
    public static let parkedAt = "pos_parked_at"
    public static let cart = "pos_parked_cart"

    public static let all = [parked, name, parkedAt, cart]
}
