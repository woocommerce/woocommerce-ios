import Foundation

public enum Plugin: Equatable, CaseIterable, Sendable {
    case blaze
    case jetpack
    case googleListingsAndAds
    case stripe
    case wooCommerce
    case wooCompositeProducts
    case wooGiftCards
    case wooPayments
    case wooPayPal
    case wooProductBundles
    case wooSubscriptions
    case wooShipmentTracking
    case wooShipping
    case wooShippingAndTax
    case wooSquare

    /// Creates a Plugin from a plugin file name in the plugin path.
    /// Returns nil if the file name doesn't match any known Plugin case.
    ///
    /// - Parameter systemPlugin: The SystemPlugin to convert.
    public init?(fileNameWithoutExtension: String) {
        guard let plugin = Plugin.allCases.first(where: { $0.fileNameWithoutExtension == fileNameWithoutExtension }) else {
            return nil
        }
        self = plugin
    }

    /// Creates a Plugin from a SystemPlugin by matching the plugin file name in the plugin path.
    /// Returns nil if the SystemPlugin doesn't match any known Plugin case.
    ///
    /// - Parameter systemPlugin: The SystemPlugin to convert.
    public init?(systemPlugin: SystemPlugin) {
        let pluginFileNameWithoutExtension = systemPlugin.fileNameWithoutExtension
        self.init(fileNameWithoutExtension: pluginFileNameWithoutExtension)
    }

    /// File name without extension in the plugin path.
    /// Full plugin path is like `woocommerce/woocommerce.php`.
    public var fileNameWithoutExtension: String {
        switch self {
        case .blaze:
            return "blaze-ads"
        case .jetpack:
            return "jetpack"
        case .googleListingsAndAds:
            return "google-listings-and-ads"
        case .stripe:
            return "woocommerce-gateway-stripe"
        case .wooCommerce:
            return "woocommerce"
        case .wooCompositeProducts:
            return "woocommerce-composite-products"
        case .wooGiftCards:
            return "woocommerce-gift-cards"
        case .wooPayments:
            return "woocommerce-payments"
        case .wooPayPal:
            return "woocommerce-paypal-payments"
        case .wooProductBundles:
            return "woocommerce-product-bundles"
        case .wooSubscriptions:
            return "woocommerce-subscriptions"
        case .wooShipmentTracking:
            return "woocommerce-shipment-tracking"
        case .wooShipping:
            return "woocommerce-shipping"
        case .wooShippingAndTax:
            return "woocommerce-services"
        case .wooSquare:
            return "woocommerce-square"
        }
    }
}

public extension Array where Element == SystemPlugin {
    /// A store can have copies of the same plugin in different directories, and only the active one runs.
    /// Without an active copy, the default directory comes first, because the others are likely backups.
    func installedPlugin(_ plugin: Plugin) -> SystemPlugin? {
        let matches = filter { $0.fileNameWithoutExtension == plugin.fileNameWithoutExtension }
        let defaultPath = "\(plugin.fileNameWithoutExtension)/\(plugin.fileNameWithoutExtension).php"
        return matches.first(where: \.active) ?? matches.first(where: { $0.plugin == defaultPath }) ?? matches.first
    }
}

public extension Array where Element == SitePlugin {
    /// A store can have copies of the same plugin in different directories, and only the active one runs.
    /// The path of a SitePlugin has no `.php` extension, like `woocommerce/woocommerce`.
    func installedPlugin(_ plugin: Plugin) -> SitePlugin? {
        let matches = filter { ($0.plugin as NSString).lastPathComponent == plugin.fileNameWithoutExtension }
        return matches.first(where: \.status.isActive) ?? matches.first
    }
}

private extension SystemPlugin {
    var fileNameWithoutExtension: String {
        ((plugin as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}
