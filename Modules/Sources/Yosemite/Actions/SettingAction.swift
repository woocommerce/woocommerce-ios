import Foundation
import Networking

public enum SettingError: Error {
    case parseError

    /// The site does not register the setting in its REST settings API (404 `rest_setting_setting_invalid`).
    /// Hosts that hide a settings section from wp-admin also hide it from the API.
    case settingNotExposed
}

/// SettingAction: Defines all of the Actions supported by the SettingStore.
///
public enum SettingAction: Action {

    /// Synchronizes the site's general settings
    ///
    case synchronizeGeneralSiteSettings(siteID: Int64, onCompletion: @Sendable (Error?) -> Void)

    /// Retrieves the site's general settings without changing stored settings.
    /// Opts into unexpected-response detection, so failures can be `UnexpectedStoreResponseError`.
    case retrieveGeneralSiteSettings(siteID: Int64, onCompletion: @Sendable (Result<[SiteSetting], Error>) -> Void)

    /// Synchronizes the site's product settings
    ///
    case synchronizeProductSiteSettings(siteID: Int64, onCompletion: @Sendable (Error?) -> Void)

    /// Synchronizes the site's Woo Subscriptions settings.
    /// The settings group only exists while the Woo Subscriptions plugin is active.
    ///
    case synchronizeSubscriptionSiteSettings(siteID: Int64, onCompletion: @Sendable (Result<Void, Error>) -> Void)

    /// Retrieves the site API details (used to determine the WC version)
    ///
    case retrieveSiteAPI(siteID: Int64, detectUnexpectedResponses: Bool = false, onCompletion: @Sendable (Result<SiteAPI, Error>) -> Void)

    /// Retrieves the site API details including `routes`. Costly: `routes` is about 2 MB on a typical
    /// store, so use this only where the routes are read, and never at launch.
    ///
    case retrieveSiteAPIIncludingRoutes(siteID: Int64, onCompletion: @Sendable (Result<SiteAPI, Error>) -> Void)

    /// Retrieves the site settings specific of Point of Sale
    ///
    case retrievePointOfSaleSettings(siteID: Int64, onCompletion: @Sendable (Result<[SiteSetting], Error>) -> Void)

    /// Retrieves the setting for whether coupons are enabled for the specified store
    ///
    case retrieveCouponSetting(siteID: Int64, onCompletion: @Sendable (Result<Bool, Error>) -> Void)

    /// Enables coupons for the specified store
    ///
    case enableCouponSetting(siteID: Int64, onCompletion: @Sendable (Result<Void, Error>) -> Void)

    /// Retrieves the setting for whether WC Analytics are enabled for the specified store
    ///
    case retrieveAnalyticsSetting(siteID: Int64, onCompletion: @Sendable (Result<Bool, Error>) -> Void)

    /// Enables WC Analytics for the specified store
    ///
    case enableAnalyticsSetting(siteID: Int64, onCompletion: @Sendable (Result<Void, Error>) -> Void)

    /// Retrieves the information on what are the taxes based on (shop, billing, or shipping address)
    ///
    case retrieveTaxBasedOnSetting(siteID: Int64, onCompletion: @Sendable (Result<TaxBasedOnSetting, Error>) -> Void)

    /// Checks if a specific feature is enabled in the site WC settings
    ///
    case isFeatureEnabled(siteID: Int64, feature: SiteSettingsFeature, onCompletion: @Sendable (Result<Bool, Error>) -> Void)

    /// Retrieves the WooCommerce Analytics order date-type setting (`woocommerce_date_type`).
    ///
    case retrieveAnalyticsOrderDateType(siteID: Int64, onCompletion: @Sendable (Result<AnalyticsOrderDateType, Error>) -> Void)

    /// Updates the WooCommerce Analytics order date-type setting (`woocommerce_date_type`).
    ///
    case updateAnalyticsOrderDateType(siteID: Int64, value: AnalyticsOrderDateType, onCompletion: @Sendable (Result<Void, Error>) -> Void)

    /// Retrieves the WooCommerce Analytics scheduled-import setting (`woocommerce_analytics_scheduled_import`).
    ///
    case retrieveAnalyticsImportUpdateMode(siteID: Int64, onCompletion: @Sendable (Result<AnalyticsImportUpdateMode, Error>) -> Void)

    /// Updates the WooCommerce Analytics scheduled-import setting (`woocommerce_analytics_scheduled_import`).
    ///
    case updateAnalyticsImportUpdateMode(siteID: Int64, value: AnalyticsImportUpdateMode, onCompletion: @Sendable (Result<Void, Error>) -> Void)
}
