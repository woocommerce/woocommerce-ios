import Testing
import Foundation
import Yosemite
@testable import Networking
@testable import WooCommerce

@MainActor
struct SupportChatViewModelTests {
    private static let noopContactHumanSupport: SupportChatViewModel.ContactHumanSupportCallback = { _, _, _, _, _ in }

    @Test(arguments: [
        (SupportDiagnosticsService.Action.openPaymentProvider(.wcPay), "admin.php?page=wc-admin&path=%2Fpayments%2Fconnect"),
        (.openStoreSettings, "admin.php?page=wc-settings&tab=general"),
        (.openPlugins, "plugins.php")
    ])
    func test_executeAction_when_store_admin_action_then_sets_store_admin_URL(action: SupportDiagnosticsService.Action, path: String) async {
        // Given
        let site = Site.fake().copy(adminURL: "https://example.com/wp-admin/")
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true, defaultSite: site))
        let sut = makeSUT(stores: stores)

        // When
        await sut.executeAction(action)

        // Then
        #expect(sut.storeAdminURL?.absoluteString == "https://example.com/wp-admin/" + path)
    }

    @Test func test_payment_diagnostics_when_account_not_live_then_shows_result_message_and_provider_action() async {
        // Given
        let sut = makeSUT(diagnosticsService: makeNotLivePaymentService())

        // When
        await sut.selectIssue(.inPersonPayments)

        // Then
        #expect(sut.paymentDiagnosticsAreInconclusive)
        #expect(sut.paymentDiagnosticCompletionMessage == "Account not live")
        #expect(sut.paymentResultActions == [.openPaymentProvider(.wcPay)])
        #expect(sut.paymentDiagnosticHeadline == "Not live")
    }

    @Test func test_payment_diagnostics_when_passed_check_has_note_action_then_shows_it() async {
        // Given
        let service = MockSupportDiagnosticsService { tests in
            tests.map { test in
                guard test == .paymentConfiguration else { return .success(test: test) }
                return .init(test: test, isSuccess: true, errorMessage: nil, technicalDetails: nil,
                             suggestedAction: .openPaymentProvider(.stripe), advisoryMessage: "Requirements due")
            }
        }
        let sut = makeSUT(diagnosticsService: service)

        // When
        await sut.selectIssue(.inPersonPayments)

        // Then
        #expect(!sut.paymentDiagnosticsAreInconclusive)
        #expect(sut.paymentAdvisoryMessage == "Requirements due")
        #expect(sut.paymentResultActions == [.openPaymentProvider(.stripe)])
    }

    @Test func test_executeAction_when_retry_after_not_live_result_then_runs_checks_again() async {
        // Given
        var configurationRuns = 0
        let service = MockSupportDiagnosticsService { tests in
            tests.map { test in
                guard test == .paymentConfiguration else { return .success(test: test) }
                configurationRuns += 1
                return .init(test: test, isSuccess: true, errorMessage: "Account not live", technicalDetails: nil,
                             suggestedAction: .openPaymentProvider(.wcPay), isInconclusive: true, headline: "Not live")
            }
        }
        let sut = makeSUT(diagnosticsService: service)
        await sut.selectIssue(.inPersonPayments)

        // When
        await sut.executeAction(.retryDiagnostics)

        // Then
        #expect(configurationRuns == 2)
    }

    @Test func test_payment_diagnostics_when_checks_pass_then_does_not_claim_payment_success() async {
        // Given
        let service = MockSupportDiagnosticsService { $0.map { .success(test: $0) } }
        let sut = makeSUT(diagnosticsService: service)

        // When
        await sut.selectIssue(.inPersonPayments)

        // Then
        #expect(!sut.paymentDiagnosticsAreInconclusive)
        #expect(sut.paymentDiagnosticHeadline == "Payment setup checks passed")
        #expect(sut.paymentDiagnosticCompletionMessage?.contains("order number") == true)
    }

    @Test func test_diagnostics_when_other_topic_selected_then_has_no_payment_specific_context() async {
        // Given
        let sut = makeSUT()

        // When
        await sut.selectIssue(.other)

        // Then
        #expect(sut.paymentDiagnosticCompletionMessage == nil)
    }

    @Test func test_payment_diagnostics_when_account_not_live_then_human_handoff_and_analytics_stay_inconclusive() async {
        // Given
        let analytics = MockAnalyticsProvider()
        var transcript: String?
        let sut = makeSUT(diagnosticsService: makeNotLivePaymentService(), analyticsProvider: analytics,
                          onContactHumanSupport: { _, text, _, _, _ in transcript = text })

        // When
        await sut.selectIssue(.inPersonPayments)
        sut.contactHumanSupport()

        // Then
        #expect(transcript?.contains("All diagnostics passed") == false)
        #expect(transcript?.contains("Result: Account not live") == true)
        assertProperties(analytics, event: "support_chat_troubleshooting_completed",
                         include: ["result": "inconclusive", "failure_reason": "account_not_live"])
    }

    @Test func test_payment_diagnostics_when_retry_recovers_then_human_handoff_keeps_earlier_failure() async {
        // Given
        let service = makeRecoveringPaymentService()
        var transcript: String?
        let sut = makeSUT(diagnosticsService: service, onContactHumanSupport: { _, text, _, _, _ in transcript = text })
        await sut.selectIssue(.inPersonPayments)

        // When
        await sut.executeAction(.retryDiagnostics)
        sut.contactHumanSupport()

        // Then
        #expect(transcript?.contains("Earlier setup checks (not payment attempts)") == true)
        #expect(transcript?.contains("2026-10-27T12:00:00Z") == true)
        #expect(transcript?.contains("http_status=503") == true)
        #expect(transcript?.contains("All diagnostics passed") == false)
    }

    enum FirstSend: CaseIterable {
        case none
        case failed
        case succeeded
    }

    @Test(arguments: FirstSend.allCases)
    func test_payment_diagnostics_when_retry_follows_continue_then_sends_current_result_and_earlier_failure(firstSend: FirstSend) async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        var requests = [SupportChatAction]()
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            requests.append(action)
            guard case let .sendMessage(botSlug, _, _, _, _, completion) = action, requests.count == 1 else { return }
            switch firstSend {
            case .none:
                break
            case .failed:
                completion(.failure(NSError(domain: "Test", code: 503)))
            case .succeeded:
                completion(.success(SupportChatResponse(chatID: 123, sessionID: "session", botSlug: botSlug, botVersion: "1.0", messages: [])))
            }
        }
        let sut = makeSUT(stores: stores, diagnosticsService: makeRecoveringPaymentService())
        await sut.selectIssue(.inPersonPayments)
        sut.proceedToChat()
        if firstSend != .none {
            sut.inputText = "First mock send"
            await sut.sendMessage()
            sut.dismissError()
        }

        // When
        await sut.executeAction(.retryDiagnostics)
        sut.inputText = "Send current evidence"
        await sut.sendMessage()

        // Then
        guard case let .sendMessage(_, _, chatID, _, context, _) = requests.last,
              case let .string(description) = context?["troubleshootingResults"] else {
            Issue.record("Expected payment diagnostics in the mock request context")
            return
        }
        #expect((chatID == 123) == (firstSend == .succeeded))
        let currentPart = description.components(separatedBy: "Earlier setup checks").first ?? ""
        #expect(currentPart.contains("Result: Success"))
        #expect(!currentPart.contains("Server error"))
        #expect(description.contains("Earlier setup checks (not payment attempts)"))
        #expect(description.contains("Server error"))
        #expect(description.contains("http_status=503"))
    }

    @Test func test_payment_diagnostics_when_send_completes_after_retry_then_next_message_sends_current_results() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        var requests = [SupportChatAction]()
        var pendingCompletion: ((Result<SupportChatResponse, Error>) -> Void)?
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            requests.append(action)
            if case let .sendMessage(_, _, _, _, _, completion) = action, requests.count == 1 {
                pendingCompletion = completion
            }
        }
        let sut = makeSUT(stores: stores, diagnosticsService: makeRecoveringPaymentService())
        await sut.selectIssue(.inPersonPayments)
        sut.proceedToChat()
        sut.inputText = "Sent before the retry"
        await sut.sendMessage()

        // When
        await sut.executeAction(.retryDiagnostics)
        pendingCompletion?(.success(SupportChatResponse(chatID: 123, sessionID: "session", botSlug: "bot", botVersion: "1.0", messages: [])))
        sut.inputText = "Sent after the retry"
        await sut.sendMessage()

        // Then
        guard case let .sendMessage(_, _, chatID, _, context, completion) = requests.last,
              case let .string(description) = context?["troubleshootingResults"] else {
            Issue.record("Expected the current payment results in the mock request context")
            return
        }
        #expect(chatID == 123)
        let currentPart = description.components(separatedBy: "Earlier setup checks").first ?? ""
        #expect(currentPart.contains("Result: Success"))

        // When the updated results reached the chat, the next message does not repeat them.
        completion(.success(SupportChatResponse(chatID: 123, sessionID: "session", botSlug: "bot", botVersion: "1.0", messages: [])))
        sut.inputText = "Follow-up"
        await sut.sendMessage()
        guard case let .sendMessage(_, _, _, _, followUpContext, _) = requests.last else {
            Issue.record("Expected a follow-up request")
            return
        }
        #expect(followUpContext == nil)
    }

    @Test func test_payment_diagnostics_when_retry_follows_orange_result_then_keeps_it_as_earlier_finding() async {
        // Given
        var runs = 0
        let service = MockSupportDiagnosticsService { tests in
            tests.map { test in
                guard test == .paymentConfiguration else { return .success(test: test) }
                runs += 1
                return runs == 1 ?
                    .init(test: test, isSuccess: true, errorMessage: "Test account", technicalDetails: "account_in_test_mode; gateway=woocommerce_payments",
                          suggestedAction: .openPaymentProvider(.wcPay), isInconclusive: true) :
                    .failure(test: test, failure: .init(errorMessage: "Server error", technicalDetails: "server_error; http_status=503"))
            }
        }
        var transcript: String?
        let sut = makeSUT(diagnosticsService: service, onContactHumanSupport: { _, text, _, _, _ in transcript = text })
        await sut.selectIssue(.inPersonPayments)

        // When
        await sut.executeAction(.retryDiagnostics)
        sut.contactHumanSupport()

        // Then
        let earlier = transcript?.components(separatedBy: "Earlier setup checks (not payment attempts)").last ?? ""
        #expect(earlier.contains("account_in_test_mode"))
    }

    @Test func test_start_when_initial_message_exists_then_sends_once_without_greeting() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: false))
        var requests = [SupportChatAction]()
        stores.whenReceivingAction(ofType: SupportChatAction.self) { requests.append($0) }
        let message = "I couldn't log in. HTTP status: 500"
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .preLogin, stores: stores,
            initialContext: ["site_url": .string("https://failed.example.com")],
            initialMessage: message, supportSiteAddress: "https://failed.example.com",
            onContactHumanSupport: Self.noopContactHumanSupport)

        // When
        await sut.startIfNeeded()
        await sut.startIfNeeded()

        // Then
        #expect(sut.messages.count == 1)
        #expect(sut.messages.first?.role == .user)
        #expect(sut.messages.first?.content.text == message)
        #expect(sut.state == .sending)
        #expect(requests.count == 1)
        guard case let .sendMessage(_, text, chatID, sessionID, context, _) = requests.first else {
            Issue.record("Expected automatic send")
            return
        }
        #expect(text == message)
        #expect(chatID == nil)
        #expect(sessionID == nil)
        #expect(context?["site_url"] == .string("https://failed.example.com"))

        // When: a successful response or another appearance must not resubmit the opening message.
        completeSendMessageSuccessfully(requests[0])
        await sut.startIfNeeded()

        // Then
        #expect(requests.count == 1)
        #expect(sut.messages.map(\.role) == [.user, .bot])
        #expect(sut.state == .idle)
    }

    @Test func test_start_when_initial_send_fails_then_marks_message_failed_without_resending_on_appearance() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: false))
        var count = 0
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            guard case let .sendMessage(_, _, _, _, _, completion) = action else { return }
            count += 1
            completion(.failure(NSError(domain: "Test", code: 500)))
        }
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .preLogin, stores: stores, initialMessage: "Login failed",
            onContactHumanSupport: Self.noopContactHumanSupport)

        // When
        await sut.startIfNeeded()
        await sut.startIfNeeded()

        // Then
        #expect(count == 1)
        #expect(sut.messages.count == 1)
        #expect(sut.messages.first?.failed == true)
        #expect(sut.isContactHumanSupportButtonEnabled)
        guard case .error = sut.state else {
            Issue.record("Expected send error")
            return
        }
    }

    @Test func test_start_when_resuming_then_fetches_once_and_ignores_initial_message() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        var requests = [SupportChatAction]()
        stores.whenReceivingAction(ofType: SupportChatAction.self) { requests.append($0) }
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .chatHistory, stores: stores, initialMessage: "Do not resend",
            chatID: 123, sessionID: "session", onContactHumanSupport: Self.noopContactHumanSupport)

        // When
        await sut.startIfNeeded()
        await sut.startIfNeeded()

        // Then
        #expect(requests.count == 1)
        #expect(sut.messages.isEmpty)
        guard case let .fetchChat(botSlug, chatID, sessionID, completion) = requests.first else {
            Issue.record("Expected fetch")
            return
        }
        #expect(chatID == 123)
        #expect(sessionID == "session")

        // When: the transcript loads and the screen appears again.
        completion(.success(SupportChatResponse(
            chatID: chatID,
            sessionID: "session",
            botSlug: botSlug,
            botVersion: "1.0",
            messages: [SupportChatMessage(messageID: 1, role: .user, content: "Help", context: nil)]
        )))
        await sut.startIfNeeded()

        // Then
        #expect(requests.count == 1)
        #expect(sut.messages.count == 1)
        #expect(sut.messages.first?.content.text == "Help")
        #expect(sut.state == .idle)
    }

    @Test func test_start_when_resume_fails_then_retries_on_next_appearance() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        var requests = [SupportChatAction]()
        stores.whenReceivingAction(ofType: SupportChatAction.self) { requests.append($0) }
        let sut = SupportChatViewModel(entryPoint: .chatHistory, stores: stores,
                                      chatID: 123, sessionID: "session", onContactHumanSupport: Self.noopContactHumanSupport)
        await sut.startIfNeeded()
        guard case let .fetchChat(_, _, _, completion) = requests.first else {
            Issue.record("Expected fetch")
            return
        }
        completion(.failure(NSError(domain: "Test", code: 500)))

        // When
        await sut.startIfNeeded()
        await sut.startIfNeeded()

        // Then
        #expect(requests.count == 2)
        #expect(sut.messages.isEmpty)
        #expect(sut.state == .sending)
        guard case let .fetchChat(_, chatID, sessionID, _) = requests.last else {
            Issue.record("Expected retry fetch")
            return
        }
        #expect(chatID == 123)
        #expect(sessionID == "session")
    }

    // MARK: - Greeting Tests

    @Test func showGreeting_when_entryPoint_is_helpAndSupport_then_shows_issue_picker() {
        // Given
        let sut = makeSUT(entryPoint: .helpAndSupport)

        // When
        sut.showGreeting()

        // Then
        #expect(sut.messages.count == 1)
        if case .issuePicker(let issues) = sut.messages.first?.content {
            #expect(issues == SupportIssueType.allCases)
        } else {
            Issue.record("Expected issue picker message")
        }
    }

    @Test func showGreeting_when_entryPoint_is_connectivityTool_then_shows_text_greeting() {
        // Given
        let sut = makeSUT(entryPoint: .connectivityTool)

        // When
        sut.showGreeting()

        // Then
        #expect(sut.messages.count == 1)
        if case .text = sut.messages.first?.content {
            // Success
        } else {
            Issue.record("Expected text greeting message")
        }
    }

    @Test func showGreeting_when_entryPoint_is_connectivityTool_then_state_remains_idle() {
        // Given
        let sut = makeSUT(entryPoint: .connectivityTool)

        // When
        sut.showGreeting()

        // Then
        #expect(sut.state == .idle)
    }

    @Test func showGreeting_when_entryPoint_is_preLogin_then_shows_text_greeting() {
        // Given
        let sut = makeSUT(entryPoint: .preLogin)

        // When
        sut.showGreeting()

        // Then
        #expect(sut.messages.count == 1)
        if case .text = sut.messages.first?.content {
            // Success
        } else {
            Issue.record("Expected text greeting message")
        }
        #expect(sut.state == .idle)
    }

    @Test func shouldShowInputArea_when_entryPoint_is_preLogin_then_returns_true() {
        // Given
        let sut = makeSUT(entryPoint: .preLogin)

        // Then
        #expect(sut.shouldShowInputArea == true)
    }

    // MARK: - Input Area Visibility Tests

    @Test func shouldShowInputArea_when_entryPoint_is_connectivityTool_then_returns_true() {
        // Given
        let sut = makeSUT(entryPoint: .connectivityTool)

        // Then
        #expect(sut.shouldShowInputArea == true)
    }

    @Test func shouldShowInputArea_when_entryPoint_is_helpAndSupport_and_not_proceeded_then_returns_false() {
        // Given
        let sut = makeSUT(entryPoint: .helpAndSupport)
        sut.showGreeting()

        // Then
        #expect(sut.shouldShowInputArea == false)
    }

    @Test func shouldShowInputArea_when_proceeded_to_chat_then_returns_true() async {
        // Given
        let sut = makeSUT(entryPoint: .helpAndSupport, diagnosticsService: makeOfflineDiagnosticsService())
        sut.showGreeting()
        await sut.selectIssue(.loadingOrders)

        // When
        sut.proceedToChat()

        // Then
        #expect(sut.shouldShowInputArea == true)
    }

    @Test func shouldShowInputArea_when_other_selected_then_returns_true() async {
        // Given
        let sut = makeSUT(entryPoint: .helpAndSupport)
        sut.showGreeting()

        // When
        await sut.selectIssue(.other)

        // Then
        #expect(sut.shouldShowInputArea == true)
    }

    // MARK: - Issue Selection Tests

    @Test func selectIssue_when_other_then_skips_diagnostics_and_shows_greeting() async {
        // Given
        let sut = makeSUT()
        sut.showGreeting()

        // When
        await sut.selectIssue(.other)

        // Then
        #expect(sut.selectedIssue == .other)
        #expect(sut.diagnosticResults.isEmpty)
        // Should have: issue picker, user selection, greeting
        #expect(sut.messages.count == 3)
        #expect(sut.hasProceededToChat == true)
    }

    @Test func selectIssue_when_ticket_has_been_created_then_does_not_select_issue() async {
        // Given
        let sut = makeSUT()
        sut.showGreeting()
        sut.markChatTicketCreated()

        // When
        await sut.selectIssue(.other)

        // Then
        #expect(sut.selectedIssue == nil)
        #expect(sut.isIssuePickerEnabled == false)
        #expect(sut.messages.count == 1)
    }

    // MARK: - Analytics Tests

    @Test func init_tracks_entryPointTapped() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: false))

        // When
        _ = makeSUT(entryPoint: .preLogin, stores: stores, analyticsProvider: analyticsProvider)

        // Then
        assertProperties(
            analyticsProvider,
            event: "support_chat_entry_point_tapped",
            include: [
                "entry_point": "pre_login",
                "is_authenticated": false,
                "is_resumed_chat": false
            ]
        )
    }

    @Test func selectIssue_when_other_then_tracks_issueSelected_and_troubleshootingSkipped() async {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let sut = makeSUT(entryPoint: .helpAndSupport, analyticsProvider: analyticsProvider)
        analyticsProvider.clearEvents()

        // When
        await sut.selectIssue(.other)

        // Then
        assertProperties(
            analyticsProvider,
            event: "support_chat_issue_selected",
            include: [
                "issue_type": "other",
                "entry_point": "help_and_support"
            ]
        )
        assertProperties(
            analyticsProvider,
            event: "support_chat_troubleshooting_completed",
            include: [
                "issue_type": "other",
                "result": "skipped"
            ]
        )
    }

    @Test func selectIssue_when_diagnostics_pass_then_tracks_troubleshootingPassed() async {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let diagnosticsService = MockSupportDiagnosticsService(resultProvider: { tests in
            tests.map { .success(test: $0) }
        })
        let sut = makeSUT(diagnosticsService: diagnosticsService, analyticsProvider: analyticsProvider)
        analyticsProvider.clearEvents()

        // When
        await sut.selectIssue(.loadingOrders)

        // Then
        assertProperties(
            analyticsProvider,
            event: "support_chat_troubleshooting_completed",
            include: [
                "issue_type": "loading_orders",
                "result": "passed"
            ]
        )
    }

    @Test func selectIssue_when_diagnostics_fail_then_tracks_troubleshootingFailed_with_failedTest() async {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let diagnosticsService = MockSupportDiagnosticsService(resultProvider: { tests in
            guard let test = tests.first else { return [] }
            return [
                .failure(test: test, failure: .init(errorMessage: "Failed"))
            ]
        })
        let sut = makeSUT(diagnosticsService: diagnosticsService, analyticsProvider: analyticsProvider)
        analyticsProvider.clearEvents()

        // When
        await sut.selectIssue(.loadingOrders)

        // Then
        assertProperties(
            analyticsProvider,
            event: "support_chat_troubleshooting_completed",
            include: [
                "issue_type": "loading_orders",
                "result": "failed",
                "failed_test": "internet_connection"
            ]
        )
    }

    // MARK: - Proceed to Chat Tests

    @Test func proceedToChat_appends_greeting_message() async {
        // Given
        let sut = makeSUT(diagnosticsService: makeOfflineDiagnosticsService())
        sut.showGreeting()
        await sut.selectIssue(.loadingOrders)
        let messageCountBeforeProceed = sut.messages.count

        // When
        sut.proceedToChat()

        // Then
        #expect(sut.messages.count == messageCountBeforeProceed + 1)
        if case .text = sut.messages.last?.content {
            // Success
        } else {
            Issue.record("Expected text greeting after proceeding to chat")
        }
    }

    @Test func proceedToChat_sets_hasProceededToChat() async {
        // Given
        let sut = makeSUT(diagnosticsService: makeOfflineDiagnosticsService())
        sut.showGreeting()
        await sut.selectIssue(.loadingOrders)
        #expect(sut.hasProceededToChat == false)

        // When
        sut.proceedToChat()

        // Then
        #expect(sut.hasProceededToChat == true)
    }

    // MARK: - Send Message Error Handling Tests

    @Test func sendMessage_when_failure_with_429_then_state_is_rate_limit_error() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            if case let .sendMessage(_, _, _, _, _, completion) = action {
                completion(.failure(NetworkError.unacceptableStatusCode(statusCode: 429, response: nil)))
            }
        }
        let sut = makeSUT(entryPoint: .preLogin, stores: stores)
        sut.inputText = "hello"

        // When
        await sut.sendMessage()

        // Then
        guard case let .error(message) = sut.state else {
            Issue.record("Expected state to be .error after 429, got \(String(describing: sut.state))")
            return
        }
        #expect(message.contains("limit"), "Expected rate-limit copy, got: \(message)")
    }

    @Test func sendMessage_when_failure_with_500_then_state_is_generic_error() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            if case let .sendMessage(_, _, _, _, _, completion) = action {
                completion(.failure(NetworkError.unacceptableStatusCode(statusCode: 500, response: nil)))
            }
        }
        let sut = makeSUT(entryPoint: .preLogin, stores: stores)
        sut.inputText = "hello"

        // When
        await sut.sendMessage()

        // Then
        guard case let .error(message) = sut.state else {
            Issue.record("Expected state to be .error after 500, got \(String(describing: sut.state))")
            return
        }
        #expect(message.contains("We couldn't connect to AI chat right now."), "Expected generic copy, got: \(message)")
    }

    @Test func sendMessage_when_failure_then_marks_last_user_message_as_failed() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            if case let .sendMessage(_, _, _, _, _, completion) = action {
                completion(.failure(NetworkError.unacceptableStatusCode(statusCode: 500, response: nil)))
            }
        }
        let sut = makeSUT(entryPoint: .preLogin, stores: stores)
        sut.inputText = "hello"

        // When
        await sut.sendMessage()

        // Then
        let lastUserMessage = sut.messages.last { $0.role == .user }
        #expect(lastUserMessage?.failed == true, "Expected the failed user bubble to be marked")
    }

    @Test func sendMessage_when_failure_with_timeout_then_state_is_generic_error() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            if case let .sendMessage(_, _, _, _, _, completion) = action {
                completion(.failure(NetworkError.timeout(response: nil)))
            }
        }
        let sut = makeSUT(entryPoint: .preLogin, stores: stores)
        sut.inputText = "hello"

        // When
        await sut.sendMessage()

        // Then
        guard case let .error(message) = sut.state else {
            Issue.record("Expected state to be .error after timeout, got \(String(describing: sut.state))")
            return
        }
        #expect(message.contains("We couldn't connect to AI chat right now."), "Expected generic copy, got: \(message)")
    }

    @Test func sendMessage_tracks_messageSent_with_isFirstMessage_toggling_across_multiple_sends() async {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            completeSendMessageSuccessfully(action)
        }
        let sut = makeSUT(entryPoint: .connectivityTool, stores: stores, analyticsProvider: analyticsProvider)
        analyticsProvider.clearEvents()

        // When
        sut.inputText = "First"
        await sut.sendMessage()
        sut.inputText = "Second"
        await sut.sendMessage()

        // Then
        let messageSentProperties = propertiesList(analyticsProvider, for: "support_chat_message_sent")
        #expect(messageSentProperties.count == 2)
        #expect(messageSentProperties.first?["is_first_message"] as? Bool == true)
        #expect(messageSentProperties.first?["entry_point"] as? String == "connectivity_tool")
        #expect(messageSentProperties.last?["is_first_message"] as? Bool == false)
    }

    @Test func sendMessage_when_response_contains_forwardToHumanSupport_then_tracks_responseReceived_with_flag() async {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            guard case let .sendMessage(_, message, _, _, _, completion) = action else {
                return
            }
            completion(.success(SupportChatResponse(
                chatID: 123,
                sessionID: "session-1",
                botSlug: "test-bot",
                botVersion: "1.0",
                messages: [
                    SupportChatMessage(messageID: 1, role: .user, content: message, context: nil),
                    SupportChatMessage(
                        messageID: 2,
                        role: .bot,
                        content: "Contact support.",
                        context: SupportChatMessageContext(
                            sources: [],
                            flags: SupportChatFlags(forwardToHumanSupport: true, cannedResponse: false, loggedIn: true, branch: nil),
                            supportArea: SupportChatSupportArea(area: .mobileApp, topic: "woo_mobile_issue_orders", confidence: .high)
                        )
                    )
                ]
            )))
        }
        let sut = makeSUT(entryPoint: .connectivityTool, stores: stores, analyticsProvider: analyticsProvider)
        analyticsProvider.clearEvents()

        // When
        sut.inputText = "Help"
        await sut.sendMessage()

        // Then
        assertProperties(
            analyticsProvider,
            event: "support_chat_response_received",
            include: [
                "entry_point": "connectivity_tool",
                "support_area": "mobile-app",
                "support_area_confidence": "high",
                "has_chat_topic": true,
                "forward_to_human_support": true
            ]
        )
    }

    @Test func sendMessage_when_failure_tracks_errorEscalationButtonShown_only_once() async {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            if case let .sendMessage(_, _, _, _, _, completion) = action {
                completion(.failure(NetworkError.unacceptableStatusCode(statusCode: 500, response: nil)))
            }
        }
        let sut = makeSUT(entryPoint: .preLogin, stores: stores, analyticsProvider: analyticsProvider)
        analyticsProvider.clearEvents()

        // When
        sut.inputText = "First"
        await sut.sendMessage()
        sut.dismissError()
        sut.inputText = "Second"
        await sut.sendMessage()

        // Then
        let events = propertiesList(analyticsProvider, for: "support_chat_escalation_button_shown")
        #expect(events.count == 1)
        #expect(events.first?["trigger"] as? String == "error_dialog")
    }

    // MARK: - Execute Action Tests

    @Test func executeAction_enableAnalytics_calls_service_and_reruns_test() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        var enableAnalyticsCalled = false
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsSetting(_, onCompletion):
                // Return false first (disabled), then true after enabling
                onCompletion(.success(enableAnalyticsCalled))
            case let .enableAnalyticsSetting(_, onCompletion):
                enableAnalyticsCalled = true
                onCompletion(.success(()))
            default:
                break
            }
        }
        let diagnosticsService = makeOfflineDiagnosticsService(stores: stores)
        let sut = makeSUT(stores: stores, diagnosticsService: diagnosticsService)
        sut.showGreeting()

        // Run analytics test to get the failure result
        await sut.selectIssue(.loadingAnalytics)

        // Verify we have a failure message
        let hasFailureMessage = sut.messages.contains {
            if case .diagnosticsFailure = $0.content { return true }
            return false
        }
        #expect(hasFailureMessage, "Expected diagnostics failure message before executing action")

        // When
        await sut.executeAction(.enableAnalytics)

        // Then - should have success message after rerun
        let hasSuccessMessage = sut.messages.contains {
            if case .diagnosticsSuccess = $0.content { return true }
            return false
        }
        #expect(hasSuccessMessage, "Expected diagnostics success message after executing action")
        #expect(sut.isExecutingAction == false)
    }

    @Test func executeAction_openNotificationSettings_completes_without_error() async {
        // Given
        // The mock returns no settings URL; the real service would open the Settings app and background the test host.
        let diagnosticsService = MockSupportDiagnosticsService { _ in [] }
        let sut = makeSUT(diagnosticsService: diagnosticsService)

        // When
        await sut.executeAction(.openNotificationSettings)

        // Then
        #expect(diagnosticsService.didRequestNotificationSettings)
        #expect(sut.isExecutingAction == false)
    }

    @Test func executeAction_when_service_throws_then_state_is_error() async {
        // Given — enableAnalytics fails
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            if case let .enableAnalyticsSetting(_, onCompletion) = action {
                onCompletion(.failure(NetworkError.unacceptableStatusCode(statusCode: 500, response: nil)))
            }
        }
        let diagnosticsService = SupportDiagnosticsService(stores: stores)
        let sut = makeSUT(stores: stores, diagnosticsService: diagnosticsService)

        // When
        await sut.executeAction(.enableAnalytics)

        // Then
        guard case .error = sut.state else {
            Issue.record("Expected state to be .error after action failure, got \(String(describing: sut.state))")
            return
        }
        #expect(sut.isExecutingAction == false)
    }

    @Test func executeAction_registerDevice_when_service_throws_then_state_is_device_registration_error() async {
        // Given
        let diagnosticsService = MockSupportDiagnosticsService { _ in [] }
        diagnosticsService.registerDeviceError = NSError(domain: "TestDomain", code: 1)
        let sut = makeSUT(diagnosticsService: diagnosticsService)

        // When
        await sut.executeAction(.registerDevice)

        // Then
        #expect(sut.state == .error(NSLocalizedString(
            "supportChatViewModel.deviceRegistrationErrorMessage",
            value: "We couldn't register your device for push notifications. Please try again.",
            comment: ""
        )))
        #expect(sut.isExecutingAction == false)
    }

    @Test func executeAction_setupJetpack_calls_onStartJetpackSetup() async {
        // Given
        var callbackCalled = false
        let sut = makeSUT(onStartJetpackSetup: { callbackCalled = true })

        // When
        await sut.executeAction(.setupJetpack)

        // Then
        #expect(callbackCalled == true)
        #expect(sut.isExecutingAction == false)
    }

    @Test func executeAction_updateWooCommercePlugin_calls_handler_and_replaces_action_with_retry() async {
        // Given
        let diagnosticsService = MockSupportDiagnosticsService { tests in
            tests.map { test in
                .failure(
                    test: test,
                    failure: .init(errorMessage: "Update required", suggestedAction: .updateWooCommercePlugin)
                )
            }
        }
        var handlerCalled = false
        let sut = makeSUT(
            diagnosticsService: diagnosticsService,
            onUpdateWooCommercePlugin: { onDismissed in
                handlerCalled = true
                onDismissed()
            }
        )
        await sut.selectIssue(.receivingNotifications)

        // When
        await sut.executeAction(.updateWooCommercePlugin)

        // Then
        #expect(handlerCalled == true)
        #expect(sut.isExecutingAction == false)
        guard case .diagnosticsFailure(let result) = sut.messages.last?.content else {
            Issue.record("Expected diagnostics failure message after update plugin action")
            return
        }
        #expect(result.suggestedAction == .retryDiagnostics)
    }

    @Test func executeAction_openPushNotificationPreferences_calls_handler_and_replaces_action_with_retry() async {
        // Given
        let diagnosticsService = MockSupportDiagnosticsService { tests in
            tests.map { test in
                .failure(
                    test: test,
                    failure: .init(errorMessage: "Preferences disabled", suggestedAction: .openPushNotificationPreferences)
                )
            }
        }
        var handlerCalled = false
        let sut = makeSUT(
            diagnosticsService: diagnosticsService,
            onOpenPushNotificationPreferences: { onDismissed in
                handlerCalled = true
                onDismissed()
            }
        )
        await sut.selectIssue(.receivingNotifications)

        // When
        await sut.executeAction(.openPushNotificationPreferences)

        // Then
        #expect(handlerCalled == true)
        #expect(sut.isExecutingAction == false)
        guard case .diagnosticsFailure(let result) = sut.messages.last?.content else {
            Issue.record("Expected diagnostics failure message after open preferences action")
            return
        }
        #expect(result.suggestedAction == .retryDiagnostics)
    }

    // MARK: - Resume Chat Tests

    @Test(.timeLimit(.minutes(1)))
    func resumeIfNeeded_when_chat_flagged_for_human_support_then_sets_shouldPromptHumanSupport() async {
        // Given
        let chatID: Int64 = 123
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        await confirmation { fetchCompleted in
            stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
                switch action {
                case let .fetchChat(_, _, _, completion):
                    let flaggedMessage = SupportChatMessage(
                        messageID: 2,
                        role: .bot,
                        content: "Please contact support.",
                        context: SupportChatMessageContext(
                            sources: [],
                            flags: SupportChatFlags(
                                forwardToHumanSupport: true,
                                cannedResponse: false,
                                loggedIn: true,
                                branch: nil
                            )
                        )
                    )
                    let response = SupportChatResponse(
                        chatID: chatID,
                        sessionID: "session-1",
                        botSlug: "test-bot",
                        botVersion: "1.0",
                        messages: [
                            SupportChatMessage(messageID: 1, role: .user, content: "Help", context: nil),
                            flaggedMessage
                        ]
                    )
                    completion(.success(response))
                    fetchCompleted()
                default:
                    break
                }
            }
            let sut = SupportChatViewModel(
                mobileStatusReportProvider: MockMobileStatusReportProvider(),
                entryPoint: .chatHistory,
                stores: stores,
                chatID: chatID,
                onContactHumanSupport: Self.noopContactHumanSupport
            )

            // When
            sut.resumeIfNeeded()
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func resumeIfNeeded_when_chat_flagged_for_human_support_then_filters_flagged_message() async {
        // Given
        let chatID: Int64 = 123
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .chatHistory,
            stores: stores,
            chatID: chatID,
            onContactHumanSupport: Self.noopContactHumanSupport
        )

        await confirmation { fetchCompleted in
            stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
                switch action {
                case let .fetchChat(_, _, _, completion):
                    let flaggedMessage = SupportChatMessage(
                        messageID: 2,
                        role: .bot,
                        content: "Please contact support.",
                        context: SupportChatMessageContext(
                            sources: [],
                            flags: SupportChatFlags(
                                forwardToHumanSupport: true,
                                cannedResponse: false,
                                loggedIn: true,
                                branch: nil
                            )
                        )
                    )
                    let response = SupportChatResponse(
                        chatID: chatID,
                        sessionID: "session-1",
                        botSlug: "test-bot",
                        botVersion: "1.0",
                        messages: [
                            SupportChatMessage(messageID: 1, role: .user, content: "Help", context: nil),
                            flaggedMessage
                        ]
                    )
                    completion(.success(response))
                    fetchCompleted()
                default:
                    break
                }
            }

            // When
            sut.resumeIfNeeded()
        }

        // Then
        #expect(sut.shouldPromptHumanSupport == true)
        #expect(sut.messages.count == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func resumeIfNeeded_when_chat_not_flagged_then_shouldPromptHumanSupport_is_false() async {
        // Given
        let chatID: Int64 = 123
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .chatHistory,
            stores: stores,
            chatID: chatID,
            onContactHumanSupport: Self.noopContactHumanSupport
        )

        await confirmation { fetchCompleted in
            stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
                switch action {
                case let .fetchChat(_, _, _, completion):
                    let response = SupportChatResponse(
                        chatID: chatID,
                        sessionID: "session-1",
                        botSlug: "test-bot",
                        botVersion: "1.0",
                        messages: [
                            SupportChatMessage(messageID: 1, role: .user, content: "Help", context: nil),
                            SupportChatMessage(messageID: 2, role: .bot, content: "How can I help?", context: nil)
                        ]
                    )
                    completion(.success(response))
                    fetchCompleted()
                default:
                    break
                }
            }

            // When
            sut.resumeIfNeeded()
        }

        // Then
        #expect(sut.shouldPromptHumanSupport == false)
        #expect(sut.messages.count == 2)
        #expect(sut.canEscalateToHumanSupport == true)
    }

    @Test(.timeLimit(.minutes(1)))
    func resumeIfNeeded_when_chat_has_no_persisted_bot_response_then_canEscalateToHumanSupport_is_true() async {
        // Given
        let chatID: Int64 = 123
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .chatHistory,
            stores: stores,
            chatID: chatID,
            onContactHumanSupport: Self.noopContactHumanSupport
        )

        await confirmation { fetchCompleted in
            stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
                switch action {
                case let .fetchChat(_, _, _, completion):
                    let response = SupportChatResponse(
                        chatID: chatID,
                        sessionID: "session-1",
                        botSlug: "test-bot",
                        botVersion: "1.0",
                        messages: [
                            SupportChatMessage(messageID: 1, role: .user, content: "Help", context: nil)
                        ]
                    )
                    completion(.success(response))
                    fetchCompleted()
                default:
                    break
                }
            }

            // When
            sut.resumeIfNeeded()
        }

        // Then
        #expect(sut.messages.count == 1)
        #expect(sut.canEscalateToHumanSupport == true)
    }

    @Test func contactHumanSupport_passes_chatID_in_callback() async {
        // Given
        let chatID: Int64 = 456
        var receivedChatID: Int64?
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, _, _, _, _, completion):
                let response = SupportChatResponse(
                    chatID: chatID,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: 1, role: .user, content: "Hello", context: nil),
                        SupportChatMessage(
                            messageID: 2,
                            role: .bot,
                            content: "Please contact support.",
                            context: SupportChatMessageContext(
                                sources: [],
                                flags: SupportChatFlags(
                                    forwardToHumanSupport: true,
                                    cannedResponse: false,
                                    loggedIn: true,
                                    branch: nil
                                )
                            )
                        )
                    ]
                )
                completion(.success(response))
            default:
                break
            }
        }

        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .preLogin,
            stores: stores,
            onContactHumanSupport: { chatID, _, _, _, _ in
                receivedChatID = chatID
            }
        )

        sut.inputText = "Hello"
        await sut.sendMessage()

        // When
        sut.contactHumanSupport()

        // Then
        #expect(receivedChatID == chatID)
    }

    @Test func contactHumanSupport_before_bot_response_passes_hasReceivedBotResponse_false() {
        // Given
        var receivedHasBotResponse: Bool?
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .preLogin,
            onContactHumanSupport: { _, _, _, _, hasReceivedBotResponse in
                receivedHasBotResponse = hasReceivedBotResponse
            }
        )

        // When
        sut.contactHumanSupport()

        // Then
        #expect(receivedHasBotResponse == false)
    }

    @Test func contactHumanSupport_when_first_message_is_sending_then_does_not_contact_support_or_track_tap() async {
        // Given
        var didContactHumanSupport = false
        let analyticsProvider = MockAnalyticsProvider()
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let sut = makeSUT(
            entryPoint: .preLogin,
            stores: stores,
            analyticsProvider: analyticsProvider,
            onContactHumanSupport: { _, _, _, _, _ in
                didContactHumanSupport = true
            }
        )
        sut.inputText = "Hello"
        await sut.sendMessage()
        analyticsProvider.clearEvents()

        // When
        sut.contactHumanSupport()

        // Then
        #expect(sut.state == .sending)
        #expect(sut.isContactHumanSupportButtonEnabled == false)
        #expect(didContactHumanSupport == false)
        #expect(analyticsProvider.receivedEvents.contains("support_chat_escalation_tapped") == false)
    }

    @Test func contactHumanSupport_after_bot_response_passes_hasReceivedBotResponse_true() async {
        // Given
        var receivedHasBotResponse: Bool?
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            completeSendMessageSuccessfully(action)
        }
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .preLogin,
            stores: stores,
            onContactHumanSupport: { _, _, _, _, hasReceivedBotResponse in
                receivedHasBotResponse = hasReceivedBotResponse
            }
        )
        sut.inputText = "Hello"
        await sut.sendMessage()

        // When
        sut.contactHumanSupport()

        // Then
        #expect(receivedHasBotResponse == true)
    }

    @Test func contactHumanSupport_when_prefetched_systemStatusReport_then_passes_it_in_supportAreaInfo() async {
        // Given
        let prefetchedReport = "### Pre-fetched System Status Report ###"
        var receivedSupportAreaInfo: SupportAreaInfo?
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, _, _, _, _, completion):
                let response = SupportChatResponse(
                    chatID: 123,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: 1, role: .user, content: "Hello", context: nil),
                        SupportChatMessage(
                            messageID: 2,
                            role: .bot,
                            content: "Please contact support.",
                            context: SupportChatMessageContext(
                                sources: [],
                                flags: SupportChatFlags(
                                    forwardToHumanSupport: true,
                                    cannedResponse: false,
                                    loggedIn: true,
                                    branch: nil
                                ),
                                supportArea: SupportChatSupportArea(area: .mobileApp, topic: "woo_mobile_issue_orders", confidence: .high)
                            )
                        )
                    ]
                )
                completion(.success(response))
            default:
                break
            }
        }

        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .connectivityTool,
            stores: stores,
            systemStatusReport: prefetchedReport,
            onContactHumanSupport: { _, _, supportAreaInfo, _, _ in
                receivedSupportAreaInfo = supportAreaInfo
            }
        )

        sut.inputText = "Hello"
        await sut.sendMessage()

        // When
        sut.contactHumanSupport()

        // Then
        #expect(receivedSupportAreaInfo?.topic == "woo_mobile_issue_orders")
        #expect(receivedSupportAreaInfo?.systemStatusReport == prefetchedReport)
    }

    @Test func contactHumanSupport_tracks_escalationTapped_with_source() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let sut = makeSUT(entryPoint: .preLogin, analyticsProvider: analyticsProvider)
        analyticsProvider.clearEvents()

        // When
        sut.contactHumanSupport(source: .banner)

        // Then
        assertProperties(
            analyticsProvider,
            event: "support_chat_escalation_tapped",
            include: [
                "source": "banner",
                "entry_point": "pre_login",
                "user_message_count": 0,
                "support_area": "unknown",
                "support_area_confidence": "unknown"
            ]
        )
    }

    // MARK: - canEscalateToHumanSupport Tests

    @Test func canEscalateToHumanSupport_is_true_initially_when_input_area_is_visible() {
        // Given
        let sut = makeSUT(entryPoint: .connectivityTool)

        // Then
        #expect(sut.canEscalateToHumanSupport == true)
    }

    @Test func canEscalateToHumanSupport_is_true_when_only_bot_greeting_exists() {
        // Given
        let sut = makeSUT(entryPoint: .connectivityTool)

        // When
        sut.showGreeting()

        // Then
        #expect(sut.messages.contains(where: { $0.role == .bot }))
        #expect(sut.canEscalateToHumanSupport == true)
    }

    @Test func canEscalateToHumanSupport_becomes_true_after_first_user_message_is_sent() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            completeSendMessageSuccessfully(action)
        }
        let sut = makeSUT(entryPoint: .preLogin, stores: stores)

        // When
        sut.inputText = "Hello"
        await sut.sendMessage()

        // Then
        #expect(sut.canEscalateToHumanSupport == true)
    }

    @Test func canEscalateToHumanSupport_remains_true_when_sending_message_fails() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            if case let .sendMessage(_, _, _, _, _, completion) = action {
                completion(.failure(NetworkError.unacceptableStatusCode(statusCode: 500, response: nil)))
            }
        }
        let sut = makeSUT(entryPoint: .preLogin, stores: stores)

        // When
        sut.inputText = "Hello"
        await sut.sendMessage()

        // Then
        #expect(sut.canEscalateToHumanSupport == true)
    }

    @Test func canEscalateToHumanSupport_is_true_for_helpAndSupport_entry_after_proceedToChat() async {
        // Given — helpAndSupport entry shows issue picker first; input area is hidden
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            completeSendMessageSuccessfully(action)
        }
        let sut = makeSUT(entryPoint: .helpAndSupport, stores: stores)
        sut.showGreeting()

        // When — proceed to chat
        sut.proceedToChat()

        // Then
        #expect(sut.shouldShowInputArea == true)
        #expect(sut.canEscalateToHumanSupport == true)
    }

    @Test func canEscalateToHumanSupport_is_true_after_helpAndSupport_picker_selection() async {
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            completeSendMessageSuccessfully(action)
        }
        let sut = makeSUT(entryPoint: .helpAndSupport, stores: stores)
        sut.showGreeting()

        // When — pick the no-diagnostics path so we land in chat without manual `proceedToChat`
        await sut.selectIssue(.other)

        // Then
        #expect(sut.hasProceededToChat == true)
        #expect(sut.messages.contains(where: { $0.role == .user }))
        #expect(sut.canEscalateToHumanSupport == true)
    }

    @Test func canEscalateToHumanSupport_is_true_for_helpAndSupport_entry_when_issue_picker_is_visible() {
        // Given — helpAndSupport entry shows the issue picker; input area is hidden until proceedToChat
        let sut = makeSUT(entryPoint: .helpAndSupport)

        // When
        sut.showGreeting()

        // Then
        #expect(sut.shouldShowInputArea == false)
        #expect(sut.canEscalateToHumanSupport == true)
    }

    @Test func markChatTicketCreated_flips_hasCreatedTicket_and_hides_toolbar() async {
        // Given — a live chat with at least one user message so the toolbar would otherwise be visible
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            completeSendMessageSuccessfully(action)
        }
        let sut = makeSUT(entryPoint: .preLogin, stores: stores)
        sut.inputText = "Hello"
        await sut.sendMessage()
        #expect(sut.canEscalateToHumanSupport == true)

        // When
        sut.markChatTicketCreated()

        // Then
        #expect(sut.hasCreatedTicket == true)
        #expect(sut.canEscalateToHumanSupport == false)
    }

    @Test func trackResolutionButtonShownIfNeeded_tracks_once() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let sut = makeSUT(entryPoint: .connectivityTool, analyticsProvider: analyticsProvider)
        analyticsProvider.clearEvents()

        // When
        sut.trackResolutionButtonShownIfNeeded()
        sut.trackResolutionButtonShownIfNeeded()

        // Then
        let events = propertiesList(analyticsProvider, for: "support_chat_resolution_button_shown")
        #expect(events.count == 1)
        #expect(events.first?["entry_point"] as? String == "connectivity_tool")
    }

    @Test func canEscalateToHumanSupport_is_false_when_hasCreatedTicket_is_true() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            completeSendMessageSuccessfully(action)
        }
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .preLogin,
            stores: stores,
            hasCreatedTicket: true,
            onContactHumanSupport: Self.noopContactHumanSupport
        )

        // When — append a user message so the only failing condition is hasCreatedTicket
        sut.inputText = "Hello"
        await sut.sendMessage()

        // Then
        #expect(sut.canEscalateToHumanSupport == false)
    }

    @Test func canEscalateToHumanSupport_is_false_when_chat_is_resolved() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            completeSendMessageSuccessfully(action)
        }
        let sut = makeSUT(entryPoint: .preLogin, stores: stores)
        sut.inputText = "Hello"
        await sut.sendMessage()
        #expect(sut.canEscalateToHumanSupport == true)

        // When
        sut.markChatResolved()

        // Then
        #expect(sut.canEscalateToHumanSupport == false)
    }

    // MARK: - Contact Human Support Button Enabled Tests

    @Test func isContactHumanSupportButtonEnabled_is_false_when_first_message_is_sending_before_chat_is_created() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let sut = makeSUT(entryPoint: .preLogin, stores: stores)

        // When
        sut.inputText = "Hello"
        await sut.sendMessage()

        // Then
        #expect(sut.state == .sending)
        #expect(sut.isContactHumanSupportButtonEnabled == false)
    }

    @Test func isContactHumanSupportButtonEnabled_is_true_when_existing_chat_is_sending_message() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .chatHistory,
            stores: stores,
            chatID: 123,
            sessionID: "session-1",
            onContactHumanSupport: Self.noopContactHumanSupport
        )

        // When
        sut.inputText = "Hello"
        await sut.sendMessage()

        // Then
        #expect(sut.state == .sending)
        #expect(sut.isContactHumanSupportButtonEnabled == true)
    }

    // MARK: - Issue Picker Enabled Tests

    @Test func isIssuePickerEnabled_is_false_when_ticket_has_been_created() {
        // Given
        let sut = makeSUT()

        // When
        sut.markChatTicketCreated()

        // Then
        #expect(sut.isIssuePickerEnabled == false)
    }

    @Test func isIssuePickerEnabled_is_false_when_issue_has_been_selected() async {
        // Given
        let sut = makeSUT()

        // When
        await sut.selectIssue(.other)

        // Then
        #expect(sut.isIssuePickerEnabled == false)
    }

    // MARK: - Resolved Button Tests

    @Test func shouldShowResolvedButton_when_last_bot_message_is_resolved_then_returns_true() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            guard case let .sendMessage(_, message, _, _, _, completion) = action else {
                return
            }

            let response = SupportChatResponse(
                chatID: 123,
                sessionID: "session-1",
                botSlug: "test-bot",
                botVersion: "1.0",
                messages: [
                    SupportChatMessage(messageID: 1, role: .user, content: message, context: nil),
                    SupportChatMessage(
                        messageID: 2,
                        role: .bot,
                        content: "Glad that helped.",
                        context: SupportChatMessageContext(sources: [], flags: nil, isResolved: true)
                    )
                ]
            )
            completion(.success(response))
        }
        let sut = makeSUT(entryPoint: .connectivityTool, stores: stores)

        // When
        sut.inputText = "That fixed it"
        await sut.sendMessage()

        // Then
        #expect(sut.shouldShowResolvedButton == true)
    }

    @Test func shouldShowResolvedButton_when_last_bot_message_is_upvoted_then_returns_true() async {
        // Given
        let messageID: Int64 = 2
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, message, _, _, _, completion):
                let response = SupportChatResponse(
                    chatID: 123,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: 1, role: .user, content: message, context: nil),
                        SupportChatMessage(messageID: messageID, role: .bot, content: "Try this.", context: nil)
                    ]
                )
                completion(.success(response))
            case let .submitFeedback(_, _, _, _, _, onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }
        let sut = makeSUT(entryPoint: .connectivityTool, stores: stores)
        sut.inputText = "Help"
        await sut.sendMessage()
        #expect(sut.shouldShowResolvedButton == false)

        // When
        sut.submitFeedback(messageID: messageID, upvoted: true)

        // Then
        #expect(sut.shouldShowResolvedButton == true)
    }

    @Test func sendMessage_when_last_bot_message_is_resolved_then_appends_resolved_prompt() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            guard case let .sendMessage(_, message, _, _, _, completion) = action else {
                return
            }

            let response = SupportChatResponse(
                chatID: 123,
                sessionID: "session-1",
                botSlug: "test-bot",
                botVersion: "1.0",
                messages: [
                    SupportChatMessage(messageID: 1, role: .user, content: message, context: nil),
                    SupportChatMessage(
                        messageID: 2,
                        role: .bot,
                        content: "Glad that helped.",
                        context: SupportChatMessageContext(sources: [], flags: nil, isResolved: true)
                    )
                ]
            )
            completion(.success(response))
        }
        let sut = makeSUT(entryPoint: .connectivityTool, stores: stores)

        // When
        sut.inputText = "That fixed it"
        await sut.sendMessage()

        // Then
        let prompt = try #require(sut.messages.last)
        #expect(prompt.role == .bot)
        #expect(prompt.messageID == nil)
        #expect(prompt.content == .resolvedPrompt)
    }

    @Test func submitFeedback_when_upvoting_last_bot_message_then_appends_resolved_prompt() async throws {
        // Given
        let messageID: Int64 = 2
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, message, _, _, _, completion):
                let response = SupportChatResponse(
                    chatID: 123,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: 1, role: .user, content: message, context: nil),
                        SupportChatMessage(messageID: messageID, role: .bot, content: "Try this.", context: nil)
                    ]
                )
                completion(.success(response))
            case let .submitFeedback(_, _, _, _, _, onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }
        let sut = makeSUT(entryPoint: .connectivityTool, stores: stores)
        sut.inputText = "Help"
        await sut.sendMessage()

        // When
        sut.submitFeedback(messageID: messageID, upvoted: true)

        // Then
        let prompt = try #require(sut.messages.last)
        #expect(prompt.role == .bot)
        #expect(prompt.messageID == nil)
        #expect(prompt.content == .resolvedPrompt)
    }

    @Test func submitFeedback_when_resolved_prompt_already_exists_then_does_not_append_duplicate_prompt() async {
        // Given
        let messageID: Int64 = 2
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, message, _, _, _, completion):
                let response = SupportChatResponse(
                    chatID: 123,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: 1, role: .user, content: message, context: nil),
                        SupportChatMessage(
                            messageID: messageID,
                            role: .bot,
                            content: "Glad that helped.",
                            context: SupportChatMessageContext(sources: [], flags: nil, isResolved: true)
                        )
                    ]
                )
                completion(.success(response))
            case let .submitFeedback(_, _, _, _, _, onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }
        let sut = makeSUT(entryPoint: .connectivityTool, stores: stores)
        sut.inputText = "That fixed it"
        await sut.sendMessage()
        let promptCount = sut.messages.filter { $0.content == .resolvedPrompt }.count

        // When
        sut.submitFeedback(messageID: messageID, upvoted: true)

        // Then
        #expect(promptCount == 1)
        #expect(sut.messages.filter { $0.content == .resolvedPrompt }.count == 1)
    }

    @Test func shouldShowResolvedButton_when_last_bot_message_is_downvoted_then_returns_false() async {
        // Given
        let messageID: Int64 = 2
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, message, _, _, _, completion):
                let response = SupportChatResponse(
                    chatID: 123,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: 1, role: .user, content: message, context: nil),
                        SupportChatMessage(messageID: messageID, role: .bot, content: "Try this.", context: nil)
                    ]
                )
                completion(.success(response))
            case let .submitFeedback(_, _, _, _, _, onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }
        let sut = makeSUT(entryPoint: .connectivityTool, stores: stores)
        sut.inputText = "Help"
        await sut.sendMessage()

        // When
        sut.submitFeedback(messageID: messageID, upvoted: false)

        // Then
        #expect(sut.shouldShowResolvedButton == false)
    }

    @Test func shouldShowResolvedButton_when_two_bot_responses_excluding_greeting_and_issue_picker_then_returns_true() async {
        // Given
        var botMessageID: Int64 = 1
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            guard case let .sendMessage(_, message, _, _, _, completion) = action else {
                return
            }

            botMessageID += 1
            let response = SupportChatResponse(
                chatID: 123,
                sessionID: "session-1",
                botSlug: "test-bot",
                botVersion: "1.0",
                messages: [
                    SupportChatMessage(messageID: botMessageID - 1, role: .user, content: message, context: nil),
                    SupportChatMessage(messageID: botMessageID, role: .bot, content: "Bot response", context: nil)
                ]
            )
            completion(.success(response))
        }
        let sut = makeSUT(entryPoint: .helpAndSupport, stores: stores)
        sut.showGreeting()
        await sut.selectIssue(.other)

        // When
        sut.inputText = "First question"
        await sut.sendMessage()
        #expect(sut.shouldShowResolvedButton == false)

        sut.inputText = "Follow up"
        await sut.sendMessage()

        // Then
        #expect(sut.shouldShowResolvedButton == true)
    }

    @Test func shouldShowResolvedButton_when_shouldPromptHumanSupport_then_returns_false() async {
        // Given
        var sendCount = 0
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            guard case let .sendMessage(_, message, _, _, _, completion) = action else {
                return
            }

            sendCount += 1
            let response: SupportChatResponse
            if sendCount <= 2 {
                response = SupportChatResponse(
                    chatID: 123,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: Int64(sendCount * 2 - 1), role: .user, content: message, context: nil),
                        SupportChatMessage(messageID: Int64(sendCount * 2), role: .bot, content: "Bot response", context: nil)
                    ]
                )
            } else {
                response = SupportChatResponse(
                    chatID: 123,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: 5, role: .user, content: message, context: nil),
                        SupportChatMessage(
                            messageID: 6,
                            role: .bot,
                            content: "Contact support.",
                            context: SupportChatMessageContext(
                                sources: [],
                                flags: SupportChatFlags(forwardToHumanSupport: true, cannedResponse: false, loggedIn: true, branch: nil)
                            )
                        )
                    ]
                )
            }
            completion(.success(response))
        }
        let sut = makeSUT(entryPoint: .connectivityTool, stores: stores)
        sut.inputText = "First question"
        await sut.sendMessage()
        sut.inputText = "Follow up"
        await sut.sendMessage()
        #expect(sut.shouldShowResolvedButton == true)

        // When
        sut.inputText = "Still need help"
        await sut.sendMessage()

        // Then
        #expect(sut.shouldPromptHumanSupport == true)
        #expect(sut.shouldShowResolvedButton == false)
    }

    @Test func markChatResolved_when_shouldShowResolvedButton_then_hides_resolved_button() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            guard case let .sendMessage(_, message, _, _, _, completion) = action else {
                return
            }

            let response = SupportChatResponse(
                chatID: 123,
                sessionID: "session-1",
                botSlug: "test-bot",
                botVersion: "1.0",
                messages: [
                    SupportChatMessage(messageID: 1, role: .user, content: message, context: nil),
                    SupportChatMessage(
                        messageID: 2,
                        role: .bot,
                        content: "Glad that helped.",
                        context: SupportChatMessageContext(sources: [], flags: nil, isResolved: true)
                    )
                ]
            )
            completion(.success(response))
        }
        let sut = makeSUT(entryPoint: .connectivityTool, stores: stores)
        sut.inputText = "That fixed it"
        await sut.sendMessage()
        #expect(sut.shouldShowResolvedButton == true)

        // When
        sut.markChatResolved()

        // Then
        #expect(sut.isChatResolved == true)
        #expect(sut.shouldShowResolvedButton == false)
    }

    @Test func markChatResolved_tracks_markResolvedTapped() {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let sut = makeSUT(entryPoint: .connectivityTool, analyticsProvider: analyticsProvider)
        analyticsProvider.clearEvents()

        // When
        sut.markChatResolved()

        // Then
        #expect(analyticsProvider.receivedEvents == ["support_chat_mark_resolved_tapped"])
    }

    // MARK: - Feedback Tests

    @Test func chatMessage_shouldShowFeedbackButtons_when_bot_message_is_resolved_then_returns_false() {
        // Given
        let message = SupportChatViewModel.ChatMessage(
            role: .bot,
            text: "This should solve the issue.",
            messageID: 123,
            isResolved: true
        )

        // Then
        #expect(message.shouldShowFeedbackButtons == false)
    }

    @Test func submitFeedback_when_valid_messageID_then_dispatches_action() async {
        // Given
        let chatID: Int64 = 123
        let sessionID = "session-1"
        let messageID: Int64 = 456
        let botSlug = "test-bot"
        var receivedFeedback: (botSlug: String, chatID: Int64, messageID: Int64, sessionID: String, upvoted: Bool)?
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, _, _, _, _, completion):
                let response = SupportChatResponse(
                    chatID: chatID,
                    sessionID: sessionID,
                    botSlug: botSlug,
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: 1, role: .user, content: "Help", context: nil),
                        SupportChatMessage(messageID: messageID, role: .bot, content: "How can I help?", context: nil)
                    ]
                )
                completion(.success(response))
            case let .submitFeedback(botSlug, chatID, messageID, sessionID, upvoted, onCompletion):
                receivedFeedback = (botSlug, chatID, messageID, sessionID, upvoted)
                onCompletion(.success(()))
            default:
                break
            }
        }

        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            botSlug: botSlug,
            entryPoint: .connectivityTool,
            stores: stores,
            analytics: WooAnalytics(analyticsProvider: MockAnalyticsProvider()),
            onContactHumanSupport: Self.noopContactHumanSupport
        )
        sut.inputText = "Help"
        await sut.sendMessage()

        // When
        sut.submitFeedback(messageID: messageID, upvoted: true)

        // Then
        #expect(receivedFeedback?.botSlug == botSlug)
        #expect(receivedFeedback?.chatID == chatID)
        #expect(receivedFeedback?.messageID == messageID)
        #expect(receivedFeedback?.sessionID == sessionID)
        #expect(receivedFeedback?.upvoted == true)
    }

    @Test func submitFeedback_when_already_rated_then_does_not_dispatch_again() async {
        // Given
        let chatID: Int64 = 123
        let messageID: Int64 = 456
        var feedbackCallCount = 0
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, _, _, _, _, completion):
                let response = SupportChatResponse(
                    chatID: chatID,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: messageID, role: .bot, content: "Hello", context: nil)
                    ]
                )
                completion(.success(response))
            case let .submitFeedback(_, _, _, _, _, onCompletion):
                feedbackCallCount += 1
                onCompletion(.success(()))
            default:
                break
            }
        }

        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .connectivityTool,
            stores: stores,
            analytics: WooAnalytics(analyticsProvider: MockAnalyticsProvider()),
            onContactHumanSupport: Self.noopContactHumanSupport
        )
        sut.inputText = "Hello"
        await sut.sendMessage()

        // When - rate twice
        sut.submitFeedback(messageID: messageID, upvoted: true)
        sut.submitFeedback(messageID: messageID, upvoted: false)

        // Then - only one call
        #expect(feedbackCallCount == 1)
    }

    @Test func submitFeedback_when_upvoted_stores_rating_direction() async {
        // Given
        let chatID: Int64 = 123
        let messageID: Int64 = 456
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, _, _, _, _, completion):
                let response = SupportChatResponse(
                    chatID: chatID,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: messageID, role: .bot, content: "Hello", context: nil)
                    ]
                )
                completion(.success(response))
            case let .submitFeedback(_, _, _, _, _, onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }

        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .connectivityTool,
            stores: stores,
            analytics: WooAnalytics(analyticsProvider: MockAnalyticsProvider()),
            onContactHumanSupport: Self.noopContactHumanSupport
        )
        sut.inputText = "Hello"
        await sut.sendMessage()

        // When
        sut.submitFeedback(messageID: messageID, upvoted: true)

        // Then
        #expect(sut.messageRatings[messageID] == true)
    }

    @Test func submitFeedback_when_downvoted_stores_rating_direction() async {
        // Given
        let chatID: Int64 = 123
        let messageID: Int64 = 456
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, _, _, _, _, completion):
                let response = SupportChatResponse(
                    chatID: chatID,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: messageID, role: .bot, content: "Hello", context: nil)
                    ]
                )
                completion(.success(response))
            case let .submitFeedback(_, _, _, _, _, onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }

        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .connectivityTool,
            stores: stores,
            analytics: WooAnalytics(analyticsProvider: MockAnalyticsProvider()),
            onContactHumanSupport: Self.noopContactHumanSupport
        )
        sut.inputText = "Hello"
        await sut.sendMessage()

        // When
        sut.submitFeedback(messageID: messageID, upvoted: false)

        // Then
        #expect(sut.messageRatings[messageID] == false)
    }

    @Test func submitFeedback_tracks_analytics_event() async {
        // Given
        let chatID: Int64 = 123
        let messageID: Int64 = 456
        let analyticsProvider = MockAnalyticsProvider()
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, _, _, _, _, completion):
                let response = SupportChatResponse(
                    chatID: chatID,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: messageID, role: .bot, content: "Hello", context: nil)
                    ]
                )
                completion(.success(response))
            case let .submitFeedback(_, _, _, _, _, onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }

        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .connectivityTool,
            stores: stores,
            analytics: WooAnalytics(analyticsProvider: analyticsProvider),
            onContactHumanSupport: Self.noopContactHumanSupport
        )
        sut.inputText = "Hello"
        await sut.sendMessage()

        // When
        sut.submitFeedback(messageID: messageID, upvoted: false)

        // Then
        #expect(analyticsProvider.receivedEvents.contains("support_chat_feedback_submitted"))
        #expect(analyticsProvider.received(event: "support_chat_feedback_submitted", with: ["rating": "down"]))
    }

    @Test func submitFeedback_tracks_rating_entryPoint_supportArea_and_userMessageCount() async {
        // Given
        let chatID: Int64 = 123
        let messageID: Int64 = 456
        let analyticsProvider = MockAnalyticsProvider()
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            switch action {
            case let .sendMessage(_, message, _, _, _, completion):
                completion(.success(SupportChatResponse(
                    chatID: chatID,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: 1, role: .user, content: message, context: nil),
                        SupportChatMessage(
                            messageID: messageID,
                            role: .bot,
                            content: "Hello",
                            context: SupportChatMessageContext(
                                sources: [],
                                flags: nil,
                                supportArea: SupportChatSupportArea(area: .mobileApp, topic: "woo_mobile_issue_orders", confidence: .high)
                            )
                        )
                    ]
                )))
            case let .submitFeedback(_, _, _, _, _, onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }

        let sut = makeSUT(entryPoint: .connectivityTool, stores: stores, analyticsProvider: analyticsProvider)
        sut.inputText = "Help"
        await sut.sendMessage()
        analyticsProvider.clearEvents()

        // When
        sut.submitFeedback(messageID: messageID, upvoted: true)

        // Then
        assertProperties(
            analyticsProvider,
            event: "support_chat_feedback_submitted",
            include: [
                "rating": "up",
                "entry_point": "connectivity_tool",
                "support_area": "mobile-app",
                "support_area_confidence": "high",
                "user_message_count": 1
            ]
        )
    }

    @Test func sendMessage_when_success_then_bot_message_has_messageID() async {
        // Given
        let messageID: Int64 = 789
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            if case let .sendMessage(_, _, _, _, _, completion) = action {
                let response = SupportChatResponse(
                    chatID: 123,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: 1, role: .user, content: "Hello", context: nil),
                        SupportChatMessage(messageID: messageID, role: .bot, content: "Hi there!", context: nil)
                    ]
                )
                completion(.success(response))
            }
        }

        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .connectivityTool,
            stores: stores,
            onContactHumanSupport: Self.noopContactHumanSupport
        )
        sut.inputText = "Hello"

        // When
        await sut.sendMessage()

        // Then
        let botMessage = sut.messages.first { $0.role == .bot }
        #expect(botMessage?.messageID == messageID)
    }

    @Test func sendMessage_when_success_then_bot_message_isNewInSession_is_true() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))

        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            if case let .sendMessage(_, _, _, _, _, completion) = action {
                let response = SupportChatResponse(
                    chatID: 123,
                    sessionID: "session-1",
                    botSlug: "test-bot",
                    botVersion: "1.0",
                    messages: [
                        SupportChatMessage(messageID: 1, role: .user, content: "Hello", context: nil),
                        SupportChatMessage(messageID: 2, role: .bot, content: "Hi there!", context: nil)
                    ]
                )
                completion(.success(response))
            }
        }

        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .connectivityTool,
            stores: stores,
            onContactHumanSupport: Self.noopContactHumanSupport
        )
        sut.inputText = "Hello"

        // When
        await sut.sendMessage()

        // Then
        let botMessage = sut.messages.first { $0.role == .bot }
        #expect(botMessage?.isNewInSession == true)
    }

    @Test(.timeLimit(.minutes(1)))
    func resumeIfNeeded_when_success_then_rehydrated_messages_have_isNewInSession_false() async {
        // Given
        let chatID: Int64 = 123
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .chatHistory,
            stores: stores,
            chatID: chatID,
            onContactHumanSupport: Self.noopContactHumanSupport
        )

        await confirmation { fetchCompleted in
            stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
                switch action {
                case let .fetchChat(_, _, _, completion):
                    let response = SupportChatResponse(
                        chatID: chatID,
                        sessionID: "session-1",
                        botSlug: "test-bot",
                        botVersion: "1.0",
                        messages: [
                            SupportChatMessage(messageID: 1, role: .user, content: "Help", context: nil),
                            SupportChatMessage(messageID: 2, role: .bot, content: "How can I help?", context: nil)
                        ]
                    )
                    completion(.success(response))
                    fetchCompleted()
                default:
                    break
                }
            }

            // When
            sut.resumeIfNeeded()
        }

        // Then
        #expect(sut.messages.allSatisfy { $0.isNewInSession == false })
    }

    @Test(.timeLimit(.minutes(1)))
    func resumeIfNeeded_when_sessionID_is_available_then_passes_sessionID_to_fetchChat() async {
        // Given
        let chatID: Int64 = 123
        let sessionID = "session-abc"
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .chatHistory,
            stores: stores,
            chatID: chatID,
            sessionID: sessionID,
            onContactHumanSupport: Self.noopContactHumanSupport
        )
        var receivedSessionID: String?

        await confirmation { fetchCompleted in
            stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
                switch action {
                case let .fetchChat(_, _, sessionID, completion):
                    receivedSessionID = sessionID
                    completion(.success(SupportChatResponse(
                        chatID: chatID,
                        sessionID: "session-new",
                        botSlug: "test-bot",
                        botVersion: "1.0",
                        messages: []
                    )))
                    fetchCompleted()
                default:
                    break
                }
            }

            // When
            sut.resumeIfNeeded()
        }

        // Then
        #expect(receivedSessionID == sessionID)
    }

    @Test func markChatResolved_when_chatID_exists_then_dispatches_markResolved_action() {
        // Given
        let chatID: Int64 = 123
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let sut = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: .chatHistory,
            stores: stores,
            chatID: chatID,
            onContactHumanSupport: Self.noopContactHumanSupport
        )
        var receivedChatID: Int64?
        stores.whenReceivingAction(ofType: SupportChatAction.self) { action in
            guard case let .markResolved(chatID, onCompletion) = action else {
                return
            }
            receivedChatID = chatID
            onCompletion()
        }

        // When
        sut.markChatResolved()

        // Then
        #expect(sut.isChatResolved == true)
        #expect(receivedChatID == chatID)
    }

    // MARK: - Test Helpers

    private func makeRecoveringPaymentService() -> MockSupportDiagnosticsService {
        var accountChecks = 0
        return MockSupportDiagnosticsService { tests in
            tests.map { test in
                guard test == .paymentConfiguration else { return .success(test: test) }
                accountChecks += 1
                return accountChecks == 1 ? .failure(test: test, failure: .init(
                    errorMessage: "Server error",
                    technicalDetails: "checked_at=2026-10-27T12:00:00Z; stage=woocommerce-payments/accounts; server_error; http_status=503",
                    suggestedAction: .retryDiagnostics)) : .success(test: test)
            }
        }
    }

    private func makeNotLivePaymentService() -> MockSupportDiagnosticsService {
        MockSupportDiagnosticsService { tests in
            tests.map { test in
                guard test == .paymentConfiguration else { return .success(test: test) }
                return .init(test: test, isSuccess: true, errorMessage: "Account not live", technicalDetails: nil,
                             suggestedAction: .openPaymentProvider(.wcPay), isInconclusive: true, headline: "Not live", reason: "account_not_live")
            }
        }
    }

    private func makeSUT(
        entryPoint: SupportChatViewModel.EntryPoint = .helpAndSupport,
        stores: StoresManager? = nil,
        diagnosticsService: SupportDiagnosticsServicing? = nil,
        analyticsProvider: MockAnalyticsProvider = MockAnalyticsProvider(),
        onContactHumanSupport: @escaping SupportChatViewModel.ContactHumanSupportCallback = { _, _, _, _, _ in },
        onStartJetpackSetup: @escaping () -> Void = {},
        onUpdateWooCommercePlugin: @escaping (@escaping () -> Void) -> Void = { onDismissed in onDismissed() },
        onOpenPushNotificationPreferences: @escaping (@escaping () -> Void) -> Void = { onDismissed in onDismissed() }
    ) -> SupportChatViewModel {
        let stores = stores ?? MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let viewModel = SupportChatViewModel(
            mobileStatusReportProvider: MockMobileStatusReportProvider(),
            entryPoint: entryPoint,
            stores: stores,
            analytics: WooAnalytics(analyticsProvider: analyticsProvider),
            diagnosticsService: diagnosticsService,
            onContactHumanSupport: onContactHumanSupport,
            onUpdateWooCommercePlugin: onUpdateWooCommercePlugin,
            onOpenPushNotificationPreferences: onOpenPushNotificationPreferences
        )
        viewModel.onStartJetpackSetup = onStartJetpackSetup
        return viewModel
    }

    /// Real diagnostics service that reports a reachable connection but has no stubbed responses,
    /// so the site check fails without performing real network requests.
    private func makeOfflineDiagnosticsService(
        stores: StoresManager = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
    ) -> SupportDiagnosticsService {
        let connectivityObserver = MockConnectivityObserver()
        connectivityObserver.setStatus(.reachable(type: .ethernetOrWiFi))
        return SupportDiagnosticsService(session: stores.sessionManager,
                                         stores: stores,
                                         connectivityObserver: connectivityObserver,
                                         network: MockNetwork())
    }

    private func completeSendMessageSuccessfully(_ action: SupportChatAction) {
        guard case let .sendMessage(botSlug, message, _, _, _, completion) = action else {
            return
        }

        let response = SupportChatResponse(
            chatID: 123,
            sessionID: "session-1",
            botSlug: botSlug,
            botVersion: "1.0",
            messages: [
                SupportChatMessage(messageID: 1, role: .user, content: message, context: nil),
                SupportChatMessage(messageID: 2, role: .bot, content: "How can I help?", context: nil)
            ]
        )
        completion(.success(response))
    }

    private func assertProperties(_ analyticsProvider: MockAnalyticsProvider,
                                  event: String,
                                  include expectedProperties: [String: Any]) {
        let matchingProperties = propertiesList(analyticsProvider, for: event)
        guard let properties = matchingProperties.first else {
            Issue.record("Expected analytics event \(event)")
            return
        }

        for (key, expectedValue) in expectedProperties {
            #expect((properties[key] as? NSObject) == (expectedValue as? NSObject), "Mismatch for \(key)")
        }
    }

    private func propertiesList(_ analyticsProvider: MockAnalyticsProvider,
                                for event: String) -> [[AnyHashable: Any]] {
        var propertyIndex = 0
        var matches: [[AnyHashable: Any]] = []

        for eventName in analyticsProvider.receivedEvents {
            guard propertyIndex < analyticsProvider.receivedProperties.count else {
                break
            }

            let properties = analyticsProvider.receivedProperties[propertyIndex]
            propertyIndex += 1

            if eventName == event {
                matches.append(properties)
            }
        }

        return matches
    }
}

private extension SupportChatViewModel.ChatMessage {
    var textContent: String? {
        guard case let .text(text) = content else {
            return nil
        }
        return text
    }
}

@MainActor
private final class MockSupportDiagnosticsService: SupportDiagnosticsServicing {
    var formattedSystemStatusReport: String?
    var registerDeviceError: Error?

    private let resultProvider: ([SupportDiagnosticsService.Test]) -> [SupportDiagnosticsService.Result]

    init(resultProvider: @escaping ([SupportDiagnosticsService.Test]) -> [SupportDiagnosticsService.Result]) {
        self.resultProvider = resultProvider
    }

    func runTests(_ tests: [SupportDiagnosticsService.Test]) async -> [SupportDiagnosticsService.Result] {
        resultProvider(tests)
    }

    func enableAnalytics() async throws {}

    func registerDevice() async throws {
        if let registerDeviceError {
            throw registerDeviceError
        }
    }

    func enableOrderNotifications(settings: NotificationSettings) async throws {}

    private(set) var didRequestNotificationSettings = false

    func openNotificationSettings() -> URL? {
        didRequestNotificationSettings = true
        return nil
    }
}
