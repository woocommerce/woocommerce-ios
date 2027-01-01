import EventHorizonSDK
import Experiments
import AutomatticTracks
import XCTest
import os
@testable import PointOfSale
@testable import WooCommerce
@testable import Yosemite
@testable import WordPressAuthenticator
import enum Alamofire.AFError
import enum Networking.DotcomError
import enum Networking.NetworkError
import enum NetworkingCore.JetpackConnectionError
import enum NetworkingCore.WordPressApiError

/// WooAnalytics Unit Tests
///
class WooAnalyticsTests: XCTestCase {

    /// CredentialsStorage Unit-Testing Instance
    ///
    private var analytics = WooAnalytics(analyticsProvider: MockAnalyticsProvider())


    /// CredentialsStorage Unit-Testing Instance
    ///
    private var testingProvider: MockAnalyticsProvider? {
        analytics.analyticsProvider as? MockAnalyticsProvider
    }

    private var stores: MockStoresManager!

    /// Isolated defaults database so tests don't depend on the host's persisted analytics opt-in state.
    ///
    private var userDefaults: UserDefaults!

    /// Suite name backing `userDefaults`, retained so the persistent domain can be cleared in tearDown.
    ///
    private var userDefaultsSuiteName: String!

    private var consent: AnalyticsConsentProviding!

    private var tracksRemoteCallsWereEnabled: Bool?

    private var notificationCenter: NotificationCenter!

    private let sampleSiteID: Int64 = 12345

    private let sampleSiteURL: String = "https://example.com"

    private let originalStores: StoresManager = ServiceLocator.stores

    // MARK: - Overridden Methods

    override func setUp() {
        super.setUp()
        let sessionManager = MockSessionManager()
        sessionManager.defaultSite = Site.fake().copy(siteID: sampleSiteID, url: sampleSiteURL)
        stores = MockStoresManager(sessionManager: sessionManager)
        ServiceLocator.setStores(stores)
        userDefaultsSuiteName = UUID().uuidString
        userDefaults = UserDefaults(suiteName: userDefaultsSuiteName)!
        consent = UserDefaultsAnalyticsConsent(userDefaults: userDefaults)
        notificationCenter = NotificationCenter()
        analytics = WooAnalytics(analyticsProvider: MockAnalyticsProvider(), consent: consent, notificationCenter: notificationCenter)
    }

    override func tearDown() {
        if let tracksRemoteCallsWereEnabled {
            let events = receivedTracksEvents
            withTracksService { service in
                service.tracksEventService.removeTracksEvents(events)
                service.remoteCallsEnabled = tracksRemoteCallsWereEnabled
            }
            self.tracksRemoteCallsWereEnabled = nil
        }
        userDefaults.removePersistentDomain(forName: userDefaultsSuiteName)
        userDefaults = nil
        userDefaultsSuiteName = nil
        consent = nil
        notificationCenter = nil
        super.tearDown()
        ServiceLocator.setStores(originalStores)
    }

    /// Verifies basic events are received by the AnalyticsProvider
    ///
    func testBasicEventsReceived() {
        analytics.track(.applicationOpened)
        XCTAssertEqual(testingProvider?.receivedEvents.count, 1)
        XCTAssertEqual(testingProvider?.receivedProperties.count, 0)
        XCTAssertEqual(testingProvider?.receivedEvents.first, WooAnalyticsStat.applicationOpened.rawValue)

        analytics.track(.applicationClosed)
        XCTAssertEqual(testingProvider?.receivedEvents.count, 2)
        XCTAssertEqual(testingProvider?.receivedProperties.count, 0)
        XCTAssertEqual(testingProvider?.receivedEvents[1], WooAnalyticsStat.applicationClosed.rawValue)
    }

    /// Verifies events with properties are received by the AnalyticsProvider
    ///
    func testEventsWithPropertiesReceived() {
        analytics.track(.applicationOpened, withProperties: Constants.testProperty1)
        XCTAssertEqual(testingProvider?.receivedEvents.count, 1)
        XCTAssertEqual(testingProvider?.receivedProperties.count, 1)
        XCTAssertEqual(testingProvider?.receivedEvents.first, WooAnalyticsStat.applicationOpened.rawValue)
        if let receivedProperty1 = testingProvider?.receivedProperties[0] as? [String: String] {
            XCTAssertEqual(receivedProperty1, Constants.testProperty1)
        } else {
            XCTFail("Expected property not found")
        }

        analytics.track(.applicationClosed, withProperties: Constants.testProperty2)
        XCTAssertEqual(testingProvider?.receivedEvents.count, 2)
        XCTAssertEqual(testingProvider?.receivedProperties.count, 2)
        XCTAssertEqual(testingProvider?.receivedEvents[1], WooAnalyticsStat.applicationClosed.rawValue)
        if let receivedProperty2 = testingProvider?.receivedProperties[1] as? [String: String] {
            XCTAssertEqual(receivedProperty2, Constants.testProperty2)
        } else {
            XCTFail("Expected property not found")
        }
    }
    /// Verifies an event with an error is received by the AnalyticsProvider
    ///
    func testEventsWithErrorReceived() {
        let testError = NSError(domain: Constants.testErrorDomain, code: Constants.testErrorCode, userInfo: Constants.testErrorUserInfo)
        analytics.track(.applicationOpened, withError: testError)
        XCTAssertEqual(testingProvider?.receivedEvents.count, 1)
        XCTAssertEqual(testingProvider?.receivedProperties.count, 1)
        XCTAssertEqual(testingProvider?.receivedEvents.first, WooAnalyticsStat.applicationOpened.rawValue)

        guard let receivedProperty1 = testingProvider?.receivedProperties[0] as? [String: String] else {
            XCTFail("Expected property not found")
            return
        }

        /// Note: iOS 12 is shuffling several dictionaries (especially when it comes to serializing [:] > URL Parameters).
        /// For that reason, we'll proceed with a bit of a more lengthy but robust check.
        ///
        for (key, value) in Constants.testErrorReceivedProperty {
            XCTAssertEqual(value, receivedProperty1[key])
        }

        /// Second note: the error's userInfo, as a string, is getting swizzled. We'll ensure the expected payload is there,
        /// but the exact position isn't guarranteed!
        ///
        let descriptionIncludingUserInfo = receivedProperty1[Constants.testErrorDescriptionKey]
        for (_, descriptionSubstring) in Constants.testErrorUserInfo {
            XCTAssert(descriptionIncludingUserInfo?.contains(descriptionSubstring) == true)
        }
    }

