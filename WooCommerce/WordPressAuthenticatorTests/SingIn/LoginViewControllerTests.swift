@testable import WordPressAuthenticator
import WordPressUI
import XCTest

@MainActor
class LoginViewControllerTests: XCTestCase {
    private var retainedWindows = [UIWindow]()

    // The async form so it keeps the class's main-actor isolation; the synchronous
    // `tearDown()` is nonisolated, which cannot touch `retainedWindows`.
    override func tearDown() async throws {
        retainedWindows.removeAll()
        try await super.tearDown()
    }

    // showSignupEpilogue with loginFields.meta.appleUser set will pass SocialService.apple to
    // the delegate
    func testShowingSignupEpilogueWithGoogleUser() throws {
        WordPressAuthenticator.initializeForTesting()
        let delegateSpy = WordPressAuthenticatorDelegateSpy()
        WordPressAuthenticator.shared.delegate = delegateSpy

        // This might be unnecessary because delegateSpy should be deallocated once the test method finished.
        // Leaving it here, just in case.
        addTeardownBlock {
            WordPressAuthenticator.shared.delegate = nil
        }

        let sut = LoginViewController()
        // We need to embed the SUT in a navigation controller because it expects its
        // navigationController property to not be nil.
        _ = UINavigationController(rootViewController: sut)

        sut.loginFields.meta.socialUser = SocialUser(email: "test@email.com", fullName: "Full Name", service: .google)

        sut.showSignupEpilogue(for: AuthenticatorCredentials())

        let service = try XCTUnwrap(delegateSpy.socialUser?.service)
        guard case .google = service else {
            return XCTFail("Expected Google social service, got \(service) instead")
        }
    }

    func test_site_credentials_controller_when_login_recovery_is_shown_then_prefills_attempted_url_as_a_headed_section() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [.login(draftURL: "https://example.com/wp-login.php", error: nil)]
        let controller = try makeSiteCredentialsController(delegate: delegate)

        // When
        try tapContinue(in: controller)

