import XCTest
import protocol Storage.StorageManagerType
import protocol Storage.StorageType
import Yosemite
import YosemiteTestHelpers
@testable import WooCommerce

final class WooSubscriptionProductsEligibilityCheckerTests: XCTestCase {
    private let sampleSiteID: Int64 = 123

    /// Mock Storage: InMemory
    private var storageManager: StorageManagerType!

    /// View storage for tests
    private var storage: StorageType {
        storageManager.viewStorage
    }

    override func setUp() {
        super.setUp()
        storageManager = MockStorageManager()
    }

    override func tearDown() {
        storageManager = nil
        super.tearDown()
    }

    // MARK: isSiteEligible

    func test_isSiteEligible_is_true_when_woo_subscriptions_is_installed_and_active() throws {
        // Given
        insertPlugin("woocommerce-subscriptions/woocommerce-subscriptions.php", active: true)

        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID,
                                                                storage: storageManager)

        // When
        let isEligible = checker.isSiteEligible()

        // Then
        XCTAssertTrue(isEligible)
    }

    func test_isSiteEligible_is_false_when_woo_subscriptions_is_installed_but_not_active() throws {
        // Given
        insertPlugin("woocommerce-subscriptions/woocommerce-subscriptions.php", active: false)

        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID,
                                                                storage: storageManager)

        // When
        let isEligible = checker.isSiteEligible()

        // Then
        XCTAssertFalse(isEligible)
    }

    func test_isSiteEligible_is_false_when_woo_subscriptions_is_not_installed() throws {
        // Given
        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID,
                                                                storage: storageManager)

        // When
        let isEligible = checker.isSiteEligible()

        // Then
        XCTAssertFalse(isEligible)
    }

    func test_isSiteEligible_is_true_for_plugin_path_woocommerce_subscriptions() throws {
        // Given
        insertPlugin("woocommerce-subscriptions/woocommerce-subscriptions.php", active: true)

        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID,
                                                                storage: storageManager)

        // When
        let isEligible = checker.isSiteEligible()

        // Then
        XCTAssertTrue(isEligible)
    }

    func test_isSiteEligible_when_both_creation_settings_are_disabled_then_returns_true() {
        // Given
        insertPlugin("woocommerce-subscriptions/woocommerce-subscriptions.php", active: true)
        insertCreationSettings(simpleSubscription: "no", variableSubscription: "no")
        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID, storage: storageManager)

        // When
        let isEligible = checker.isSiteEligible()

        // Then
        XCTAssertTrue(isEligible)
    }

    // MARK: Subscription product creation

    func test_creation_when_plugin_is_inactive_then_both_types_cannot_be_created() {
        // Given
        insertPlugin("woocommerce-subscriptions/woocommerce-subscriptions.php", active: false)
        insertCreationSettings(simpleSubscription: "yes", variableSubscription: "yes")

        // When
        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID, storage: storageManager)

        // Then
        XCTAssertFalse(checker.canCreateSimpleSubscriptionProducts())
        XCTAssertFalse(checker.canCreateVariableSubscriptionProducts())
    }

    func test_creation_when_both_settings_are_disabled_then_both_types_cannot_be_created() {
        // Given
        insertPlugin("woocommerce-subscriptions/woocommerce-subscriptions.php", active: true)
        insertCreationSettings(simpleSubscription: "no", variableSubscription: "no")

        // When
        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID, storage: storageManager)

        // Then
        XCTAssertFalse(checker.canCreateSimpleSubscriptionProducts())
        XCTAssertFalse(checker.canCreateVariableSubscriptionProducts())
    }

    func test_creation_when_only_simple_subscription_setting_is_enabled_then_only_simple_subscription_can_be_created() {
        // Given
        insertPlugin("woocommerce-subscriptions/woocommerce-subscriptions.php", active: true)
        insertCreationSettings(simpleSubscription: "yes", variableSubscription: "no")

        // When
        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID, storage: storageManager)

        // Then
        XCTAssertTrue(checker.canCreateSimpleSubscriptionProducts())
        XCTAssertFalse(checker.canCreateVariableSubscriptionProducts())
    }

    func test_creation_when_only_variable_subscription_setting_is_enabled_then_only_variable_subscription_can_be_created() {
        // Given
        insertPlugin("woocommerce-subscriptions/woocommerce-subscriptions.php", active: true)
        insertCreationSettings(simpleSubscription: "no", variableSubscription: "yes")

        // When
        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID, storage: storageManager)

        // Then
        XCTAssertFalse(checker.canCreateSimpleSubscriptionProducts())
        XCTAssertTrue(checker.canCreateVariableSubscriptionProducts())
    }

    func test_creation_when_both_settings_are_enabled_then_both_types_can_be_created() {
        // Given
        insertPlugin("woocommerce-subscriptions/woocommerce-subscriptions.php", active: true)
        insertCreationSettings(simpleSubscription: "yes", variableSubscription: "yes")

        // When
        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID, storage: storageManager)

        // Then
        XCTAssertTrue(checker.canCreateSimpleSubscriptionProducts())
        XCTAssertTrue(checker.canCreateVariableSubscriptionProducts())
    }

    /// Covers a failed or pending settings sync, and Woo Subscriptions versions before 9.0 that don't report the settings.
    func test_creation_when_settings_are_not_stored_then_both_types_can_be_created() {
        // Given
        insertPlugin("woocommerce-subscriptions/woocommerce-subscriptions.php", active: true)
        insertSetting(id: "woocommerce_subscriptions_multiple_purchase", value: "no", siteID: sampleSiteID)

        // When
        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID, storage: storageManager)

        // Then
        XCTAssertTrue(checker.canCreateSimpleSubscriptionProducts())
        XCTAssertTrue(checker.canCreateVariableSubscriptionProducts())
    }

    func test_creation_when_settings_are_disabled_for_another_site_or_group_then_both_types_can_be_created() {
        // Given
        insertPlugin("woocommerce-subscriptions/woocommerce-subscriptions.php", active: true)
        insertCreationSettings(simpleSubscription: "no", variableSubscription: "no", siteID: 999)
        insertCreationSettings(simpleSubscription: "no", variableSubscription: "no", group: .general)

        // When
        let checker = WooSubscriptionProductsEligibilityChecker(siteID: sampleSiteID, storage: storageManager)

        // Then
        XCTAssertTrue(checker.canCreateSimpleSubscriptionProducts())
        XCTAssertTrue(checker.canCreateVariableSubscriptionProducts())
    }
}