    /// Verifies an event with an error and properties is received by the AnalyticsProvider
    ///
    func test_events_with_properties_and_error_include_combined_properties() {
        // Given
        let testError = NSError(domain: Constants.testErrorDomain, code: Constants.testErrorCode, userInfo: Constants.testErrorUserInfo)

        // When
        analytics.track(.applicationOpened, properties: Constants.testProperty1, error: testError)

        // Then
        XCTAssertEqual(testingProvider?.receivedEvents.count, 1)
        XCTAssertEqual(testingProvider?.receivedProperties.count, 1)
        XCTAssertEqual(testingProvider?.receivedEvents.first, WooAnalyticsStat.applicationOpened.rawValue)

        guard let receivedProperty1 = testingProvider?.receivedProperties[0] as? [String: String] else {
            XCTFail("Expected property not found")
            return
        }

        /// Note: iOS 12 is shuffling several dictionaries (especially when it comes to serializing [:] > URL Parameters).
        /// For that reason, we'll proceed with a bit of a more lengthy but robust check.
        ///
        for (key, value) in Constants.testErrorAndPropertyReceivedProperty {
            XCTAssertEqual(value, receivedProperty1[key])
        }

        /// Second note: the error's userInfo, as a string, is getting swizzled. We'll ensure the expected payload is there,
        /// but the exact position isn't guaranteed!
        ///
        let descriptionIncludingUserInfo = receivedProperty1[Constants.testErrorDescriptionKey]
        for (_, descriptionSubstring) in Constants.testErrorUserInfo {
            XCTAssert(descriptionIncludingUserInfo?.contains(descriptionSubstring) == true)
        }
    }

    func test_track_with_error_when_error_is_DotcomError_then_includes_raw_code() throws {
        // Given
        let error = DotcomError.jetpackNotConnected(code: "unknown_token")

        // When
        analytics.track(.applicationOpened, withError: error)

        // Then
        let properties = try XCTUnwrap(testingProvider?.receivedProperties.first)
        XCTAssertEqual(properties[MockAnalyticsProvider.WooAnalyticsKeys.errorKeyRawCode] as? String, "unknown_token")
        XCTAssertEqual(properties[MockAnalyticsProvider.WooAnalyticsKeys.errorKeyCode] as? String, "5")
    }

    func test_track_with_error_when_DotcomError_has_raw_code_then_description_omits_raw_code() throws {
        // Given
        let error = DotcomError.jetpackNotConnected(code: "unknown_token")

        // When
        analytics.track(.applicationOpened, withError: error)

        // Then
        let properties = try XCTUnwrap(testingProvider?.receivedProperties.first)
        let description = try XCTUnwrap(properties[Constants.testErrorDescriptionKey] as? String)
        XCTAssertEqual(description, error.description)
        XCTAssertFalse(description.contains("(code:"))
    }

    func test_track_with_error_when_error_is_not_DotcomError_then_omits_raw_code() throws {
        // Given
        let error = NSError(domain: Constants.testErrorDomain, code: Constants.testErrorCode)

        // When
        analytics.track(.applicationOpened, withError: error)

        // Then
        let properties = try XCTUnwrap(testingProvider?.receivedProperties.first)
        XCTAssertNil(properties[MockAnalyticsProvider.WooAnalyticsKeys.errorKeyRawCode])
    }

    func test_track_with_error_when_error_is_NetworkError_then_description_has_only_status_and_error_code() throws {
        // Given
        let response = Data(#"{"code":"rest_error","message":"Failed for user@example.com","data":{"name":"private-name"}}"#.utf8)
        let error = NetworkError.unacceptableStatusCode(statusCode: 400, response: response)

        // When
        analytics.track(.applicationOpened, withError: error)

        // Then
        let properties = try XCTUnwrap(testingProvider?.receivedProperties.first)
        let description = try XCTUnwrap(properties[Constants.testErrorDescriptionKey] as? String)
        XCTAssertTrue(description.contains("400"))
        XCTAssertTrue(description.contains("[rest_error]"))
        XCTAssertFalse("\(properties)".contains("Failed for"))
        XCTAssertFalse("\(properties)".contains("private-name"))
    }

    func test_track_with_error_when_DotcomError_has_message_then_properties_omit_the_message() throws {
        // Given
        let error = DotcomError.unknown(code: "registration_error", message: "Already registered with user@example.com", data: nil)

        // When
        analytics.track(.applicationOpened, withError: error)

        // Then
        let properties = try XCTUnwrap(testingProvider?.receivedProperties.first)
        XCTAssertEqual(properties[Constants.testErrorDescriptionKey] as? String, "Dotcom Error: [registration_error]")
        XCTAssertFalse("\(properties)".contains("Already registered"))
    }

    func test_track_with_error_when_store_error_has_message_then_properties_omit_the_message() throws {
        // Given
        let errors: [Error] = [
            ServerSidePaymentCaptureError.paymentGateway(error: .orderPaymentCaptureError(message: "private-message")),
            OrderStore.GiftCardError.invalid(reason: "private-message"),
            ProductUpdateError(error: DotcomError.unknown(code: "woocommerce_rest_invalid_max_quantity", message: "private-message", data: nil)),
            WordPressApiError.unknown(code: "rest_upload_unknown_error", message: "private-message"),
            JetpackConnectionError.connectionRequestFailed(error: .unknown(code: "invalid_request", message: "private-message")),
            WooShippingAddressValidationError(addressError: "private-message", generalError: "private-message", nameError: "private-message")
        ]

        for error in errors {
            // When
            analytics.track(.applicationOpened, withError: error)

            // Then
            let properties = try XCTUnwrap(testingProvider?.receivedProperties.last)
            XCTAssertNotNil(properties[Constants.testErrorDescriptionKey])
            XCTAssertFalse("\(properties)".contains("private-message"), "\(properties)")
        }
    }

    func test_collectPaymentFailed_when_capture_error_has_message_then_description_has_only_error_code() throws {
        // Given
        let error = ServerSidePaymentCaptureError.paymentGateway(error: .orderPaymentCaptureError(message: "private-message"))

        // When
        let event = WooAnalyticsEvent.InPersonPayments.collectPaymentFailed(forGatewayID: nil,
                                                                            error: error,
                                                                            countryCode: .US,
                                                                            cardReaderModel: nil,
                                                                            siteID: 1)

        // Then
        let description = try XCTUnwrap(event.properties[Constants.testErrorDescriptionKey] as? String)
        XCTAssertTrue(description.contains("[wcpay_capture_error]"), description)
        XCTAssertFalse(description.contains("private-message"), description)
    }

    func test_collectPaymentFailed_when_capture_request_cannot_connect_then_description_omits_the_request() throws {
        // Given
        let connectionError = URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLStringErrorKey: "https://example.com/orders/1"])
        let requestError = AFError.sessionTaskFailed(error: connectionError)
        let error = ServerSidePaymentCaptureError.paymentGateway(error: .otherError(error: requestError.toAnyError))