        // Then
        let cells = try renderedCells(in: controller)
        XCTAssertEqual(delegate.siteCredentialRecoveryWasDisplayed, true)
        XCTAssertEqual(cells.count, 5)
        XCTAssertEqual(labelText(in: cells[0]), "Where do you sign in to your store?")
        XCTAssertTrue(try XCTUnwrap(label(in: cells[0])).accessibilityTraits.contains(.header))
        XCTAssertFalse(try XCTUnwrap(label(in: cells[1])).accessibilityTraits.contains(.header))
        XCTAssertEqual((cells[2] as? TextFieldTableViewCell)?.textField.text, "https://example.com/wp-login.php")
    }

    func test_site_credentials_controller_when_offscreen_then_preserves_recovery_without_acknowledging_presentation() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [.login(draftURL: "https://example.com/wp-login.php", error: nil)]
        let controller = try makeSiteCredentialsController(delegate: delegate)
        retainedWindows.forEach { $0.rootViewController = nil }

        // When
        try tapContinue(in: controller)

        // Then
        XCTAssertEqual(delegate.siteCredentialRecoveryWasDisplayed, false)
        let cells = try renderedCells(in: controller)
        XCTAssertEqual(cells.count, 5)
        XCTAssertEqual(labelText(in: cells[0]), "Where do you sign in to your store?")
        XCTAssertEqual((cells[2] as? TextFieldTableViewCell)?.textField.text, "https://example.com/wp-login.php")
    }

    func test_site_credentials_controller_when_custom_login_is_submitted_then_verifies_it_and_asks_for_the_dashboard() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [
            .login(draftURL: "https://example.com/wp-login.php", error: nil),
            .admin(
                verifiedLoginURL: "https://example.com/normalized-login",
                draftURL: "https://example.com/private-admin/",
                error: nil
            )
        ]
        let controller = try makeSiteCredentialsController(delegate: delegate)
        try tapContinue(in: controller)
        let loginCells = try renderedCells(in: controller)
        edit(try XCTUnwrap(loginCells[2] as? TextFieldTableViewCell), text: "https://example.com/custom-login")

        // When
        try tapContinue(in: controller)

        // Then
        let loginRequest = try XCTUnwrap(delegate.siteCredentialAuthenticationRequests.last)
        XCTAssertEqual(loginRequest.loginURL, "https://example.com/custom-login")
        XCTAssertEqual(loginRequest.endpointUnderVerification, .login)
        let adminCells = try renderedCells(in: controller)
        XCTAssertEqual(labelText(in: adminCells[0]), "Where is your store’s dashboard?")
        XCTAssertEqual((adminCells[2] as? TextFieldTableViewCell)?.textField.text, "https://example.com/private-admin/")
    }

    func test_site_credentials_controller_when_custom_admin_is_submitted_then_sends_verified_login_and_admin_urls() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [
            .login(draftURL: "https://example.com/wp-login.php", error: nil),
            .admin(
                verifiedLoginURL: "https://example.com/normalized-login",
                draftURL: "https://example.com/private-admin/",
                error: nil
            ),
            .admin(
                verifiedLoginURL: "https://example.com/normalized-login",
                draftURL: "https://example.com/custom-admin/",
                error: .notFound
            )
        ]
        let controller = try makeSiteCredentialsController(delegate: delegate)
        try tapContinue(in: controller)
        try tapContinue(in: controller)
        let adminCells = try renderedCells(in: controller)
        edit(try XCTUnwrap(adminCells[2] as? TextFieldTableViewCell), text: "https://example.com/custom-admin")

        // When
        try tapContinue(in: controller)

        // Then
        let adminRequest = try XCTUnwrap(delegate.siteCredentialAuthenticationRequests.last)
        XCTAssertEqual(adminRequest.loginURL, "https://example.com/normalized-login")
        XCTAssertEqual(adminRequest.adminURL, "https://example.com/custom-admin")
        XCTAssertEqual(adminRequest.endpointUnderVerification, .admin)
    }

    func test_site_credentials_controller_when_admin_recovery_is_cancelled_then_restores_credentials_and_keeps_verified_login() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [
            .login(draftURL: "https://example.com/wp-login.php", error: nil),
            .admin(
                verifiedLoginURL: "https://example.com/normalized-login",
                draftURL: "https://example.com/private-admin/",
                error: nil
            )
        ]
        let controller = try makeSiteCredentialsController(delegate: delegate)
        try tapContinue(in: controller)
        try tapContinue(in: controller)
        let adminCells = try renderedCells(in: controller)
        delegate.siteCredentialFailure = (NSError(domain: "Authentication", code: 500), false, nil)

        // When
        try XCTUnwrap((adminCells[4] as? TextLinkButtonTableViewCell)?.actionHandler)()
        try tapContinue(in: controller)

        // Then
        let cells = try renderedCells(in: controller)
        XCTAssertEqual((cells[1] as? TextFieldTableViewCell)?.textField.text, "merchant")
        XCTAssertEqual((cells[2] as? TextFieldTableViewCell)?.textField.text, "secret")
        let credentialRequest = try XCTUnwrap(delegate.siteCredentialAuthenticationRequests.last)
        XCTAssertEqual(credentialRequest.credentials.password, "secret")
        XCTAssertEqual(credentialRequest.loginURL, "https://example.com/normalized-login")
        XCTAssertNil(credentialRequest.adminURL)
        XCTAssertEqual(delegate.presentedSiteCredentialFailureOffersBrowserAlternative, false)
    }

    func test_site_credentials_controller_when_invalid_url_is_submitted_then_shows_inline_error() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [
            .login(draftURL: "https://example.com/wp-login.php", error: nil),
            .login(draftURL: "not-a-url", error: .invalidURL)
        ]
        let controller = try makeSiteCredentialsController(delegate: delegate)
        try tapContinue(in: controller)
        let cells = try renderedCells(in: controller)
        edit(try XCTUnwrap(cells[2] as? TextFieldTableViewCell), text: "not-a-url")

        // When
        try tapContinue(in: controller)

        // Then
        let erroredCells = try renderedCells(in: controller)
        XCTAssertEqual(erroredCells.count, 6)
        XCTAssertEqual(labelText(in: erroredCells[3]), "Enter a full web address, including http:// or https://.")
    }

    func test_site_credentials_controller_when_invalid_draft_is_edited_then_clears_error_without_replacing_url_cell() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [
            .login(draftURL: "https://example.com/wp-login.php", error: nil),
            .login(draftURL: "not-a-url", error: .invalidURL)
        ]
        let controller = try makeSiteCredentialsController(delegate: delegate)
        try tapContinue(in: controller)
        let cells = try renderedCells(in: controller)
        edit(try XCTUnwrap(cells[2] as? TextFieldTableViewCell), text: "not-a-url")
        try tapContinue(in: controller)
        let erroredCells = try renderedCells(in: controller)
        let urlCell = try XCTUnwrap(erroredCells[2] as? TextFieldTableViewCell)
        XCTAssertTrue(urlCell.textField.becomeFirstResponder())

        // When
        urlCell.textField.text = "https://example.com/edited-login"
        let cursor = try XCTUnwrap(urlCell.textField.position(from: urlCell.textField.beginningOfDocument, offset: 12))
        urlCell.textField.selectedTextRange = urlCell.textField.textRange(from: cursor, to: cursor)
        urlCell.registerTextFieldAction()

        // Then
        let clearedCells = try renderedCells(in: controller)
        XCTAssertEqual(clearedCells.count, 5)
        XCTAssertTrue(clearedCells[2] === urlCell)
        XCTAssertEqual(urlCell.textField.text, "https://example.com/edited-login")
        XCTAssertTrue(urlCell.textField.isFirstResponder)
        XCTAssertEqual(
            urlCell.textField.offset(
                from: urlCell.textField.beginningOfDocument,
                to: try XCTUnwrap(urlCell.textField.selectedTextRange?.start)
            ),
            12
        )
    }

    func test_site_credentials_controller_when_recovery_is_toggled_then_accessibility_elements_follow_visible_field() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [.login(draftURL: "https://example.com/wp-login.php", error: nil)]
        let controller = try makeSiteCredentialsController(delegate: delegate)
        let credentialCells = try renderedCells(in: controller)
        let originalUsernameField = try XCTUnwrap((credentialCells[1] as? TextFieldTableViewCell)?.textField)
        var accessibilityElements = try XCTUnwrap(controller.view.accessibilityElements as? [UIView])
        XCTAssertTrue(accessibilityElements.first === originalUsernameField)

        // When
        try tapContinue(in: controller)

        // Then
        let recoveryCells = try renderedCells(in: controller)
        let recoveryURLField = try XCTUnwrap((recoveryCells[2] as? TextFieldTableViewCell)?.textField)
        accessibilityElements = try XCTUnwrap(controller.view.accessibilityElements as? [UIView])
        XCTAssertTrue(accessibilityElements.first === recoveryURLField)
        XCTAssertFalse(accessibilityElements.contains { $0 === originalUsernameField })

        // When
        try XCTUnwrap((recoveryCells[4] as? TextLinkButtonTableViewCell)?.actionHandler)()

        // Then
        let restoredCredentialCells = try renderedCells(in: controller)
        let restoredUsernameField = try XCTUnwrap((restoredCredentialCells[1] as? TextFieldTableViewCell)?.textField)
        accessibilityElements = try XCTUnwrap(controller.view.accessibilityElements as? [UIView])
        XCTAssertTrue(accessibilityElements.first === restoredUsernameField)
        XCTAssertEqual(accessibilityElements.count, 3)
    }

    func test_site_credentials_controller_when_recovery_has_generic_failure_then_keeps_explicit_browser_action_only() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [.login(draftURL: "https://example.com/wp-login.php", error: nil)]
        let controller = try makeSiteCredentialsController(delegate: delegate)
        try tapContinue(in: controller)
        delegate.siteCredentialFailure = (
            NSError(domain: "Authentication", code: 500),
            false,
            nil
        )

        // When
        try tapContinue(in: controller)

        // Then
        let cells = try renderedCells(in: controller)
        XCTAssertEqual(cells.count, 5)
        XCTAssertEqual(delegate.presentedSiteCredentialFailureCount, 1)
        XCTAssertEqual(delegate.presentedSiteCredentialFailureOffersBrowserAlternative, false)
        XCTAssertEqual(delegate.presentedSiteCredentialBrowserAlternativeCount, 0)

        // When
        try XCTUnwrap((cells[3] as? TextLinkButtonTableViewCell)?.actionHandler)()

        // Then
        XCTAssertEqual(delegate.presentedSiteCredentialBrowserAlternativeCount, 1)
    }

    func test_site_credentials_controller_when_verified_credential_response_fails_then_retains_login_and_offers_browser() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [.login(draftURL: "https://example.com/wp-login.php", error: nil)]
        let controller = try makeSiteCredentialsController(delegate: delegate)
        try tapContinue(in: controller)
        let recoveryCells = try renderedCells(in: controller)
        edit(try XCTUnwrap(recoveryCells[2] as? TextFieldTableViewCell), text: "https://example.com/custom-login")
        delegate.siteCredentialFailure = (
            NSError(domain: "Authentication", code: -1),
            false,
            "https://example.com/custom-login"
        )
        delegate.siteCredentialFailureOffersBrowserAlternative = true

        // When
        try tapContinue(in: controller)

        // Then
        let cells = try renderedCells(in: controller)
        XCTAssertEqual((cells[1] as? TextFieldTableViewCell)?.textField.text, "merchant")
        XCTAssertEqual((cells[2] as? TextFieldTableViewCell)?.textField.text, "secret")
        XCTAssertEqual(delegate.presentedSiteCredentialFailureOffersBrowserAlternative, true)
        XCTAssertEqual(delegate.presentedSiteCredentialBrowserAlternativeCount, 0)

        delegate.defersSiteCredentialAuthentication = true
        try tapContinue(in: controller)
        let retry = try XCTUnwrap(delegate.siteCredentialAuthenticationRequests.last)
        XCTAssertEqual(retry.loginURL, "https://example.com/custom-login")
        XCTAssertNil(retry.endpointUnderVerification)
    }

    func test_site_credentials_controller_when_login_recovery_error_changes_then_copies_each_inline_error_independently() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [
            .login(draftURL: "https://other.example/login", error: .differentSite),
            .login(draftURL: "https://example.com/missing-login", error: .notFound)
        ]
        let controller = try makeSiteCredentialsController(delegate: delegate)

        // When
        try tapContinue(in: controller)

        // Then
        var cells = try renderedCells(in: controller)
        XCTAssertEqual(
            labelText(in: cells[3]),
            "Enter an address on the same site without changing its secure connection or port."
        )

        // When
        edit(try XCTUnwrap(cells[2] as? TextFieldTableViewCell), text: "https://example.com/missing-login")
        try tapContinue(in: controller)

        // Then
        cells = try renderedCells(in: controller)
        XCTAssertEqual(
            labelText(in: cells[3]),
            "We couldn’t find a WordPress sign-in page at that address. Check it and try again."
        )
    }

    func test_site_credentials_controller_when_host_resets_loading_then_restores_editable_fields_and_preserves_credentials() throws {
        // Given
        let controller = try makeSiteCredentialsController(delegate: WordPressAuthenticatorDelegateSpy())
        let cells = try renderedCells(in: controller)
        let username = try XCTUnwrap(cells[1] as? TextFieldTableViewCell)
        let password = try XCTUnwrap(cells[2] as? TextFieldTableViewCell)
        edit(username, text: "merchant")
        edit(password, text: "secret")
        controller.configureViewLoading(true)
        XCTAssertFalse(username.textField.isEnabled)
        XCTAssertFalse(password.textField.isEnabled)

        // When
        (controller as LoginViewController).configureViewLoading(false)

        // Then
        XCTAssertTrue(username.textField.isEnabled)
        XCTAssertTrue(password.textField.isEnabled)
        XCTAssertEqual(username.textField.text, "merchant")
        XCTAssertEqual(password.textField.text, "secret")
        XCTAssertEqual(controller.submitButton?.isEnabled, true)
        XCTAssertFalse(controller.navigationItem.hidesBackButton)
    }

    func test_site_credentials_controller_when_recovery_is_loading_then_disables_all_actions_until_loading_finishes() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [.login(draftURL: "https://example.com/wp-login.php", error: nil)]
        let controller = try makeSiteCredentialsController(delegate: delegate)
        try tapContinue(in: controller)
        let cells = try renderedCells(in: controller)
        let urlField = try XCTUnwrap((cells[2] as? TextFieldTableViewCell)?.textField)
        let browserButton = try XCTUnwrap(button(in: cells[3]))
        let cancelButton = try XCTUnwrap(button(in: cells[4]))
        delegate.defersSiteCredentialAuthentication = true

        // When
        try tapContinue(in: controller)

        // Then
        XCTAssertFalse(urlField.isEnabled)
        XCTAssertEqual(controller.submitButton?.isEnabled, false)
        XCTAssertFalse(browserButton.isEnabled)
        XCTAssertFalse(cancelButton.isEnabled)

        // When
        delegate.siteCredentialAuthenticationLoadingHandler?(false)

        // Then
        XCTAssertTrue(urlField.isEnabled)
        XCTAssertEqual(controller.submitButton?.isEnabled, true)
        XCTAssertTrue(browserButton.isEnabled)
        XCTAssertTrue(cancelButton.isEnabled)
    }

    func test_site_credentials_controller_when_alert_retry_is_selected_then_resubmits_current_values_with_original_failure() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        let error = NSError(domain: "UnexpectedResponse", code: 500)
        delegate.siteCredentialFailure = (error, false, nil)
        let controller = try makeSiteCredentialsController(delegate: delegate)
        try tapContinue(in: controller)
        controller.loginFields.username = "edited-user"
        controller.loginFields.password = "edited-password"
        delegate.defersSiteCredentialAuthentication = true

        // When
        delegate.presentedSiteCredentialRetry?({ _ in })

        // Then
        XCTAssertEqual(delegate.siteCredentialAuthenticationRequests.count, 2)
        XCTAssertEqual(delegate.siteCredentialAuthenticationRequests.last?.credentials.username, "edited-user")
        XCTAssertEqual(delegate.siteCredentialAuthenticationRequests.last?.credentials.password, "edited-password")
        XCTAssertEqual(delegate.siteCredentialRetryFailure as NSError?, error)
        XCTAssertNotNil(delegate.siteCredentialRetryResult)
        XCTAssertEqual(controller.submitButton?.isEnabled, false)
    }

    func test_site_credentials_controller_when_failure_offers_browser_on_form_then_shows_browser_link() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialFailure = (NSError(domain: "UnexpectedResponse", code: 200), false, nil)
        delegate.siteCredentialFailureOffersBrowserAlternative = true
        delegate.showsBrowserAlternativeOnFormAfterFailure = true
        let controller = try makeSiteCredentialsController(delegate: delegate)

        // When
        try tapContinue(in: controller)

        // Then
        let cells = try renderedCells(in: controller)
        XCTAssertEqual(cells.count, 5)
        let browserCell = try XCTUnwrap(cells.last as? TextLinkButtonTableViewCell)
        XCTAssertEqual(button(in: browserCell)?.title(for: .normal), "Try signing in with your browser instead")
        XCTAssertEqual(delegate.presentedSiteCredentialFailureOffersBrowserAlternative, true)

        // When
        try XCTUnwrap(browserCell.actionHandler)()

        // Then
        XCTAssertEqual(delegate.presentedSiteCredentialBrowserAlternativeCount, 1)
    }

    func test_site_credentials_controller_when_continue_is_tapped_after_browser_link_then_hides_it() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialFailure = (NSError(domain: "UnexpectedResponse", code: 200), false, nil)
        delegate.siteCredentialFailureOffersBrowserAlternative = true
        delegate.showsBrowserAlternativeOnFormAfterFailure = true
        let controller = try makeSiteCredentialsController(delegate: delegate)
        try tapContinue(in: controller)
        XCTAssertEqual(try renderedCells(in: controller).count, 5)
        delegate.defersSiteCredentialAuthentication = true

        // When
        try tapContinue(in: controller)

        // Then
        let cells = try renderedCells(in: controller)
        XCTAssertEqual(cells.count, 4)
        XCTAssertFalse(cells.contains { button(in: $0)?.title(for: .normal) == "Try signing in with your browser instead" })
    }

    func test_site_credentials_controller_when_failure_declines_browser_on_form_then_hides_browser_link() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialFailure = (NSError(domain: "UnexpectedResponse", code: 200), false, nil)
        delegate.siteCredentialFailureOffersBrowserAlternative = true
        delegate.showsBrowserAlternativeOnFormAfterFailure = false
        let controller = try makeSiteCredentialsController(delegate: delegate)

        // When
        try tapContinue(in: controller)

        // Then
        let cells = try renderedCells(in: controller)
        XCTAssertEqual(cells.count, 4)
        XCTAssertEqual(delegate.presentedSiteCredentialFailureCount, 1)
    }

    func test_site_credentials_controller_when_popped_then_cancels_active_authentication() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        let controller = try makeSiteCredentialsController(delegate: delegate, pushedOntoPlaceholderRoot: true)
        delegate.defersSiteCredentialAuthentication = true
        try tapContinue(in: controller)

        // When
        let navigation = try XCTUnwrap(controller.navigationController)
        navigation.popViewController(animated: false)
        navigation.view.layoutIfNeeded()

        // Then
        XCTAssertEqual(delegate.credentialCancellationCount, 1)
    }

    func test_site_credentials_controller_when_ordinary_failure_occurs_then_preserves_manual_handling_configuration() throws {
        // Given
        let inlineDelegate = WordPressAuthenticatorDelegateSpy()
        inlineDelegate.siteCredentialFailure = (
            NSError(domain: "Authentication", code: 401),
            true,
            nil
        )
        let inlineController = try makeSiteCredentialsController(delegate: inlineDelegate, manualErrorHandling: false)

        // When
        try tapContinue(in: inlineController)

        // Then
        let inlineCells = try renderedCells(in: inlineController)
        XCTAssertEqual(
            labelText(in: inlineCells[3]),
            "It looks like this username/password isn't associated with this site."
        )
        XCTAssertEqual(inlineDelegate.presentedSiteCredentialFailureCount, 0)

        // Given
        let manualDelegate = WordPressAuthenticatorDelegateSpy()
        manualDelegate.siteCredentialFailure = (
            NSError(domain: "Authentication", code: 500),
            false,
            nil
        )
        let manualController = try makeSiteCredentialsController(delegate: manualDelegate, manualErrorHandling: true)

        // When
        try tapContinue(in: manualController)

        // Then
        XCTAssertEqual(manualDelegate.presentedSiteCredentialFailureCount, 1)
        XCTAssertEqual(manualDelegate.presentedSiteCredentialFailureOffersBrowserAlternative, false)
        XCTAssertEqual(manualDelegate.presentedSiteCredentialBrowserAlternativeCount, 0)
    }

    func test_site_credentials_controller_when_manual_handling_is_disabled_and_general_failure_occurs_then_shows_existing_error_ui() throws {
        // Given
        let testBundlePath = Bundle(for: LoginViewControllerTests.self).bundlePath
        setenv("PACKAGE_RESOURCE_BUNDLE_PATH", testBundlePath, 1)
        addTeardownBlock { unsetenv("PACKAGE_RESOURCE_BUNDLE_PATH") }
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialFailure = (
            NSError(
                domain: "Authentication",
                code: 500,
                userInfo: [NSLocalizedDescriptionKey: "Server failure"]
            ),
            false,
            nil
        )
        let controller = try makeSiteCredentialsController(delegate: delegate, manualErrorHandling: false)

        // When
        try tapContinue(in: controller)

        // Then
        XCTAssertTrue(controller.navigationController?.presentedViewController is FancyAlertViewController)
        XCTAssertEqual(delegate.presentedSiteCredentialFailureCount, 0)
    }

    func test_site_credentials_controller_when_admin_recovery_has_invalid_credentials_then_returns_to_visible_credentials_error() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialRecoveries = [
            .admin(
                verifiedLoginURL: "https://example.com/normalized-login",
                draftURL: "https://example.com/unverified-admin/",
                error: nil
            )
        ]
        let controller = try makeSiteCredentialsController(delegate: delegate, manualErrorHandling: false)
        try tapContinue(in: controller)
        delegate.siteCredentialFailure = (
            NSError(domain: "Authentication", code: 401),
            true,
            "https://example.com/normalized-login"
        )
        delegate.siteCredentialFailureOffersBrowserAlternative = true

        // When
        try tapContinue(in: controller)

        // Then
        var cells = try renderedCells(in: controller)
        XCTAssertEqual(cells.count, 5)
        XCTAssertEqual((cells[1] as? TextFieldTableViewCell)?.textField.text, "merchant")
        XCTAssertEqual((cells[2] as? TextFieldTableViewCell)?.textField.text, "secret")
        XCTAssertEqual(
            labelText(in: cells[3]),
            "It looks like this username/password isn't associated with this site."
        )

        // When
        delegate.defersSiteCredentialAuthentication = true
        try tapContinue(in: controller)

        // Then
        cells = try renderedCells(in: controller)
        XCTAssertEqual(cells.count, 4)
        let retry = try XCTUnwrap(delegate.siteCredentialAuthenticationRequests.last)
        XCTAssertEqual(retry.loginURL, "https://example.com/normalized-login")
        XCTAssertNil(retry.adminURL)
        XCTAssertNil(retry.endpointUnderVerification)
    }

    func test_site_credentials_controller_when_authentication_succeeds_then_completion_receives_normalized_endpoint_options() throws {
        // Given
        let delegate = WordPressAuthenticatorDelegateSpy()
        delegate.siteCredentialCredentialsToReturn = WordPressOrgCredentials(
            username: "merchant",
            password: "secret",
            xmlrpc: "https://example.com/xmlrpc.php",
            options: [
                "login_url": ["value": "https://example.com/normalized-login"],
                "admin_url": ["value": "https://example.com/normalized-admin/"]
            ]
        )
        var completedCredentials: WordPressOrgCredentials?
        let controller = try makeSiteCredentialsController(delegate: delegate) {
            completedCredentials = $0
        }

        // When
        try tapContinue(in: controller)

        // Then
        let options = try XCTUnwrap(completedCredentials?.options)
        XCTAssertEqual(
            (options["login_url"] as? [String: String])?["value"],
            "https://example.com/normalized-login"
        )
        XCTAssertEqual(
            (options["admin_url"] as? [String: String])?["value"],
            "https://example.com/normalized-admin/"
        )
    }

    func test_site_credentials_controller_when_popped_then_restores_the_site_address_stashed_by_the_wpcom_fallback() throws {
        // Given the WP.com username and password fallback swapped the typed store for the marker
        let delegate = WordPressAuthenticatorDelegateSpy()
        let controller = try makeSiteCredentialsController(delegate: delegate, pushedOntoPlaceholderRoot: true)
        let loginFields = controller.loginFields
        loginFields.siteAddressForEpilogue = "https://example.com"
        loginFields.siteAddress = LoginFields.wpComSiteAddress

        // When the merchant goes back. The layout pass is required: UIKit does not deliver
        // `didMove(toParent:)` from `popViewController` alone.
        let navigationController = try XCTUnwrap(controller.navigationController)
        navigationController.popViewController(animated: false)
        navigationController.view.layoutIfNeeded()

        // Then the screens behind it show the store the merchant typed, not the marker
        XCTAssertEqual(loginFields.siteAddress, "https://example.com")
        XCTAssertEqual(loginFields.siteAddressForEpilogue, "")
    }

    func test_site_credentials_controller_when_covered_by_a_push_then_keeps_the_wpcom_fallback_marker() throws {
        // Given the WP.com username and password fallback swapped the typed store for the marker
        let delegate = WordPressAuthenticatorDelegateSpy()
        let controller = try makeSiteCredentialsController(delegate: delegate, pushedOntoPlaceholderRoot: true)
        let loginFields = controller.loginFields
        loginFields.siteAddressForEpilogue = "https://example.com"
        loginFields.siteAddress = LoginFields.wpComSiteAddress

        // When another screen is pushed on top, as the 2FA step does
        let navigationController = try XCTUnwrap(controller.navigationController)
        navigationController.pushViewController(UIViewController(), animated: false)
        navigationController.view.layoutIfNeeded()

        // Then the marker survives, because `isWPCom` is read at submit time
        XCTAssertEqual(loginFields.siteAddress, LoginFields.wpComSiteAddress)
        XCTAssertEqual(loginFields.siteAddressForEpilogue, "https://example.com")
    }

    func test_site_credentials_controller_when_wpcom_fallback_rejects_credentials_then_shows_message_inline_and_keeps_both_fields() throws {
        // Given the WP.com username and password fallback, and the HTTP 400 WordPress.com returns for a wrong password
        let controller = try makeWPComFallbackController()
        let fields = try textFields(in: controller)
        edit(fields.username, text: "merchant")
        edit(fields.password, text: "wrong-password")
        let backendMessage = "Incorrect username or password."
        let error: WordPressComOAuthError = .endpointError(AuthenticationFailure(apiJSONResponse: [
            "error": "invalid_request" as AnyObject,
            "error_description": backendMessage as AnyObject
        ]))

        // When
        controller.displayRemoteError(error)

        // Then the message is shown on the form instead of the generic error alert, and nothing typed is lost
        let cells = try renderedCells(in: controller)
        XCTAssertTrue(cells.contains { labelText(in: $0) == backendMessage })
        XCTAssertNil(controller.navigationController?.presentedViewController)
        let reloadedFields = try textFields(in: controller)
        XCTAssertEqual(reloadedFields.username.textField.text, "merchant")
        XCTAssertEqual(reloadedFields.password.textField.text, "wrong-password")
        XCTAssertEqual(controller.submitButton?.isEnabled, true)
    }

    func test_site_credentials_controller_when_wpcom_fallback_has_only_a_password_then_keeps_continue_disabled_until_username_is_entered() throws {
        // Given the fallback, whose login fields still hold the email from the magic link screen
        let controller = try makeWPComFallbackController()
        let fields = try textFields(in: controller)

        // When only the password is entered
        edit(fields.password, text: "secret")

        // Then the email is not shown as the username and Continue stays disabled
        XCTAssertEqual(fields.username.textField.text ?? "", "")
        XCTAssertEqual(controller.submitButton?.isEnabled, false)

        // When the username is entered too
        edit(fields.username, text: "merchant")

        // Then Continue is enabled
        XCTAssertEqual(controller.submitButton?.isEnabled, true)
    }

    func test_site_credentials_controller_when_wpcom_fallback_password_is_returned_without_username_then_shows_missing_fields_error() throws {
        // Given the fallback with only a password entered
        let controller = try makeWPComFallbackController()
        let fields = try textFields(in: controller)
        edit(fields.password, text: "secret")

        // When the merchant presses Return in the password field
        _ = controller.textFieldShouldReturn(fields.password.textField)

        // Then the form asks for the username instead of signing in with the email
        let cells = try renderedCells(in: controller)
        XCTAssertTrue(cells.contains { labelText(in: $0) == "Please fill out all the fields" })
        XCTAssertEqual(try textFields(in: controller).username.textField.isEnabled, true)
        XCTAssertEqual(controller.submitButton?.isEnabled, false)
    }
}

