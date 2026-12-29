import Foundation
import Networking
import Storage


public class NotificationStore: Store {
    let requests: NotificationRequests

    override public init(dispatcher: Dispatcher, storageManager: StorageManagerType, network: Network) {
        requests = NotificationRequests(network: network, storageManager: storageManager)
        super.init(dispatcher: dispatcher, storageManager: storageManager, network: network)
    }

    /// Registers for supported Actions.
    ///
    override public func registerSupportedActions(in dispatcher: Dispatcher) {
        dispatcher.register(processor: self, for: NotificationAction.self)
    }

    /// Receives and executes Actions.
    ///
    override public func onAction(_ action: Action) {
        guard let action = action as? NotificationAction else {
            assertionFailure("NotificationStore received an unsupported action")
            return
        }

        requests.onAction(action)
    }
}

final class NotificationRequests: Sendable {
    private let remote: NotificationsRemote
    private let devicesRemote: DevicesRemote
    private let pushNotificationPreferencesRemote: PushNotificationPreferencesRemote
    private let storageManager: StorageManagerType

    init(network: Network, storageManager: StorageManagerType) {
        remote = NotificationsRemote(network: network)
        devicesRemote = DevicesRemote(network: network)
        pushNotificationPreferencesRemote = PushNotificationPreferencesRemote(network: network)
        self.storageManager = storageManager
    }

    func onAction(_ action: NotificationAction) {
        switch action {
        case .registerDevice(let device,
                             let applicationId,
                             let applicationVersion,
                             let onCompletion):
            registerDevice(device: device,
                           applicationId: applicationId,
                           applicationVersion: applicationVersion,
                           onCompletion: onCompletion)
        case .synchronizeNotifications(let onCompletion):
            synchronizeNotifications(onCompletion: onCompletion)
        case .synchronizeNotification(let noteID, let onCompletion):
            synchronizeNotification(with: noteID, onCompletion: onCompletion)
        case .unregisterDevice(let deviceId, let onCompletion):
            unregisterDevice(deviceId: deviceId, onCompletion: onCompletion)
        case .updateLastSeen(let timestamp, let onCompletion):
            updateLastSeen(timestamp: timestamp, onCompletion: onCompletion)
        case .updateReadStatus(let noteID, let read, let onCompletion):
            updateReadStatus(for: [noteID], read: read, onCompletion: onCompletion)
        case .updateMultipleReadStatus(let noteIDs, let read, let onCompletion):
            updateReadStatus(for: noteIDs, read: read, onCompletion: onCompletion)
        case .updateLocalDeletedStatus(let noteID, let deleteInProgress, let onCompletion):
            updateDeletedStatus(noteID: noteID, deleteInProgress: deleteInProgress, onCompletion: onCompletion)
        case let .registerDeviceForSelfDrivenPushNotifications(siteID, device, applicationID, deviceLocale, appVersion, availableAsRESTRequest, onCompletion):
            registerDeviceForSelfDrivenPushNotifications(
                siteID: siteID,
                device: device,
                applicationID: applicationID,
                deviceLocale: deviceLocale,
                appVersion: appVersion,
                availableAsRESTRequest: availableAsRESTRequest,
                onCompletion: onCompletion
            )
        case let .unregisterFromSelfDrivenPushNotifications(siteID, tokenID, availableAsRESTRequest, onCompletion):
            unregisterFromSelfDrivenPushNotifications(siteID: siteID,
                                                      tokenID: tokenID,
                                                      availableAsRESTRequest: availableAsRESTRequest,
                                                      onCompletion: onCompletion)
        case let .loadPushNotificationPreferences(siteID, onCompletion):
            loadPushNotificationPreferences(siteID: siteID, onCompletion: onCompletion)
        case let .updatePushNotificationPreferences(siteID, changes, onCompletion):
            updatePushNotificationPreferences(siteID: siteID, changes: changes, onCompletion: onCompletion)
        }
    }
}


// MARK: - Services!
//
private extension NotificationRequests {

