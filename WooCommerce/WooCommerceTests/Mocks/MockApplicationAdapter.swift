import Foundation
import UIKit
@testable import WooCommerce


/// MockApplicationAdapter: UIApplication Mock!
///
final class MockApplicationAdapter: ApplicationAdapter {
    nonisolated init() {}

    /// Badge Count
    ///
    var applicationIconBadgeNumber: Int = .min

    /// Application's State
    ///
    var applicationState: UIApplication.State = .inactive

    /// Indicates if `registerForRemoteNotifications` was called
    ///
    var registerWasCalled = false

    /// Called when `registerForRemoteNotifications` is invoked.
    ///
    var onRegisterForRemoteNotifications: (() -> Void)?

    /// Title, subtitle, and message tuples received via the `presentInAppNotification` method.
    ///
    var presentInAppMessages = [(title: String, subtitle: String?, message: String?)]()

    /// Action handlers received via the `presentInAppNotification` method.
    ///
    var presentInAppActionHandlers = [() -> Void]()

    /// Notification Identifiers received via the `presentNotificationDetails` method.
    ///
    var presentDetailsNoteIDs = [Int64]()

    /// Innocuous `registerForRemoteNotifications`
    ///
    func registerForRemoteNotifications() {
        registerWasCalled = true
        onRegisterForRemoteNotifications?()
    }

    /// Innocuous `presentInAppNotification`
    ///
    func presentInAppNotification(title: String, subtitle: String?, message: String?, actionTitle: String, actionHandler: @escaping () -> Void) {
        presentInAppMessages.append((title: title, subtitle: subtitle, message: message))
        presentInAppActionHandlers.append(actionHandler)
    }

    /// Innocuous `displayNotificationDetails`
    ///
    func presentNotificationDetails(notification: WooCommerce.PushNotification) {
        guard let noteID = notification.noteID else {
            return
        }
        presentDetailsNoteIDs.append(noteID)
    }

    /// Restores the initial state
    ///
    func reset() {
        registerWasCalled = false
        onRegisterForRemoteNotifications = nil
        applicationIconBadgeNumber = .min
        presentDetailsNoteIDs = []
    }
}
