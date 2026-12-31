import Foundation
import Observation
import UIKit
import Yosemite
import enum Networking.NetworkError
import protocol WooFoundation.Analytics

/// View model for the AI support chat interface.
///
@MainActor
@Observable
final class SupportChatViewModel {

    /// Entry point for opening the support chat.
    ///
    enum EntryPoint: String {
        case helpAndSupport   // Shows issue picker first
        case connectivityTool // Goes directly to chat (context already provided)
        case chatHistory      // Resuming a prior conversation from history
        case preLogin         // Logged-out surfaces (Help, error screens, prologue, pre-login Connectivity Tool)
    }

    /// Represents the current state of the chat.
    ///
    enum State: Equatable {
        case idle
        case sending
        case error(String)

        static func == (lhs: State, rhs: State) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle), (.sending, .sending):
                return true
            case let (.error(lhsMessage), .error(rhsMessage)):
                return lhsMessage == rhsMessage
            default:
                return false
            }
        }
    }

    /// Progress state for a diagnostic test.
    ///
    enum TestStatus: Equatable {
        case pending
        case running
        case passed
        case failed(String?) // error message
    }

    /// Content types for chat messages.
    ///
    enum MessageContent: Equatable {
        case text(String)
        case issuePicker([SupportIssueType])
        /// Shows step-by-step progress: list of (test, status) pairs
        case diagnosticsProgress([(test: SupportDiagnosticsService.Test, status: TestStatus)])
        /// All tests passed - show simple success message
        case diagnosticsSuccess
        /// A test failed - show failure with optional action
        case diagnosticsFailure(SupportDiagnosticsService.Result)
        /// Prompts the merchant to mark the chat resolved after a helpful answer.
        case resolvedPrompt

        static func == (lhs: MessageContent, rhs: MessageContent) -> Bool {
            switch (lhs, rhs) {
            case (.text(let l), .text(let r)):
                return l == r
            case (.issuePicker(let l), .issuePicker(let r)):
                return l == r
            case (.diagnosticsProgress(let l), .diagnosticsProgress(let r)):
                return l.map { $0.test } == r.map { $0.test } &&
                       l.map { $0.status } == r.map { $0.status }
            case (.diagnosticsSuccess, .diagnosticsSuccess):
                return true
            case (.diagnosticsFailure(let l), .diagnosticsFailure(let r)):
                return l == r
            case (.resolvedPrompt, .resolvedPrompt):
                return true
            default:
                return false
            }
        }

        var text: String? {
            switch self {
            case .text(let text):
                return text
            case .resolvedPrompt:
                return Localization.resolvedPromptMessage
            default:
                return nil
            }
        }
    }

    /// A message in the chat thread (local UI model).
    ///
    struct ChatMessage: Identifiable, Equatable {
        let id: UUID
        let role: SupportChatRole
        let content: MessageContent
        let timestamp: Date
        /// `true` when sending this message failed. Drives the failed-bubble visual indicator.
        let failed: Bool
        /// Server-assigned message ID for bot messages (used for feedback submission).
        let messageID: Int64?
        /// Whether the bot marked the issue as resolved for this message.
        let isResolved: Bool
        /// `true` for messages received during the current session (not rehydrated from history).
        /// Feedback buttons are only shown for new messages.
        let isNewInSession: Bool
        var shouldShowFeedbackButtons: Bool {
            role == .bot && isNewInSession && isResolved == false && messageID != nil
        }

        init(id: UUID = UUID(),
             role: SupportChatRole,
             content: MessageContent,
             timestamp: Date = Date(),
             failed: Bool = false,
             messageID: Int64? = nil,
             isResolved: Bool = false,
             isNewInSession: Bool = true) {
            self.id = id
            self.role = role
            self.content = content
            self.timestamp = timestamp
            self.failed = failed
            self.messageID = messageID
            self.isResolved = isResolved
            self.isNewInSession = isNewInSession
        }

        /// Convenience initializer for text messages.
        init(id: UUID = UUID(),
             role: SupportChatRole,
             text: String,
             timestamp: Date = Date(),
             failed: Bool = false,
             messageID: Int64? = nil,
             isResolved: Bool = false,
             isNewInSession: Bool = true) {
            self.id = id
            self.role = role
            self.content = .text(text)
            self.timestamp = timestamp
            self.failed = failed
            self.messageID = messageID
            self.isResolved = isResolved
            self.isNewInSession = isNewInSession
        }
    }

    // MARK: - Published State

    private(set) var selectedIssue: SupportIssueType?
    private(set) var diagnosticResults: [SupportDiagnosticsService.Result] = []
    private(set) var messages: [ChatMessage] = []
    private(set) var state: State = .idle
    private(set) var shouldPromptHumanSupport: Bool = false
    private var earlierPaymentFindings: [String] = []
    /// Counts payment re-runs. Messages send context until a successful one carried the latest results,
    /// so sends that overlap a re-run cannot leave the chat with older results.
    private var paymentResultsRevision = 0
    private var paymentResultsRevisionInChat = 0

    var paymentDiagnosticsAreInconclusive: Bool {
        selectedIssue == .inPersonPayments && diagnosticResults.contains(where: \.isInconclusive)
    }

    var paymentDiagnosticCompletionMessage: String? {
        guard selectedIssue == .inPersonPayments else { return nil }
        return diagnosticResults.first(where: \.isInconclusive)?.errorMessage ?? Localization.paymentChecksPassed
    }

    var paymentDiagnosticHeadline: String? {
        guard selectedIssue == .inPersonPayments else { return nil }
        return diagnosticResults.first(where: \.isInconclusive)?.headline ?? Localization.paymentChecksPassedHeadline
    }

    /// Actions for orange results and for notes on passed checks.
    var paymentResultActions: [SupportDiagnosticsService.Action] {
        guard selectedIssue == .inPersonPayments else { return [] }
        return diagnosticResults.filter(\.isSuccess).compactMap(\.suggestedAction)
    }

    var storeAdminURL: URL?

    var paymentAdvisoryMessage: String? {
        guard selectedIssue == .inPersonPayments else { return nil }
        let advisories = diagnosticResults.compactMap(\.advisoryMessage)
        return advisories.isEmpty ? nil : advisories.joined(separator: "\n\n")
    }

    private var paymentDiagnosticSupportSummary: String? {
        guard selectedIssue == .inPersonPayments else { return nil }
        var parts = [SupportDiagnosticsService.troubleshootingDescription(from: diagnosticResults)].compactMap { $0 }
        if !earlierPaymentFindings.isEmpty {
            parts.append("Earlier setup checks (not payment attempts):\n" + earlierPaymentFindings.joined(separator: "\n"))
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "\n\n")
    }


    /// Whether the input area should be shown.
    /// Hidden during issue picker and diagnostics phases.
    ///
    var shouldShowInputArea: Bool {
        switch entryPoint {
        case .connectivityTool, .chatHistory, .preLogin:
            return true
        case .helpAndSupport:
            return hasProceededToChat
        }
    }

    private(set) var hasProceededToChat: Bool = false
    private(set) var isExecutingAction: Bool = false

    var site: Site? {
        stores.sessionManager.defaultSite
    }

    /// `true` when the view model was seeded with a prior `chatID` — i.e. the merchant
    /// tapped a history row rather than starting fresh. Drives the "Continuing conversation"
    /// header in the chat surface.
    let isResumedChat: Bool

    /// `true` when a support ticket has already been created for this chat.
    /// When true, the escalation button should be hidden.
    private(set) var hasCreatedTicket: Bool = false

    private(set) var isChatResolved: Bool = false

    /// Flips `hasCreatedTicket` so the chat surface (toolbar icon, inline banner) updates in real time
    /// after the escalation coordinator successfully creates a Zendesk ticket. Storage is updated separately
    /// by the coordinator via `SupportChatAction.markTicketCreated`.
    func markChatTicketCreated() {
        hasCreatedTicket = true
    }

    func markChatResolved() {
        analytics.track(event: WooAnalyticsEvent.SupportChat.markResolvedTapped())
        isChatResolved = true

        guard let chatID else {
            return
        }
        let action = SupportChatAction.markResolved(chatID: chatID, onCompletion: {})
        stores.dispatch(action)
    }

    /// Whether the trailing toolbar entry point to human support should be visible.
    /// Shown while the issue picker is visible or once the merchant has reached the free-chat phase,
    /// and only while no ticket has been created yet.
    var canEscalateToHumanSupport: Bool {
        guard !hasCreatedTicket, !isChatResolved else {
            return false
        }
        return true
    }

    var isContactHumanSupportButtonEnabled: Bool {
        state != .sending || chatID != nil
    }

    var isIssuePickerEnabled: Bool {
        selectedIssue == nil && hasCreatedTicket == false
    }

    var shouldShowResolvedButton: Bool {
        guard shouldPromptHumanSupport == false, isChatResolved == false else {
            return false
        }

        let botResponses = messages.filter { $0.role == .bot && $0.messageID != nil }

        guard let lastBotResponse = botResponses.last else {
            return false
        }

        if lastBotResponse.isResolved {
            return true
        }

        if let messageID = lastBotResponse.messageID, messageRatings[messageID] == true {
            return true
        }

        return botResponses.count >= 2
    }

    /// Maps message IDs to their feedback rating (true = upvoted, false = downvoted).
    private(set) var messageRatings: [Int64: Bool] = [:]

    var inputText: String = ""

    typealias ContactHumanSupportCallback = (
        _ handoff: SupportChatHandoff?,
        _ transcript: String,
        _ supportAreaInfo: SupportAreaInfo?,
        _ entryPoint: EntryPoint,
        _ hasReceivedBotResponse: Bool
    ) -> Void

    // MARK: - Private Properties

    private var chatID: Int64?
    private var sessionID: String?
    private let entryPoint: EntryPoint
    private let botSlug: String
    private let stores: StoresManager
    private let analytics: Analytics
    private var diagnosticsContext: RequestParameterDictionary?
    private let initialContext: RequestParameterDictionary?
    private let initialMessage: String?
    let supportSiteAddress: String?
    private let mobileStatusReportProvider: MobileStatusReportProviding
    private let recentApplicationLogsContext: RecentApplicationLogsContext
    private let excludeStoreResponseExcerptsFromLogs: Bool
    private var preparedInitialContext: RequestParameterDictionary?
    private let onContactHumanSupport: ContactHumanSupportCallback
    private var latestSupportArea: SupportChatSupportArea?
    private var userMessageCount = 0
    private var didTrackResolutionButtonShown = false
    private var didTrackManualEscalationButtonShown = false
    private var didTrackBotEscalationButtonShown = false
    private var didTrackErrorEscalationButtonShown = false
    var onStartJetpackSetup: () -> Void
    var onUpdateWooCommercePlugin: (@escaping () -> Void) -> Void
    var onOpenPushNotificationPreferences: (@escaping () -> Void) -> Void
    private let diagnosticsService: SupportDiagnosticsServicing

    private var shouldIncludeRecentApplicationLogs: Bool {
        switch entryPoint {
        case .preLogin, .helpAndSupport:
            stores.needsDefaultStore
        case .connectivityTool, .chatHistory:
            false
        }
    }

    /// Pre-fetched system status report, if available (e.g., from connectivity tool).
    ///
    private let prefetchedSystemStatusReport: String?

    // MARK: - Initialization

    init(mobileStatusReportProvider: MobileStatusReportProviding? = nil,
         botSlug: String = "woo-workflow-support_mobile_inapp_all_users",
         entryPoint: EntryPoint,
         stores: StoresManager = ServiceLocator.stores,
         analytics: Analytics = ServiceLocator.analytics,
         initialContext: RequestParameterDictionary? = nil,
         initialMessage: String? = nil,
         supportSiteAddress: String? = nil,
         diagnosticsService: SupportDiagnosticsServicing? = nil,
         recentApplicationLogProvider: RecentApplicationLogProviding = ServiceLocator.recentApplicationLogProvider,
         excludeStoreResponseExcerptsFromLogs: Bool = false,
         chatID: Int64? = nil,
         sessionID: String? = nil,
         hasCreatedTicket: Bool = false,
         isChatResolved: Bool = false,
         systemStatusReport: String? = nil,
         onContactHumanSupport: @escaping ContactHumanSupportCallback,
         onStartJetpackSetup: @escaping () -> Void = {},
         onUpdateWooCommercePlugin: @escaping (@escaping () -> Void) -> Void = { onDismissed in onDismissed() },
         onOpenPushNotificationPreferences: @escaping (@escaping () -> Void) -> Void = { onDismissed in onDismissed() }) {
        self.mobileStatusReportProvider = mobileStatusReportProvider ?? MobileStatusReportProvider()
        self.botSlug = botSlug
        self.entryPoint = entryPoint
        self.stores = stores
        self.analytics = analytics
        self.initialContext = initialContext
        self.initialMessage = initialMessage
        self.supportSiteAddress = supportSiteAddress
        self.diagnosticsService = diagnosticsService ?? SupportDiagnosticsService()
        self.recentApplicationLogsContext = RecentApplicationLogsContext(provider: recentApplicationLogProvider)
        self.excludeStoreResponseExcerptsFromLogs = excludeStoreResponseExcerptsFromLogs
        self.chatID = chatID
        self.sessionID = sessionID
        self.isResumedChat = chatID != nil
        self.hasCreatedTicket = hasCreatedTicket
        self.isChatResolved = isChatResolved
        self.prefetchedSystemStatusReport = systemStatusReport
        self.onContactHumanSupport = onContactHumanSupport
        self.onStartJetpackSetup = onStartJetpackSetup
        self.onUpdateWooCommercePlugin = onUpdateWooCommercePlugin
        self.onOpenPushNotificationPreferences = onOpenPushNotificationPreferences

        analytics.track(event: WooAnalyticsEvent.SupportChat.entryPointTapped(
            entryPoint: entryPoint,
            isAuthenticated: stores.isAuthenticated,
            isResumedChat: chatID != nil
        ))
    }

    // MARK: - Issue Selection & Diagnostics

    /// Selects an issue type and runs diagnostics if needed.
    ///
    func selectIssue(_ issue: SupportIssueType) async {
        guard isIssuePickerEnabled else {
            return
        }

        analytics.track(event: WooAnalyticsEvent.SupportChat.issueSelected(
            issueType: issue,
            entryPoint: entryPoint
        ))

        selectedIssue = issue

        // Add user's selection as a message
        let userMessage = ChatMessage(role: .user, text: issue.displayName)
        messages.append(userMessage)

        // "Other" skips diagnostics and shows greeting
        guard issue != .other, let tests = issue.testsToRun else {
            let greetingMessage = ChatMessage(role: .bot, text: Localization.greetingMessage)
            messages.append(greetingMessage)
            hasProceededToChat = true
            trackTroubleshootingCompleted(issueType: issue, result: .skipped)
            return
        }

        // Initialize progress with all tests pending
        var testStatuses: [(test: SupportDiagnosticsService.Test, status: TestStatus)] = tests.map { ($0, .pending) }
        let progressMessage = ChatMessage(role: .bot, content: .diagnosticsProgress(testStatuses))
        messages.append(progressMessage)
        let progressIndex = messages.count - 1

        // Run each test sequentially, updating progress
        var failedResult: SupportDiagnosticsService.Result?

        for (index, test) in tests.enumerated() {
            // Mark current test as running
            testStatuses[index].status = .running
            messages[progressIndex] = ChatMessage(
                id: messages[progressIndex].id,
                role: .bot,
                content: .diagnosticsProgress(testStatuses)
            )

            // Run the test
            let results = await diagnosticsService.runTests([test])
            guard let result = results.first else { continue }

            diagnosticResults.append(result)

            if result.isSuccess {
                testStatuses[index].status = .passed
            } else {
                testStatuses[index].status = .failed(result.errorMessage)
                failedResult = result
                // Update progress to show failure
                messages[progressIndex] = ChatMessage(
                    id: messages[progressIndex].id,
                    role: .bot,
                    content: .diagnosticsProgress(testStatuses)
                )
                break
            }

            // Update progress
            messages[progressIndex] = ChatMessage(
                id: messages[progressIndex].id,
                role: .bot,
                content: .diagnosticsProgress(testStatuses)
            )
        }

        // Replace progress with final result
        if let failure = failedResult {
            messages[progressIndex] = ChatMessage(
                id: messages[progressIndex].id,
                role: .bot,
                content: .diagnosticsFailure(failure)
            )
            trackTroubleshootingCompleted(issueType: issue,
                                          result: .failed,
                                          failedTest: failure.test,
                                          failureReason: failure.reason)
        } else {
            messages[progressIndex] = ChatMessage(
                id: messages[progressIndex].id,
                role: .bot,
                content: .diagnosticsSuccess
            )
            trackTroubleshootingCompleted(issueType: issue,
                                          result: paymentDiagnosticsAreInconclusive ? .inconclusive : .passed,
                                          failureReason: diagnosticResults.first(where: \.isInconclusive)?.reason)
        }
    }

    /// Executes a fix action and re-runs the relevant test.
    ///
    func executeAction(_ action: SupportDiagnosticsService.Action) async {
        isExecutingAction = true
        defer { isExecutingAction = false }

        do {
            switch action {
            case .enableAnalytics:
                try await diagnosticsService.enableAnalytics()
                await rerunTest(.analyticsSetting)

            case .registerDevice:
                try await diagnosticsService.registerDevice()
                await rerunTest(.notifications)

            case .enableOrderNotifications(let settings):
                try await diagnosticsService.enableOrderNotifications(settings: settings)
                await rerunTest(.notifications)

            case .setupJetpack:
                onStartJetpackSetup()

            case .updateWooCommercePlugin:
                onUpdateWooCommercePlugin { [weak self] in
                    self?.replaceActionWithRetry()
                }

            case .openNotificationSettings:
                if let selectedURL = diagnosticsService.openNotificationSettings(),
                   UIApplication.shared.canOpenURL(selectedURL) {
                    await UIApplication.shared.open(selectedURL)
                }
                replaceActionWithRetry()

            case .openPushNotificationPreferences:
                onOpenPushNotificationPreferences { [weak self] in
                    self?.replaceActionWithRetry()
                }

            case .retryDiagnostics:
                await rerunAllTests()

            case .openPaymentProvider(let plugin):
                storeAdminURL = stores.sessionManager.defaultSite.flatMap { URL(string: $0.cardPresentPluginHasPendingTasksURL(plugin: plugin)) }

            case .openStoreSettings:
                storeAdminURL = stores.sessionManager.defaultSite.flatMap { URL(string: $0.generalSettingsURL) }

            case .openPlugins:
                storeAdminURL = stores.sessionManager.defaultSite.flatMap { URL(string: $0.pluginsURL) }
            }
        } catch {
            DDLogError("⛔️ Failed to execute action \(action): \(error)")
            state = .error(errorMessage(for: error, whileExecuting: action))
        }
    }

    /// Replaces the current failure action with a retry action.
    ///
    func replaceActionWithRetry() {
        guard let messageIndex = messages.lastIndex(where: {
            if case .diagnosticsFailure = $0.content { return true }
            return false
        }),
              case .diagnosticsFailure(let result) = messages[messageIndex].content else {
            return
        }

        let updatedResult = SupportDiagnosticsService.Result(
            test: result.test,
            isSuccess: result.isSuccess,
            errorMessage: result.errorMessage,
            technicalDetails: result.technicalDetails,
            suggestedAction: .retryDiagnostics
        )

        messages[messageIndex] = ChatMessage(
            id: messages[messageIndex].id,
            role: .bot,
            content: .diagnosticsFailure(updatedResult)
        )
    }

    /// Re-runs a specific test and updates the results.
    ///
    private func rerunTest(_ test: SupportDiagnosticsService.Test) async {
        // Find the failure message and convert it to progress state
        guard let messageIndex = messages.lastIndex(where: {
            if case .diagnosticsFailure = $0.content { return true }
            return false
        }) else { return }

        let messageId = messages[messageIndex].id

        // Show progress state with the test running
        let progressSteps: [(test: SupportDiagnosticsService.Test, status: TestStatus)] = [(test, .running)]
        messages[messageIndex] = ChatMessage(
            id: messageId,
            role: .bot,
            content: .diagnosticsProgress(progressSteps)
        )

        // Run the test
        let newResults = await diagnosticsService.runTests([test])
        guard let newResult = newResults.first else { return }

        // Update diagnostic results
        if let index = diagnosticResults.firstIndex(where: { $0.test == test }) {
            diagnosticResults[index] = newResult
        }

        // Update message with result
        if newResult.isSuccess {
            messages[messageIndex] = ChatMessage(
                id: messageId,
                role: .bot,
                content: .diagnosticsSuccess
            )
        } else {
            messages[messageIndex] = ChatMessage(
                id: messageId,
                role: .bot,
                content: .diagnosticsFailure(newResult)
            )
        }
    }

    /// Re-runs all tests for the selected issue.
    ///
    private func rerunAllTests() async {
        guard let tests = selectedIssue?.testsToRun else { return }

        // Find the failure message to update; payment checks can also run again from an orange result.
        guard let messageIndex = messages.lastIndex(where: {
            switch $0.content {
            case .diagnosticsFailure:
                return true
            case .diagnosticsSuccess:
                return selectedIssue == .inPersonPayments
            default:
                return false
            }
        }) else { return }

        let messageId = messages[messageIndex].id

        // Clear previous results
        if selectedIssue == .inPersonPayments {
            let earlier = diagnosticResults.filter { !$0.isSuccess || $0.isInconclusive }.compactMap(\.technicalDetails)
            earlierPaymentFindings = Array((earlier + earlierPaymentFindings).prefix(3))
        }
        diagnosticResults = []

        // Initialize progress with all tests pending
        var testStatuses: [(test: SupportDiagnosticsService.Test, status: TestStatus)] = tests.map { ($0, .pending) }
        messages[messageIndex] = ChatMessage(
            id: messageId,
            role: .bot,
            content: .diagnosticsProgress(testStatuses)
        )

        // Run each test sequentially, updating progress
        var failedResult: SupportDiagnosticsService.Result?

        for (index, test) in tests.enumerated() {
            // Mark current test as running
            testStatuses[index].status = .running
            messages[messageIndex] = ChatMessage(
                id: messageId,
                role: .bot,
                content: .diagnosticsProgress(testStatuses)
            )

            // Run the test
            let results = await diagnosticsService.runTests([test])
            guard let result = results.first else { continue }

            diagnosticResults.append(result)

            if result.isSuccess {
                testStatuses[index].status = .passed
            } else {
                testStatuses[index].status = .failed(result.errorMessage)
                failedResult = result
                messages[messageIndex] = ChatMessage(
                    id: messageId,
                    role: .bot,
                    content: .diagnosticsProgress(testStatuses)
                )
                break
            }

            messages[messageIndex] = ChatMessage(
                id: messageId,
                role: .bot,
                content: .diagnosticsProgress(testStatuses)
            )
        }

        // Replace progress with final result
        if let failure = failedResult {
            messages[messageIndex] = ChatMessage(
                id: messageId,
                role: .bot,
                content: .diagnosticsFailure(failure)
            )
        } else {
            messages[messageIndex] = ChatMessage(
                id: messageId,
                role: .bot,
                content: .diagnosticsSuccess
            )
        }

        // Retry can run after Continue to chat, so the next message must carry the complete new results.
        if selectedIssue == .inPersonPayments {
            preparedInitialContext = nil
            paymentResultsRevision += 1
        }
    }

    /// Proceeds from diagnostics results to chat, building context from diagnostics.
    ///
    func proceedToChat() {
        // Build context from diagnostic results
        var context: RequestParameterDictionary = initialContext ?? [:]

        if let troubleshootingDescription = SupportDiagnosticsService.troubleshootingDescription(from: diagnosticResults) {
            context["troubleshootingResults"] = .string(troubleshootingDescription)
        }

        if let site = stores.sessionManager.defaultSite {
            context["selectedSiteId"] = .int64(site.siteID)
            context["site_url"] = .string(site.url)
        }

        diagnosticsContext = context

        // Add greeting message to continue chat
        let greetingMessage = ChatMessage(role: .bot, text: Localization.postDiagnosticsGreeting)
        messages.append(greetingMessage)
        hasProceededToChat = true
    }

    // MARK: - Chat Actions

    /// Starts an empty conversation, allowing failed transcript fetches to retry on subsequent appearances.
    func startIfNeeded() async {
        guard messages.isEmpty, state != .sending else { return }

        if isResumedChat {
            resumeIfNeeded()
        } else if let initialMessage, !initialMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await sendMessage(initialMessage)
        } else {
            showGreeting()
        }
    }

    func showGreeting() {
        guard messages.isEmpty else { return }

        // Resumed chats skip the greeting — the merchant is continuing a prior conversation.
        guard chatID == nil else { return }

        switch entryPoint {
        case .helpAndSupport:
            // Show issue picker as first message
            let pickerMessage = ChatMessage(
                role: .bot,
                content: .issuePicker(SupportIssueType.allCases)
            )
            messages.append(pickerMessage)

        case .connectivityTool, .preLogin:
            let greetingMessage = ChatMessage(role: .bot, text: Localization.greetingMessage)
            messages.append(greetingMessage)

        case .chatHistory:
            // Chat history loads via resumeIfNeeded() — no greeting needed
            break
        }
    }

    /// Fetches the prior transcript for a resumed chat and populates `messages`.
    /// No-op for fresh chats or if messages have already been loaded.
    func resumeIfNeeded() {
        guard let chatID else { return }
        guard messages.isEmpty else { return }
        state = .sending

        let action = SupportChatAction.fetchChat(botSlug: botSlug, chatID: chatID, sessionID: sessionID) { [weak self] result in
            self?.handleFetchChatResult(result)
        }
        stores.dispatch(action)
    }

    func sendMessage() async {
        await sendMessage(inputText)
    }

    private func sendMessage(_ text: String) async {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return }
        guard state != .sending else { return }

        let userMessage = ChatMessage(role: .user, text: trimmedText)
        messages.append(userMessage)
        inputText = ""
        state = .sending

        // Preparing context is local; the sending state prevents a second submission while it awaits system lookups.
        let resultsRevision = paymentResultsRevision
        let sendsContext = chatID == nil || paymentResultsRevisionInChat < resultsRevision
        let hasDiagnosticsContext = sendsContext && (diagnosticsContext ?? initialContext) != nil
        let context = sendsContext ? await prepareInitialContext() : nil
        guard !Task.isCancelled else {
            markLastUserMessageAsFailed()
            inputText = trimmedText
            state = .idle
            return
        }

        let wasNewChat = chatID == nil
        let firstUserMessage = trimmedText
        let isFirstMessage = userMessageCount == 0
        userMessageCount += 1

        analytics.track(event: WooAnalyticsEvent.SupportChat.messageSent(
            entryPoint: entryPoint,
            isFirstMessage: isFirstMessage,
            hasDiagnosticsContext: hasDiagnosticsContext
        ))

        let action = SupportChatAction.sendMessage(
            botSlug: botSlug,
            message: trimmedText,
            chatID: chatID,
            sessionID: sessionID,
            context: context
        ) { [weak self] result in
            guard let self else { return }
            if case .success = result, sendsContext {
                paymentResultsRevisionInChat = max(paymentResultsRevisionInChat, resultsRevision)
            }
            handleSendMessageResult(result,
                                    wasNewChat: wasNewChat,
                                    firstUserMessage: firstUserMessage)
        }

        stores.dispatch(action)
    }

    /// Reuses the first report if chat creation fails, without overwriting existing troubleshooting results.
    private func prepareInitialContext() async -> RequestParameterDictionary {
        if let preparedInitialContext { return preparedInitialContext }
        var context = diagnosticsContext ?? initialContext ?? [:]
        let contextSiteAddress: String? = if case .string(let address) = context["site_url"] { address } else { nil }
        let report = await mobileStatusReportProvider.generateReport(siteAddress: supportSiteAddress ?? contextSiteAddress)
        var sections: [String] = []
        if let summary = paymentDiagnosticSupportSummary {
            sections.append(summary)
        }
        if case .string(let existing) = context["troubleshootingResults"],
           sections.contains(where: { $0.contains(existing) }) == false {
            sections.append(existing)
        }
        if shouldIncludeRecentApplicationLogs,
           let recentLogs = recentApplicationLogsContext.build(excludingStoreResponseExcerpts: excludeStoreResponseExcerptsFromLogs) {
            sections.append(recentLogs.text)
            DDLogInfo("Added \(recentLogs.entryCount) recent warning and error log entries to the AI support chat context.")
        }
        if !report.isEmpty {
            sections.append(report)
        }
        if sections.isNotEmpty {
            context["troubleshootingResults"] = .string(sections.joined(separator: "\n\n"))
        }
        preparedInitialContext = context
        return context
    }

    func contactHumanSupport(source: WooAnalyticsEvent.SupportChat.EscalationSource = .toolbar) {
        guard isContactHumanSupportButtonEnabled else {
            return
        }

        analytics.track(event: WooAnalyticsEvent.SupportChat.escalationTapped(
            source: source,
            entryPoint: entryPoint,
            supportArea: latestSupportArea,
            userMessageCount: userMessageCount
        ))

        let transcript = generateTranscript()
        let supportAreaInfo: SupportAreaInfo?
        let systemStatusReport = prefetchedSystemStatusReport ?? diagnosticsService.formattedSystemStatusReport

        if let supportArea = latestSupportArea {
            let mappedArea = SupportFormViewModel.area(for: supportArea.area, systemStatusReport: systemStatusReport)
            supportAreaInfo = SupportAreaInfo(
                areaType: supportArea.area,
                area: mappedArea,
                confidence: supportArea.confidence,
                topic: supportArea.topic,
                systemStatusReport: systemStatusReport
            )
        } else {
            supportAreaInfo = nil
        }

        let handoff = SupportChatHandoff(chatID: chatID, sessionID: sessionID)
        onContactHumanSupport(handoff, transcript, supportAreaInfo, entryPoint, hasRemoteBotResponse)
    }

    private func generateTranscript() -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .short
        dateFormatter.timeStyle = .short

        var transcript = messages.compactMap { message -> String? in
            let roleName: String
            switch message.role {
            case .user: roleName = "User"
            case .bot: roleName = "Bot"
            case .unknown: roleName = "Unknown"
            }
            let timestamp = dateFormatter.string(from: message.timestamp)

            let contentText: String
            switch message.content {
            case .text(let text):
                contentText = text
            case .issuePicker:
                contentText = "[Issue picker shown]"
            case .diagnosticsProgress(let steps):
                let summary = steps.map { "\($0.test.title): \($0.status)" }.joined(separator: ", ")
                contentText = "[Running diagnostics: \(summary)]"
            case .diagnosticsSuccess:
                if selectedIssue == .inPersonPayments {
                    contentText = paymentDiagnosticsAreInconclusive ? "[Payment setup needs attention]" : "[Payment setup checks passed]"
                } else {
                    contentText = "[All diagnostics passed]"
                }
            case .diagnosticsFailure(let result):
                contentText = "[Diagnostics failed: \(result.headline ?? result.test.title) - \(result.errorMessage ?? "Unknown error")]"
            case .resolvedPrompt:
                contentText = Localization.resolvedPromptMessage
            }

            return "[\(timestamp)] \(roleName): \(contentText)"
        }.joined(separator: "\n\n")
        if let summary = paymentDiagnosticSupportSummary {
            transcript += "\n\n" + summary
        }
        return transcript
    }

    func dismissError() {
        state = .idle
    }

    // MARK: - Private Methods

    private func handleSendMessageResult(_ result: Result<SupportChatResponse, Error>,
                                         wasNewChat: Bool,
                                         firstUserMessage: String) {
        switch result {
        case .success(let response):
            chatID = response.chatID
            sessionID = response.sessionID
            persistChatBookmark(wasNewChat: wasNewChat,
                                response: response,
                                firstUserMessage: firstUserMessage)

            if let lastBotMessage = response.messages.last(where: { $0.role == .bot }) {
                /// Retrieves the last detected support area
                latestSupportArea = lastBotMessage.context?.supportArea
                let forwardToHumanSupport = lastBotMessage.context?.flags?.forwardToHumanSupport == true

                analytics.track(event: WooAnalyticsEvent.SupportChat.responseReceived(
                    entryPoint: entryPoint,
                    supportArea: latestSupportArea,
                    forwardToHumanSupport: forwardToHumanSupport
                ))

                /// Skips displaying last bot message when human support is required. User is suggested to contact support manually.
                if forwardToHumanSupport {
                    shouldPromptHumanSupport = true
                } else {
                    let assistantMessage = ChatMessage(
                        role: .bot,
                        text: lastBotMessage.content,
                        messageID: lastBotMessage.messageID,
                        isResolved: lastBotMessage.context?.isResolved ?? false
                    )
                    messages.append(assistantMessage)

                    if assistantMessage.isResolved {
                        appendResolvedPromptIfNeeded()
                    }
                }
            }

            state = .idle

        case .failure(let error):
            DDLogError("⛔️ Support chat error: \(error)")
            markLastUserMessageAsFailed()
            trackEscalationButtonShown(trigger: .errorDialog)
            state = .error(errorMessage(for: error))
        }
    }

    /// Replaces the most recent `.user` message with a copy that has `failed = true`,
    /// so the UI can render the failed-bubble indicator.
    private func markLastUserMessageAsFailed() {
        guard let index = messages.lastIndex(where: { $0.role == .user }) else { return }
        let prev = messages[index]
        messages[index] = ChatMessage(
            id: prev.id,
            role: prev.role,
            content: prev.content,
            timestamp: prev.timestamp,
            failed: true
        )
    }

    /// Maps a fetched transcript into local `ChatMessage` values. Unknown roles are dropped
    /// rather than rendered as garbage; ordering from the server (ts-ascending) is preserved.
    /// Bot messages flagged for human support are also filtered out.
    private func handleFetchChatResult(_ result: Result<SupportChatResponse, Error>) {
        switch result {
        case .success(let response):
            sessionID = response.sessionID
            let rehydrated: [ChatMessage] = response.messages.compactMap { [weak self] message in
                if message.role == .bot, let supportArea = message.context?.supportArea {
                    self?.latestSupportArea = supportArea
                }

                // Filter out bot messages flagged for human support
                if message.role == .bot,
                   let flags = message.context?.flags,
                   flags.forwardToHumanSupport {
                    self?.shouldPromptHumanSupport = true
                    return nil
                }

                switch message.role {
                case .user:
                    return ChatMessage(role: .user, text: message.content, isNewInSession: false)
                case .bot:
                    return ChatMessage(role: .bot,
                                       text: message.content,
                                       messageID: message.messageID,
                                       isResolved: message.context?.isResolved ?? false,
                                       isNewInSession: false)
                case .unknown:
                    return nil
                }
            }
            messages = rehydrated

            if latestBotResponse?.isResolved == true {
                appendResolvedPromptIfNeeded()
            }

            state = .idle

        case .failure(let error):
            DDLogError("⛔️ Support chat resume error: \(error)")
            // Fail soft: the merchant can still send a new message into the existing chatID;
            // they just won't see the prior transcript.
            state = .error(errorMessage(for: error))
        }
    }

    /// Maps a thrown error to user-facing copy. Rate-limit responses (HTTP 429) get an
    /// explicit "you've reached the limit" message; everything else gets a generic one.
    /// The actual error is logged separately via `DDLogError`.
    private func errorMessage(for error: Error) -> String {
        if let networkError = error as? NetworkError, networkError.responseCode == 429 {
            return Localization.rateLimitErrorMessage
        }
        return Localization.errorMessage
    }

    private func errorMessage(for error: Error, whileExecuting action: SupportDiagnosticsService.Action) -> String {
        switch action {
        case .registerDevice:
            return Localization.deviceRegistrationErrorMessage
        default:
            return errorMessage(for: error)
        }
    }

    /// Persists a local bookmark for the chat so it appears in the chat history UI.
    /// Fire-and-forget: we don't surface storage errors to the user.
    private func persistChatBookmark(wasNewChat: Bool,
                                     response: SupportChatResponse,
                                     firstUserMessage: String) {
        if wasNewChat {
            guard let siteID = stores.sessionManager.defaultStoreID else {
                // No site context — skip silently. Pre-login / non-WPCom flows aren't persisted yet.
                return
            }
            let wpcomUserID = stores.sessionManager.defaultAccountID ?? -1
            let action = SupportChatAction.registerChat(chatID: response.chatID,
                                                       siteID: siteID,
                                                       wpcomUserID: wpcomUserID,
                                                       botSlug: botSlug,
                                                       sessionID: response.sessionID,
                                                       firstUserMessage: firstUserMessage,
                                                       onCompletion: {})
            stores.dispatch(action)
        } else {
            let action = SupportChatAction.touchChat(chatID: response.chatID,
                                                    sessionID: response.sessionID,
                                                    onCompletion: {})
            stores.dispatch(action)
        }
    }

    private func appendResolvedPromptIfNeeded() {
        guard isChatResolved == false else {
            return
        }

        if messages.contains(where: { $0.content == .resolvedPrompt }) {
            return
        }

        messages.append(ChatMessage(role: .bot, content: .resolvedPrompt))
    }

    // MARK: - Feedback

    /// Submits feedback for a bot message.
    /// Marks the message as rated immediately (optimistic UI).
    /// API failures are logged but do not affect the UI since feedback is low-stakes.
    func submitFeedback(messageID: Int64, upvoted: Bool) {
        guard let chatID, let sessionID else { return }
        guard messageRatings[messageID] == nil else { return }

        messageRatings[messageID] = upvoted

        if upvoted, latestBotResponse?.messageID == messageID {
            appendResolvedPromptIfNeeded()
        }

        analytics.track(event: WooAnalyticsEvent.SupportChat.feedbackSubmitted(
            rating: upvoted ? .up : .down,
            entryPoint: entryPoint,
            supportArea: latestSupportArea,
            userMessageCount: userMessageCount
        ))

        let action = SupportChatAction.submitFeedback(
            botSlug: botSlug,
            chatID: chatID,
            messageID: messageID,
            sessionID: sessionID,
            upvoted: upvoted
        ) { result in
            if case .failure(let error) = result {
                DDLogError("⛔️ Support chat feedback error: \(error)")
            }
        }
        stores.dispatch(action)
    }

    private var latestBotResponse: ChatMessage? {
        messages.last { $0.role == .bot && $0.messageID != nil }
    }

    private var hasRemoteBotResponse: Bool {
        messages.contains { $0.role == .bot && $0.messageID != nil }
    }

    private func trackTroubleshootingCompleted(issueType: SupportIssueType,
                                              result: WooAnalyticsEvent.SupportChat.TroubleshootingResult,
                                              failedTest: SupportDiagnosticsService.Test? = nil,
                                              failureReason: String? = nil) {
        analytics.track(event: WooAnalyticsEvent.SupportChat.troubleshootingCompleted(
            issueType: issueType,
            result: result,
            failedTest: failedTest,
            failureReason: failureReason
        ))
    }

    func trackResolutionButtonShownIfNeeded() {
        guard didTrackResolutionButtonShown == false else {
            return
        }

        didTrackResolutionButtonShown = true
        analytics.track(event: WooAnalyticsEvent.SupportChat.resolutionButtonShown(
            entryPoint: entryPoint,
            supportArea: latestSupportArea,
            userMessageCount: userMessageCount
        ))
    }

    func trackManualEscalationButtonShownIfNeeded() {
        guard didTrackManualEscalationButtonShown == false else {
            return
        }

        didTrackManualEscalationButtonShown = true
        trackEscalationButtonShown(trigger: .manualToolbar)
    }

    func trackBotEscalationButtonShownIfNeeded() {
        guard didTrackBotEscalationButtonShown == false else {
            return
        }

        didTrackBotEscalationButtonShown = true
        trackEscalationButtonShown(trigger: .botForwardedToHumanSupport)
    }

    private func trackEscalationButtonShown(trigger: WooAnalyticsEvent.SupportChat.EscalationTrigger) {
        if trigger == .errorDialog {
            guard didTrackErrorEscalationButtonShown == false else {
                return
            }
            didTrackErrorEscalationButtonShown = true
        }

        analytics.track(event: WooAnalyticsEvent.SupportChat.escalationButtonShown(
            trigger: trigger,
            entryPoint: entryPoint,
            supportArea: latestSupportArea,
            userMessageCount: userMessageCount
        ))
    }
}