    /// Registers an APNS Device in the WordPress.com Delivery Subsystem.
    ///
    func registerDevice(device: APNSDevice,
                        applicationId: String,
                        applicationVersion: String,
                        onCompletion: @escaping (DotcomDevice?, Error?) -> Void) {
        devicesRemote.registerDevice(device: device,
                              applicationId: applicationId,
                              applicationVersion: applicationVersion,
                              completion: onCompletion)
    }

    /// Unregisters a Dotcom Device from the Push Notifications Delivery Subsystem.
    ///
    func unregisterDevice(deviceId: String, onCompletion: @escaping (Error?) -> Void) {
        devicesRemote.unregisterDevice(deviceId: deviceId, completion: onCompletion)
    }

    /// Registers a device for Push Notifications Delivery with the self-driven push notification system.
    ///
    func registerDeviceForSelfDrivenPushNotifications(siteID: Int64,
                                                      device: APNSDevice,
                                                      applicationID: String,
                                                      deviceLocale: String,
                                                      appVersion: String,
                                                      availableAsRESTRequest: Bool,
                                                      onCompletion: @escaping @MainActor @Sendable (Result<SelfDrivenPushRegistration, Error>) -> Void) {
        Task { @MainActor in
            do {
                let registration = try await devicesRemote.registerForSelfDrivenPushNotifications(
                    siteID: siteID,
                    device: device,
                    applicationID: applicationID,
                    deviceLocale: deviceLocale,
                    appVersion: appVersion,
                    availableAsRESTRequest: availableAsRESTRequest
                )
                onCompletion(.success(registration))
            } catch {
                onCompletion(.failure(error))
            }
        }
    }

    /// Removes a given tokenID from the the self-driven push notification system.
    ///
    func unregisterFromSelfDrivenPushNotifications(siteID: Int64,
                                                   tokenID: Int64,
                                                   availableAsRESTRequest: Bool,
                                                   onCompletion: @escaping @MainActor @Sendable (Result<Void, Error>) -> Void) {
        Task { @MainActor in
            do {
                try await devicesRemote.unregisterFromSelfDrivenPushNotifications(
                    siteID: siteID,
                    tokenID: tokenID,
                    availableAsRESTRequest: availableAsRESTRequest
                )
                onCompletion(.success(()))
            } catch {
                onCompletion(.failure(error))
            }
        }
    }

    /// Loads the current user's push notification preferences for a site.
    ///
    func loadPushNotificationPreferences(siteID: Int64,
                                         onCompletion: @escaping @MainActor @Sendable (Result<PushNotificationPreferences, Error>) -> Void) {
        Task { @MainActor in
            do {
                let preferences = try await pushNotificationPreferencesRemote.loadPreferences(siteID: siteID)
                onCompletion(.success(preferences))
            } catch {
                onCompletion(.failure(error))
            }
        }
    }

    /// Sends a partial update to the current user's push notification preferences and returns the
    /// full, server-merged result.
    ///
    func updatePushNotificationPreferences(siteID: Int64,
                                           changes: PushNotificationPreferences,
                                           onCompletion: @escaping @MainActor @Sendable (Result<PushNotificationPreferences, Error>) -> Void) {
        Task { @MainActor in
            do {
                let preferences = try await pushNotificationPreferencesRemote.updatePreferences(siteID: siteID,
                                                                                                changes: changes)
                onCompletion(.success(preferences))
            } catch {
                onCompletion(.failure(error))
            }
        }
    }


    /// Retrieves the latest notifications (if any!).
    ///
    func synchronizeNotifications(onCompletion: @escaping @MainActor @Sendable (Error?) -> Void) {
        remote.loadHashes(pageSize: Constants.maximumPageSize) { [weak self] hashes, error in
            guard let hashes else {
                MainActor.assumeIsolated { onCompletion(error) }
                return
            }

            self?.deleteLocalMissingNotes(from: hashes) { [weak self] outdatedIDs in

                guard outdatedIDs.isEmpty == false else {
                    onCompletion(nil)
                    return
                }

                self?.remote.loadNotes(noteIDs: outdatedIDs, pageSize: Constants.maximumPageSize) { result in
                    guard let self else {
                        return
                    }
                    switch result {
                    case .failure(let error):
                        MainActor.assumeIsolated { onCompletion(error) }
                    case .success(let notes):
                        self.updateLocalNotes(with: notes) {
                            onCompletion(nil)
                        }
                    }
                }
            }
        }
    }


