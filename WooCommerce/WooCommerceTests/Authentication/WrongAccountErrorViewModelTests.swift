import Combine
import XCTest
import Yosemite
@testable import WordPressAuthenticator
import WordPressShared
import WordPressUI
@testable import WooCommerce

@MainActor
final class WrongAccountErrorViewModelTests: XCTestCase {

    override func setUp() {
        super.setUp()
        // The view model's default tracker is a process-wide singleton that reads its enabled
        // flag from the authenticator on first access, so the authenticator has to exist first.
        WordPressAuthenticator.initializeAuthenticator()
    }

    override func tearDown() {
        MockAuthenticator.setMockSiteInfo(nil)
        super.tearDown()
    }

    func test_viewmodel_provides_expected_image() {
        // Given
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        let image = viewModel.image

        // Then
        XCTAssertEqual(image, Expectations.image)
    }

    func test_text_when_site_address_has_a_port_and_path_then_both_are_shown() {
        // Given
        let viewModel = WrongAccountErrorViewModel(siteURL: "https://Example.com:8443/shop/",
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        let text = viewModel.text.string

        // Then
        XCTAssertTrue(text.contains(" example.com:8443/shop "), "Unexpected text: \(text)")
    }

    func test_text_when_site_address_is_missing_then_placeholder_is_shown_unchanged() {
        // Given
        let viewModel = WrongAccountErrorViewModel(siteURL: nil,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        let text = viewModel.text.string

        // Then
        XCTAssertTrue(text.contains(" your site "), "Unexpected text: \(text)")
    }

    func test_viewmodel_provides_expected_title_for_auxiliary_button() {
        // Given
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        let auxiliaryButtonTitle = viewModel.auxiliaryButtonTitle

        // Then
        XCTAssertEqual(auxiliaryButtonTitle, Expectations.findYourConnectedEmail)
    }

    func test_viewmodel_provides_expected_title_for_secondary_button() {
        // Given
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: true,
                                                   siteCredentials: nil,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        let secondaryButtonTitle = viewModel.secondaryButtonTitle

        // Then
        XCTAssertEqual(secondaryButtonTitle, Expectations.secondaryButtonTitle)
    }

    func test_primaryButtonTitle_when_site_is_self_hosted_then_offers_to_connect_jetpack() {
        // Given
        MockAuthenticator.setMockSiteInfo(.init(remote: ["isWordPressDotCom": false]))
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   authenticatorType: MockAuthenticator.self,
                                                   onJetpackSetupCompletion: { _, _ in })
        var titles: [String] = []
        let subscription = viewModel.primaryButtonTitle.sink { titles.append($0) }
        defer { subscription.cancel() }

        // When
        viewModel.viewDidLoad(nil)

        // Then
        XCTAssertEqual(titles.last, "Connect Jetpack")
    }

    func test_primaryButtonTitle_when_logged_in_with_site_credentials_then_offers_to_connect_jetpack() {
        // Given
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: Expectations.siteCredentials,
                                                   authenticatorType: MockAuthenticator.self,
                                                   onJetpackSetupCompletion: { _, _ in })
        var titles: [String] = []
        let subscription = viewModel.primaryButtonTitle.sink { titles.append($0) }
        defer { subscription.cancel() }

        // When
        viewModel.viewDidLoad(nil)

        // Then
        XCTAssertEqual(titles.last, "Connect Jetpack")
    }

    func test_primaryButtonTitle_when_site_is_on_wpcom_then_offers_to_connect_to_the_site() {
        // Given
        MockAuthenticator.setMockSiteInfo(.init(remote: ["isWordPressDotCom": true]))
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   authenticatorType: MockAuthenticator.self,
                                                   onJetpackSetupCompletion: { _, _ in })
        var titles: [String] = []
        let subscription = viewModel.primaryButtonTitle.sink { titles.append($0) }
        defer { subscription.cancel() }

