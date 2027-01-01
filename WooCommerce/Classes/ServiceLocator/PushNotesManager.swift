import Combine
import Foundation
import UIKit
import Yosemite

@MainActor
protocol PushNotesManager {

    /// Temporarily suppresses the foreground new-order notice for a payment collected in this app.
    func suppressNewOrderNotice(for order: Order)

    /// An observable that emits values when the Remote Notifications are received while the app is
    /// in the foreground.
    ///
    var foregroundNotifications: AnyPublisher<PushNotification, Never> { get }

    /// An observable that emits values when the user taps to view the in-app notification while the app is
    /// in the foreground.
    ///
    var foregroundNotificationsToView: AnyPublisher<PushNotification, Never> { get }

    /// An observable that emits values when a Remote Notification is received while the app is
    /// in inactive.
    ///
    var inactiveNotifications: AnyPublisher<PushNotification, Never> { get }

    /// An observable that emits values when a Remote Notification is received while the app is
    /// in the background.
    ///
    var backgroundNotifications: AnyPublisher<PushNotification, Never> { get }

    /// An observable that emits values when a local notification response is received.
    ///
    var localNotificationUserResponses: AnyPublisher<UNNotificationResponse, Never> { get }

    /// WordPress.com Device Identifier
    ///
    var deviceID: String? { get }

    /// Apple's Push Notification device token, as last received from APNs.
    ///
    /// `nil` means the app holds no current token — never obtained, cleared on unregistration, or APNs
    /// registration failed — any of which blocks both push systems.
    ///
    var deviceToken: String? { get }

    /// Self-driven push notification token ID
    ///
    var wooPushNotificationToken: String? { get }

    /// Self-driven push notification token ID of the given site.
    ///
    func wooPushTokenID(for siteID: Int64) -> Int64?

    /// Site IDs registered for Woo Push Notifications.
    ///
    var siteIDsRegisteredForWooPNs: [Int64] { get }

    /// Publisher for site IDs registered for Woo Push Notifications.
    ///
    var siteIDsRegisteredForWooPNsPublisher: AnyPublisher<[Int64], Never> { get }

    /// Indicates whether the registered site IDs value exists in storage.
    ///
    var hasStoredSiteIDsRegisteredForWooPNs: Bool { get }

    /// Unmarks a site as registered for Woo Push Notifications.
    ///
    func unmarkSiteAsRegisteredForWooPNs(_ siteID: Int64)

    /// Resets the Badge Count.
    ///
    func resetBadgeCount(type: Note.Kind)

    /// Resets the Badge Count for all stores.
    ///
    func resetBadgeCountForAllStores(onCompletion: @escaping () -> Void)

    /// Reloads the Badge Count for the site.
    ///
    func reloadBadgeCount()

    /// Registers for remote notifications, requests authorization, waits for the device token,
    /// and sends it to the push-tokens endpoint.
    /// - Note: This must run on the main actor since the registration flow dispatches actions
    ///   that assert main-thread execution.
    /// - Returns: The token ID on success.
    /// - Throws: If any step in the registration pipeline fails.
    func registerDeviceAndWaitForTokenAcceptance() async throws -> Int64

    /// Registers a specific site for self-driven push notifications when it is not already registered and its next check is due.
    /// - Parameter siteID: The site ID to register.
    /// - Throws: If registration fails or device token is not available.
    func registerSiteForSelfDrivenPushNotifications(_ siteID: Int64) async throws

    /// Re-registers the device token with every visible store whose next check is due. Makes no requests otherwise.
    func refreshWooPushRegistrationsIfNeeded() async

    /// Registers the Application for Remote Notifications.
    ///
    func registerForRemoteNotifications()

    /// Unregisters the Application from WordPress.com Push Notifications Service.
    /// - Parameter onCompletion: Closure to be executed on completion.
    ///
    func unregisterForRemoteNotifications(onCompletion: @escaping () -> Void)

    /// Requests Authorization to receive Push Notifications, *only* when the current Status is not determined.
    ///
    /// - Parameter includesProvisionalAuth: A boolean that indicates whether to request provisional authorization in order to send trial notifications.
    /// - Parameter onCompletion: Closure to be executed on completion. Receives a Boolean indicating if we've got Push Permission.
    ///
    func ensureAuthorizationIsRequested(includesProvisionalAuth: Bool, onCompletion: (@MainActor @Sendable (Bool) -> Void)?)

    /// Handles Push Notifications Registration Errors. This method unregisters the current device from the WordPress.com
    /// Push Service.
    ///
    /// - Parameter error: Error received after attempting to register for Push Notifications.
    ///
    func registrationDidFail(with error: Error)

    /// Registers the Device Token agains WordPress.com backend, if there's a default account.
    ///
    /// - Parameters:
    ///     - tokenData: APNS's Token Data
    ///
    func registerDeviceToken(with tokenData: Data)

    /// Handles a remote push notification payload when the app is in the background.
    /// - Parameter userInfo: Push notification payload.
    /// - Returns: The result of background sync of notifications.
    func handleRemoteNotificationInTheBackground(userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult

    /// Handles user's response to a local or remote notification.
    /// - Parameter response: The user's response to a notification.
    func handleUserResponseToNotification(_ response: UNNotificationResponse) async

    /// Handles a local or remote notification when the app is in the foreground.
    ///
    /// - Parameter notification: The local or remote notification received in the app.
    /// - Returns: How the notification is displayed in the foreground.
    func handleNotificationInTheForeground(_ notification: UNNotification) async -> UNNotificationPresentationOptions

    /// Requests a local notification to be scheduled under a given trigger.
    /// - Parameters:
    ///   - notification: the notification content.
    ///   - trigger: if nil, the local notification is delivered immediately.
    func requestLocalNotification(_ notification: LocalNotification, trigger: UNNotificationTrigger?) async

    /// Requests a local notification to be scheduled under a given trigger if no pending notification of the same identifier exists.
    /// Skips otherwise.
    /// - Parameters:
    ///   - notification: the notification content.
    ///   - trigger: if nil, the local notification is delivered immediately.
    func requestLocalNotificationIfNeeded(_ notification: LocalNotification, trigger: UNNotificationTrigger?) async

    /// Cancels a local notification that was previously scheduled.
    /// - Parameter scenarios: the scenarios of the notification to be cancelled.
    func cancelLocalNotification(scenarios: [LocalNotification.Scenario]) async

    /// Cancels all local notifications that were previously scheduled.
    func cancelAllNotifications() async

    /// Disables remote notifications from appearing as in-app notices.
    /// This is the default state for the Point of Sale mode
    func disableInAppNotifications()

    /// Enables remote notifications to appear as in-app notices when needed.
    /// This is the app's default state
    func enableInAppNotifications()
}

extension PushNotesManager {
    /// Whether WPCom notifications-based features should be available for a site.
    /// Returns false for non-WPCom authenticated sites or sites using Woo-driven push notifications.
    func supportsWPComNotifications(for siteID: Int64, stores: StoresManager) -> Bool {
        guard stores.isAuthenticatedWithoutWPCom == false else {
            return false
        }
        return !siteIDsRegisteredForWooPNs.contains(siteID)
    }
}
