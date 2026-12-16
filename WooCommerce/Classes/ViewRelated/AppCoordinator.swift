import Combine
import Experiments
import SafariServices
import UIKit
import WordPressAuthenticator
import Yosemite
import class AutomatticTracks.CrashLogging
import protocol Storage.StorageManagerType
import protocol WooFoundation.Analytics
import protocol WooFoundationCore.CrashLogger
import class PointOfSale.POSRolesStartupCleanup

@MainActor
final class AppCoordinator {
    let tabBarController: MainTabBarController

    private let window: UIWindow
    private let stores: StoresManager
    private let storageManager: StorageManagerType
    private var authenticationManager: Authentication
    private let roleEligibilityUseCase: RoleEligibilityUseCaseProtocol
    private let analytics: Analytics
    private let crashLogging: CrashLogger
    private let loggedOutAppSettings: LoggedOutAppSettingsProtocol
    private let pushNotesManager: PushNotesManager
    private let featureFlagService: FeatureFlagService
    private let switchStoreUseCase: SwitchStoreUseCaseProtocol

    private var storePickerCoordinator: StorePickerCoordinator?
    private var significantChangeBlocker: SignificantChangeConsentBlockingHostingController?
    /// Non-nil while the blocker's presentation is in flight: it re-checks that the blocker made it on screen.
    private var significantChangeBlockerPresentationCheck: Task<Void, Never>?
    private let blockerPresentationRetryDelay: Duration
    private var foregroundConsentRecheckObserver: NSObjectProtocol?
    private var deferredAgeVerificationObserver: NSObjectProtocol?
    private var deferredConsentResponsesObserver: NSObjectProtocol?
    private var authStatesSubscription: AnyCancellable?
    private var localNotificationResponsesSubscription: AnyCancellable?
    private var isLoggedIn: Bool = false
    private let themeInstaller: ThemeInstaller
    private let notificationCenter: NotificationCenter
    private let applicationStateProvider: () -> UIApplication.State
    private let startupPOSCleanup: POSRolesStartupCleanup
    private let userDefaults: UserDefaults
    private let protectedDataAvailableProvider: @MainActor () -> Bool
    private var didCheckStartupPOSCleanup = false

    /// Checks on whether the Apple ID credential is valid when the app is logged in and becomes active.
    ///
    private lazy var appleIDCredentialChecker = AppleIDCredentialChecker()

    /// Handles the age range verification process and corresponding app/UI state behaviour.
    private let ageRangeVerificationCoordinator: AgeRangeVerificationCoordinatorProtocol