        // When
        viewModel.viewDidLoad(nil)

        // Then
        XCTAssertEqual(titles.last, "Connect to the site")
    }

    func test_primaryButtonTitle_when_site_is_commerce_garden_then_offers_to_connect_to_the_site() {
        // Given
        MockAuthenticator.setMockSiteInfo(.init(remote: ["isWordPressDotCom": false, "isCommerceGarden": true]))
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   authenticatorType: MockAuthenticator.self,
                                                   onJetpackSetupCompletion: { _, _ in })
        var titles: [String] = []
        let subscription = viewModel.primaryButtonTitle.sink { titles.append($0) }
        defer { subscription.cancel() }

        // When
        viewModel.viewDidLoad(nil)

        // Then
        XCTAssertEqual(titles.last, "Connect to the site")
    }

    func test_primaryButtonTitle_when_fetching_site_info_fails_then_offers_to_connect_to_the_site() {
        // Given
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   authenticatorType: MockAuthenticator.self,
                                                   onJetpackSetupCompletion: { _, _ in })
        var titles: [String] = []
        let subscription = viewModel.primaryButtonTitle.sink { titles.append($0) }
        defer { subscription.cancel() }

        // When
        viewModel.viewDidLoad(nil)

        // Then
        XCTAssertEqual(titles.last, "Connect to the site")
    }

    func test_viewmodel_provides_expected_title_for_right_bar_button_item() {
        // Given
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   onJetpackSetupCompletion: { _, _ in })

        // Then
        XCTAssertEqual(viewModel.rightBarButtonItemTitle, Expectations.helpBarButtonItemTitle)
    }

    func test_viewmodel_provides_expected_title_for_log_out_button() {
        // Given
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        let logoutButtonTitle = viewModel.logOutButtonTitle

        // Then
        XCTAssertEqual(logoutButtonTitle, Expectations.logOutButtonTitle)
    }

    func test_viewmodel_provides_expected_visibility_state_for_secondary_button() {
        // Given
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        let visibility = viewModel.isSecondaryButtonHidden

        // Then
        XCTAssertTrue(visibility)
    }

    func test_viewModel_invokes_present_support_when_the_help_button_is_tapped() throws {
        // Given
        let mockAuthentication = MockAuthentication()
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   authentication: mockAuthentication,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        viewModel.didTapRightBarButtonItem(in: UIViewController())

        // Then
        XCTAssertTrue(mockAuthentication.presentSupportFromScreenInvoked)
    }

    func test_viewModel_sends_correct_screen_value_in_present_support_method() throws {
        // Given
        let mockAuthentication = MockAuthentication()
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   authentication: mockAuthentication,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        viewModel.didTapRightBarButtonItem(in: UIViewController())

        // Then
        XCTAssertEqual(mockAuthentication.presentSupportFromScreen, .wrongAccountError)
    }

    func test_fetchSiteInfo_is_triggered_if_credentials_are_not_present() {
        // Given

        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   authenticatorType: MockAuthenticator.self,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        viewModel.viewDidLoad(nil)

        // Then
        XCTAssertTrue(MockAuthenticator.fetchSiteInfoTriggered)
    }

    func test_viewDidLoad_tracks_wrong_wordpress_account_step_with_url_and_connected_stores() {
        // Given
        var events: [AnalyticsEvent] = []
        let tracker = AuthenticatorAnalyticsTracker(enabled: true, track: { events.append($0) })
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: true,
                                                   siteCredentials: nil,
                                                   authenticatorType: MockAuthenticator.self,
                                                   reportsLoginStep: true,
                                                   tracker: tracker,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        viewModel.viewDidLoad(nil)

        // Then
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.properties["step"], "wrong_wordpress_account")
        XCTAssertEqual(events.first?.properties["url"], "woocommerce.com")
        XCTAssertEqual(events.first?.properties["has_connected_stores"], "true")
    }

    func test_tapping_connect_jetpack_reports_jetpack_not_connected_on_a_self_hosted_site() {
        // Given a self-hosted site, the only branch that starts a Jetpack connection
        var events: [AnalyticsEvent] = []
        let tracker = AuthenticatorAnalyticsTracker(enabled: true, track: { events.append($0) })
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: Expectations.siteCredentials,
                                                   authenticatorType: MockAuthenticator.self,
                                                   reportsLoginStep: true,
                                                   tracker: tracker,
                                                   onJetpackSetupCompletion: { _, _ in })
        viewModel.viewDidLoad(nil)

        // When
        viewModel.didTapPrimaryButton(in: UIViewController())

        // Then
        let jetpackSteps = events.filter { $0.properties["step"] == "jetpack_not_connected" }
        XCTAssertEqual(jetpackSteps.count, 1)
        XCTAssertEqual(jetpackSteps.first?.properties["url"], "woocommerce.com")
    }

    func test_tapping_connect_jetpack_twice_reports_jetpack_not_connected_once() {
        // Given the merchant can come back to this screen and tap again
        var events: [AnalyticsEvent] = []
        let tracker = AuthenticatorAnalyticsTracker(enabled: true, track: { events.append($0) })
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: Expectations.siteCredentials,
                                                   authenticatorType: MockAuthenticator.self,
                                                   reportsLoginStep: true,
                                                   tracker: tracker,
                                                   onJetpackSetupCompletion: { _, _ in })
        viewModel.viewDidLoad(nil)

        // When
        viewModel.didTapPrimaryButton(in: UIViewController())
        viewModel.didTapPrimaryButton(in: UIViewController())

        // Then
        XCTAssertEqual(events.filter { $0.properties["step"] == "jetpack_not_connected" }.count, 1)
    }

    func test_tapping_connect_jetpack_omits_url_when_the_site_address_is_missing() {
        // Given no site address, so the UI falls back to a localized placeholder
        var events: [AnalyticsEvent] = []
        let tracker = AuthenticatorAnalyticsTracker(enabled: true, track: { events.append($0) })
        let viewModel = WrongAccountErrorViewModel(siteURL: nil,
                                                   showsConnectedStores: false,
                                                   siteCredentials: Expectations.siteCredentials,
                                                   authenticatorType: MockAuthenticator.self,
                                                   reportsLoginStep: true,
                                                   tracker: tracker,
                                                   onJetpackSetupCompletion: { _, _ in })
        viewModel.viewDidLoad(nil)

        // When
        viewModel.didTapPrimaryButton(in: UIViewController())

        // Then the placeholder must not land in the analytics column
        let jetpackStep = events.first { $0.properties["step"] == "jetpack_not_connected" }
        XCTAssertNotNil(jetpackStep)
        XCTAssertNil(jetpackStep?.properties["url"])
    }

    func test_tapping_connect_jetpack_reports_nothing_when_the_site_belongs_to_another_account() {
        // Given a WP.com site, where the button only tells the merchant to ask the site owner
        var events: [AnalyticsEvent] = []
        let tracker = AuthenticatorAnalyticsTracker(enabled: true, track: { events.append($0) })
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   authenticatorType: MockAuthenticator.self,
                                                   reportsLoginStep: true,
                                                   tracker: tracker,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        viewModel.didTapPrimaryButton(in: UIViewController())

        // Then no Jetpack connection was started, so no Jetpack step is reported
        XCTAssertTrue(events.allSatisfy { $0.properties["step"] != "jetpack_not_connected" })
    }

    func test_viewDidLoad_reports_no_step_outside_a_login_journey() {
        // Given the screen was reached from an in-app store switch
        var events: [AnalyticsEvent] = []
        let tracker = AuthenticatorAnalyticsTracker(enabled: true, track: { events.append($0) })
        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: true,
                                                   siteCredentials: nil,
                                                   authenticatorType: MockAuthenticator.self,
                                                   reportsLoginStep: false,
                                                   tracker: tracker,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        viewModel.viewDidLoad(nil)

        // Then
        XCTAssertTrue(events.isEmpty)
    }

    func test_viewDidLoad_omits_url_when_the_site_address_is_missing() {
        // Given
        var events: [AnalyticsEvent] = []
        let tracker = AuthenticatorAnalyticsTracker(enabled: true, track: { events.append($0) })
        let viewModel = WrongAccountErrorViewModel(siteURL: nil,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   authenticatorType: MockAuthenticator.self,
                                                   reportsLoginStep: true,
                                                   tracker: tracker,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        viewModel.viewDidLoad(nil)

        // Then
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.properties["step"], "wrong_wordpress_account")
        XCTAssertNil(events.first?.properties["url"])
        XCTAssertEqual(events.first?.properties["has_connected_stores"], "false")
    }

    func test_primary_button_tap_is_tracked() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)

        let viewModel = WrongAccountErrorViewModel(siteURL: Expectations.url,
                                                   showsConnectedStores: false,
                                                   siteCredentials: nil,
                                                   authenticatorType: MockAuthenticator.self,
                                                   analytics: analytics,
                                                   onJetpackSetupCompletion: { _, _ in })

        // When
        viewModel.didTapPrimaryButton(in: UIViewController())

        // Then
        XCTAssertNotNil(analyticsProvider.receivedEvents.first(where: { $0 == "login_jetpack_connect_button_tapped" }))
    }
}


