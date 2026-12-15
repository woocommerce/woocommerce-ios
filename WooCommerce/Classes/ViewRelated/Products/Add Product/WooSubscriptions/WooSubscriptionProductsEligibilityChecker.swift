import Foundation
import protocol Storage.StorageManagerType
import Yosemite
import WooFoundation

/// Protocol for checking Woo Subscription Products eligibility for easier unit testing.
protocol WooSubscriptionProductsEligibilityCheckerProtocol {
    /// Whether the site supports subscription products. Existing subscription products stay editable
    /// even when creating new ones is disabled in the store settings.
    func isSiteEligible() -> Bool

    /// Whether new Simple subscription products can be created, or other products converted into one.
    func canCreateSimpleSubscriptionProducts() -> Bool

    /// Whether new Variable subscription products can be created, or other products converted into one.
    func canCreateVariableSubscriptionProducts() -> Bool
}

/// Checks eligibility for adding Woo Subscription products
final class WooSubscriptionProductsEligibilityChecker: WooSubscriptionProductsEligibilityCheckerProtocol {
    private let siteID: Int64
    private let storage: StorageManagerType

    private lazy var resultsController: ResultsController<StorageSystemPlugin> = {
        let predicate = \StorageSystemPlugin.siteID == siteID && \StorageSystemPlugin.active == true
        let resultsController = ResultsController<StorageSystemPlugin>(storageManager: storage, sortedBy: [])
        resultsController.predicate = predicate
        do {
            try resultsController.performFetch()
        } catch {
            DDLogError("⛔️ Error fetching Woo Subscription plugin details!")
        }
        return resultsController
    }()

    private lazy var settingsResultsController: ResultsController<StorageSiteSetting> = {
        let predicate = NSPredicate(format: "siteID == %lld AND settingGroupKey ==[c] %@", siteID, SiteSettingGroup.subscriptions.rawValue)
        let resultsController = ResultsController<StorageSiteSetting>(storageManager: storage, sortedBy: [])
        resultsController.predicate = predicate
        do {
            try resultsController.performFetch()
        } catch {
            DDLogError("⛔️ Error fetching Woo Subscriptions settings: \(error)")
        }
        return resultsController
    }()

    init(siteID: Int64,
         storage: StorageManagerType = ServiceLocator.storageManager) {
        self.siteID = siteID
        self.storage = storage
    }

    /// Checks if the site is eligible for adding Woo Subscription products.
    ///
    func isSiteEligible() -> Bool {
        return isWooSubscriptionsPluginActive()
    }

    func canCreateSimpleSubscriptionProducts() -> Bool {
        canCreateProducts(creationSettingID: Constants.simpleSubscriptionCreationSettingID)
    }

    func canCreateVariableSubscriptionProducts() -> Bool {
        canCreateProducts(creationSettingID: Constants.variableSubscriptionCreationSettingID)
    }
}

private extension WooSubscriptionProductsEligibilityChecker {
    func isWooSubscriptionsPluginActive() -> Bool {
        let activePlugins = resultsController.fetchedObjects
            .compactMap { Plugin(systemPlugin: $0) }
        return activePlugins.contains(.wooSubscriptions)
    }

    /// Woo Subscriptions 9.0 puts each legacy subscription product type behind its own store setting, off by default.
    /// Older plugin versions don't report these settings, and the settings may not be synced yet. In both cases
    /// the type stays creatable, as it was before 9.0, until the store reports it as disabled.
    func canCreateProducts(creationSettingID: String) -> Bool {
        guard isWooSubscriptionsPluginActive() else {
            return false
        }
        guard let setting = settingsResultsController.fetchedObjects.first(where: { $0.settingID == creationSettingID }) else {
            return true
        }
        return setting.value != Constants.disabledSettingValue
    }

    enum Constants {
        static let simpleSubscriptionCreationSettingID = "woocommerce_subscriptions_enable_simple_subscription"
        static let variableSubscriptionCreationSettingID = "woocommerce_subscriptions_enable_variable_subscription"
        static let disabledSettingValue = "no"
    }
}