private extension LoginViewControllerTests {
    /// - Parameter pushedOntoPlaceholderRoot: when `true` the controller is pushed onto a throwaway
    ///   root instead of being the root itself, so the test can pop it.
    func makeSiteCredentialsController(delegate: WordPressAuthenticatorDelegateSpy,
                                       manualErrorHandling: Bool = true,
                                       pushedOntoPlaceholderRoot: Bool = false,
                                       siteAddress: String = "https://example.com",
                                       username: String = "merchant",
                                       password: String = "secret",
                                       onCompletion: @escaping (WordPressOrgCredentials) -> Void = { _ in }) throws -> SiteCredentialsViewController {
        WordPressAuthenticator.initializeForTesting()
        WordPressAuthenticator.shared.delegate = delegate
        addTeardownBlock { WordPressAuthenticator.shared.delegate = nil }
        let configuration = WordPressAuthenticatorConfiguration(
            wpcomClientId: "a",
            wpcomSecret: "b",
            wpcomScheme: "c",
            wpcomTermsOfServiceURL: try XCTUnwrap(URL(string: "https://w.org")),
            googleLoginClientId: "e",
            googleLoginServerClientId: "f",
            googleLoginScheme: "g",
            userAgent: "h",
            enableManualSiteCredentialLogin: true,
            enableManualErrorHandlingForSiteCredentialLogin: manualErrorHandling
        )
        let controller = try XCTUnwrap(SiteCredentialsViewController.instantiate(from: .siteAddress) { coder in
            SiteCredentialsViewController(
                coder: coder,
                isDismissible: true,
                configuration: configuration,
                onCompletion: onCompletion
            )
        })
        controller.loadViewIfNeeded()
        controller.loginFields.siteAddress = siteAddress
        controller.loginFields.username = username
        controller.loginFields.password = password
        controller.configureSubmitButton(animating: false)
        let navigationController = pushedOntoPlaceholderRoot
            ? UINavigationController(rootViewController: UIViewController())
            : UINavigationController(rootViewController: controller)
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = navigationController
        window.isHidden = false
        retainedWindows.append(window)
        if pushedOntoPlaceholderRoot {
            navigationController.pushViewController(controller, animated: false)
        }
        navigationController.view.layoutIfNeeded()
        return controller
    }