    init(window: UIWindow,
         stores: StoresManager = ServiceLocator.stores,
         storageManager: StorageManagerType = ServiceLocator.storageManager,
         authenticationManager: Authentication = ServiceLocator.authenticationManager,
         roleEligibilityUseCase: RoleEligibilityUseCaseProtocol = RoleEligibilityUseCase(),
         analytics: Analytics = ServiceLocator.analytics,
         crashLogging: CrashLogger = ServiceLocator.crashLogging,
         loggedOutAppSettings: LoggedOutAppSettingsProtocol = LoggedOutAppSettings(userDefaults: .standard),
         pushNotesManager: PushNotesManager = ServiceLocator.pushNotesManager,
         featureFlagService: FeatureFlagService = ServiceLocator.featureFlagService,
         switchStoreUseCase: SwitchStoreUseCaseProtocol? = nil,
         themeInstaller: ThemeInstaller = DefaultThemeInstaller(),
         ageRangeVerificationCoordinator: AgeRangeVerificationCoordinatorProtocol = AgeRangeVerificationCoordinator(),
         notificationCenter: NotificationCenter = .default,
         applicationStateProvider: @escaping () -> UIApplication.State = { UIApplication.shared.applicationState },
         startupPOSCleanup: POSRolesStartupCleanup = POSRolesStartupCleanup(),
         userDefaults: UserDefaults = .standard,
         protectedDataAvailableProvider: @escaping @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable },
         blockerPresentationRetryDelay: Duration = Constants.blockerPresentationRetryDelay) {
        self.window = window
        self.tabBarController = {
            let storyboard = UIStoryboard(name: "Main", bundle: nil) // Main is the name of storyboard
            guard let tabBarController = storyboard.instantiateInitialViewController() as? MainTabBarController else {
                fatalError("Cannot load main tab bar controller from Storyboard")
            }
            return tabBarController
        }()
        self.stores = stores
        self.storageManager = storageManager
        self.authenticationManager = authenticationManager
        self.roleEligibilityUseCase = roleEligibilityUseCase
        self.analytics = analytics
        self.crashLogging = crashLogging
        self.loggedOutAppSettings = loggedOutAppSettings
        self.pushNotesManager = pushNotesManager
        self.featureFlagService = featureFlagService
        self.switchStoreUseCase = switchStoreUseCase ?? SwitchStoreUseCase(stores: stores, storageManager: storageManager)
        authenticationManager.setLoggedOutAppSettings(loggedOutAppSettings)
        self.themeInstaller = themeInstaller
        self.ageRangeVerificationCoordinator = ageRangeVerificationCoordinator
        self.notificationCenter = notificationCenter
        self.applicationStateProvider = applicationStateProvider
        self.startupPOSCleanup = startupPOSCleanup
        self.userDefaults = userDefaults
        self.protectedDataAvailableProvider = protectedDataAvailableProvider
        self.blockerPresentationRetryDelay = blockerPresentationRetryDelay

        // Configures authenticator first in case `WordPressAuthenticator` is used in other `AppDelegate` launch events.
        configureAuthenticator()

        schedulePOSSurveyNotificationIfNeeded()
    }

    deinit {
        startupPOSCleanup.cancel()
    }

    func start() {
        // A parent/guardian can answer a significant-change consent question at any time,
        // including long after it was sent — re-evaluate the age gate when an answer arrives.
        // The listener is armed asynchronously; that's fine, the first verification pass is
        // read-only and never depends on it.
        startObservingConsentResponsesWhenActive()

        authStatesSubscription = Publishers.CombineLatest(stores.isLoggedInPublisher, stores.needsDefaultStorePublisher)
            .sink {  [weak self] isLoggedIn, needsDefaultStore in
                guard let self else { return }
                if isLoggedIn {
                    self.startupPOSCleanup.cancel()
                }

                // More details about the UI states: https://github.com/woocommerce/woocommerce-ios/pull/3498
                switch (isLoggedIn, needsDefaultStore) {
                case (false, true):
                    self.cleanUpPOSRolesIfNeeded()
                    // The session can end underneath the consent blocker (e.g. token invalidation);
                    // the login UI replaces the whole hierarchy, so drop the blocker with it.
                    self.cancelDeferredAgeVerification()
                    self.dismissSignificantChangeBlockerIfNeeded(animated: false)
                    // A QR sign-in that fails after approval signs out while its error is on screen.
                    // Replacing the login UI here would remove that error and its Scan again button.
                    if self.authenticationManager.isShowingQRLogin == false {
                        self.displayAuthenticatorWithOnboardingIfNeeded()
                    }
                case (false, false):
                    // This is not an expected auth state. When the user is logged out, we expect the default store will not be set.
                    // Starting the auth flow from this state seems to cause a crash: peaMlT-hY-p2
                    // To get into the expected logged-out state, we can fully deauthenticate before starting the auth flow.
                    DDLogWarn("⚠️ Unexpected authentication state: Unauthenticated user has a default store set.")
                    stores.deauthenticate()
                    self.cancelDeferredAgeVerification()
                    self.dismissSignificantChangeBlockerIfNeeded(animated: false)
                    self.displayAuthenticatorWithOnboardingIfNeeded()
                case (true, true):
                    self.displayLoggedInStateWithoutDefaultStore()
                case (true, false):
                    self.validateRoleEligibility { [self] in
                        self.displayLoggedInUI()
                        let reopensPOS = self.tabBarController.posContainment.afterLaunchReopen { [weak self] in
                            self?.triggerAgeVerification(trigger: .sessionStart)
                        }
                        if !reopensPOS {
                            self.synchronizeAndShowWhatsNew()
                        }
                    }
                }
                self.isLoggedIn = isLoggedIn
            }

        localNotificationResponsesSubscription = pushNotesManager.localNotificationUserResponses.sink { [weak self] response in
            self?.handleLocalNotificationResponse(response)
        }
        updateSitePropertiesIfNeeded()
    }

    private func cleanUpPOSRolesIfNeeded() {
        guard !didCheckStartupPOSCleanup else { return }
        didCheckStartupPOSCleanup = true

        guard protectedDataAvailableProvider(),
              !stores.isAuthenticated,
              stores.needsDefaultStore,
              // Authentication may have been initialized before protected data became available.
              stores.sessionManager.defaultCredentials == nil else {
            return
        }
        startupPOSCleanup.start(userDefaults: userDefaults) { ServiceLocator.crashLogging.logError($0) }
    }
}

private extension AppCoordinator {
    func schedulePOSSurveyNotificationIfNeeded() {
        Task { @MainActor in
            await POSNotificationScheduler(stores: stores).scheduleLocalNotificationIfEligible(for: .currentMerchant)
        }
    }
}