// MARK: - Localization
//
private extension SupportChatViewModel {
    enum Localization {
        static let paymentChecksPassedHeadline = NSLocalizedString(
            "supportChatViewModel.paymentChecksPassedHeadline",
            value: "Payment setup checks passed",
            comment: "Headline shown in support chat when the Payments troubleshooting checks find no problem"
        )
        static let paymentChecksPassed = NSLocalizedString(
            "supportChatViewModel.paymentChecksPassed",
            value: "If a payment failed, continue to chat and share the order number.",
            comment: "Shown in support chat under the headline when the Payments troubleshooting checks find no problem"
        )
        static let greetingMessage = NSLocalizedString(
            "supportChatViewModel.greetingMessage",
            value: "Hello! I'm your Woo Mobile Support Bot. Is there anything I can help you with today?",
            comment: "Initial greeting message from the AI support bot"
        )
        static let postDiagnosticsGreeting = NSLocalizedString(
            "supportChatViewModel.postDiagnosticsGreeting",
            value: "Please describe your issue in more detail so I can help.",
            comment: "Message prompting user to describe their issue after diagnostics"
        )
        static let resolvedPromptMessage = NSLocalizedString(
            "supportChatViewModel.resolvedPromptMessage",
            value: "Please mark the chat as resolved if your problem is resolved, or leave a message if you have other questions.",
            comment: "Message shown by the bot when a support chat answer appears to have solved the merchant's issue"
        )
        static let errorMessage = NSLocalizedString(
            "supportChatViewModel.aiChatConnectionErrorMessage",
            value: "We couldn't connect to AI chat right now.",
            comment: "Generic error message shown when an AI support chat request fails"
        )
        static let deviceRegistrationErrorMessage = NSLocalizedString(
            "supportChatViewModel.deviceRegistrationErrorMessage",
            value: "We couldn't register your device for push notifications. Please try again.",
            comment: "Error message shown when device registration for push notifications fails from support chat"
        )
        static let rateLimitErrorMessage = NSLocalizedString(
            "supportChatViewModel.rateLimitErrorMessage",
            value: "You've reached the chat limit. Please try again later.",
            comment: "Error message shown when the AI support chat rate limit (HTTP 429) is hit"
        )
    }
}
