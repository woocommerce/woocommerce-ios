import Testing
import UIKit
@testable import WordPressAuthenticator

/// QR login pushes these screens straight from its bar-less prologue and scanner, so each one has to
/// bring the navigation bar back itself or the merchant has no way to go back. (WOOMOB-4858)
@MainActor
struct LoginNavigationBarVisibilityTests {

    @Test func test_viewWillAppear_when_site_credentials_screen_is_pushed_with_navigation_bar_hidden_then_shows_navigation_bar() throws {
        // Given
        WordPressAuthenticator.initializeForTesting()
        let navigationController = makeNavigationControllerWithHiddenBar()
        NavigateToEnterSiteCredentials(loginFields: LoginFields()).execute(from: navigationController)
        let controller = try #require(navigationController.topViewController as? SiteCredentialsViewController)
        controller.loadViewIfNeeded()

        // When
        controller.viewWillAppear(false)

        // Then
        #expect(navigationController.isNavigationBarHidden == false)
    }

    @Test func test_viewWillAppear_when_WPCom_password_screen_is_pushed_with_navigation_bar_hidden_then_shows_navigation_bar() throws {
        // Given
        WordPressAuthenticator.initializeForTesting()
        let navigationController = makeNavigationControllerWithHiddenBar()
        NavigateToEnterWPCOMPassword(loginFields: LoginFields()).execute(from: navigationController)
        let controller = try #require(navigationController.topViewController as? PasswordViewController)
        controller.loadViewIfNeeded()

        // When
        controller.viewWillAppear(false)

        // Then
        #expect(navigationController.isNavigationBarHidden == false)
    }
}

private extension LoginNavigationBarVisibilityTests {
    func makeNavigationControllerWithHiddenBar() -> UINavigationController {
        let navigationController = UINavigationController(rootViewController: UIViewController())
        navigationController.setNavigationBarHidden(true, animated: false)
        return navigationController
    }
}