private extension AppCoordinator {
    // Fetch latest site properties and update the default store if anything has changed:
    //
    func updateSitePropertiesIfNeeded() {
        if let siteID = stores.sessionManager.defaultSite?.siteID {
            let action = SiteAction.syncSite(siteID: siteID, completion: { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let site):
                    self.stores.updateDefaultStore(site)
                case .failure(let error):
                    DDLogError("⛔️ Failed to sync default store \(error)")
                }
            })
            stores.dispatch(action)
        }
    }

    func handleLocalNotificationResponse(_ response: UNNotificationResponse) {
        let identifier = response.notification.request.identifier

        let userInfo = response.notification.request.content.userInfo
        guard response.actionIdentifier != UNNotificationDismissActionIdentifier else {
            analytics.track(event: .LocalNotification.dismissed(type: LocalNotification.Scenario.identifierForAnalytics(identifier),
                                                                userInfo: userInfo))
            return
        }

        let posSurveyScenarios = [
            LocalNotification.Scenario.pointOfSalePotentialMerchant.identifier,
            LocalNotification.Scenario.pointOfSaleCurrentMerchant.identifier,
        ]

        if posSurveyScenarios.contains(identifier),
           let surveyURLString = userInfo[LocalNotification.UserInfoKey.surveyURL] as? String,
           let surveyURL = URL(string: surveyURLString) {
            presentSurveyWebView(url: surveyURL)
        }

        analytics.track(event: .LocalNotification.tapped(type: LocalNotification.Scenario.identifierForAnalytics(identifier),
                                                         userInfo: userInfo))
    }

    private func presentSurveyWebView(url: URL) {
        let safariViewController = SFSafariViewController(url: url)
        // POS mode is presented via a UIHostingController as full-screen view on top of the tabBarController, so
        // we have to target the topmost VC if we want to present a web view on top of this when tapping on the local notification.
        if let topmostPresentedViewController = window.topmostPresentedViewController {
            topmostPresentedViewController.present(safariViewController, animated: true)
        } else {
            tabBarController.present(safariViewController, animated: true)
        }
    }
}

// MARK: Theme install
//
private extension AppCoordinator {
    /// Installs themes for newly created store.
    ///
    func installPendingThemeIfNeeded(siteID: Int64) {
        Task {
            do {
                try await themeInstaller.installPendingThemeIfNeeded(siteID: siteID)
            } catch {
                DDLogError("⛔️ AppCoordinator - Error installing pending theme: \(error)")
            }
        }
    }
}

private extension AppCoordinator {

