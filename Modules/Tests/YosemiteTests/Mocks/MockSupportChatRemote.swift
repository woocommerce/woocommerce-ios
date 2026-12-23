import Foundation
@testable import Networking

/// Mock for `SupportChatRemoteProtocol`.
///
@MainActor
final class MockSupportChatRemote: SupportChatRemoteProtocol {
    private var sendMessageResult: Result<SupportChatResponse, Error>?
    private var fetchChatResult: Result<SupportChatResponse, Error>?
    private var submitFeedbackResult: Result<Void, Error> = .success(())

    private(set) var sendMessageInvocations: [(botSlug: String, message: String, chatID: Int64?)] = []
    private(set) var fetchChatInvocations: [(botSlug: String, chatID: Int64, sessionID: String?)] = []
    private(set) var submitFeedbackInvocations: [(botSlug: String, chatID: Int64, messageID: Int64, sessionID: String, upvoted: Bool)] = []

    func whenSendingMessage(thenReturn result: Result<SupportChatResponse, Error>) {
        sendMessageResult = result
    }

    func whenFetchingChat(thenReturn result: Result<SupportChatResponse, Error>) {
        fetchChatResult = result
    }

    func whenSubmittingFeedback(thenReturn result: Result<Void, Error>) {
        submitFeedbackResult = result
    }

    func sendMessage(botSlug: String,
                     message: String,
                     chatID: Int64?,
                     sessionID: String?,
                     context: RequestParameterDictionary?) async throws -> SupportChatResponse {
        sendMessageInvocations.append((botSlug, message, chatID))
        guard let result = sendMessageResult else {
            throw NetworkError.timeout()
        }
        return try result.get()
    }

    func fetchChat(botSlug: String, chatID: Int64, sessionID: String?) async throws -> SupportChatResponse {
        fetchChatInvocations.append((botSlug, chatID, sessionID))
        guard let result = fetchChatResult else {
            throw NetworkError.timeout()
        }
        return try result.get()
    }

    func submitFeedback(botSlug: String, chatID: Int64, messageID: Int64, sessionID: String, upvoted: Bool) async throws {
        submitFeedbackInvocations.append((botSlug, chatID, messageID, sessionID, upvoted))
        try submitFeedbackResult.get()
    }
}
