import Foundation
import Storage

struct MockNotificationActionHandler: MockActionHandler {
    typealias ActionType = NotificationAction

    let objectGraph: MockObjectGraph
    let storageManager: StorageManagerType

    func handle(action: ActionType) {
        switch action {
            case .synchronizeNotifications(let onCompletion):
                // Match the synchronous dispatch on main used by the app's mock store.
                MainActor.assumeIsolated { onCompletion(nil) }

            default: unimplementedAction(action: action)
        }
    }
}