    /// Synchronize announcements and present What's New Screen if needed
    ///
    func synchronizeAndShowWhatsNew() {
        stores.dispatch(AnnouncementsAction.synchronizeAnnouncements(onCompletion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let announcement):
                DDLogInfo("📣 Announcements Synced! AppVersion: \(announcement.appVersionName) | AnnouncementVersion: \(announcement.announcementVersion)")
            case .failure(let error):
                if error as? AnnouncementsError == .announcementNotFound {
                    DDLogInfo("📣 Announcements synced, but nothing received.")
                } else {
                    DDLogError("⛔️ Failed to synchronize announcements: \(error.localizedDescription)")
                }
            }
            self.showWhatsNewIfNeeded()
        }))
    }

    /// Load saved announcement and display it on What's New component if it was not displayed yet
    ///
    func showWhatsNewIfNeeded() {
        stores.dispatch(AnnouncementsAction.loadSavedAnnouncement(onCompletion: { [weak self] result in
            guard let self else { return }
            guard let (announcement, displayed) = try? result.get(), !displayed else {
                return DDLogInfo("📣 There are no announcements to show!")
            }
            ServiceLocator.analytics.track(event: .featureAnnouncementShown(source: .appUpgrade))
            let whatsNewViewController = WhatsNewFactory.whatsNew(announcement) { [weak self] in
                self?.tabBarController.dismiss(animated: true)
            }
            self.tabBarController.present(whatsNewViewController, animated: true, completion: nil)
        }))
    }

    /// Displays the WordPress.com Authentication UI.
    ///
    func displayAuthenticatorWithOnboardingIfNeeded() {
        if canPresentLoginOnboarding() {
            // Sets a placeholder view controller as the window's root view as it is required
            // at the end of app launch.
            setWindowRootViewControllerAndAnimateIfNeeded(.init())
            presentLoginOnboarding { [weak self] in
                guard let self else { return }
                // Only displays the authenticator when dismissing onboarding to allow time for A/B test setup.
                self.displayAuthenticator()
            }
        } else {
            displayAuthenticator()
        }
    }

    /// Configures the WPAuthenticator for usage in both logged-in and logged-out states.
    func configureAuthenticator() {
        if isRunningTests {
            /// This is needed to fix crashes in unit tests.
            /// The authenticator is initialized in AppDelegate when running the app.
            authenticationManager.initialize()
        }
        authenticationManager.setLoggedOutAppSettings(loggedOutAppSettings)
        authenticationManager.displayAuthenticatorIfLoggedOut = { [weak self] in
            guard let self, self.isLoggedIn == false else { return nil }
            guard let loginNavigationController = self.window.rootViewController as? LoginNavigationController else {
                return self.displayAuthenticator() as? LoginNavigationController
            }
            return loginNavigationController
        }
        appleIDCredentialChecker.observeLoggedInStateForAppleIDObservations()
    }

    @discardableResult
    func displayAuthenticator() -> UIViewController {
        let authenticationUI = authenticationManager.authenticationUI()
        setWindowRootViewControllerAndAnimateIfNeeded(authenticationUI) { [weak self] _ in
            guard let self else { return }
            self.tabBarController.removeViewControllers()
        }
        ServiceLocator.analytics.track(.openedLogin)
        return authenticationUI
    }

    /// Determines whether the login onboarding should be shown.
    func canPresentLoginOnboarding() -> Bool {
        // Since we cannot control the user defaults in the simulator where UI tests are run on,
        // login onboarding is not shown in UI tests for now.
        // If we want to add UI tests for the login onboarding, we can add another launch argument
        // so that we can show/hide the onboarding screen consistently.
        let isUITesting: Bool = CommandLine.arguments.contains("-ui_testing")
        guard isUITesting == false else {
            return false
        }

        return loggedOutAppSettings.hasFinishedOnboarding == false
    }

    /// Presents onboarding on top of the authentication UI under certain criteria.
    /// - Parameter onDismiss: invoked when the onboarding is dismissed.
    func presentLoginOnboarding(onDismiss: @escaping () -> Void) {
        let onboardingViewController = LoginOnboardingViewController { [weak self] action in
            guard let self else { return }
            onDismiss()
            self.loggedOutAppSettings.setHasFinishedOnboarding(true)
            self.window.rootViewController?.dismiss(animated: true)

            switch action {
            case .next:
                self.analytics.track(event: .LoginOnboarding.loginOnboardingNextButtonTapped(isFinalPage: true))
            case .skip:
                self.analytics.track(event: .LoginOnboarding.loginOnboardingSkipButtonTapped())
            }
        }
        onboardingViewController.modalPresentationStyle = .fullScreen
        onboardingViewController.modalTransitionStyle = .crossDissolve
        window.rootViewController?.present(onboardingViewController, animated: false)

        analytics.track(event: .LoginOnboarding.loginOnboardingShown())
    }

    /// Displays logged in tab bar UI.
    ///
    func displayLoggedInUI() {
        setWindowRootViewControllerAndAnimateIfNeeded(tabBarController)
    }

    /// If the app is authenticated but there is no default store ID on launch,
    /// check for errors and display store picker if none exists.
    ///
    func displayLoggedInStateWithoutDefaultStore() {
        // The store picker is displayed by `AppCoordinator` on launch (window root uninitialized) and when an
        // in-session store reset occurs (window root is the logged-in tab UI, e.g. after an `unknown_blog`
        // response clears the selected site). In other cases when the app is authenticated but there is no
        // default store ID — such as mid-login — the store picker is shown by the authentication UI instead.
        guard window.rootViewController == nil || window.rootViewController === tabBarController else {
            return
        }

        // Dismiss anything presented on the current root before re-rooting. `tabBarController` is retained
        // for the app's lifetime, so a modal left presented on it during an in-session reset would otherwise
        // reappear when the user returns to it after re-selecting a store.
        window.rootViewController?.dismiss(animated: false)

        /// If authenticating with site credentials only is incomplete,
        /// show the prologue screen to force the user to log in again.
        guard stores.isAuthenticatedWithoutWPCom == false else {
            return displayAuthenticatorWithOnboardingIfNeeded()
        }

        let matcher = ULAccountMatcher(storageManager: storageManager)
        matcher.refreshStoredSites()

        // Show error for the current site URL if exists.
        if let siteURL = loggedOutAppSettings.errorLoginSiteAddress {
            if let authenticationUI = authenticationManager.authenticationUI() as? UINavigationController,
               // A relaunch onto a stored error site is not a login: no `signed_in` fires, so
               // reporting a login step here would inflate the funnel on every cold start.
               let errorController = authenticationManager.errorViewController(for: siteURL,
                                                                               with: matcher,
                                                                               credentials: nil,
                                                                               reportsLoginStep: false,
                                                                               navigationController: authenticationUI,
                                                                               onStorePickerDismiss: {}) {
                window.rootViewController = authenticationUI
                // don't let user navigate back to the login screen unless they tap log out.
                errorController.navigationItem.hidesBackButton = true
                authenticationUI.show(errorController, sender: nil)
                return
            }
        }

        // All good, show store picker
        let navigationController = WooNavigationController()
        setWindowRootViewControllerAndAnimateIfNeeded(navigationController)
        DDLogInfo("💬 Authenticated user does not have a Woo store selected — launching store picker.")
        storePickerCoordinator = StorePickerCoordinator(navigationController, config: .standard)
        storePickerCoordinator?.start()
        storePickerCoordinator?.onDismiss = { [weak self] in
            guard let self else { return }
            if self.isLoggedIn == false {
                self.displayAuthenticatorWithOnboardingIfNeeded()
            }
        }
    }

    /// Displays the role error page as the root view.
    ///
    func displayRoleErrorUI(for siteID: Int64, errorInfo: StorageEligibilityErrorInfo) {
        let errorViewModel = RoleErrorViewModel(siteID: siteID, title: errorInfo.name, subtitle: errorInfo.humanizedRoles)
        let errorViewController = RoleErrorViewController(viewModel: errorViewModel)

        // when the retry is successful, resume the intention to display the main tab bar.
        errorViewModel.onSuccess = {
            self.displayLoggedInUI()
        }

        errorViewModel.onDeauthenticationRequest = {
            self.stores.deauthenticate()
        }

        // this needs to be wrapped within a navigation controller to properly show the right bar button for Help.
        setWindowRootViewControllerAndAnimateIfNeeded(WooNavigationController(rootViewController: errorViewController))
        ServiceLocator.analytics.track(event: .Login.insufficientRole(currentRoles: errorInfo.roles))
    }

    /// Synchronously check if there's any `EligibilityErrorInfo` stored locally. If there is, then let's show the role error UI instead.
    ///
    /// Note: this method should be *only* be called in authenticated state, and defaultStoreID exists.
    /// otherwise, this may indicate an implementation error.
    ///
    /// - Parameter onSuccess: Closure to be called when the user is eligible.
    ///
    func validateRoleEligibility(onSuccess: @escaping () -> Void) {
        guard stores.isAuthenticated, let storeID = stores.sessionManager.defaultStoreID else {
            return
        }

        let action = AppSettingsAction.loadEligibilityErrorInfo { [weak self] result in
            guard let self else { return }

            // if the previous role check indicates that the user is ineligible, let's show the error message.
            if let errorInfo = try? result.get() {
                self.displayRoleErrorUI(for: storeID, errorInfo: errorInfo)
                return
            }

            // Even if the previous check was successful, we need to check if the user is still eligible *now*.
            // The latest eligibility status will be fetched asynchronously.
            self.roleEligibilityUseCase.checkEligibility(for: storeID) { result in
                // we only care about the insufficientRole error, because that indicates that the user is no longer eligible.
                // in this case, we'll forcefully show the role error page.
                if let error = result.failure, case let .insufficientRole(errorInfo) = error {
                    self.displayRoleErrorUI(for: storeID, errorInfo: errorInfo)
                }
            }

            onSuccess()
        }
        stores.dispatch(action)
    }
}

