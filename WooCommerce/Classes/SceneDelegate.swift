import UIKit
import class WidgetKit.WidgetCenter

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    // MARK: - Properties
    var window: UIWindow?
    private(set) var appCoordinator: AppCoordinator?
    var universalLinkRouter: UniversalLinkRouter?
    private var externalKeyboardHintObserver: ExternalKeyboardHintEventObserver?
    var tabBarController: MainTabBarController? { appCoordinator?.tabBarController }

    // MARK: - Scene lifecycle
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = OverlayKeepingWindow(windowScene: windowScene)
        if ProcessConfiguration.shouldDisableAnimations {
            // AppDelegate runs before the scene creates its window, so configure Core Animation here for UI-test quiescence.
            window.layer.speed = 100
        }
        window.makeKeyAndVisible()
        self.window = window

        let coordinator = AppCoordinator(window: window)
        self.appCoordinator = coordinator
        coordinator.start()

        // Scene-scoped initializations that need UI
        setupNoticePresenter()
        setupUniversalLinkRouter()
        setupExternalKeyboardHint(window: window)

        // Cold-start deep links / activities
        if let urlContext = connectionOptions.urlContexts.first {
            self.scene(scene, openURLContexts: [urlContext])
        }
        if let activity = connectionOptions.userActivities.first {
            self.scene(scene, continue: activity)
        }

        // Cold-start quick action
        if let shortcut = connectionOptions.shortcutItem {
            handle(shortcutItem: shortcut, completion: nil)
        }

        // Take advantage of a bug in UIAlertController to style all UIAlertControllers with WC color
        UIApplication.wooKeyWindow?.tintColor = .primary
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        // Restart any tasks that were paused (or not yet started) while the application was inactive.
        // If the application was previously in the background, optionally refresh the user interface.
        AppDelegate.shared.requirementsChecker.checkEligibilityForDefaultStore()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        // Simulate push notification for capturing snapshot.
        // This is supposed to be called only by the WooCommerceScreenshots target.
        if ProcessConfiguration.shouldSimulatePushNotification {
            let content = UNMutableNotificationContent()
            content.title = NSLocalizedString(
                "You have a new order! 🎉",
                comment: "Title for the mocked order notification needed for the AppStore listing screenshot"
            )
            content.body = NSLocalizedString(
                "New order for $13.98 on Your WooCommerce Store",
                comment: "Message for the mocked order notification needed for the AppStore listing screenshot. " +
                "'Your WooCommerce Store' is the name of the mocked store."
            )

            // show this notification seconds from now
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)

            // choose a random identifier
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger)

            // add our notification request
            UNUserNotificationCenter.current().add(request)
        }
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        externalKeyboardHintObserver?.stop()
        externalKeyboardHintObserver = nil
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        // Cache onboarding state to speed IPP process, then silently connect to Tap to Pay if previously connected, to speed up IPP
        AppDelegate.shared.refreshCardPresentPaymentsOnboardingIfNeeded()

        // Heartbeat for Woo push tokens: stores not re-registered within the last day are registered again.
        Task { @MainActor in
            await ServiceLocator.pushNotesManager.refreshWooPushRegistrationsIfNeeded()
        }

        // Also runs on cold launch: UIKit calls this for a newly connected scene too.
        Task { @MainActor in
            await refreshRemoteConfig()
        }
        Task { @MainActor in
            await refreshFeatureFlags()
        }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        // Don't track startup waiting time if app is backgrounded before everything is loaded
        AppDelegate.shared.cancelStartupWaitingTimeTracker()

        // Schedule the background app refresh when sending the app to the background.
        // The OS is in charge of determining when these tasks will run based on app usage patterns.
        AppDelegate.shared.appRefreshHandler.scheduleAppRefresh()
    }

    private func refreshRemoteConfig() async {
        guard let failure = await ServiceLocator.remoteConfigService.refresh() else {
            return
        }
        DDLogInfo("Remote config fetch failed: \(failure)")
        guard let event = WooAnalyticsEvent.RemoteConfig.fetchFailed(failure) else {
            return
        }
        ServiceLocator.analytics.track(event: event)
    }

    private func refreshFeatureFlags() async {
        guard let failure = await ServiceLocator.fetchedFeatureFlagService.refresh() else {
            return
        }
        DDLogInfo("Feature flags fetch failed: \(failure)")
        guard let event = WooAnalyticsEvent.RemoteConfig.fetchFailed(failure, statName: .featureFlagsFetchFailed) else {
            return
        }
        ServiceLocator.analytics.track(event: event)
    }

    // MARK: - URL / Activity Handling
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard !POSContainment.blocksExternalRoutes, let url = URLContexts.first?.url else { return }
        if let universalLinkRouter, universalLinkRouter.canHandle(url: url) {
            universalLinkRouter.handle(url: url)
            return
        }
        if let rootVC = window?.rootViewController, !POSContainment.blocksUnconfirmedRoutes {
            Task { @MainActor in
                _ = await AppDelegate.shared.handleAuthenticationUrl(url, options: [:], rootViewController: rootVC)
            }
        }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard !POSContainment.blocksExternalRoutes else { return }
        if userActivity.activityType == NSUserActivityTypeBrowsingWeb {
            handleWebActivity(userActivity)
        }

        SpotlightManager.handleUserActivity(userActivity)
        trackWidgetTappedIfNeeded(userActivity: userActivity)
    }


    private func handleWebActivity(_ activity: NSUserActivity) {
        guard let linkURL = activity.webpageURL else { return }
        universalLinkRouter?.handle(url: linkURL)
    }

    // MARK: - Home Screen Quick Actions
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        handle(shortcutItem: shortcutItem, completion: completionHandler)
    }

    private func handle(shortcutItem: UIApplicationShortcutItem, completion: ((Bool) -> Void)?) {
        guard let quickAction = QuickAction(rawValue: shortcutItem.type),
              let tabBarController, !POSContainment.blocksExternalRoutes else {
            completion?(false)
            return
        }
        switch quickAction {
        case .addProduct:
            MainTabBarController.presentAddProductFlow()
            completion?(true)
        case .addOrder:
            tabBarController.navigate(to: OrdersDestination.createOrder)
            completion?(true)
        case .openOrders:
            tabBarController.navigate(to: OrdersDestination.orderList)
            completion?(true)
        case .collectPayment:
            tabBarController.navigate(to: OrdersDestination.createOrder)
            completion?(true)
        }
    }

    // MARK: - Routers & Presenters
    private func setupNoticePresenter() {
        var noticePresenter = ServiceLocator.noticePresenter
        noticePresenter.presentingViewController = tabBarController
    }

    private func setupUniversalLinkRouter() {
        guard let tabBarController else { return }
        universalLinkRouter = UniversalLinkRouter.defaultUniversalLinkRouter(tabBarController: tabBarController)
    }

    private func setupExternalKeyboardHint(window: OverlayKeepingWindow) {
        // iPad has system controls to show the on-screen keyboard with a keyboard connected; iPhone doesn't.
        // The simulator counts the Mac keyboard as connected, so the button would get in the way of tests and screenshots.
        let isAutomatedRun = NSClassFromString("XCTestCase") != nil
            || CommandLine.arguments.contains("-ui_testing")
            || ProcessConfiguration.shouldUseScreenshotsNetworkLayer
        guard UIDevice.current.userInterfaceIdiom == .phone, !isAutomatedRun else { return }

        let model = ExternalKeyboardHintModel(isVoiceOverRunning: { UIAccessibility.isVoiceOverRunning },
                                              announceHint: {
            UIAccessibility.post(notification: .announcement, argument: ExternalKeyboardHintView.voiceOverAnnouncement)
        })
        // On iPhone the window fills the screen, whose coordinates the keyboard frame is reported in.
        let observer = ExternalKeyboardHintEventObserver(model: model, screenBounds: { [weak window] in
            window?.bounds ?? .zero
        })
        observer.start()
        externalKeyboardHintObserver = observer
        window.overlayView = ExternalKeyboardHintOverlayView(model: model)
    }

    // MARK: - Analytics & Widgets

    /// Tracks if the application was opened via a widget tap.
    ///
    func trackWidgetTappedIfNeeded(userActivity: NSUserActivity) {
        switch userActivity.activityType {
        case WooConstants.storeInfoWidgetKind:
            let widgetFamily = userActivity.userInfo?[WidgetCenter.UserInfoKey.family] as? String
            ServiceLocator.analytics.track(event: .Widgets.widgetTapped(name: .todayStats, family: widgetFamily))
        case WooConstants.storeTrendsWidgetKind:
            let widgetFamily = userActivity.userInfo?[WidgetCenter.UserInfoKey.family] as? String
            ServiceLocator.analytics.track(event: .Widgets.widgetTapped(name: .trends, family: widgetFamily))
        case WooConstants.appLinkWidgetKind:
            ServiceLocator.analytics.track(event: .Widgets.widgetTapped(name: .appLink))
        default:
            break
        }
    }
}