private extension WrongAccountErrorViewModelTests {
    private enum Expectations {
        static let url = "https://woocommerce.com"
        static let image = UIImage.productErrorImage

        static var siteCredentials: WordPressOrgCredentials {
            WordPressOrgCredentials(username: "merchant",
                                    password: "secret",
                                    xmlrpc: "https://woocommerce.com/xmlrpc.php",
                                    options: [:])
        }

        static let secondaryButtonTitle = NSLocalizedString("See Connected Stores",
                                                            comment: "Action button linking to a list of connected stores."
                                                            + "Presented when logging in with a store address that does not match the account entered")

        static let logOutButtonTitle = NSLocalizedString("Log Out",
                                                          comment: "Action button triggering a Log Out."
                                                          + "Presented when logging in with a store address that does not match the account entered")

        static let findYourConnectedEmail = NSLocalizedString("Find your connected email",
                                                     comment: "Button linking to webview explaining how to find your connected email"
                                                        + "Presented when logging in with a store address that does not match the account entered")

        static let helpBarButtonItemTitle = NSLocalizedString("Help",
                                                       comment: "Help button on account mismatch error screen.")
    }
}

private final class MockAuthenticator: Authenticator {
    enum AuthenticatorError: Error {
        case serviceError
    }

    private static var credentials: WordPressOrgCredentials?
    private static var siteInfo: WordPressComSiteInfo?

    static var fetchSiteInfoTriggered = false
    static var siteCredentialLoginTriggered = false

    static func setMockCredentials(_ credentials: WordPressOrgCredentials) {
        Self.credentials = credentials
    }

    static func setMockSiteInfo(_ siteInfo: WordPressComSiteInfo?) {
        Self.siteInfo = siteInfo
    }

    static func showSiteCredentialLogin(from presenter: UIViewController, siteURL: String, onCompletion: @escaping (WordPressOrgCredentials) -> Void) {
        siteCredentialLoginTriggered = true
        guard let credentials else {
            return
        }
        onCompletion(credentials)
    }

    static func fetchSiteInfo(for siteURL: String, onCompletion: @escaping (Result<WordPressComSiteInfo, Error>) -> Void) {
        fetchSiteInfoTriggered = true
        guard let siteInfo else {
            return onCompletion(.failure(AuthenticatorError.serviceError))
        }
        onCompletion(.success(siteInfo))
    }
}