private extension AppCoordinator {
    /// Sets the app window's root view controller, with animation only if the root view controller is previously non-nil.
    /// - Parameters:
    ///   - rootViewController: view controller to be set as the window's root view controller.
    ///   - onCompletion: called after the root view controller is set after animation if needed.
    ///                   The boolean value indicates whether or not the animations actually finished before the completion handler was called.
    func setWindowRootViewControllerAndAnimateIfNeeded(_ rootViewController: UIViewController, onCompletion: @escaping (Bool) -> Void = { _ in }) {
        // Animates window transition only if the root view controller is non-nil originally.
        let shouldAnimate = window.rootViewController != nil
        window.rootViewController = rootViewController
        if shouldAnimate {
            UIView.transition(with: window, duration: Constants.animationDuration, options: .transitionCrossDissolve, animations: {}, completion: onCompletion)
        } else {
            onCompletion(false)
        }
    }
}

private extension AppCoordinator {
    func triggerAgeVerification(trigger: AgeVerificationTrigger, onAllowed: @escaping () -> Void = { }) {
        // The Declared Age Range calls go through a system XPC connection, and the FamilyCircleUI
        // crash (WOOMOB-3608) is observed on launches the user never sees (prewarm, background
        // refresh, push wake). Only verify while active.
        guard applicationStateProvider() == .active else {
            deferAgeVerificationUntilActive(trigger: trigger, onAllowed: onAllowed)
            return
        }

        ageRangeVerificationCoordinator.triggerAgeVerificationIfNeeded(
            hostingWindow: window,
            trigger: trigger
        ) { [weak self] appAccessDecision, result in
            guard let self else { return }
            switch appAccessDecision {
            case .allow:
                // Only an authoritative outcome clears the consent blocker: the user is eligible,
                // or the gate no longer applies at all. Transient fail-open results (SDK hiccup,
                // invalid UI state — e.g. while the blocker itself is mid-presentation) must not
                // tear it down.
                switch result {
                case .eligible, .ineligibleForAgeFeatures:
                    self.dismissSignificantChangeBlockerIfNeeded()
                case .ineligible, .declinedSharing, .invalidUIState, .sdkError, .unknown:
                    break
                }
                onAllowed()
            case .allowConsentGranted:
                // The parent/guardian approved. If the wall is up, say so and let the user
                // dismiss it with Continue — a wall that silently vanishes reads as a glitch.
                // With no wall (a cached grant on a fresh launch) nothing was blocking.
                if isSignificantChangeBlockerUp {
                    self.presentSignificantChangeBlocker(context: .approvalGranted)
                }
                onAllowed()
            case .denyAndLogout:
                self.forceLogoutAndShowAgeAlert()
            case .restrictConsentRequired:
                self.presentSignificantChangeBlocker(context: .approvalNeeded)
            case .restrictPendingConsent:
                self.presentSignificantChangeBlocker(context: .pendingApproval)
            case .restrictDeniedConsent:
                self.presentSignificantChangeBlocker(context: .approvalDenied)
            }
        }
    }