    /// Synchronizes the Notification matching the specified ID, and updates the local entity.
    ///
    /// - Parameters:
    ///     - noteID: Notification ID of the note to be downloaded.
    ///     - onCompletion: Closure to be executed on completion.
    ///
    func synchronizeNotification(with noteID: Int64, onCompletion: @escaping @MainActor @Sendable (Note?, Error?) -> Void) {
        remote.loadNotes(noteIDs: [noteID]) { [weak self] result in
            guard let self else {
                return
            }
            switch result {
            case .failure(let error):
                MainActor.assumeIsolated { onCompletion(nil, error) }
            case .success(let notes):
                let first = notes.first?.storageCopy
                self.updateLocalNotes(with: notes) {
                    onCompletion(first?(), nil)
                }
            }
        }
    }


    /// Updates the last seen notification
    ///
    func updateLastSeen(timestamp: String, onCompletion: @escaping (Error?) -> Void) {
        remote.updateLastSeen(timestamp) { error in
            onCompletion(error)
        }
    }


    /// Updates the read status for the given notification ID(s)
    ///
    func updateReadStatus(for noteIDs: [Int64], read: Bool, onCompletion: @escaping @MainActor @Sendable (Error?) -> Void) {
        /// Optimistically Update
        ///
        updateLocalNoteReadStatus(for: noteIDs, read: read) { [weak self] in

            /// On error we'll just mark the Note for Refresh
            ///
            self?.remote.updateReadStatus(noteIDs: noteIDs, read: read) { [weak self] error in
                guard let self else {
                    return MainActor.assumeIsolated { onCompletion(error) }
                }

                if let error {
                    invalidateCache(for: noteIDs) {
                        onCompletion(error)
                    }
                } else {
                    MainActor.assumeIsolated { onCompletion(nil) }
                }
            }
        }
    }

    /// Marks the provided notification as "currently being deleted" — no network call is made. This is
    /// useful for filtering on the notifications list.
    ///
    func updateDeletedStatus(noteID: Int64, deleteInProgress: Bool, onCompletion: @escaping @MainActor @Sendable (Error?) -> Void) {
        markLocalNoteAsDeleted(for: noteID, isDeleted: deleteInProgress) {
            onCompletion(nil)
        }
    }
}


// MARK: - Persistence
//
extension NotificationRequests {

    /// Deletes the collection of local notifications that cannot be found in a given collection of remote hashes.
    ///
    /// - Parameters:
    ///    - hashes: Collection of remote hashes to compare local notifications with.
    ///    - completion: Callback closure returning outdated note IDs.
    ///
    func deleteLocalMissingNotes(from hashes: [NoteHash], completion: @escaping @MainActor @Sendable ([Int64]) -> Void) {
        let hashes = hashes.map { (noteID: $0.noteID, hash: $0.hash) }
        storageManager.performAndSave({ [weak self] storage -> [Int64] in
            guard let self else { return [] }
            // The beauty of threadsafe Immutable Entities!!
            let remoteIDs = hashes.map { $0.noteID }
            let predicate = NSPredicate(format: "NOT (noteID IN %@)", remoteIDs)

            let allObjects = storage.allObjects(ofType: Storage.Note.self, matching: predicate, sortedBy: nil)
            for orphan in allObjects {
                storage.deleteObject(orphan)
            }
            return determineOutdatedNotes(using: hashes, in: storage)
        }, completion: { result in
            MainActor.assumeIsolated {
                switch result {
                case .success(let outdatedNoteIDs):
                    completion(outdatedNoteIDs)
                case .failure:
                    completion([])
                }
            }
        }, on: .main)
    }