    /// Mirrors the WP.com username fallback, which arrives with the email from the magic link screen.
    func makeWPComFallbackController() throws -> SiteCredentialsViewController {
        try makeSiteCredentialsController(delegate: WordPressAuthenticatorDelegateSpy(),
                                          siteAddress: LoginFields.wpComSiteAddress,
                                          username: "merchant@example.com",
                                          password: "")
    }

    func textFields(in controller: SiteCredentialsViewController) throws -> (username: TextFieldTableViewCell, password: TextFieldTableViewCell) {
        let fields = try renderedCells(in: controller).compactMap { $0 as? TextFieldTableViewCell }
        XCTAssertEqual(fields.count, 2)
        return (try XCTUnwrap(fields.first), try XCTUnwrap(fields.last))
    }

    func renderedCells(in controller: SiteCredentialsViewController) throws -> [UITableViewCell] {
        let tableView: UITableView = try XCTUnwrap(firstSubview(in: controller.view))
        tableView.layoutIfNeeded()
        return (0..<controller.tableView(tableView, numberOfRowsInSection: 0)).map {
            let indexPath = IndexPath(row: $0, section: 0)
            return tableView.cellForRow(at: indexPath) ?? controller.tableView(tableView, cellForRowAt: indexPath)
        }
    }

    func firstSubview<View: UIView>(in view: UIView) -> View? {
        if let view = view as? View { return view }
        for subview in view.subviews {
            if let match: View = firstSubview(in: subview) { return match }
        }
        return nil
    }

    func label(in cell: UITableViewCell) -> UILabel? {
        firstSubview(in: cell.contentView)
    }

    func labelText(in cell: UITableViewCell) -> String? {
        label(in: cell)?.text
    }

    func button(in cell: UITableViewCell) -> UIButton? {
        firstSubview(in: cell.contentView)
    }

    func edit(_ cell: TextFieldTableViewCell, text: String) {
        cell.textField.text = text
        cell.registerTextFieldAction()
    }

    func tapContinue(in controller: SiteCredentialsViewController) throws {
        controller.handleContinueButtonTapped(try XCTUnwrap(controller.submitButton))
    }
}
