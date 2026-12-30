import XCTest
import WordPressUI
@testable import Yosemite
@testable import WooCommerce

@MainActor
final class RequirementsCheckerTests: XCTestCase {

    private let freePlan = "free_plan"
    private var viewController: UINavigationController!

    override func setUp() {
        viewController = UINavigationController()

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        window.rootViewController = viewController

        super.setUp()
    }

    override func tearDown() {
        viewController = nil
        super.tearDown()
    }

    func test_site_check_when_opted_in_then_preserves_unexpected_response() {
        // Given
        let site = Site.fake().copy(siteID: 123, isJetpackConnected: true, isWooCommerceActive: true)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: site))
        let failure = UnexpectedStoreResponseError(kind: .unacceptableStatusCode, statusCode: 503)
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            if case let .retrieveSiteAPI(_, enabled, completion) = action {
                XCTAssertTrue(enabled)
                completion(.failure(failure))
            }
        }
        let checker = RequirementsChecker(stores: stores)
        // When
        let error = waitFor { promise in
            checker.checkSiteEligibility(for: site, detectUnexpectedResponses: true) { result in
                if case .failure(let error) = result { promise(error) }
            }
        }
        // Then
        XCTAssertEqual(error as? UnexpectedStoreResponseError, failure)
    }

    // MARK: - checkSiteEligibility

    func test_checkSiteEligibility_returns_expiredWPComPlan_if_plan_expired() {
        // Given
        let site = Site.fake().copy(siteID: 123, plan: freePlan, wasEcommerceTrial: false)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: site))
        let checker = RequirementsChecker(stores: stores)

        // When
        var checkResult: RequirementCheckResult?
        waitForExpectation { expectation in
            checker.checkSiteEligibility(for: site) { result in
                switch result {
                case .success(let value):
                    checkResult = value
                    expectation.fulfill()
                case .failure:
                    break
                }
            }
        }

        // Then
        XCTAssertEqual(checkResult, .expiredWPComPlan)
    }

    func test_checkSiteEligibility_when_free_plan_site_is_a_staging_site_then_returns_validWCVersion() {
        // Given
        let site = Site.fake().copy(siteID: 123, plan: freePlan, isWordPressComStagingSite: true)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: site))
        let checker = RequirementsChecker(stores: stores)

        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case .retrieveSiteAPI(_, _, let onCompletion):
                onCompletion(.success(SiteAPI(siteID: site.siteID, namespaces: ["wc/v3"], applicationPasswordAvailable: true)))
            default:
                break
            }
        }

        // When
        let checkResult: Result<RequirementCheckResult, Error> = waitFor { promise in
            checker.checkSiteEligibility(for: site) { result in
                promise(result)
            }
        }

        // Then
        XCTAssertEqual(try checkResult.get(), .validWCVersion)
    }

    func test_checkSiteEligibility_returns_validWCVersion_if_highest_Woo_version_is_3() {
        // Given
        let site = Site.fake().copy(siteID: 123)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: site))
        let checker = RequirementsChecker(stores: stores)

        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case .retrieveSiteAPI(_, _, let onCompletion):
                onCompletion(.success(SiteAPI(siteID: site.siteID, namespaces: ["wc/v3"], applicationPasswordAvailable: true)))
            default:
                break
            }
        }

        // When
        var checkResult: RequirementCheckResult?
        waitForExpectation { expectation in
            checker.checkSiteEligibility(for: site) { result in
                switch result {
                case .success(let value):
                    checkResult = value
                    expectation.fulfill()
                case .failure:
                    break
                }
            }
        }

        // Then
        XCTAssertEqual(checkResult, .validWCVersion)
    }

    func test_checkSiteEligibility_returns_invalidWCVersion_if_highest_Woo_version_is_not_3() {
        // Given
        let site = Site.fake().copy(siteID: 123)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: site))
        let checker = RequirementsChecker(stores: stores)

        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case .retrieveSiteAPI(_, _, let onCompletion):
                onCompletion(.success(SiteAPI(siteID: site.siteID, namespaces: ["wc/v2"], applicationPasswordAvailable: true)))
            default:
                break
            }
        }
        stores.whenReceivingAction(ofType: PaymentAction.self) { action in
            switch action {
            case .loadSiteCurrentPlan(_, let completion):
                completion(.failure(NSError(domain: "test", code: 404, userInfo: nil)))
            default:
                break
            }
        }

        // When
        var checkResult: RequirementCheckResult?
        waitForExpectation { expectation in
            checker.checkSiteEligibility(for: site) { result in
                switch result {
                case .success(let value):
                    checkResult = value
                    expectation.fulfill()
                case .failure:
                    break
                }
            }
        }

        // Then
        XCTAssertEqual(checkResult, .invalidWCVersion)
    }

    func test_checkSiteEligibility_returns_failure_if_site_setting_check_fails() {
        // Given
        let site = Site.fake().copy(siteID: 123)
        let stores = MockStoresManager(sessionManager: .makeForTesting(defaultSite: site))
        let checker = RequirementsChecker(stores: stores)

        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case .retrieveSiteAPI(_, _, let onCompletion):
                onCompletion(.failure(NSError(domain: "Test", code: 500)))
            default:
                break
            }
        }

        // When
        var checkResult: Result<RequirementCheckResult, Error>?
        waitForExpectation { expectation in
            checker.checkSiteEligibility(for: site) { result in
                checkResult = result
                expectation.fulfill()
            }
        }

        // Then
        XCTAssertTrue(try XCTUnwrap(checkResult).isFailure)
    }

    // MARK: - checkEligibilityForDefaultStore

    func test_checkEligibilityForDefaultStore_presents_wc_version_alert_when_highest_Woo_version_is_not_3() {
        // Given
        let site = Site.fake().copy(siteID: 123)
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true, defaultSite: site))
        let checker = RequirementsChecker(stores: stores, baseViewController: viewController)

        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case .retrieveSiteAPI(_, _, let onCompletion):
                onCompletion(.success(SiteAPI(siteID: site.siteID, namespaces: [], applicationPasswordAvailable: true)))
            default:
                break
            }
        }

        // When
        checker.checkEligibilityForDefaultStore()

        // Then
        waitUntil {
            self.viewController.presentedViewController is FancyAlertViewController
        }
    }

    func test_checkEligibilityForDefaultStore_presents_plan_upgrade_alert_for_wpcom_store_with_expired_free_trial_plan() {
        // Given
        let site = Site.fake().copy(siteID: 123, plan: freePlan)
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true, defaultSite: site))
        let checker = RequirementsChecker(stores: stores, baseViewController: viewController)

        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case .retrieveSiteAPI(_, _, let completion):
                completion(.success(SiteAPI(siteID: site.siteID, namespaces: [], applicationPasswordAvailable: true)))
            default:
                break
            }
        }

        // When
        checker.checkEligibilityForDefaultStore()

        // Then
        waitUntil {
            self.viewController.presentedViewController is UIAlertController
        }
    }

    func test_checkEligibilityForDefaultStore_when_plan_expired_then_alert_names_the_store() throws {
        // Given
        let site = Site.fake().copy(siteID: 123, name: "The Pocket", url: "https://thepocket.example.com", plan: freePlan)
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true, defaultSite: site))
        let checker = RequirementsChecker(stores: stores, baseViewController: viewController)

        // When
        checker.checkEligibilityForDefaultStore()

        // Then
        waitUntil {
            self.viewController.presentedViewController is UIAlertController
        }
        let alert = try XCTUnwrap(viewController.presentedViewController as? UIAlertController)
        let message = try XCTUnwrap(alert.message)
        XCTAssertTrue(message.contains("The Pocket"))
        XCTAssertTrue(message.contains("thepocket.example.com"))
        XCTAssertFalse(message.contains("https://"))
    }
}
