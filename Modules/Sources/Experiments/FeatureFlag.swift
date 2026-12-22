/// FeatureFlag exposes a series of features to be conditionally enabled on different builds.
///
/// The raw value is the flag's name on the server, and a value sent under it replaces the compiled default.
/// New flags use their real name. `not_migrated_` hides older flags from the server: remove it to move one.
public enum FeatureFlag: String, CaseIterable {

    /// Throwaway case, to prevent a compiler error:
    /// `An enum with no cases cannot declare a raw type`
    case null = "not_migrated_null"

    /// Enable optimistic updates for orders
    ///
    case updateOrderOptimistically = "not_migrated_woo_update_order_optimistically"

    /// Enables the Point Of Sale when remote feature flag is disabled.
    ///
    case pointOfSale = "not_migrated_woo_pos"

    /// Supports uploading product images in background
    ///
    case backgroundProductImageUpload = "not_migrated_woo_background_product_image_upload"

    /// Enables POS staff roles and permissions (PIN access, lock screen, capability-based gating)
    ///
    case pointOfSaleRoles = "not_migrated_woo_pos_roles"

    /// Enables adding custom amounts to the cart in Point of Sale
    ///
    case pointOfSaleCustomAmounts = "not_migrated_woo_pos_custom_amounts"

    /// Enables Scan to Pay as a secondary payment method in Point of Sale.
    /// When enabled, the merchant can have the customer pay by scanning a QR code that
    /// opens the order's gateway-hosted payment page on their phone.
    ///
    case pointOfSaleScanToPay = "not_migrated_woo_pos_scan_to_pay"

    /// Enables "Mark order as paid" as a secondary payment method in Point of Sale.
    /// Used when the merchant has collected payment out-of-band (external reader, gift card,
    /// account credit, etc.) and just needs the order marked as completed.
    ///
    case pointOfSaleMarkOrderAsPaid = "not_migrated_woo_pos_mark_order_as_complete"

    /// Enables self driven push token registration
    ///
    case selfDrivenPushToken = "not_migrated_woo_self_driven_push_notifications_m1"

    /// Enables client-side promotional banners for non-Jetpack stores on the dashboard
    ///
    case clientSideDashboardBanner = "not_migrated_woo_client_side_dashboard_banner"

    /// Enables the feature flag override panel in the Help screen during the login flow
    ///
    case loggedOutFFPanel = "not_migrated_logged_out_ff_panel"

    /// Enables Store Design System implementations of migrated app screens.
    case storeDesignSystem = "not_migrated_woo_store_design_system"

    /// Enables Star Micronics receipt printer support in Point of Sale.
    /// Gates the feature's runtime behavior (printer setup and printing from the
    /// order-complete screen) while it lands across stacked PRs. The StarIO10 SDK is
    /// linked unconditionally; this flag only controls whether the feature is reachable.
    /// Off by default until the stack is ready to enable for internal builds.
    ///
    case starReceiptPrinterSupport = "not_migrated_woo_pos_star_receipt_printer_support"

    /// Shows the first-visit onboarding guide in Point of Sale on iPhone until the merchant taps Start selling.
    ///
    case pointOfSaleOnboardingGuide = "not_migrated_woo_pos_onboarding_guide"

    /// Enables editing product images from the image viewer, starting with on-device background removal.
    ///
    case productImageEditor = "not_migrated_woo_product_image_editor"

    /// Lets merchants park the POS cart as a draft order and resume or delete it later. Requires the local catalog.
    ///
    case pointOfSaleParkedCarts = "not_migrated_woo_pos_parked_carts"

    /// Shows the redesigned analytics cards on My store instead of the current ones.
    ///
    case analyticsCardsRedesign = "woo_analytics_cards_redesign"
}