    /// Presents (or updates) the recoverable blocking screen for the significant-change
    /// consent flow. No logout: the user keeps their session and explicitly sends the
    /// approval request, re-checks, or re-asks.
    func presentSignificantChangeBlocker(context: SignificantChangeBlockingContext) {
        let action: @MainActor () -> Void = { [weak self] in
            self?.handleSignificantChangeBlockerAction(for: context)
        }
        let contactSupport: @MainActor () -> Void = { [weak self] in
            self?.presentSupportFromSignificantChangeBlocker()
        }
        // Only a declared change has its own Approval Needed copy.
        let detailMessage: String? = context == .approvalNeeded
            ? CurrentSignificantChange.activeDeclaration()?.blockerMessage
            : nil
        // Reuse the blocker only while it's on screen or its presentation is in flight. A stale
        // reference — the presentation was refused, or the root was swapped underneath it —
        // must be presented afresh, otherwise the user is silently let through.
        if let blocker = significantChangeBlocker, isSignificantChangeBlockerUp {
            // A re-check that lands on the same screen isn't a new dialog. An in-flight
            // presentation reports whatever context is on screen once it completes.
            if blocker.context != context, blocker.presentingViewController != nil, blocker.isBeingPresented == false {
                analytics.track(event: .AgeVerification.dialogShown(for: context))
            }
            blocker.update(context: context, detailMessage: detailMessage, onAction: action, onContactSupport: contactSupport)
            return
        }
        let blocker = SignificantChangeConsentBlockingHostingController(
            context: context,
            detailMessage: detailMessage,
            onAction: action,
            onContactSupport: contactSupport
        )
        significantChangeBlocker = blocker
        startForegroundConsentRecheck()
        presentSignificantChangeBlocker(blocker, attempt: 1)
    }

    /// The wall counts as up while it's on screen or its presentation is still in flight.
    var isSignificantChangeBlockerUp: Bool {
        guard let blocker = significantChangeBlocker else { return false }
        return blocker.presentingViewController != nil || significantChangeBlockerPresentationCheck != nil
    }

    /// Presents on the deepest controller that is on screen and not going away. Right after the
    /// Declared Age Range check, the topmost controller is Apple's host sheet mid-dismissal, and
    /// a presentation on it is refused; anchored below it, UIKit queues the presentation behind
    /// the dismissal instead. `dialog_shown` is tracked once the wall is actually on screen, and
    /// a presentation that was still refused is retried a few times before giving up.
    /// `attempt` counts `present` calls only: waiting for a busy presenter is not an attempt.
    func presentSignificantChangeBlocker(_ blocker: SignificantChangeConsentBlockingHostingController, attempt: Int) {
        guard significantChangeBlocker === blocker else { return }
        guard let presenter = window.topmostVisiblePresenter else {
            DDLogWarn("Failed to obtain view controller to present the significant change blocker.")
            scheduleSignificantChangeBlockerPresentationCheck(for: blocker, nextAttempt: attempt)
            return
        }
        // On a retry, a presenter still mid-transition has the earlier request queued behind it, and
        // presenting again would present an active controller. Wait for the transition to end instead.
        if attempt > 1, presenter.presentedViewController?.transitionCoordinator != nil {
            DDLogInfo("Significant change blocker presentation is still queued behind a transition; waiting.")
            scheduleSignificantChangeBlockerPresentationCheck(for: blocker, nextAttempt: attempt)
            return
        }
        presenter.present(blocker, animated: true) { [weak self] in
            guard let self, self.significantChangeBlocker === blocker else {
                // Dismissed while the presentation was still queued: take the orphan down,
                // otherwise an unowned modal wall stays up for good.
                blocker.presentingViewController?.dismiss(animated: false)
                return
            }
            self.significantChangeBlockerPresentationCheck?.cancel()
            self.significantChangeBlockerPresentationCheck = nil
            self.analytics.track(event: .AgeVerification.dialogShown(for: blocker.context))
        }
        scheduleSignificantChangeBlockerPresentationCheck(for: blocker, nextAttempt: attempt + 1)
    }

