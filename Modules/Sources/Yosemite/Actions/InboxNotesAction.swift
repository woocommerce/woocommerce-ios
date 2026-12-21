import Foundation
import Networking

// MARK: - InboxNotesAction: Defines Inbox Notes operations.
//
public enum InboxNotesAction: Action {

    /// Retrieves all of the `InboxNote`s from the API.
    ///
    case loadAllInboxNotes(siteID: Int64,
                           pageNumber: Int = Default.pageNumber,
                           pageSize: Int = Default.pageSize,
                           orderBy: InboxNotesRemote.OrderBy = .date,
                           type: [InboxNotesRemote.NoteType]? = nil,
                           status: [InboxNotesRemote.Status]? = nil,
                           completion: @MainActor @Sendable (Result<[InboxNote], Error>) -> ())

    /// Dismiss one `InboxNote`.
    /// This marks a notification’s is_deleted field to true and the inbox note will be deleted locally.
    ///
    case dismissInboxNote(siteID: Int64,
                          noteID: Int64,
                          completion: @MainActor @Sendable (Result<Void, Error>) -> ())

    /// Dismiss all `InboxNote`s.
    /// This marks all notifications is_deleted field to true and the inbox notes will be deleted locally.
    ///
    case dismissAllInboxNotes(siteID: Int64,
                              pageNumber: Int = Default.pageNumber,
                              pageSize: Int = Default.pageSize,
                              orderBy: InboxNotesRemote.OrderBy = .date,
                              type: [InboxNotesRemote.NoteType]? = nil,
                              status: [InboxNotesRemote.Status]? = nil,
                              completion: @MainActor @Sendable (Result<Void, Error>) -> ())

    /// Set an `InboxNote` as `actioned`.
    /// This internally marks a notification’s status as `actioned`.
    ///
    case markInboxNoteAsActioned(siteID: Int64,
                                 noteID: Int64,
                                 actionID: Int64,
                                 completion: @MainActor @Sendable (Result<InboxNote, Error>) -> ())
}

// MARK: - Constants
//
public extension InboxNotesAction {
    enum Default {
        public static let pageSize = 25
        public static let pageNumber = 1
    }
}
