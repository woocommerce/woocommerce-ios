/// Actions that POS checks locally. Analytics uses the raw values.
enum POSCapability: String, CaseIterable, Sendable {
    case createCoupons = "woocommerce_pos_create_coupons"
    case issueRefunds = "woocommerce_pos_issue_refunds"
    case exitPOS = "woocommerce_pos_exit"
    case manageStoreSettings = "woocommerce_pos_manage_store_settings"
}