    /// Given a collection of Notes, this method will insert missing local ones, and update the others that can be found.
    ///
    /// - Parameters:
    ///     - remoteNotes: Collection of Notes
    ///     - completion: Callback to be executed on completion
    ///
    func updateLocalNotes(with remoteNotes: [Note], onCompletion: (@MainActor @Sendable () -> Void)? = nil) {
        let copies = remoteNotes.map { $0.storageCopy }
        storageManager.performAndSave({ storage in
            for copy in copies {
                let remoteNote = copy()
                let localNote = storage.loadNotification(noteID: remoteNote.noteID) ?? storage.insertNewObject(ofType: Storage.Note.self)
                localNote.update(with: remoteNote)
            }
        }, completion: { MainActor.assumeIsolated { onCompletion?() } }, on: .main)
    }

    /// Updates the read status for the specified Notifications. The callback happens on the Main Thread.
    ///
    func updateLocalNoteReadStatus(for noteIDs: [Int64], read: Bool, onCompletion: @escaping @MainActor @Sendable () -> Void) {
        storageManager.performAndSave({ storage in
            let notifications = noteIDs.compactMap { storage.loadNotification(noteID: $0) }
            for note in notifications {
                note.read = read
            }
        }, completion: { MainActor.assumeIsolated { onCompletion() } }, on: .main)
    }

    /// Given a collection of NoteHash Entities, this method will determine the `.noteID`'s of those entities that
    /// are either not locally found, or got their `.hash` field outdated.
    ///
    func determineOutdatedNotes(using hashes: [(noteID: Int64, hash: Int64)], in storage: StorageType) -> [Int64] {

        let remoteIds = hashes.map { $0.noteID }
        let predicate = NSPredicate(format: "noteID IN %@", remoteIds)
        var localHashes = [Int64: Int64]()

        for note in storage.allObjects(ofType: StorageNote.self, matching: predicate, sortedBy: nil) {
            localHashes[note.noteID] = Int64(note.noteHash)
        }

        let outdated = hashes.filter { remote in
            let localHash = localHashes[remote.noteID]
            return localHash == nil || localHash != remote.hash
        }

        let outdatedIds = outdated.map { $0.noteID }
        return outdatedIds
    }

    /// Invalidates the Hash for the specified Notifications.
    ///
    func invalidateCache(for noteIDs: [Int64], onCompletion: (@MainActor @Sendable () -> Void)? = nil) {
        storageManager.performAndSave({ storage in
            let notifications = noteIDs.compactMap { storage.loadNotification(noteID: $0) }
            for note in notifications {
                note.noteHash = Int64.min
            }
        }, completion: { MainActor.assumeIsolated { onCompletion?() } }, on: .main)
    }

    /// Updates the deletion "status" for the specified Notification. The callback happens on the Main Thread.
    ///
    func markLocalNoteAsDeleted(for noteID: Int64, isDeleted: Bool, onCompletion: (@MainActor @Sendable () -> Void)? = nil) {
        storageManager.performAndSave({ storage in
            let notification = storage.loadNotification(noteID: noteID)
            notification?.deleteInProgress = isDeleted
        }, completion: { MainActor.assumeIsolated { onCompletion?() } }, on: .main)
    }
}

// MARK: - Constants!
//
extension NotificationRequests {

    enum Constants {
        static let maximumPageSize: Int = 100
    }
}

// Note's decoded blocks contain type-erased values. Pass only their original data to the storage queue.
private extension Note {
    var storageCopy: @Sendable () -> Note {
        { [noteID, hash, read, icon, noticon, timestamp, type, subtype, url, title, subjectAsData, headerAsData, bodyAsData, metaAsData] in
            Note(noteID: noteID, hash: hash, read: read, icon: icon, noticon: noticon, timestamp: timestamp,
                 type: type ?? "", subtype: subtype, url: url, title: title,
                 subject: subjectAsData, header: headerAsData, body: bodyAsData, meta: metaAsData)
        }
    }
}