    /// Re-checks after a delay that the blocker reached the screen; if not, presents it again as `nextAttempt`.
    func scheduleSignificantChangeBlockerPresentationCheck(for blocker: SignificantChangeConsentBlockingHostingController, nextAttempt: Int) {
        let delay = blockerPresentationRetryDelay
        significantChangeBlockerPresentationCheck = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard Task.isCancelled == false, let self, self.significantChangeBlocker === blocker else { return }
            self.significantChangeBlockerPresentationCheck = nil
            guard blocker.presentingViewController == nil, blocker.viewIfLoaded?.window == nil else { return }
            guard nextAttempt <= Constants.maxBlockerPresentationAttempts else {
                DDLogError("Significant change blocker could not be presented after \(nextAttempt - 1) attempts.")
                self.crashLogging.logMessage(
                    "Significant change consent blocker could not be presented",
                    properties: ["attempts": nextAttempt - 1, "context": "\(blocker.context)"],
                    level: .error
                )
                return
            }
            DDLogWarn("Significant change blocker is not on screen; presenting again (attempt \(nextAttempt)).")
            self.presentSignificantChangeBlocker(blocker, attempt: nextAttempt)
        }
    }

    func handleSignificantChangeBlockerAction(for context: SignificantChangeBlockingContext) {
        analytics.track(event: .AgeVerification.action(for: context))
        switch context {
        case .approvalNeeded, .approvalDenied:
            // The user explicitly sends (or re-sends) the approval request,
            // then the gate re-evaluates with the outcome.
            Task { @MainActor in
                let state = await ageRangeVerificationCoordinator.requestSignificantChangeConsent(hostingWindow: window)
                guard state != .notAvailable else {
                    // The system can't take the question (unsupported OS, account not eligible
                    // for asks, or the send failed). Policy is to fail open rather than wall the
                    // user behind a button that can't do anything. Nothing is persisted, so the
                    // gate re-evaluates on the next launch.
                    DDLogWarn("Significant change consent request unavailable; allowing access.")
                    dismissSignificantChangeBlockerIfNeeded()
                    return
                }
                triggerAgeVerification(trigger: .wallAction)
            }
        case .pendingApproval:
            triggerAgeVerification(trigger: .wallAction)
        case .approvalGranted:
            dismissSignificantChangeBlockerIfNeeded()
        }
    }

    /// Opens Help & Support on top of the wall. The wall is never dismissed for this, so closing
    /// support lands back on it with the same context. Ignored while the wall already presents
    /// something (the system consent sheet, or support itself).
    func presentSupportFromSignificantChangeBlocker() {
        guard let blocker = significantChangeBlocker, blocker.presentedViewController == nil else { return }
        analytics.track(event: .AgeVerification.contactSupportTapped(for: blocker.context))
        authenticationManager.presentSupport(from: blocker, sourceTag: .ageRestriction, siteURL: nil)
    }

    func dismissSignificantChangeBlockerIfNeeded(animated: Bool = true) {
        guard let blocker = significantChangeBlocker else { return }
        significantChangeBlocker = nil
        significantChangeBlockerPresentationCheck?.cancel()
        significantChangeBlockerPresentationCheck = nil
        stopForegroundConsentRecheck()
        // Dismiss through the presenter so anything on top of the wall (e.g. Help & Support) goes with it.
        (blocker.presentingViewController ?? blocker).dismiss(animated: animated)
    }

    /// Runs the verification on the next `didBecomeActive`. Only the latest trigger is kept:
    /// one pass after activation covers every trigger that arrived while not active.
    func deferAgeVerificationUntilActive(trigger: AgeVerificationTrigger, onAllowed: @escaping () -> Void) {
        cancelDeferredAgeVerification()
        deferredAgeVerificationObserver = notificationCenter.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.cancelDeferredAgeVerification()
            guard self.isLoggedIn else { return }
            self.triggerAgeVerification(trigger: trigger, onAllowed: onAllowed)
        }
    }

    func cancelDeferredAgeVerification() {
        tabBarController.posContainment.discardLaunchWork()
        if let observer = deferredAgeVerificationObserver {
            notificationCenter.removeObserver(observer)
            deferredAgeVerificationObserver = nil
        }
    }

    /// The response listener also talks to the system over XPC, so it is armed on the same
    /// terms as the verification: now if the app is active, otherwise on the next `didBecomeActive`.
    func startObservingConsentResponsesWhenActive() {
        guard applicationStateProvider() == .active else {
            deferredConsentResponsesObserver = notificationCenter.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                if let observer = self.deferredConsentResponsesObserver {
                    self.notificationCenter.removeObserver(observer)
                    self.deferredConsentResponsesObserver = nil
                }
                self.startObservingConsentResponses()
            }
            return
        }
        startObservingConsentResponses()
    }

    func startObservingConsentResponses() {
        ageRangeVerificationCoordinator.startObservingConsentResponses { [weak self] in
            // When logged out the outcome is already persisted; the next login's check picks it up.
            guard let self, self.isLoggedIn else { return }
            self.triggerAgeVerification(trigger: .consentResolution)
        }
    }

    /// While the blocker is up, re-check on every foreground: the parent may have
    /// answered the request (e.g. via Messages) while the app was in the background.
    func startForegroundConsentRecheck() {
        guard foregroundConsentRecheckObserver == nil else { return }
        foregroundConsentRecheckObserver = notificationCenter.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.triggerAgeVerification(trigger: .foregroundRecheck)
        }
    }

    func stopForegroundConsentRecheck() {
        if let observer = foregroundConsentRecheckObserver {
            notificationCenter.removeObserver(observer)
            foregroundConsentRecheckObserver = nil
        }
    }

    /// Centralized flow to log out and present the login/onboarding UI.
    func forceLogoutAndReturnToLogin() {
        stores.deauthenticate()
        displayAuthenticatorWithOnboardingIfNeeded()
    }

    func forceLogoutAndShowAgeAlert() {
        // Tracked before logout so the event is attributed to the restricted session, like the check itself.
        analytics.track(event: .AgeVerification.dialogShown(screen: .underageAlert))
        forceLogoutAndReturnToLogin()

        DispatchQueue.main.async { [weak self] in
            guard
                let self,
                let presenter = self.window.topmostPresentedViewController
            else { return }
            let alert = UIAlertController(
                title: Localization.AgeVerificationAlert.title,
                message: String(
                    format: Localization.AgeVerificationAlert.message,
                    AgeRangeVerificationCoordinator.Constants.minimumTOSRequiredAge
                ),
                preferredStyle: .alert
            )
            alert.addAction(
                UIAlertAction(
                    title: Localization.AgeVerificationAlert.contactSupportButton,
                    style: .default
                ) { [weak self, weak presenter] _ in
                    self?.presentSupportFromUnderageAlert(from: presenter)
                }
            )
            let confirmation = UIAlertAction(
                title: Localization.AgeVerificationAlert.confirmationButton,
                style: .default,
                handler: nil
            )
            alert.addAction(confirmation)
            alert.preferredAction = confirmation
            presenter.present(alert, animated: true)
        }
    }

    /// Opens Help & Support over the logged-out UI, the same path the login screens' Help button uses.
    /// The session is already gone, so closing support lands back on the login prologue.
    /// - Parameter presenter: the view controller the alert was shown on; the alert itself is dismissed by the time its handler runs.
    func presentSupportFromUnderageAlert(from presenter: UIViewController?) {
        analytics.track(event: .AgeVerification.contactSupportTapped(screen: .underageAlert))
        guard let presenter else {
            DDLogWarn("Failed to obtain view controller to present Help & Support from the underage alert.")
            return
        }
        authenticationManager.presentSupport(from: presenter, sourceTag: .ageRestriction, siteURL: nil)
    }
}

