import Testing
import Foundation
import Yosemite
@testable import Networking
@testable import WooCommerce

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct ConnectivityToolViewModelTests {

    // MARK: - testAnalyticsSetting

    @Test func test_testAnalyticsSetting_when_analytics_enabled_then_returns_success() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsSetting(_, onCompletion):
                onCompletion(.success(true))
            default:
                break
            }
        }
        let sut = ConnectivityToolViewModel(session: SessionManager.makeForTesting(authenticated: true), stores: stores)

        // When
        let result = await sut.testAnalyticsSetting()

        // Then
        assertState(result, is: .success)
    }

    @Test func test_testAnalyticsSetting_when_analytics_disabled_then_returns_error_with_enable_action() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsSetting(_, onCompletion):
                onCompletion(.success(false))
            default:
                break
            }
        }
        let sut = ConnectivityToolViewModel(session: SessionManager.makeForTesting(authenticated: true), stores: stores)

        // When
        let result = await sut.testAnalyticsSetting()

        // Then
        guard case let .error(message, actions) = result else {
            Issue.record("Expected .error state but got \(result)")
            return
        }
        #expect(message.contains("not enabled"))
        #expect(actions.contains(where: { $0.title == "Enable Analytics" }))
    }

    @Test func test_testAnalyticsSetting_when_request_fails_then_returns_error_with_technical_details() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let testError = NSError(domain: "TestDomain", code: 500, userInfo: [NSLocalizedDescriptionKey: "Server error"])
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsSetting(_, onCompletion):
                onCompletion(.failure(testError))
            default:
                break
            }
        }
        let sut = ConnectivityToolViewModel(session: SessionManager.makeForTesting(authenticated: true), stores: stores)

        // When
        let result = await sut.testAnalyticsSetting()

        // Then
        guard case let .error(_, actions) = result else {
            Issue.record("Expected .error state but got \(result)")
            return
        }
        #expect(actions.contains(where: { $0.title == "View technical details" }))
    }

    @Test func test_testAnalyticsSetting_when_failed_response_has_store_data_then_support_details_omit_it() async throws {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        let response = Data(#"{"billing":{"first_name":"private-name"}}"#.utf8)
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsSetting(_, onCompletion):
                onCompletion(.failure(NetworkError.unacceptableStatusCode(statusCode: 500, response: response)))
            default:
                break
            }
        }
        let sut = ConnectivityToolViewModel(session: SessionManager.makeForTesting(authenticated: true), stores: stores)

        // When
        let result = await sut.testAnalyticsSetting()

        // Then
        guard case let .error(_, actions) = result else {
            Issue.record("Expected .error state but got \(result)")
            return
        }
        let action = try #require(actions.first { $0.technicalDetails != nil })
        #expect(action.technicalDetails?.contains("private-name") == true)
        #expect(action.supportDetails?.contains("Error Code: 500") == true)
        #expect(action.supportDetails?.contains("private-name") == false)
    }

    @Test func test_testAnalyticsSetting_when_setting_is_not_exposed_then_skips_the_test() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsSetting(_, onCompletion):
                onCompletion(.failure(SettingError.settingNotExposed))
            default:
                break
            }
        }
        let sut = ConnectivityToolViewModel(session: SessionManager.makeForTesting(authenticated: true), stores: stores)

        // When
        let result = await sut.testAnalyticsSetting()

        // Then
        guard case .skipped = result else {
            Issue.record("Expected .skipped state but got \(result)")
            return
        }
    }

    // MARK: - enableAnalytics

    @Test func test_enableAnalytics_when_succeeds_then_updates_card_to_relaunch_message() async {
        // Given
        let stores = MockStoresManager(sessionManager: SessionManager.makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsSetting(_, onCompletion):
                onCompletion(.success(false))
            case let .enableAnalyticsSetting(_, onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }
        let sut = ConnectivityToolViewModel(session: SessionManager.makeForTesting(authenticated: true), stores: stores)

        // Run the analytics test to get back the error state with the enable action.
        let testResult = await sut.testAnalyticsSetting()
        guard case let .error(_, actions) = testResult,
              let enableAction = actions.first(where: { $0.title == "Enable Analytics" }) else {
            Issue.record("Expected error card with Enable Analytics action but got \(testResult)")
            return
        }

        // Inject a card for .analyticsSetting so enableAnalytics can find and update it.
        sut.cards.append(ConnectivityTool.Card(
            testCase: .analyticsSetting,
            title: ConnectivityToolViewModel.ConnectivityTest.analyticsSetting.title,
            icon: ConnectivityToolViewModel.ConnectivityTest.analyticsSetting.icon,
            state: testResult
        ))

        // When — trigger enableAnalytics through the action callback (simulates tapping the button).
        enableAction.action()

        // Then
        let updatedCard = await analyticsCard(of: sut) { state in
            if case .empty = state { true } else { false }
        }
        guard case let .empty(message) = updatedCard?.state else {
            Issue.record("Expected .empty state after enabling analytics but got \(String(describing: updatedCard?.state))")
            return
        }
        #expect(message.contains("relaunch"))
    }

    @Test func test_enableAnalytics_when_fails_twice_then_restores_error_state() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        var enableAttempts = 0
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsSetting(_, onCompletion):
                onCompletion(.success(false))
            case let .enableAnalyticsSetting(_, onCompletion):
                enableAttempts += 1
                let error = NSError(domain: "TestDomain", code: 500, userInfo: nil)
                onCompletion(.failure(error))
            default:
                break
            }
        }
        let sut = ConnectivityToolViewModel(session: SessionManager.makeForTesting(authenticated: true), stores: stores)

        // Run the analytics test to get back the error state with the enable action.
        let testResult = await sut.testAnalyticsSetting()
        guard case let .error(_, actions) = testResult,
              let enableAction = actions.first(where: { $0.title == "Enable Analytics" }) else {
            Issue.record("Expected error card with Enable Analytics action but got \(testResult)")
            return
        }

        sut.cards.append(ConnectivityTool.Card(
            testCase: .analyticsSetting,
            title: ConnectivityToolViewModel.ConnectivityTest.analyticsSetting.title,
            icon: ConnectivityToolViewModel.ConnectivityTest.analyticsSetting.icon,
            state: testResult
        ))

        // When — trigger enableAnalytics; it will fail, auto-retry once, then restore error state.
        enableAction.action()

        // Then
        let restoredCard = await analyticsCard(of: sut) { state in
            if case .error = state { true } else { false }
        }
        guard case let .error(_, restoredActions) = restoredCard?.state else {
            Issue.record("Expected error state to be restored but got \(String(describing: restoredCard?.state))")
            return
        }
        #expect(restoredActions.contains(where: { $0.title == "Enable Analytics" }))
        #expect(enableAttempts == 2)
    }

    @Test func test_enableAnalytics_when_first_attempt_fails_then_retries_and_updates_card_to_relaunch_message() async {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        var enableAttempts = 0
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveAnalyticsSetting(_, onCompletion):
                onCompletion(.success(false))
            case let .enableAnalyticsSetting(_, onCompletion):
                enableAttempts += 1
                if enableAttempts == 1 {
                    onCompletion(.failure(NSError(domain: "TestDomain", code: 500, userInfo: nil)))
                } else {
                    onCompletion(.success(()))
                }
            default:
                break
            }
        }
        let sut = ConnectivityToolViewModel(session: SessionManager.makeForTesting(authenticated: true), stores: stores)

        let testResult = await sut.testAnalyticsSetting()
        guard case let .error(_, actions) = testResult,
              let enableAction = actions.first(where: { $0.title == "Enable Analytics" }) else {
            Issue.record("Expected error card with Enable Analytics action but got \(testResult)")
            return
        }

        sut.cards.append(ConnectivityTool.Card(
            testCase: .analyticsSetting,
            title: ConnectivityToolViewModel.ConnectivityTest.analyticsSetting.title,
            icon: ConnectivityToolViewModel.ConnectivityTest.analyticsSetting.icon,
            state: testResult
        ))

        // When
        enableAction.action()

        // Then
        let updatedCard = await analyticsCard(of: sut) { state in
            if case .empty = state { true } else { false }
        }
        guard case let .empty(message) = updatedCard?.state else {
            Issue.record("Expected .empty state after enabling analytics but got \(String(describing: updatedCard?.state))")
            return
        }
        #expect(message.contains("relaunch"))
        #expect(enableAttempts == 2)
    }

    // MARK: - Analytics tracking

    @Test func test_trackResponseEvent_tracks_analytics_test_event() async {
        // Given
        let analyticsProvider = MockAnalyticsProvider()
        let analytics = WooAnalytics(analyticsProvider: analyticsProvider)

        // When
        analytics.track(event: .ConnectivityTool.requestResponse(test: .analytics, success: true, timeTaken: 0.5))

        // Then
        #expect(analyticsProvider.receivedEvents.contains("connectivity_tool_request_response"))
        let properties = analyticsProvider.properties(for: "connectivity_tool_request_response")
        #expect(properties?["test"] as? String == "analytics")
        #expect(properties?["success"] as? Bool == true)
        #expect(properties?["time_taken"] as? Double == 0.5)
        #expect(properties?["skipped"] as? Bool == false)
    }

    @Test func test_requestResponse_event_when_test_is_skipped_then_carries_skipped_property() {
        // Given
        let event = WooAnalyticsEvent.ConnectivityTool.requestResponse(test: .analytics, success: true, timeTaken: 0.5, skipped: true)

        // When
        let properties = event.properties

        // Then
        #expect(properties["test"] as? String == "analytics")
        #expect(properties["success"] as? Bool == true)
        #expect(properties["skipped"] as? Bool == true)
    }

    // MARK: - testNotifications

    @Test func test_testNotifications_when_jetpack_active_authorized_and_config_ok_then_returns_success() async {
        // Given
        let site = Site.fake()
        let session = SessionManager.makeForTesting(authenticated: true, defaultSite: site)
        let stores = MockStoresManager(sessionManager: session)
        let mockNotificationCenter = MockUserNotificationsCenterAdapter()
        mockNotificationCenter.authorizationStatus = .authorized

        let mockPushNotesManager = MockPushNotificationsManager(mockedDeviceID: "123")
        let numericDeviceID = Int64(123)
        let device = NotificationSettings.Device(deviceID: numericDeviceID, newComment: true, storeOrder: true)
        let blog = NotificationSettings.Blog(blogID: site.siteID, devices: [device])
        let settings = NotificationSettings(blogs: [blog])

        stores.whenReceivingAction(ofType: AccountAction.self) { action in
            switch action {
            case let .loadNotificationSettings(_, onCompletion):
                onCompletion(.success(settings))
            default:
                break
            }
        }

        let mockNetwork = MockNetwork()
        mockNetwork.simulateResponse(requestUrlSuffix: "system_status",
                                     filename: "system-status-with-jetpack-active")
        let sut = ConnectivityToolViewModel(session: session, stores: stores,
                                            userNotificationCenter: mockNotificationCenter,
                                            pushNotesManager: mockPushNotesManager,
                                            network: mockNetwork)

        // Populate activeSystemPlugins with Jetpack by running the site connectivity test.
        _ = await sut.testSiteConnectivity()

        // When
        let result = await sut.testNotifications()

        // Then
        assertState(result, is: .success)
    }

    @Test func test_isJetpackPluginActive_when_jetpack_directory_is_renamed_then_returns_true() async {
        // Given
        let session = SessionManager.makeForTesting(authenticated: true, defaultSite: .fake())
        let mockNetwork = MockNetwork()
        mockNetwork.simulateResponse(requestUrlSuffix: "system_status",
                                     filename: "system-status-with-jetpack-in-renamed-directory")
        let sut = ConnectivityToolViewModel(session: session, stores: MockStoresManager(sessionManager: session), network: mockNetwork)

        // When
        _ = await sut.testSiteConnectivity()

        // Then
        #expect(sut.isJetpackPluginActive)
    }

    @Test func test_testNotifications_when_jetpack_not_active_then_returns_error_with_setup_jetpack_action() async {
        // Given — active plugins do not include Jetpack
        let site = Site.fake()
        let session = SessionManager.makeForTesting(authenticated: true, defaultSite: site)
        let stores = MockStoresManager(sessionManager: session)
        let mockNotificationCenter = MockUserNotificationsCenterAdapter()
        mockNotificationCenter.authorizationStatus = .authorized

        // Mock system status response with active plugins that don't include Jetpack.
        let mockNetwork = MockNetwork()
        mockNetwork.simulateResponse(requestUrlSuffix: "system_status",
                                     filename: "system-status-wc-plugin-and-pos-feature-enabled")

        let mockPushNotesManager = MockPushNotificationsManager(mockedDeviceID: "123")
        let sut = ConnectivityToolViewModel(session: session, stores: stores,
                                            userNotificationCenter: mockNotificationCenter,
                                            pushNotesManager: mockPushNotesManager,
                                            network: mockNetwork)

        // Populate activeSystemPlugins by running the site connectivity test.
        _ = await sut.testSiteConnectivity()

        // When
        let result = await sut.testNotifications()

        // Then
        guard case let .error(_, actions) = result else {
            Issue.record("Expected .error state but got \(result)")
            return
        }
        #expect(actions.contains(where: { $0.id == ConnectivityToolViewModel.NotificationFailedAction.setupJetpack.id }))
    }

    @Test func test_testNotifications_when_permission_denied_then_returns_error_with_open_settings() async {
        // Given
        let site = Site.fake()
        let session = SessionManager.makeForTesting(authenticated: true, defaultSite: site)
        let stores = MockStoresManager(sessionManager: session)
        let mockNotificationCenter = MockUserNotificationsCenterAdapter()
        mockNotificationCenter.authorizationStatus = .denied

        let mockNetwork = MockNetwork()
        mockNetwork.simulateResponse(requestUrlSuffix: "system_status",
                                     filename: "system-status-with-jetpack-active")
        let mockPushNotesManager = MockPushNotificationsManager(mockedDeviceID: "123")
        let sut = ConnectivityToolViewModel(session: session, stores: stores,
                                            userNotificationCenter: mockNotificationCenter,
                                            pushNotesManager: mockPushNotesManager,
                                            network: mockNetwork)

        // Populate activeSystemPlugins with Jetpack by running the site connectivity test.
        _ = await sut.testSiteConnectivity()

        // When
        let result = await sut.testNotifications()

        // Then
        guard case let .error(_, actions) = result else {
            Issue.record("Expected .error state but got \(result)")
            return
        }
        #expect(actions.contains(where: { $0.id == ConnectivityToolViewModel.NotificationFailedAction.openSettings.id }))
    }

    @Test func test_testNotifications_when_no_device_id_then_returns_device_not_registered_error() async {
        // Given
        let site = Site.fake()
        let session = SessionManager.makeForTesting(authenticated: true, defaultSite: site)
        let stores = MockStoresManager(sessionManager: session)
        let mockNotificationCenter = MockUserNotificationsCenterAdapter()
        mockNotificationCenter.authorizationStatus = .authorized

        let mockNetwork = MockNetwork()
        mockNetwork.simulateResponse(requestUrlSuffix: "system_status",
                                     filename: "system-status-with-jetpack-active")
        let mockPushNotesManager = MockPushNotificationsManager(mockedDeviceID: nil)
        let sut = ConnectivityToolViewModel(session: session, stores: stores,
                                            userNotificationCenter: mockNotificationCenter,
                                            pushNotesManager: mockPushNotesManager,
                                            network: mockNetwork)

        // Populate activeSystemPlugins with Jetpack by running the site connectivity test.
        _ = await sut.testSiteConnectivity()

        // When
        let result = await sut.testNotifications()

        // Then
        guard case let .error(_, actions) = result else {
            Issue.record("Expected .error state but got \(result)")
            return
        }
        #expect(actions.contains(where: { $0.id == ConnectivityToolViewModel.NotificationFailedAction.registerDevice.id }))
    }

    @Test func test_testNotifications_when_order_notifications_disabled_then_returns_error_with_enable_action() async {
        // Given
        let site = Site.fake()
        let session = SessionManager.makeForTesting(authenticated: true, defaultSite: site)
        let stores = MockStoresManager(sessionManager: session)
        let mockNotificationCenter = MockUserNotificationsCenterAdapter()
        mockNotificationCenter.authorizationStatus = .authorized

        let mockPushNotesManager = MockPushNotificationsManager(mockedDeviceID: "456")
        let numericDeviceID = Int64(456)
        let device = NotificationSettings.Device(deviceID: numericDeviceID, newComment: true, storeOrder: false)
        let blog = NotificationSettings.Blog(blogID: site.siteID, devices: [device])
        let settings = NotificationSettings(blogs: [blog])

        stores.whenReceivingAction(ofType: AccountAction.self) { action in
            switch action {
            case let .loadNotificationSettings(_, onCompletion):
                onCompletion(.success(settings))
            default:
                break
            }
        }

        let mockNetwork = MockNetwork()
        mockNetwork.simulateResponse(requestUrlSuffix: "system_status",
                                     filename: "system-status-with-jetpack-active")
        let sut = ConnectivityToolViewModel(session: session, stores: stores,
                                            userNotificationCenter: mockNotificationCenter,
                                            pushNotesManager: mockPushNotesManager,
                                            network: mockNetwork)

        // Populate activeSystemPlugins with Jetpack by running the site connectivity test.
        _ = await sut.testSiteConnectivity()

        // When
        let result = await sut.testNotifications()

        // Then
        guard case let .error(_, actions) = result else {
            Issue.record("Expected .error state but got \(result)")
            return
        }
        #expect(actions.contains(where: { $0.id == ConnectivityToolViewModel.NotificationFailedAction.enableOrderNotifications.id }))
    }

    @Test func test_testNotifications_when_config_request_fails_then_returns_error_with_technical_details() async {
        // Given
        let site = Site.fake()
        let session = SessionManager.makeForTesting(authenticated: true, defaultSite: site)
        let stores = MockStoresManager(sessionManager: session)
        let mockNotificationCenter = MockUserNotificationsCenterAdapter()
        mockNotificationCenter.authorizationStatus = .authorized

        let testError = NSError(domain: "TestDomain", code: 500, userInfo: nil)
        stores.whenReceivingAction(ofType: AccountAction.self) { action in
            switch action {
            case let .loadNotificationSettings(_, onCompletion):
                onCompletion(.failure(testError))
            default:
                break
            }
        }

        let mockNetwork = MockNetwork()
        mockNetwork.simulateResponse(requestUrlSuffix: "system_status",
                                     filename: "system-status-with-jetpack-active")
        let mockPushNotesManager = MockPushNotificationsManager(mockedDeviceID: "789")
        let sut = ConnectivityToolViewModel(session: session, stores: stores,
                                            userNotificationCenter: mockNotificationCenter,
                                            pushNotesManager: mockPushNotesManager,
                                            network: mockNetwork)

        // Populate activeSystemPlugins with Jetpack by running the site connectivity test.
        _ = await sut.testSiteConnectivity()

        // When
        let result = await sut.testNotifications()

        // Then
        guard case let .error(_, actions) = result else {
            Issue.record("Expected .error state but got \(result)")
            return
        }
        #expect(actions.contains(where: { $0.id == ConnectivityToolViewModel.NotificationFailedAction.viewDetails.id }))
    }
}

// MARK: - Helpers

private func assertState(_ actual: ConnectivityToolCard.ConnectivityState,
                          is expected: ConnectivityToolCard.ConnectivityState,
                          sourceLocation: SourceLocation = #_sourceLocation) {
    let matches: Bool = {
        switch (actual, expected) {
        case (.inProgress, .inProgress):
            return true
        case (.success, .success):
            return true
        case (.empty(let lhsMessage), .empty(let rhsMessage)):
            return lhsMessage == rhsMessage
        case (.error(let lhsMessage, _), .error(let rhsMessage, _)):
            return lhsMessage == rhsMessage
        default:
            return false
        }
    }()
    #expect(matches, "Expected \(expected) but got \(actual)", sourceLocation: sourceLocation)
}

@MainActor
private func analyticsCard(of sut: ConnectivityToolViewModel,
                           where matches: (ConnectivityToolCard.ConnectivityState) -> Bool) async -> ConnectivityTool.Card? {
    for await cards in sut.$cards.values {
        if let card = cards.last(where: { $0.testCase == .analyticsSetting }), matches(card.state) {
            return card
        }
    }
    return nil
}
