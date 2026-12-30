import Foundation
import Networking
import Storage

struct MockSupportChatActionHandler: MockActionHandler {
    typealias ActionType = SupportChatAction

    let objectGraph: MockObjectGraph
    let storageManager: StorageManagerType

    func handle(action: ActionType) {
        switch action {
        case let .sendMessage(_, _, _, _, _, completion):
            MainActor.assumeIsolated { completion(.success(Self.emptyResponse)) }
        case let .fetchChat(_, _, _, completion):
            MainActor.assumeIsolated { completion(.success(Self.emptyResponse)) }
        case let .registerChat(_, _, _, _, _, _, onCompletion):
            onCompletion()
        case let .touchChat(_, _, onCompletion):
            onCompletion()
        case let .loadChatHistory(_, onCompletion):
            onCompletion([])
        case let .deleteChat(_, onCompletion):
            onCompletion()
        case let .markTicketCreated(_, onCompletion):
            onCompletion()
        case let .markResolved(_, onCompletion):
            onCompletion()
        case let .submitFeedback(_, _, _, _, _, onCompletion):
            MainActor.assumeIsolated { onCompletion(.success(())) }
        }
    }

    private static let emptyResponse = SupportChatResponse(
        chatID: 0,
        sessionID: "",
        botSlug: "",
        botVersion: "",
        messages: []
    )
}