private extension AppCoordinator {
    enum Constants {
        static let animationDuration = TimeInterval(0.3)
        static let blockerPresentationRetryDelay: Duration = .seconds(1)
        static let maxBlockerPresentationAttempts = 5
    }

    enum Localization {
        enum AgeVerificationAlert {
            static let title = NSLocalizedString(
                "appCoordinator.ineligibleAgeRangeAlert.title",
                value: "Access Restricted",
                comment: "Alert title displayed when user identified as underage and taken to force logout."
            )

            static let message = NSLocalizedString(
                "appCoordinator.ineligibleAgeRangeAlert.message",
                value: "Your Apple account age is below the minimum required for this app (%1d+).",
                comment: "Alert message displayed when user identified as underage and taken to force logout." +
                "The %1d placeholder is the minimum required age."
            )

            static let confirmationButton = NSLocalizedString(
                "appCoordinator.ineligibleAgeRangeAlert.confirmationButton",
                value: "Got it",
                comment: "Alert confirmation button displayed when user identified as underage and taken to force logout."
            )

            static let contactSupportButton = NSLocalizedString(
                "appCoordinator.ineligibleAgeRangeAlert.contactSupportButton",
                value: "Contact Support",
                comment: "Alert button that opens Help & Support, displayed when user identified as underage and taken to force logout."
            )
        }

        enum StoreReadyAlert {
            static let title = NSLocalizedString("appCoordinator.storeReadyAlert.title",
                                                 value: "Your new store is ready.",
                                                 comment: "Title of the alert to ask confirmation to switch to the newly created store.")
            static let message = NSLocalizedString("appCoordinator.storeReadyAlert.message",
                                                   value: "Do you want to start managing it now?",
                                                   comment: "Message of the alert to ask confirmation to switch to the newly created store.")
            static let switchStoreButton = NSLocalizedString("appCoordinator.storeReadyAlert.switchStoreButton",
                                                             value: "Switch Store",
                                                             comment: "Button to switch to the new store.")
            static let cancelButton = NSLocalizedString("appCoordinator.storeReadyAlert.cancelButton",
                                                        value: "Cancel",
                                                        comment: "Button to dismiss the alert asking for confirmation to switch store.")
        }
    }
}
