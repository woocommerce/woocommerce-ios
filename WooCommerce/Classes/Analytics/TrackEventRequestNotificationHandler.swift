import Foundation
import class Networking.Remote
import enum Yosemite.ApplicationPasswordGenerationUserInfoKey
import protocol WooFoundation.Analytics
import UIKit

final class TrackEventRequestNotificationHandler {

    private let trackingObservers: [NSObjectProtocol]
    private let notificationCenter: NotificationCenter
    private let tracker: EventTracker

    init(notificationCenter: NotificationCenter = .default,
         analytics: Analytics = ServiceLocator.analytics,
         applicationStateProvider: @escaping @MainActor @Sendable () -> UIApplication.State = { UIApplication.shared.applicationState }) {
        self.notificationCenter = notificationCenter
        let tracker = EventTracker(analytics: analytics, applicationStateProvider: applicationStateProvider)
        self.tracker = tracker
        trackingObservers = [
            notificationCenter.addObserver(forName: .ApplicationPasswordsNewPasswordCreated, object: nil, queue: .main) { [weak tracker] note in
                tracker?.trackApplicationPasswordsNewPasswordCreated(note: note)
            },
            notificationCenter.addObserver(forName: .ApplicationPasswordsGenerationFailed, object: nil, queue: .main) { [weak tracker] note in
                tracker?.trackApplicationPasswordsGenerationFailed(note: note)
            },
            notificationCenter.addObserver(forName: .RemoteDidReceiveJSONParsingError, object: nil, queue: .main) { [weak tracker] note in
                tracker?.trackJSONParsingFailed(note: note)
            }
        ]
    }

    deinit {
        trackingObservers.forEach { notificationCenter.removeObserver($0) }
    }
}

private final class EventTracker: Sendable {
    private let analytics: Analytics
    private let applicationStateProvider: @MainActor @Sendable () -> UIApplication.State

    init(analytics: Analytics, applicationStateProvider: @escaping @MainActor @Sendable () -> UIApplication.State) {
        self.analytics = analytics
        self.applicationStateProvider = applicationStateProvider
    }

    /// Tracks an event when an application password is created
    ///
    func trackApplicationPasswordsNewPasswordCreated(note: Notification) {
        analytics.track(event: .ApplicationPassword.applicationPasswordGeneratedSuccessfully(scenario: scenario(of: note)))
    }

    /// Tracks an event when generating an application password fails
    ///
    func trackApplicationPasswordsGenerationFailed(note: Notification) {
        guard let error = note.object as? Error else {
            return
        }
        let path = note.userInfo?[ApplicationPasswordGenerationUserInfoKey.path] as? String
        // This observer is delivered on the main queue.
        let applicationStateProvider = applicationStateProvider
        let isAppInForeground = MainActor.assumeIsolated {
            applicationStateProvider() != .background
        }
        analytics.track(event: .ApplicationPassword.applicationPasswordGenerationFailed(scenario: scenario(of: note),
                                                                                        error: error,
                                                                                        path: path,
                                                                                        isAppInForeground: isAppInForeground))
    }

    func scenario(of note: Notification) -> WooAnalyticsEvent.ApplicationPassword.Scenario {
        (note.userInfo?[ApplicationPasswordGenerationUserInfoKey.isRegeneration] as? Bool) == true ? .regeneration : .generation
    }

    /// Tracks an event when JSON parsing fails
    ///
    func trackJSONParsingFailed(note: Notification) {
        guard let error = note.object as? DecodingError else {
            return
        }
        let path = note.userInfo?[Remote.JSONParsingErrorUserInfoKey.path] as? String
        let entityName = note.userInfo?[Remote.JSONParsingErrorUserInfoKey.entityName] as? String
        analytics.track(event: .RemoteRequest.jsonParsingError(error, path: path, entityName: entityName))
    }
}