private extension WooSubscriptionProductsEligibilityCheckerTests {
    func insertCreationSettings(simpleSubscription: String,
                                variableSubscription: String,
                                siteID: Int64? = nil,
                                group: SiteSettingGroup = .subscriptions) {
        let siteID = siteID ?? sampleSiteID
        insertSetting(id: "woocommerce_subscriptions_enable_simple_subscription", value: simpleSubscription, siteID: siteID, group: group)
        insertSetting(id: "woocommerce_subscriptions_enable_variable_subscription", value: variableSubscription, siteID: siteID, group: group)
    }

    func insertSetting(id: String, value: String, siteID: Int64, group: SiteSettingGroup = .subscriptions) {
        let setting = SiteSetting.fake().copy(siteID: siteID, settingID: id, value: value, settingGroupKey: group.rawValue)
        let saved = expectation(description: "Save site setting")
        storageManager.performAndSave({ storage in
            storage.insertNewObject(ofType: StorageSiteSetting.self).update(with: setting)
        }, completion: { saved.fulfill() }, on: .main)
        wait(for: [saved], timeout: Constants.expectationTimeout)
    }

    func insertPlugin(_ pluginPath: String, active: Bool) {
        let systemPlugin = SystemPlugin.fake().copy(siteID: sampleSiteID, plugin: pluginPath, active: active)
        insert(systemPlugin)
    }

    func insert(_ readOnlyPlugin: SystemPlugin) {
        let plugin = storage.insertNewObject(ofType: StorageSystemPlugin.self)
        plugin.update(with: readOnlyPlugin)
        storage.saveIfNeeded()
    }
}