        // When
        let event = WooAnalyticsEvent.InPersonPayments.collectPaymentFailed(forGatewayID: nil,
                                                                            error: error,
                                                                            countryCode: .US,
                                                                            cardReaderModel: nil,
                                                                            siteID: 1)

        // Then
        XCTAssertEqual(event.properties[Constants.testErrorDescriptionKey] as? String, requestError.localizedDescription)
        XCTAssertFalse("\(event.properties)".contains("example.com"), "\(event.properties)")
    }

    func test_updateAttributeFail_when_store_rejects_quantity_then_description_has_only_error_code() throws {
        // Given
        let error = ProductUpdateError(error: DotcomError.unknown(code: "woocommerce_rest_invalid_max_quantity", message: "private-message", data: nil))

        // When
        let event = WooAnalyticsEvent.Variations.updateAttributeFail(productID: 1, time: 1, error: error)

        // Then
        let description = try XCTUnwrap(event.properties[Constants.testErrorDescriptionKey] as? String)
        XCTAssertTrue(description.contains("[woocommerce_rest_invalid_max_quantity]"), description)
        XCTAssertFalse(description.contains("private-message"), description)
    }

    func test_track_with_error_when_NetworkError_response_is_page_then_properties_omit_the_page() throws {
        // Given
        let error = NetworkError.unacceptableStatusCode(statusCode: 403, response: Data("<html><body>Just a moment...</body></html>".utf8))

        // When
        analytics.track(.applicationOpened, withError: error)

        // Then
        let properties = try XCTUnwrap(testingProvider?.receivedProperties.first)
        XCTAssertFalse("\(properties)".contains("Just a moment"))
    }

    /// Test user opted out
    ///
    func testUserOptedOut() {
        testingProvider?.clearUsers()
        XCTAssertTrue(testingProvider?.userID == nil)
        XCTAssertTrue(testingProvider?.userOptedIn == false)
    }

    /// Test clear all events
    ///
    func testClearAllEvents() {
        testingProvider?.clearEvents()
        XCTAssertEqual(testingProvider?.receivedEvents.count, 0)
    }

    func test_authenticator_events_when_fresh_install_then_tracks_names_and_properties() {
        // Given
        let tracker = makeAuthenticatorTracker()
        tracker.set(flow: .loginWithGoogle)

        // When
        tracker.track(step: .start)
        tracker.track(click: .loginWithGoogle)
        tracker.track(failure: "test_failure")

        // Then
        let names = ["unified_login_step", "unified_login_interaction", "unified_login_failure"]
        let events = receivedTracksEvents
        XCTAssertEqual(events.map { tracksEventName($0) }.sorted(), names.sorted())
        let expectedProperties = [
            ["flow": "google_login", "source": "default", "step": "start"],
            ["flow": "google_login", "source": "default", "step": "start", "click": "login_with_google"],
            ["flow": "google_login", "source": "default", "step": "start", "failure": "test_failure"]
        ]
        for (name, expected) in zip(names, expectedProperties) {
            let properties = events.first { tracksEventName($0) == name }?.customProperties
            for (key, value) in expected {
                XCTAssertEqual(properties?[key] as? String, value)
            }
        }
    }

    func test_authenticator_events_when_opted_out_then_does_not_track() {
        // Given
        analytics.setUserHasOptedOut(true)
        let tracker = makeAuthenticatorTracker()

        // When
        tracker.track(step: .start)
        tracker.track(click: .loginWithGoogle)
        tracker.track(failure: "test_failure")

        // Then
        XCTAssertTrue(receivedTracksEvents.isEmpty)
    }

    func test_authenticator_events_when_consent_changes_then_uses_current_preference() {
        // Given
        analytics = WooAnalytics(analyticsProvider: MockAnalyticsProvider(), consent: consent, startABTest: { _ in })
        let tracker = makeAuthenticatorTracker()
        tracker.track(step: .start)
        XCTAssertEqual(receivedTracksEvents.map { tracksEventName($0) }, ["unified_login_step"])
        analytics.setUserHasOptedOut(true)

        // When
        tracker.track(click: .loginWithGoogle)
        XCTAssertEqual(receivedTracksEvents.map { tracksEventName($0) }, ["unified_login_step"])
        analytics.setUserHasOptedOut(false)
        tracker.track(click: .loginWithGoogle)

        // Then
        XCTAssertEqual(receivedTracksEvents.map { tracksEventName($0) }.sorted(), ["unified_login_interaction", "unified_login_step"])
    }

    func test_authenticator_events_when_opted_out_and_logged_out_then_preserves_preference_after_reinitialization() {
        // Given
        analytics.setUserHasOptedOut(true)
        let sessionManager = SessionManager(defaults: userDefaults,
                                            keychainServiceName: userDefaultsSuiteName,
                                            imageCache: MockImageCache(name: userDefaultsSuiteName))

        // When
        sessionManager.reset()
        consent = UserDefaultsAnalyticsConsent(userDefaults: userDefaults)
        analytics = WooAnalytics(analyticsProvider: MockAnalyticsProvider(), consent: consent, startABTest: { _ in })
        let tracker = makeAuthenticatorTracker()
        tracker.track(step: .start)
        tracker.track(click: .loginWithGoogle)
        tracker.track(failure: "test_failure")

        // Then
        XCTAssertFalse(analytics.userHasOptedIn)
        XCTAssertTrue(receivedTracksEvents.isEmpty)
    }

    func test_tracksProvider_events_when_opted_out_then_blocks_all_tracking_entry_points() {
        // Given
        analytics.setUserHasOptedOut(true)
        let provider = makeTracksProvider()

        // When
        provider.track("direct_event_" + tracksTestSuffix)
        provider.track("checkout_tapped",
                       withProperties: ["payment_method": "cash", "test_run": userDefaultsSuiteName!])
        provider.trackString("auth_event_" + tracksTestSuffix)
        provider.trackString("auth_event_with_properties_" + tracksTestSuffix, withProperties: ["step": "start"])

        // Then
        XCTAssertTrue(receivedTracksEvents.isEmpty)
    }

    @MainActor
    func test_tracksProvider_when_consent_revoked_while_event_queued_then_does_not_record_event() {
        // Given
        let provider = makeTracksProvider()
        XCTAssertTrue(consent.userHasOptedIn)
        let releaseQueue = DispatchSemaphore(value: 0)
        defer { releaseQueue.signal() }
        TracksProvider.TracksServiceExecutor.enqueue { _ in
            releaseQueue.wait()
        }

        // When
        provider.track("queued_event_" + tracksTestSuffix)
        consent.userHasOptedIn = false
        releaseQueue.signal()

        // Then — the helper reads events after the queued tracking operation completes.
        XCTAssertTrue(receivedTracksEvents.isEmpty)
    }

    func test_tracksProvider_events_when_opted_in_then_records_events_and_preserves_POS_properties() {
        // Given
        TracksProvider.setPOSMode(true)
        defer { TracksProvider.setPOSMode(false) }
        let provider = makeTracksProvider()

        // When
        provider.track("direct_event_" + tracksTestSuffix)
        provider.track("checkout_tapped",
                       withProperties: ["payment_method": "cash", "test_run": userDefaultsSuiteName!])
        provider.trackString("auth_event_" + tracksTestSuffix)
        provider.trackString("auth_event_with_properties_" + tracksTestSuffix, withProperties: ["step": "start"])

        // Then
        let events = receivedTracksEvents
        XCTAssertEqual(events.map { tracksEventName($0) }.sorted(), ["auth_event", "auth_event_with_properties", "direct_event", "pos_checkout_tapped"])
        let posProperties = events.first { tracksEventName($0) == "pos_checkout_tapped" }?.customProperties
        XCTAssertEqual(posProperties?["payment_method"] as? String, "cash")
        XCTAssertEqual(posProperties?["device_type"] as? String, provider.deviceTypeForAnalytics)
        let authProperties = events.first { tracksEventName($0) == "auth_event_with_properties" }?.customProperties
        XCTAssertEqual(authProperties?["step"] as? String, "start")
    }

    @MainActor
    func test_ordersListLoaded_when_main_app_refresh_finishes_in_POS_then_keeps_main_app_event() throws {
        // Given
        TracksProvider.setPOSMode(false)
        defer { TracksProvider.setPOSMode(false) }
        let provider = makeTracksProvider()
        let event = WooAnalyticsEvent.ordersListLoaded(totalDuration: 1.25,
                                                       pageNumber: 2,
                                                       filters: nil,
                                                       totalCompletedOrders: nil)
        var properties = event.properties
        properties["test_run"] = userDefaultsSuiteName!

        // When
        TracksProvider.setPOSMode(true)
        TracksProvider.setPOSEntryPoint(.posTab)
        provider.track(event.statName.rawValue, withProperties: properties)

        // Then
        let events = receivedTracksEvents
        XCTAssertEqual(events.count, 1)
        let received = try XCTUnwrap(events.first)
        XCTAssertEqual(received.eventName, "woocommerceios_orders_list_loaded")
        XCTAssertEqual(received.customProperties["page_number"] as? Int, 2)
        XCTAssertEqual(received.customProperties["total_duration"] as? Double, 1.25)
        XCTAssertNil(received.customProperties["device_type"])
        XCTAssertNil(received.customProperties["entry_point"])
    }

    @MainActor
    func test_ordersListLoaded_when_POS_is_active_then_records_POS_event_and_properties() throws {
        // Given
        TracksProvider.setPOSMode(true)
        TracksProvider.setPOSEntryPoint(.autoReopen)
        defer { TracksProvider.setPOSMode(false) }
        let provider = makeTracksProvider()
        let event = WooAnalyticsEvent.PointOfSale.ordersListLoaded()
        var properties = event.properties
        properties["test_run"] = userDefaultsSuiteName!

        // When
        provider.track(event.statName.rawValue, withProperties: properties)

        // Then
        let events = receivedTracksEvents
        XCTAssertEqual(events.count, 1)
        let received = try XCTUnwrap(events.first)
        XCTAssertEqual(received.eventName, "woocommerceios_pos_orders_list_loaded")
        XCTAssertEqual(received.customProperties["device_type"] as? String, provider.deviceTypeForAnalytics)
        XCTAssertEqual(received.customProperties["entry_point"] as? String, "auto_reopen")
    }

    @MainActor
    func test_ordersListLoaded_when_POS_is_inactive_then_keeps_POS_event() throws {
        // Given
        TracksProvider.setPOSMode(false)
        defer { TracksProvider.setPOSMode(false) }
        let provider = makeTracksProvider()
        let event = WooAnalyticsEvent.PointOfSale.ordersListLoaded()
        var properties = event.properties
        properties["test_run"] = userDefaultsSuiteName!

        // When
        provider.track(event.statName.rawValue, withProperties: properties)

        // Then
        let events = receivedTracksEvents
        XCTAssertEqual(events.count, 1)
        let received = try XCTUnwrap(events.first)
        XCTAssertEqual(received.eventName, "woocommerceios_pos_orders_list_loaded")
        XCTAssertEqual(received.customProperties["device_type"] as? String, provider.deviceTypeForAnalytics)
        XCTAssertNil(received.customProperties["entry_point"])
    }

    private func makeTracksProvider() -> TracksProvider {
        withTracksService { service in
            if self.tracksRemoteCallsWereEnabled == nil {
                self.tracksRemoteCallsWereEnabled = service.remoteCallsEnabled
            }
            service.remoteCallsEnabled = false
        }
        return TracksProvider(consent: consent)
    }

    private func makeAuthenticatorTracker() -> AuthenticatorAnalyticsTracker {
        let provider = makeTracksProvider()
        let testRun = userDefaultsSuiteName!
        // Exercise the WPAnalyticsTracker bridge without changing WPAnalytics' global registry.
        return AuthenticatorAnalyticsTracker(enabled: true, track: { event in
            let properties = event.properties.merging(["test_run": testRun]) { current, _ in current }
            provider.trackString(event.name, withProperties: properties)
        })
    }

    private var tracksTestSuffix: String {
        userDefaultsSuiteName.replacingOccurrences(of: "-", with: "").lowercased()
    }

    private func tracksEventName(_ event: TracksEvent) -> String {
        event.eventName.replacingOccurrences(of: "woocommerceios_", with: "")
            .replacingOccurrences(of: "_" + tracksTestSuffix, with: "")
    }

    private var receivedTracksEvents: [TracksEvent] {
        let testRun = userDefaultsSuiteName!
        let suffix = tracksTestSuffix
        var events: [TracksEvent] = []
        withTracksService { service in
            events = (service.tracksEventService.allTracksEvents() as? [TracksEvent] ?? []).filter {
                $0.customProperties["test_run"] as? String == testRun || $0.eventName.hasSuffix(suffix)
            }
        }
        return events
    }

    private func withTracksService(_ operation: @escaping (TracksService) -> Void) {
        let completed = expectation(description: "Tracks queue operation completed")
        TracksProvider.TracksServiceExecutor.enqueue { service in
            operation(service)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
    }

    @MainActor
    func test_refreshUserData_when_logged_out_then_starts_AB_tests_after_provider_refresh() {
        assertABTestsStartAfterProviderRefresh(credentials: nil, expectedContext: .loggedOut)
    }

    @MainActor
    func test_refreshUserData_when_authenticated_with_WPCom_then_starts_AB_tests_after_provider_refresh() {
        assertABTestsStartAfterProviderRefresh(credentials: SessionSettings.wpcomCredentials, expectedContext: .loggedIn)
    }

    @MainActor
    func test_initialize_when_authenticated_with_site_credentials_then_starts_AB_tests_after_provider_refresh() {
        assertABTestsStartAfterProviderRefresh(credentials: SessionSettings.wporgCredentials,
                                              expectedContext: .loggedIn,
                                              operation: { $0.initialize() })
    }

    @MainActor
    func test_initialize_when_authenticated_with_application_password_then_starts_AB_tests_after_provider_refresh() {
        assertABTestsStartAfterProviderRefresh(credentials: SessionSettings.applicationPasswordCredentials,
                                              expectedContext: .loggedIn,
                                              operation: { $0.initialize() })
    }

    @MainActor
    func test_initialize_when_logged_out_then_starts_AB_tests_after_provider_refresh() {
        assertABTestsStartAfterProviderRefresh(credentials: nil, expectedContext: .loggedOut, operation: { $0.initialize() })
    }

    @MainActor
    func test_initialize_when_authenticated_with_WPCom_then_starts_AB_tests_after_provider_refresh() {
        assertABTestsStartAfterProviderRefresh(credentials: SessionSettings.wpcomCredentials,
                                              expectedContext: .loggedIn,
                                              operation: { $0.initialize() })
    }

    @MainActor
    func test_setUserHasOptedOut_when_enabling_after_site_credential_launch_then_refreshes_provider_before_AB_tests() {
        assertABTestsStartAfterProviderRefresh(credentials: SessionSettings.wporgCredentials,
                                              expectedContext: .loggedIn,
                                              operation: {
            $0.userHasOptedIn = false
            $0.initialize()
            $0.setUserHasOptedOut(false)
        })
    }

    @MainActor
    func test_setUserHasOptedOut_when_enabling_after_application_password_launch_then_refreshes_provider_before_AB_tests() {
        assertABTestsStartAfterProviderRefresh(credentials: SessionSettings.applicationPasswordCredentials,
                                              expectedContext: .loggedIn,
                                              operation: {
            $0.userHasOptedIn = false
            $0.initialize()
            $0.setUserHasOptedOut(false)
        })
    }

    @MainActor
    func test_setUserHasOptedOut_when_already_enabled_after_site_credential_login_then_does_not_refresh_provider_again() {
        assertLoginDoesNotRefreshProvider(credentials: SessionSettings.wporgCredentials, operation: { $0.setUserHasOptedOut(false) })
    }

    @MainActor
    func test_setUserHasOptedOut_when_already_enabled_after_application_password_login_then_does_not_refresh_provider_again() {
        assertLoginDoesNotRefreshProvider(credentials: SessionSettings.applicationPasswordCredentials, operation: { $0.setUserHasOptedOut(false) })
    }

    @MainActor
    func test_refreshUserData_when_signing_in_with_site_credentials_then_does_not_refresh_provider_again() {
        assertLoginDoesNotRefreshProvider(credentials: SessionSettings.wporgCredentials)
    }

    @MainActor
    func test_refreshUserData_when_signing_in_with_application_password_then_does_not_refresh_provider_again() {
        assertLoginDoesNotRefreshProvider(credentials: SessionSettings.applicationPasswordCredentials)
    }

    @MainActor
    private func assertLoginDoesNotRefreshProvider(credentials: Credentials,
                                                  operation: (WooAnalytics) -> Void = { $0.refreshUserData() },
                                                  file: StaticString = #filePath,
                                                  line: UInt = #line) {
        // Given: startup has restored the anonymous identity before the merchant signs in.
        let sessionManager = MockSessionManager()
        stores = MockStoresManager(sessionManager: sessionManager)
        ServiceLocator.setStores(stores)
        let provider = MockAnalyticsProvider()
        provider.defersRefreshUserDataCompletion = true
        let startedContexts = OSAllocatedUnfairLock(initialState: [ExperimentContext]())
        analytics = WooAnalytics(analyticsProvider: provider,
                                 consent: consent,
                                 notificationCenter: notificationCenter,
                                 startABTest: { context in
            startedContexts.withLock { $0.append(context) }
        })
        analytics.initialize()
        provider.completeRefreshUserData()
        XCTAssertEqual(provider.refreshUserDataCallCount, 1, file: file, line: line)
        XCTAssertEqual(startedContexts.withLock { $0 }, [.loggedOut], file: file, line: line)

        // When: the login event is recorded immediately before the authentication state changes.
        analytics.track(.applicationPasswordAuthorizationApproved)
        sessionManager.defaultCredentials = credentials
        stores = MockStoresManager(sessionManager: sessionManager)
        ServiceLocator.setStores(stores)
        operation(analytics)

        // Then: preserve the login-time skip from #9485 while starting logged-in experiments.
        XCTAssertEqual(provider.refreshUserDataCallCount, 1, file: file, line: line)
        XCTAssertEqual(startedContexts.withLock { $0 }, [.loggedOut, .loggedIn], file: file, line: line)
    }

    @MainActor
    func test_refreshUserData_when_opted_out_then_does_not_refresh_provider_or_start_AB_tests() {
        // Given
        let provider = MockAnalyticsProvider()
        let startedContexts = OSAllocatedUnfairLock(initialState: [ExperimentContext]())
        analytics = WooAnalytics(analyticsProvider: provider,
                                 consent: consent,
                                 notificationCenter: notificationCenter,
                                 startABTest: { context in
            startedContexts.withLock { $0.append(context) }
        })
        analytics.userHasOptedIn = false

        // When
        analytics.refreshUserData()

        // Then
        XCTAssertEqual(provider.refreshUserDataCallCount, 0)
        XCTAssertTrue(startedContexts.withLock { $0.isEmpty })
    }

    @MainActor
    func test_initialize_when_opted_out_then_does_not_refresh_provider_or_start_AB_tests() {
        // Given
        let provider = MockAnalyticsProvider()
        let startedContexts = OSAllocatedUnfairLock(initialState: [ExperimentContext]())
        analytics = WooAnalytics(analyticsProvider: provider,
                                 consent: consent,
                                 notificationCenter: notificationCenter,
                                 startABTest: { context in
            startedContexts.withLock { $0.append(context) }
        })
        analytics.userHasOptedIn = false

        // When
        analytics.initialize()

        // Then
        XCTAssertEqual(provider.refreshUserDataCallCount, 0)
        XCTAssertTrue(startedContexts.withLock { $0.isEmpty })
    }

    @MainActor
    private func assertABTestsStartAfterProviderRefresh(credentials: Credentials?,
                                                      expectedContext: ExperimentContext,
                                                      operation: (WooAnalytics) -> Void = { $0.refreshUserData() },
                                                      file: StaticString = #filePath,
                                                      line: UInt = #line) {
        // Given
        let sessionManager = MockSessionManager()
        sessionManager.defaultCredentials = credentials
        stores = MockStoresManager(sessionManager: sessionManager)
        ServiceLocator.setStores(stores)
        let provider = MockAnalyticsProvider()
        provider.defersRefreshUserDataCompletion = true
        let startedContexts = OSAllocatedUnfairLock(initialState: [ExperimentContext]())
        analytics = WooAnalytics(analyticsProvider: provider,
                                 consent: consent,
                                 notificationCenter: notificationCenter,
                                 startABTest: { context in
            startedContexts.withLock { $0.append(context) }
        })

        // When
        operation(analytics)

        // Then: experiments must wait until the test explicitly completes the refresh.
        XCTAssertEqual(provider.refreshUserDataCallCount, 1, file: file, line: line)
        XCTAssertTrue(startedContexts.withLock { $0.isEmpty }, file: file, line: line)

        // When
        provider.completeRefreshUserData()

        // Then
        XCTAssertEqual(startedContexts.withLock { $0 }, [expectedContext], file: file, line: line)
    }

    @MainActor
    func test_lifecycle_notifications_when_enabling_after_opted_out_launch_then_tracks_open_and_close_events() {
        // Given
        analytics = makeAnalyticsForLifecycleTests()
        analytics.userHasOptedIn = false
        analytics.initialize()

        // When
        analytics.setUserHasOptedOut(false)
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        notificationCenter.post(name: UIApplication.didEnterBackgroundNotification, object: nil)

        // Then
        XCTAssertEqual(testingProvider?.receivedEvents, [WooAnalyticsStat.applicationOpened.rawValue, WooAnalyticsStat.applicationClosed.rawValue])
    }

    @MainActor
    func test_lifecycle_notifications_when_initializing_and_enabling_repeatedly_then_tracks_each_event_once() {
        // Given
        analytics = makeAnalyticsForLifecycleTests()
        analytics.initialize()

        // When
        analytics.initialize()
        analytics.setUserHasOptedOut(false)
        analytics.setUserHasOptedOut(false)
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        notificationCenter.post(name: UIApplication.didEnterBackgroundNotification, object: nil)

        // Then
        XCTAssertEqual(testingProvider?.receivedEvents, [WooAnalyticsStat.applicationOpened.rawValue, WooAnalyticsStat.applicationClosed.rawValue])
    }

    @MainActor
    func test_lifecycle_notifications_when_disabling_and_reenabling_then_tracks_only_while_enabled_without_duplicates() {
        // Given
        analytics = makeAnalyticsForLifecycleTests()
        analytics.initialize()

        // When
        analytics.setUserHasOptedOut(true)
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        notificationCenter.post(name: UIApplication.didEnterBackgroundNotification, object: nil)

        // Then
        XCTAssertEqual(testingProvider?.receivedEvents, [])

        // When
        analytics.setUserHasOptedOut(false)
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        notificationCenter.post(name: UIApplication.didEnterBackgroundNotification, object: nil)

        // Then
        XCTAssertEqual(testingProvider?.receivedEvents, [WooAnalyticsStat.applicationOpened.rawValue, WooAnalyticsStat.applicationClosed.rawValue])
    }

    @MainActor
    private func makeAnalyticsForLifecycleTests() -> WooAnalytics {
        let provider = MockAnalyticsProvider()
        provider.defersRefreshUserDataCompletion = true
        return WooAnalytics(analyticsProvider: provider,
                     consent: consent,
                     notificationCenter: notificationCenter,
                     getWidgetConfigurations: { completion in
            completion(.failure(NSError(domain: "WidgetConfigurationError", code: 0)))
        }, startABTest: { _ in })
    }

    func test_events_when_logged_in_include_site_properties() {
        // Given
        guard let testingProvider else {
            return XCTFail("Testing provider not available")
        }
        stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true,
                                                                   defaultSite: Site.fake().copy(
                                                                    siteID: sampleSiteID,
                                                                    url: sampleSiteURL,
                                                                    isJetpackThePluginInstalled: true,
                                                                    isJetpackConnected: true),
                                                                   defaultStoreUUID: "sample_store_uuid",
                                                                   cachedWooCommerceVersion: "10.0"))
        ServiceLocator.setStores(stores)
        analytics = WooAnalytics(analyticsProvider: testingProvider, consent: consent, notificationCenter: notificationCenter)

        // When
        analytics.track(.sitePickerContinueTapped, withProperties: Constants.testProperty1)
        XCTAssertEqual(testingProvider.receivedEvents.first, WooAnalyticsStat.sitePickerContinueTapped.rawValue)

        guard let receivedProperties = testingProvider.receivedProperties.first as? [AnyHashable: AnyHashable] else {
            return XCTFail("Non-equatable properties found")
        }

        let expectedProperties: [String: AnyHashable] = [
            "blog_id": sampleSiteID,
            "is_wpcom_store": false,
            "is_jetpack_installed": true,
            "is_jetpack_connected": true,
            "is_jetpack_cp_connected": false,
            "site_url": sampleSiteURL,
            "prop-key1": "prop-value1",
            "store_id": "sample_store_uuid",
            "cached_woo_core_version": "10.0"
        ]

        for property in expectedProperties {
            let receivedPropertyValue = try? XCTUnwrap(receivedProperties[property.key], "Property \(property.key) not found")
            assertEqual(property.value, receivedPropertyValue)
        }
    }

    func test_events_when_logged_out_do_not_include_site_properties() {
        // Given
        guard let testingProvider else {
            return XCTFail("Testing provider not available")
        }
        stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: false,
                                                                   defaultSite: Site.fake().copy(
                                                                    siteID: sampleSiteID,
                                                                    url: sampleSiteURL)))
        ServiceLocator.setStores(stores)
        analytics = WooAnalytics(analyticsProvider: testingProvider, consent: consent, notificationCenter: notificationCenter)

        // When
        analytics.track(.sitePickerContinueTapped, withProperties: Constants.testProperty1)
        XCTAssertEqual(testingProvider.receivedEvents.first, WooAnalyticsStat.sitePickerContinueTapped.rawValue)

        guard let receivedProperties = testingProvider.receivedProperties.first else {
            return XCTFail("No properties found")
        }

        let expectedToBeAbsentProperties = [
            "blog_id",
            "is_wpcom_store",
            "is_jetpack_installed",
            "is_jetpack_connected",
            "is_jetpack_cp_connected",
            "site_url",
            "store_id",
            "cached_woo_core_version"
        ]

        for property in expectedToBeAbsentProperties {
            XCTAssertNil(receivedProperties[property])
        }
    }

    // MARK: - Event Bridge

    func test_track_Event_when_authenticated_then_includes_site_properties() {
        // Given
        guard let testingProvider else {
            return XCTFail("Testing provider not available")
        }
        stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true,
                                                                   defaultSite: Site.fake().copy(
                                                                    siteID: sampleSiteID,
                                                                    url: sampleSiteURL)))
        ServiceLocator.setStores(stores)
        analytics = WooAnalytics(analyticsProvider: testingProvider, consent: consent, notificationCenter: notificationCenter)

        // When
        analytics.track(Event.bookingDetailAttendanceStatusUpdate(bookingStatus: .attended))

        // Then
        XCTAssertEqual(testingProvider.receivedEvents.first, "booking_detail_attendance_status_update")
        guard let receivedProperties = testingProvider.receivedProperties.first else {
            return XCTFail("No properties found")
        }
        XCTAssertEqual(receivedProperties["booking_status"] as? String, "attended")
        XCTAssertEqual(receivedProperties["blog_id"] as? Int64, sampleSiteID)
    }

    func test_track_Event_when_not_authenticated_then_skips_site_properties() {
        // Given
        guard let testingProvider else {
            return XCTFail("Testing provider not available")
        }
        stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: false))
        ServiceLocator.setStores(stores)
        analytics = WooAnalytics(analyticsProvider: testingProvider, consent: consent, notificationCenter: notificationCenter)

        // When
        analytics.track(Event.bookingDetailAttendanceStatusUpdate(bookingStatus: .attended))

        // Then
        XCTAssertEqual(testingProvider.receivedEvents.first, "booking_detail_attendance_status_update")
        guard let receivedProperties = testingProvider.receivedProperties.first else {
            return XCTFail("No properties found")
        }
        XCTAssertEqual(receivedProperties["booking_status"] as? String, "attended")
        XCTAssertNil(receivedProperties["blog_id"])
    }

    // MARK: - Data-layer tracking by raw event name

    func test_track_by_raw_stat_name_when_authenticated_then_includes_site_properties() {
        // Given
        guard let testingProvider else {
            return XCTFail("Testing provider not available")
        }
        stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true,
                                                                   defaultSite: Site.fake().copy(
                                                                    siteID: sampleSiteID,
                                                                    url: sampleSiteURL),
                                                                   defaultStoreUUID: "sample_store_uuid",
                                                                   cachedWooCommerceVersion: "10.0"))
        ServiceLocator.setStores(stores)
        analytics = WooAnalytics(analyticsProvider: testingProvider, consent: consent, notificationCenter: notificationCenter)

        // When
        analytics.track(WooAnalyticsStat.cardReaderLocationSuccess.rawValue, properties: Constants.testProperty1, error: nil)

        // Then
        XCTAssertEqual(testingProvider.receivedEvents.first, WooAnalyticsStat.cardReaderLocationSuccess.rawValue)
        guard let receivedProperties = testingProvider.receivedProperties.first else {
            return XCTFail("No properties found")
        }
        XCTAssertEqual(receivedProperties["store_id"] as? String, "sample_store_uuid")
        XCTAssertEqual(receivedProperties["blog_id"] as? Int64, sampleSiteID)
        XCTAssertEqual(receivedProperties["prop-key1"] as? String, "prop-value1")
    }

    func test_track_by_raw_stat_name_when_stat_opts_out_of_site_properties_then_skips_them() {
        // Given
        guard let testingProvider else {
            return XCTFail("Testing provider not available")
        }
        stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true,
                                                                   defaultSite: Site.fake().copy(
                                                                    siteID: sampleSiteID,
                                                                    url: sampleSiteURL),
                                                                   defaultStoreUUID: "sample_store_uuid"))
        ServiceLocator.setStores(stores)
        analytics = WooAnalytics(analyticsProvider: testingProvider, consent: consent, notificationCenter: notificationCenter)

        // When
        analytics.track(WooAnalyticsStat.wooPushTokenRegisterSuccess.rawValue, properties: Constants.testProperty1, error: nil)

        // Then
        guard let receivedProperties = testingProvider.receivedProperties.first else {
            return XCTFail("No properties found")
        }
        XCTAssertNil(receivedProperties["store_id"])
        XCTAssertNil(receivedProperties["blog_id"])
    }

    func test_track_by_unknown_event_name_then_skips_site_properties() {
        // Given
        guard let testingProvider else {
            return XCTFail("Testing provider not available")
        }
        stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true,
                                                                   defaultSite: Site.fake().copy(
                                                                    siteID: sampleSiteID,
                                                                    url: sampleSiteURL),
                                                                   defaultStoreUUID: "sample_store_uuid"))
        ServiceLocator.setStores(stores)
        analytics = WooAnalytics(analyticsProvider: testingProvider, consent: consent, notificationCenter: notificationCenter)

        // When
        analytics.track("an_event_name_that_is_not_a_stat", properties: Constants.testProperty1, error: nil)

        // Then
        guard let receivedProperties = testingProvider.receivedProperties.first else {
            return XCTFail("No properties found")
        }
        XCTAssertNil(receivedProperties["store_id"])
    }

    func test_track_by_raw_stat_name_when_session_values_are_nil_then_keeps_caller_supplied_store_and_version_properties() {
        // Given
        guard let testingProvider else {
            return XCTFail("Testing provider not available")
        }
        // Session values are `nil` until the system information sync completes after login / cold start.
        stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true,
                                                                   defaultSite: Site.fake().copy(
                                                                    siteID: sampleSiteID,
                                                                    url: sampleSiteURL),
                                                                   defaultStoreUUID: nil,
                                                                   cachedWooCommerceVersion: nil))
        ServiceLocator.setStores(stores)
        analytics = WooAnalytics(analyticsProvider: testingProvider, consent: consent, notificationCenter: notificationCenter)
        let callerProperties: [AnyHashable: Any] = [
            "cached_woo_core_version": "9.8.0",
            "store_id": "caller_store_uuid"
        ]

        // When
        analytics.track(WooAnalyticsStat.pointOfSaleLocalCatalogSyncFailed.rawValue, properties: callerProperties, error: nil)

        // Then
        guard let receivedProperties = testingProvider.receivedProperties.first else {
            return XCTFail("No properties found")
        }
        XCTAssertEqual(receivedProperties["cached_woo_core_version"] as? String, "9.8.0")
        XCTAssertEqual(receivedProperties["store_id"] as? String, "caller_store_uuid")
        XCTAssertEqual(receivedProperties["blog_id"] as? Int64, sampleSiteID)
    }

    func test_track_by_raw_stat_name_when_session_and_caller_both_have_values_then_session_values_win() {
        // Given
        guard let testingProvider else {
            return XCTFail("Testing provider not available")
        }
        stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true,
                                                                   defaultSite: Site.fake().copy(
                                                                    siteID: sampleSiteID,
                                                                    url: sampleSiteURL),
                                                                   defaultStoreUUID: "session_store_uuid",
                                                                   cachedWooCommerceVersion: "10.0"))
        ServiceLocator.setStores(stores)
        analytics = WooAnalytics(analyticsProvider: testingProvider, consent: consent, notificationCenter: notificationCenter)
        let callerProperties: [AnyHashable: Any] = [
            "cached_woo_core_version": "9.8.0",
            "store_id": "caller_store_uuid"
        ]

        // When
        analytics.track(WooAnalyticsStat.pointOfSaleLocalCatalogSyncFailed.rawValue, properties: callerProperties, error: nil)

        // Then
        guard let receivedProperties = testingProvider.receivedProperties.first else {
            return XCTFail("No properties found")
        }
        XCTAssertEqual(receivedProperties["cached_woo_core_version"] as? String, "10.0")
        XCTAssertEqual(receivedProperties["store_id"] as? String, "session_store_uuid")
        XCTAssertEqual(receivedProperties["blog_id"] as? Int64, sampleSiteID)
    }
}


// MARK: - Testing Constants
//
private extension WooAnalyticsTests {
    enum Constants {
        static let testProperty1                                = ["prop-key1": "prop-value1"]
        static let testProperty2                                = ["prop-key2": "prop-value2"]

        static let testErrorDomain: String                      = "domain"
        static let testErrorCode: Int                           = 999
        static let testErrorDescriptionKey                      = "error_description"
        static let testErrorUserInfo: [String: String]          = ["userinfo-key1": "Here is the value!", "userinfo-key2": "Here is the second value!"]
        static let testErrorReceivedProperty: [String: String]  = ["error_code": "999", "error_domain": "domain"]

        static let testErrorAndPropertyReceivedProperty: [String: String]  = ["error_code": "999", "error_domain": "domain", "prop-key1": "prop-value1"]
    }
}
