import Foundation
import Observation
import Testing
@testable import PointOfSale

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct POSSecuritySettingsControllerTests {
    private let storage = InMemoryPOSSecureStorage()
    private let defaultsScope = POSSecurityTestDefaults()

    @Test
    func test_setupMessage_when_noPIN_then_only_documentation_text_links_to_security_guide() throws {
        // Given
        let setup: any POSListEmptyViewModelProtocol = POSAccessControlSetupView.EmptyViewModel()

        // When
        let message = setup.attributedSubtitle
        let links = message.runs.filter { $0.link != nil }

        // Then
        #expect(String(message.characters) == "Use PINs to manage what your team can do in the app.\nFor more details visit the documentation.")
        #expect(links.count == 1)
        let link = try #require(links.first)
        #expect(String(message[link.range].characters) == "visit the documentation")
        #expect(link.link?.absoluteString == "https://woocommerce.com/document/woocommerce-pos-security-pins/")
    }

    @Test(arguments: [false, true])
    func test_openSecurityGuide_when_security_is_visible_then_tracks_once_before_each_presentation(hasPIN: Bool) async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let (controller, _, _) = makeSUT(analytics: analytics)
        controller.load()
        if hasPIN {
            try #require(await save("1111", for: .admin, using: controller))
        }
        analytics.events.removeAll()
        var countsAtPresentation = [Int]()

        // When
        for _ in 0..<2 {
            controller.openSecurityGuide { countsAtPresentation.append(analytics.events.count) }
        }

        // Then
        #expect(countsAtPresentation == [1, 2])
        #expect(analytics.events.map(\.eventName) == ["pos_roles_learn_more_tapped", "pos_roles_learn_more_tapped"])
        #expect(analytics.events.allSatisfy { $0.properties.isEmpty })
        #expect(controller.roles?.isEmpty == !hasPIN)
    }

    @Test(arguments: [false, true])
    func test_openSecurityGuide_when_locked_or_cashier_then_does_not_present_or_track(unlockAsCashier: Bool) async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let (controller, session, _) = makeSUT(analytics: analytics)
        controller.load()
        try #require(await save("1111", for: .admin, using: controller))
        try #require(await save("5678", for: .cashier, using: controller))
        session.lock()
        if unlockAsCashier {
            try await session.signIn(withPIN: "5678")
        }
        analytics.events.removeAll()

        // When
        controller.openSecurityGuide { Issue.record("Presented the guide without access to Security") }

        // Then
        #expect(analytics.events.isEmpty)
    }

    @Test func test_close_when_guide_has_progress_then_preserves_saved_admin_pin_and_reopens_at_first_step() async throws {
        // Given
        let (controller, _, store) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        let credentials = try store.credentials()
        controller.startGuidedAccessGuide(source: .security)
        controller.guidedAccessGuide?.slide = .start

        // When
        controller.closeGuidedAccessGuide()

        // Then
        #expect(controller.guidedAccessGuide == nil)
        #expect(try store.credentials() == credentials)
        controller.startGuidedAccessGuide(source: .security)
        #expect(controller.guidedAccessGuide?.slide == .openSettings)
    }

    @Test(arguments: [POSLocalRole.admin, .cashier])
    func test_guided_access_settings_return_when_pos_locks_then_only_authorized_unlock_resumes_the_saved_slide(role: POSLocalRole) async throws {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        try #require(await save("1234", for: .admin, using: controller))
        try #require(await save("5678", for: .cashier, using: controller))
        controller.startGuidedAccessGuide(source: .security)
        controller.guidedAccessGuide?.slide = .turnOn
        _ = try #require(controller.beginGuidedAccessSettingsVisit())
        session.lock()
        controller.closeGuidedAccessGuide()
        #expect(!controller.prepareGuidedAccessGuideResume(canPresent: true))

        // When
        try await session.signIn(withPIN: role == .admin ? "1234" : "5678")
        #expect(!controller.prepareGuidedAccessGuideResume(canPresent: false))
        #expect(!controller.resumeGuidedAccessGuide())
        let shouldPresent = controller.prepareGuidedAccessGuideResume(canPresent: true)
        #expect(controller.guidedAccessGuide == nil)
        let didResume = controller.resumeGuidedAccessGuide()

        // Then
        let canManageSettings = role.capabilities.contains(.manageStoreSettings)
        #expect(shouldPresent == canManageSettings)
        #expect(didResume == canManageSettings)
        #expect(controller.guidedAccessGuide?.slide == (canManageSettings ? .turnOn : nil))
        #expect(!controller.resumeGuidedAccessGuide())
        session.lock()
        try await session.signIn(withPIN: "1234")
        #expect(!controller.prepareGuidedAccessGuideResume(canPresent: true))
    }

    @Test func test_guided_access_settings_return_when_pos_stays_unlocked_then_keeps_the_open_guide_and_consumes_the_visit() async throws {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        try #require(await save("1234", for: .admin, using: controller))
        controller.startGuidedAccessGuide(source: .security)
        let guide = try #require(controller.guidedAccessGuide)
        guide.slide = .turnOn
        _ = try #require(controller.beginGuidedAccessSettingsVisit())

        // When
        controller.finishGuidedAccessSettingsVisitIfStillUnlocked()
        let shouldPresent = controller.prepareGuidedAccessGuideResume(canPresent: true)

        // Then
        #expect(!shouldPresent)
        #expect(controller.guidedAccessGuide === guide)
        #expect(controller.guidedAccessGuide?.slide == .turnOn)
        session.lock()
        controller.closeGuidedAccessGuide()
        try await session.signIn(withPIN: "1234")
        #expect(!controller.prepareGuidedAccessGuideResume(canPresent: true))
    }

    @Test func test_guided_access_settings_return_when_settings_fails_to_open_then_clears_the_visit() async throws {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        try #require(await save("1234", for: .admin, using: controller))
        controller.startGuidedAccessGuide(source: .security)
        let visitID = try #require(controller.beginGuidedAccessSettingsVisit())

        // When
        controller.cancelGuidedAccessSettingsVisit(visitID)
        session.lock()
        controller.closeGuidedAccessGuide()
        try await session.signIn(withPIN: "1234")

        // Then
        #expect(!controller.prepareGuidedAccessGuideResume(canPresent: true))
        #expect(!controller.resumeGuidedAccessGuide())
    }

    @Test func test_guided_access_resume_when_access_scope_changes_before_presentation_then_drops_the_saved_step() async throws {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        try #require(await save("1234", for: .admin, using: controller))
        controller.startGuidedAccessGuide(source: .security)
        _ = try #require(controller.beginGuidedAccessSettingsVisit())
        session.lock()
        controller.closeGuidedAccessGuide()
        try await session.signIn(withPIN: "1234")
        try #require(controller.prepareGuidedAccessGuideResume(canPresent: true))

        // When
        session.lock()
        try await session.signIn(withPIN: "1234")

        // Then
        #expect(!controller.resumeGuidedAccessGuide())
        #expect(controller.guidedAccessGuide == nil)
    }

    @Test func test_confirmation_when_other_role_changes_after_validation_then_final_save_still_rejects_duplicate() async throws {
        // Given
        let (controller, _, store) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        let setup = controller.makePINSetupController(for: .cashier)
        #expect(await setup.submit("5678") == .confirmationRequired)
        try store.setPIN("5678", for: .admin)

        // When
        let result = await setup.submit("5678")

        // Then
        #expect(result == .rejected)
        #expect(controller.error == .pinMatchesOtherRole)
        #expect(try store.configuredRoles() == [.admin])
    }

    @Test func test_first_entry_when_storage_is_unreadable_then_rejects_without_confirmation() async {
        // Given
        let (controller, _, _) = makeSUT()
        controller.load()
        let setup = controller.makePINSetupController(for: .admin)
        storage.shouldFail = true

        // When
        let result = await setup.submit("1234")

        // Then
        #expect(result == .rejected)
        #expect(setup.error == .storageFailure)
        #expect(storage.values.isEmpty)
    }

    @Test func test_setup_when_admin_is_saved_then_enables_protection_and_keeps_admin_active() async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(controller.roles == [])
        #expect(controller.isVisible)

        // When
        let saved = await save("1234", for: .admin, using: controller)

        // Then
        #expect(saved)
        #expect(controller.roles == [.admin])
        #expect(session.isPINProtectionEnabled)
        #expect(session.currentStaff == POSLocalRole.admin.staff)
        #expect(!session.isLocked)
        #expect(controller.isVisible)
    }

    @Test func test_setup_when_first_write_fails_then_stays_unprotected_and_reports_failure() async {
        // Given
        let analytics = MockPOSAnalytics()
        let (controller, session, _) = makeSUT(analytics: analytics)
        controller.load()
        storage.shouldFailWrites = true

        // When
        let saved = await save("1234", for: .admin, using: controller)

        // Then
        #expect(!saved)
        #expect(controller.error == .storageFailure)
        #expect(controller.roles == [])
        #expect(!session.isPINProtectionEnabled)
        #expect(!session.isLocked)
        #expect(analytics.events.isEmpty)
    }

    @Test func test_removal_when_admin_removes_protection_then_tracks_one_admin_removal() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let (controller, _, store) = makeSUT(analytics: analytics)
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))

        // When
        #expect(await removeProtection(using: controller))

        // Then
        #expect(try store.configuredRoles().isEmpty)
        let saves = analytics.events.filter { $0.eventName == "pos_pin_saved" }
        #expect(saves.compactMap { $0.properties["pin_type"] as? String } == ["admin", "cashier"])
        #expect(saves.compactMap { $0.properties["operation"] as? String } == ["set", "set"])
        let removals = analytics.events.filter { $0.eventName == "pos_pin_removed" }
        #expect(removals.count == 1)
        #expect(removals.first?.properties["pin_type"] as? String == "admin")
    }

    @Test func test_removal_when_cashier_removal_repeats_then_tracks_one_removal() async {
        // Given
        let analytics = MockPOSAnalytics()
        let (controller, _, _) = makeSUT(analytics: analytics)
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))

        // When
        await controller.requestRemoval(for: .cashier)
        await controller.requestRemoval(for: .cashier)

        // Then
        let removals = analytics.events.filter { $0.eventName == "pos_pin_removed" }
        #expect(removals.count == 1)
        #expect(removals.first?.properties["pin_type"] as? String == "cashier")
    }

    @Test(arguments: [true, false])
    func test_removal_when_commit_precedes_logout_or_background_lock_then_tracks_only_current_session(signsOut: Bool) async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let store = POSLocalPINStore(siteID: 123, storage: storage, iterations: 1)
        try store.setPIN("1234", for: .admin)
        try store.setPIN("5678", for: .cashier)
        let limiter = POSLocalRateLimiter(siteID: 123, storage: storage, clock: MockPOSPINClock())
        let session = DefaultPOSAccessSession(siteID: 123, authenticator: DefaultPOSPINAuthenticator(credentialProvider: store),
                                              rateLimiter: limiter, credentialProvider: store,
                                              userDefaults: defaultsScope.defaults, analytics: analytics)
        try await session.signIn(withPIN: "1234")
        let blocking = MockBlockingPOSPINStore(store: store, blocksRemovalAfterCommit: true)
        let controller = POSSecuritySettingsController(store: blocking, session: session, lockSettings: makeLockSettings())
        controller.load()
        let removal = Task { await controller.requestRemoval(for: .cashier) }
        defer { blocking.releaseMutation() }
        try await blocking.waitUntilEntered()
        try #require(try store.configuredRoles() == [.admin])
        #expect(analytics.events.allSatisfy { $0.eventName != "pos_pin_removed" })

        // When
        if signsOut {
            try POSRolesPersistence.clearAll(pinStorage: storage, userDefaults: defaultsScope.defaults)
        } else {
            session.lock(reason: .background)
        }
        blocking.releaseMutation()
        await removal.value

        // Then
        #expect(try store.configuredRoles() == (signsOut ? [] : [.admin]))
        let removals = analytics.events.filter { $0.eventName == "pos_pin_removed" }
        #expect(removals.compactMap { $0.properties["pin_type"] as? String } == (signsOut ? [] : ["cashier"]))
    }

    @Test func test_removal_when_valid_approval_is_retried_after_failed_write_then_tracks_one_grant() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let (controller, _, store) = makeSUT(analytics: analytics)
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        let (handler, approval) = await removalRequest(for: controller)
        defer { handler.cancel() }
        let request = try #require(handler.request)
        handler.requestPresented(request.id)

        // When
        storage.shouldFailWrites = true
        #expect(await handler.submit(pin: "1234") == false)
        #expect(try store.configuredRoles() == [.admin])
        #expect(analytics.events.filter { $0.eventName == "pos_approval_granted" }.count == 1)
        storage.shouldFailWrites = false
        #expect(await handler.submit(pin: "1234"))

        // Then
        #expect(await approval.value == .completed)
        #expect(analytics.events.map(\.eventName) == ["pos_pin_saved", "pos_approval_requested", "pos_approval_granted", "pos_pin_removed"])
    }

    @Test func test_admin_PIN_change_approval_when_PINs_are_rejected_then_tracks_each_failure_and_captured_admin_context() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let (controller, _, _) = makeSUT(analytics: analytics)
        controller.load()
        try #require(await save("1111", for: .admin, using: controller))
        try #require(await save("2222", for: .cashier, using: controller))
        let (handler, approval) = await changeRequest(for: controller)
        defer { handler.cancel() }
        let request = try #require(handler.request)
        handler.requestPresented(request.id)

        // When
        #expect(await handler.submit(pin: "9999") == false)
        #expect(await handler.submit(pin: "2222") == false)
        #expect(await handler.submit(pin: "1111"))

        // Then
        #expect(await approval.value != nil)
        let events = analytics.events.filter { $0.eventName != "pos_pin_saved" }
        #expect(events.map(\.eventName) == ["pos_approval_requested", "pos_approval_failed", "pos_approval_failed", "pos_approval_granted"])
        let requested = try #require(events.first)
        let capabilities = try #require(requested.properties["operator_pos_capabilities"] as? String)
        #expect(capabilities.contains("woocommerce_pos_manage_store_settings"))
        #expect(requested.properties["access_control_mode"] as? String == "local")
        #expect(events.last?.properties["operator_pos_capabilities"] as? String == capabilities)
        for failure in events.filter({ $0.eventName == "pos_approval_failed" }) {
            #expect(failure.properties.count == 2)
            #expect(failure.properties["reason"] as? String == "incorrect_pin")
            #expect(failure.properties["required_capability"] as? String == "woocommerce_pos_manage_store_settings")
        }
    }

    @Test(arguments: [POSDeviceSecurityGuideSource.security, .pinSetup])
    func test_startGuidedAccessGuide_when_opened_then_tracks_source_and_settings_return_does_not_track_again(
        source: POSDeviceSecurityGuideSource
    ) async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let (controller, session, _) = makeSUT(analytics: analytics)
        controller.load()
        try #require(await save("1111", for: .admin, using: controller))

        // When
        controller.startGuidedAccessGuide(source: source)
        _ = try #require(controller.beginGuidedAccessSettingsVisit())
        controller.finishGuidedAccessSettingsVisitIfStillUnlocked()
        _ = try #require(controller.beginGuidedAccessSettingsVisit())
        session.lock()
        controller.closeGuidedAccessGuide()
        try await session.signIn(withPIN: "1111")
        try #require(controller.prepareGuidedAccessGuideResume(canPresent: true))
        try #require(controller.resumeGuidedAccessGuide())

        // Then
        let openings = analytics.events.filter { $0.eventName == "pos_device_security_guide_opened" }
        #expect(openings.count == 1)
        #expect(openings.first?.properties.count == 2)
        #expect(openings.first?.properties["method"] as? String == "guided_access")
        #expect(openings.first?.properties["source"] as? String == source.rawValue)
    }

    @Test func test_startGuidedAccessGuide_when_security_is_hidden_then_does_not_track() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let (controller, session, _) = makeSUT(analytics: analytics)
        controller.load()
        try #require(await save("1111", for: .admin, using: controller))
        session.lock()

        // When
        controller.startGuidedAccessGuide(source: .security)

        // Then
        #expect(controller.guidedAccessGuide == nil)
        #expect(analytics.events.allSatisfy { $0.eventName != "pos_device_security_guide_opened" })
    }

    @Test func test_isCashierPINConfigured_when_local_Cashier_slot_changes_then_follows_stored_PINs() async throws {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        let withoutPINs = session.isCashierPINConfigured
        try #require(await save("1111", for: .admin, using: controller))
        let adminOnly = session.isCashierPINConfigured

        // When
        try #require(await save("2222", for: .cashier, using: controller))
        let withCashier = session.isCashierPINConfigured
        await controller.requestRemoval(for: .cashier)

        // Then
        #expect(withoutPINs == false)
        #expect(adminOnly == false)
        #expect(withCashier == true)
        #expect(session.isCashierPINConfigured == false)
        #expect(session.currentStaff == POSLocalRole.admin.staff)
    }

    @Test func test_loadedAnalyticsProperties_when_stored_PINs_become_unreadable_then_omits_access_values() async throws {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        try #require(await save("1111", for: .admin, using: controller))
        try #require(await save("2222", for: .cashier, using: controller))

        // When
        storage.shouldFail = true
        controller.load()

        // Then
        #expect(Set(session.loadedAnalyticsProperties(isDeviceSecurityActive: false).keys) == ["device_security_active"])
    }

    @Test func test_cashier_setup_when_admin_pin_changes_then_only_offered_after_admin_setup() async {
        // Given
        let (controller, _, _) = makeSUT()
        controller.load()
        #expect(!controller.offersCashierPINSetup)
        #expect(!controller.isPINProtectionEnabled)

        // When
        #expect(await save("1234", for: .admin, using: controller))

        // Then
        #expect(controller.offersCashierPINSetup)
        #expect(controller.isPINProtectionEnabled)
        #expect(await save("5678", for: .cashier, using: controller))
        #expect(controller.offersCashierPINSetup)
        #expect(await removeProtection(using: controller))
        #expect(!controller.offersCashierPINSetup)
        #expect(!controller.isPINProtectionEnabled)
    }

    @Test func test_change_when_admin_matches_cashier_then_preserves_both_pins() async throws {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))

        let (handler, approval) = await changeRequest(for: controller)
        #expect(await handler.submit(pin: "1234"))
        let setup = try #require(await approval.value)

        // When
        let result = await setup.submit("5678")

        // Then
        #expect(!result)
        await waitUntil { setup.feedback != nil }
        #expect(setup.feedback == .failure(.pinMatchesOtherRole))
        #expect(controller.roles == [.admin, .cashier])
        #expect(session.currentStaff == POSLocalRole.admin.staff)
    }

    @Test func test_change_when_new_pin_is_saved_then_old_pin_stops_working() async throws {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))

        let (handler, approval) = await changeRequest(for: controller)
        #expect(await handler.submit(pin: "1234"))
        let setup = try #require(await approval.value)

        // When
        #expect(await setup.submit("2468") == true)
        #expect(await setup.submit("2468") == true)
        session.lock()

        // Then
        await #expect(throws: POSAuthError.invalidPIN) { try await session.signIn(withPIN: "1234") }
        try await session.signIn(withPIN: "2468")
        #expect(session.currentStaff == POSLocalRole.admin.staff)
    }

    @Test func test_setup_when_cashier_pin_matches_admin_then_keeps_existing_credentials() async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))

        // When
        let setup = controller.makePINSetupController(for: .cashier)
        let result = await setup.submit("1234")

        // Then
        #expect(result == .rejected)
        #expect(setup.error == .pinMatchesOtherRole)
        #expect(controller.roles == [.admin])
        #expect(session.isPINProtectionEnabled)
    }

    @Test func test_remove_when_admin_is_removed_then_removes_both_pins_and_disables_protection() async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))

        // When
        #expect(await removeProtection(using: controller))

        // Then
        #expect(controller.roles == [])
        #expect(!session.isPINProtectionEnabled)
        #expect(!session.isLocked)
        #expect(session.currentStaff == nil)
        #expect(session.allows(.manageStoreSettings))
    }

    @Test func test_admin_removal_when_cancelled_then_preserves_both_pins() async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))

        // When
        let (handler, approval) = await removalRequest(for: controller)
        #expect(controller.isApprovingProtectionRemoval)
        #expect(controller.roles == [.admin, .cashier])
        handler.cancel()

        // Then
        #expect(await approval.value == .cancelled)
        #expect(!controller.isApprovingProtectionRemoval)
        #expect(controller.roles == [.admin, .cashier])
        #expect(session.isPINProtectionEnabled)
    }

    @Test func test_admin_removal_when_approved_with_current_admin_pin_then_removes_both_pins() async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))
        #expect(session.currentStaff == POSLocalRole.admin.staff)
        let (handler, approval) = await removalRequest(for: controller)

        // When
        let removed = await handler.submit(pin: "1234")

        // Then
        #expect(removed)
        #expect(await approval.value == .completed)
        #expect(!controller.isApprovingProtectionRemoval)
        #expect(handler.pinEntryState == .idle)
        #expect(controller.roles == [])
        #expect(!session.isPINProtectionEnabled)
        #expect(!session.isLocked)
    }

    @Test(arguments: ["0000", "5678"])
    func test_admin_removal_when_pin_is_not_the_admin_pin_then_preserves_both_pins(pin: String) async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))
        let (handler, approval) = await removalRequest(for: controller)

        // When
        let removed = await handler.submit(pin: pin)

        // Then
        #expect(!removed)
        #expect(controller.isApprovingProtectionRemoval)
        #expect(handler.pinEntryState == .error(kind: .invalidPIN))
        #expect(controller.roles == [.admin, .cashier])
        #expect(session.isPINProtectionEnabled)
        handler.cancel()
        #expect(await approval.value == .cancelled)
    }

    @Test func test_admin_removal_when_cancelled_during_pin_check_then_preserves_both_pins() async throws {
        // Given
        let store = POSLocalPINStore(siteID: 123, storage: storage, iterations: 1)
        try store.setPIN("1234", for: .admin)
        let session = MockPOSAccessSession(currentStaff: POSLocalRole.admin.staff)
        let controller = POSSecuritySettingsController(store: store, session: session,
                                                       lockSettings: makeLockSettings(), flowSleep: { _ in })
        controller.load()
        let (handler, approval) = await removalRequest(for: controller)
        session.onManagerApproval = { handler.cancel() }

        // When
        let suppressFailureFeedback = await handler.submit(pin: "1234")

        // Then
        #expect(suppressFailureFeedback)
        #expect(await approval.value == .cancelled)
        #expect(session.managerApprovalCapabilities == [.manageStoreSettings])
        #expect(!controller.isApprovingProtectionRemoval)
        #expect(handler.pinEntryState == .idle)
        #expect(try store.configuredRoles() == [.admin])
    }

    @Test func test_admin_removal_when_not_requested_then_does_not_check_pin_or_remove() async throws {
        // Given
        let store = POSLocalPINStore(siteID: 123, storage: storage, iterations: 1)
        try store.setPIN("1234", for: .admin)
        let session = MockPOSAccessSession(currentStaff: POSLocalRole.admin.staff)
        let controller = POSSecuritySettingsController(store: store, session: session,
                                                       lockSettings: makeLockSettings(), flowSleep: { _ in })
        controller.load()

        // When
        await controller.requestRemoval(for: .admin)

        // Then
        #expect(!controller.isApprovingProtectionRemoval)
        #expect(session.managerApprovalPINs.isEmpty)
        #expect(try store.configuredRoles() == [.admin])
    }

    @Test func test_cashier_removal_when_requested_then_removes_only_cashier_without_confirmation() async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))

        // When
        await controller.requestRemoval(for: .cashier)

        // Then
        #expect(!controller.isApprovingProtectionRemoval)
        #expect(controller.roles == [.admin])
        #expect(session.isPINProtectionEnabled)
    }

    @Test func test_setup_flow_when_cashier_pin_duplicates_admin_then_rejects_until_distinct_pin_is_confirmed() async {
        // Given
        let (controller, _, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        let setup = controller.makePINSetupController(for: .cashier)
        // When
        #expect(await setup.submit("1234") == .rejected)

        // Then
        #expect(setup.error == .pinMatchesOtherRole)
        #expect(controller.roles == [.admin])
        #expect(await setup.submit("5678") == .confirmationRequired)
        #expect(await setup.submit("5678") == .saved)
        #expect(controller.roles == [.admin, .cashier])
    }

    @Test func test_load_when_storage_is_unreadable_then_fails_closed() async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        storage.shouldFail = true

        // When
        controller.load()

        // Then
        #expect(controller.roles == nil)
        #expect(controller.error == .storageFailure)
        #expect(session.isPINProtectionEnabled)
        #expect(session.isLocked)
        #expect(!controller.isVisible)
        #expect(!session.allows(.manageStoreSettings))
    }

    @Test func test_save_when_storage_write_fails_then_does_not_report_success_or_disable_protection() async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        storage.shouldFailWrites = true
        let (handler, approval) = await removalRequest(for: controller)

        // When
        let removed = await handler.submit(pin: "1234")

        // Then
        #expect(!removed)
        #expect(controller.error == .storageFailure)
        #expect(session.isPINProtectionEnabled)
        #expect(!session.isLocked)
        #expect(controller.roles == [.admin])
        #expect(controller.isApprovingProtectionRemoval)
        storage.shouldFailWrites = false
        #expect(await handler.submit(pin: "1234"))
        #expect(await approval.value == .completed)
        #expect(controller.roles == [])
    }

    @Test func test_save_when_locked_or_cashier_then_does_not_change_credentials() async throws {
        // Given
        let (controller, session, store) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))
        session.lock()

        // When / Then
        #expect(!controller.isVisible)
        #expect(await removeProtection(using: controller) == false)
        try await session.signIn(withPIN: "5678")
        #expect(!controller.isVisible)
        #expect(await removeProtection(using: controller) == false)
        #expect(try store.credentials().count == 2)
    }

    @Test func test_pinActions_when_only_admin_pin_is_set_then_offers_admin_change_and_cashier_setup() async {
        // Given
        let (controller, _, _) = makeSUT()
        controller.load()

        // When
        #expect(await save("1234", for: .admin, using: controller))

        // Then
        #expect(controller.pinActions(for: .admin) == [.change])
        #expect(controller.pinActions(for: .cashier) == [.setUp])
    }

    @Test func test_pinActions_when_cashier_pin_is_set_then_offers_change_and_delete_for_cashier_only() async {
        // Given
        let (controller, _, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))

        // When
        #expect(await save("5678", for: .cashier, using: controller))

        // Then
        #expect(controller.pinActions(for: .admin) == [.change])
        #expect(controller.pinActions(for: .cashier) == [.change, .delete])
    }

    @Test func test_pinActions_when_no_pin_is_set_then_offers_only_admin_setup() {
        // Given
        let (controller, _, _) = makeSUT()

        // When
        controller.load()

        // Then
        #expect(controller.pinActions(for: .admin) == [.setUp])
        #expect(controller.pinActions(for: .cashier).isEmpty)
    }

    @Test func test_updateLockPreferences_when_admin_is_unlocked_then_saves_change() async {
        // Given
        let lockSettings = POSLockSettings(siteID: 123, userDefaults: defaultsScope.defaults)
        let (controller, _, _) = makeSUT(lockSettings: lockSettings)
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))

        // When
        controller.updateLockPreferences { $0.inactivityTimeout = .never }

        // Then
        #expect(controller.lockPreferences.inactivityTimeout == .never)
        #expect(POSLockSettings(siteID: 123, userDefaults: defaultsScope.defaults).preferences.inactivityTimeout == .never)
    }

    @Test func test_updateLockPreferences_when_locked_or_cashier_then_keeps_preferences() async throws {
        // Given
        let lockSettings = POSLockSettings(siteID: 123, userDefaults: defaultsScope.defaults)
        let (controller, session, _) = makeSUT(lockSettings: lockSettings)
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))
        session.lock()

        // When
        controller.updateLockPreferences { $0.locksInBackground = false }
        try await session.signIn(withPIN: "5678")
        controller.updateLockPreferences { $0.locksAfterSale = true }

        // Then
        #expect(lockSettings.preferences == POSLockPreferences())
    }

    @Test(arguments: [POSLocalRole.admin, .cashier])
    func test_role_display_names_when_local_roles_then_maps_to_current_names(role: POSLocalRole) {
        // Given / When / Then
        #expect(role.displayName == (role == .admin ? "Admin" : "Cashier"))
    }

    @Test(arguments: [false, true], [false, true])
    func test_save_when_session_is_replaced_or_ended_then_cannot_mutate_pins(wasProtected: Bool, endOnly: Bool) async throws {
        // Given
        let store = POSLocalPINStore(siteID: 123, storage: storage, iterations: 1)
        let limiter = POSLocalRateLimiter(siteID: 123, storage: InMemoryPOSSecureStorage(), clock: MockPOSPINClock())
        let session = DefaultPOSAccessSession(siteID: 123, authenticator: DefaultPOSPINAuthenticator(credentialProvider: store),
                                              rateLimiter: limiter, credentialProvider: store, userDefaults: defaultsScope.defaults)
        let controller = POSSecuritySettingsController(store: store, session: session,
                                                       lockSettings: makeLockSettings(), flowSleep: { _ in })
        controller.load()
        if wasProtected { #expect(await save("1234", for: .admin, using: controller)) }
        let before = storage.values
        let replacement: DefaultPOSAccessSession?

        // When
        if endOnly {
            session.endSession()
            replacement = nil
        } else {
            replacement = DefaultPOSAccessSession(siteID: 123, authenticator: DefaultPOSPINAuthenticator(credentialProvider: store),
                                                  rateLimiter: limiter, credentialProvider: store, userDefaults: defaultsScope.defaults)
        }

        // Then
        #expect(controller.isVisible == false)
        #expect(await save("2468", for: .admin, using: controller) == false)
        #expect(storage.values == before)
        if let replacement {
            if wasProtected { try await replacement.signIn(withPIN: "1234") }
            #expect(replacement.allows(.manageStoreSettings))
        }
    }

    @Test func test_removal_when_already_admin_then_verifies_once_and_rejects_concurrent_submissions() async throws {
        // Given
        let store = POSLocalPINStore(siteID: 123, storage: storage, iterations: 1)
        try store.setPIN("1234", for: .admin)
        let session = MockPOSAccessSession(currentStaff: POSLocalRole.admin.staff)
        let controller = POSSecuritySettingsController(store: store, session: session,
                                                       lockSettings: makeLockSettings(), flowSleep: { _ in })
        controller.load()
        let (handler, approval) = await removalRequest(for: controller)
        session.onManagerApproval = {
            #expect(await handler.submit(pin: "1234") == false)
        }

        // When
        #expect(await handler.submit(pin: "1234"))

        // Then
        #expect(session.managerApprovalPINs == ["1234"])
        #expect(session.managerApprovalCapabilities == [.manageStoreSettings])
        #expect(session.signInPINs.isEmpty)
        #expect(await approval.value == .completed)
        #expect(handler.request == nil)
    }

    @Test(arguments: [0, 1, 2, 3])
    func test_removal_when_approval_loses_admission_then_late_success_preserves_pins(change: Int) async throws {
        // Given
        let store = POSLocalPINStore(siteID: 123, storage: storage, iterations: 1)
        try store.setPIN("1234", for: .admin)
        let session = MockPOSAccessSession(currentStaff: POSLocalRole.admin.staff)
        let controller = POSSecuritySettingsController(store: store, session: session,
                                                       lockSettings: makeLockSettings(), flowSleep: { _ in })
        controller.load()
        let (handler, approval) = await removalRequest(for: controller)
        var replacement: Task<POSManagerOverrideHandler.ApprovalResult, Never>?
        session.onManagerApproval = {
            switch change {
            case 0:
                (_, replacement) = await removalRequest(for: controller, using: handler)
            case 1: session.lock()
            case 2: session.currentStaff = POSLocalRole.cashier.staff
            default: approval.cancel()
            }
        }

        // When
        _ = await handler.submit(pin: "1234")

        // Then
        #expect(try store.configuredRoles() == [.admin])
        #expect(session.managerApprovalPINs == ["1234"])
        handler.cancel()
        #expect(await approval.value == .cancelled)
        if let replacement { #expect(await replacement.value == .cancelled) }
    }

    @Test func test_removal_when_pos_locks_and_admin_unlocks_before_approval_then_preserves_pins() async throws {
        // Given
        let (controller, session, store) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        let (handler, approval) = await removalRequest(for: controller)

        // When
        session.lock()
        try await session.signIn(withPIN: "1234")
        _ = await handler.submit(pin: "1234")

        // Then
        #expect(try store.configuredRoles() == [.admin])
        #expect(session.isPINProtectionEnabled)
        handler.cancel()
        #expect(await approval.value == .cancelled)
    }

    @Test func test_approval_when_changing_pin_or_removing_protection_then_asks_for_the_admin_pin() async {
        // Given
        let (controller, _, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))

        // When
        let (changeHandler, change) = await changeRequest(for: controller)
        let changeTitle = changeHandler.request?.title
        changeHandler.cancel()
        _ = await change.value
        let (removalHandler, removal) = await removalRequest(for: controller)
        let removalTitle = removalHandler.request?.title
        removalHandler.cancel()
        _ = await removal.value

        // Then
        #expect(changeTitle == "Enter the Admin PIN")
        #expect(removalTitle == "Enter the Admin PIN")
    }

    @Test func test_removal_when_caller_is_cancelled_before_entry_then_does_not_present_or_write() async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        let handler = POSManagerOverrideHandler()
        let approval = Task { await controller.requestProtectionRemoval(using: handler, reason: "Remove both PINs") }

        // When
        approval.cancel()

        // Then
        #expect(await approval.value == .cancelled)
        #expect(handler.request == nil)
        #expect(!controller.isApprovingProtectionRemoval)
        #expect(controller.roles == [.admin])
        #expect(session.isPINProtectionEnabled)
    }

    @Test func test_removal_when_shared_attempt_budget_is_exhausted_then_keeps_setup_and_requires_wait() async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        let (handler, approval) = await removalRequest(for: controller)
        for _ in 0..<5 { #expect(await handler.submit(pin: "0000") == false) }

        // When / Then
        guard case .waiting = handler.pinEntryState else { Issue.record("Expected the approval countdown"); return }
        #expect(POSPINEntryViewHelper().isInputEnabled(for: handler.pinEntryState) == false)
        #expect(await handler.submit(pin: "1234") == false)
        #expect(handler.request != nil)
        do {
            try await session.signIn(withPIN: "1234")
            Issue.record("Expected unlock to use the same wait")
        } catch {
            guard case .rateLimited = error else { Issue.record("Expected a rate-limited error"); return }
        }
        #expect(controller.roles == [.admin])
        #expect(controller.isPINProtectionEnabled)
        #expect(controller.isApprovingProtectionRemoval)
        handler.cancel()
        #expect(await approval.value == .cancelled)
    }

    @Test func test_admin_change_when_approved_then_preserves_role_and_replaces_only_after_confirmation_once() async throws {
        // Given
        let (controller, session, store) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))
        let before = try store.credentials()
        let scope = session.accessScope
        let (handler, approval) = await changeRequest(for: controller)

        // When
        #expect(await handler.submit(pin: "1234"))
        let setup = try #require(await approval.value)

        // Then
        #expect(setup.configuration == .adminChange)
        #expect(session.currentStaff == POSLocalRole.admin.staff)
        #expect(session.accessScope == scope)
        #expect(!controller.isApprovingProtectionRemoval)
        #expect(try store.credentials() == before)
        #expect(await setup.submit("2468") == true)
        #expect(try store.credentials() == before)
        #expect(await setup.submit("2468") == true)
        let after = try store.credentials()
        #expect(after.first { $0.staff == POSLocalRole.admin.staff }?.pinHash.matches("2468") == true)
        #expect(after.first { $0.staff == POSLocalRole.admin.staff }?.pinHash.matches("1234") == false)
        #expect(after.first { $0.staff == POSLocalRole.cashier.staff } == before.first { $0.staff == POSLocalRole.cashier.staff })
        #expect(await setup.submit("1357") == false)
        session.lock()
        try await session.signIn(withPIN: "2468")
        #expect(session.currentStaff == POSLocalRole.admin.staff)
    }

    @Test func test_admin_change_when_no_fresh_approval_then_cannot_start_editor() async {
        // Given
        let (controller, _, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        let before = storage.values

        // When / Then
        #expect(await save("2468", for: .admin, using: controller) == false)
        #expect(storage.values == before)
    }

    @Test(arguments: ["0000", "5678"])
    func test_admin_change_when_wrong_or_cashier_pin_then_rejects_without_changing_credentials(pin: String) async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))
        let before = storage.values
        let (handler, approval) = await changeRequest(for: controller)

        // When
        #expect(await handler.submit(pin: pin) == false)
        handler.cancel()

        // Then
        #expect(await approval.value == nil)
        #expect(storage.values == before)
        #expect(session.currentStaff == POSLocalRole.admin.staff)
    }

    @Test func test_admin_change_when_attempt_budget_is_exhausted_then_shares_unlock_wait() async {
        // Given
        let (controller, session, _) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        let before = storage.values
        let (handler, approval) = await changeRequest(for: controller)

        // When
        for _ in 0..<5 { #expect(await handler.submit(pin: "0000") == false) }

        // Then
        guard case .waiting = handler.pinEntryState else { Issue.record("Expected shared cooldown"); handler.cancel(); return }
        #expect(await handler.submit(pin: "1234") == false)
        do {
            try await session.signIn(withPIN: "1234")
            Issue.record("Expected shared cooldown at unlock")
        } catch {
            guard case .rateLimited = error else { Issue.record("Expected rate limited"); handler.cancel(); return }
        }
        handler.cancel()
        #expect(await approval.value == nil)
        #expect(storage.values == before)
    }

    @Test(arguments: [0, 1, 2, 3])
    func test_admin_change_when_approval_loses_admission_then_does_not_return_editor(change: Int) async throws {
        // Given
        let store = POSLocalPINStore(siteID: 123, storage: storage, iterations: 1)
        try store.setPIN("1234", for: .admin)
        let session = MockPOSAccessSession(currentStaff: POSLocalRole.admin.staff)
        let controller = POSSecuritySettingsController(store: store, session: session,
                                                       lockSettings: makeLockSettings(), flowSleep: { _ in })
        controller.load()
        let before = storage.values
        let (handler, approval) = await changeRequest(for: controller)
        session.onManagerApproval = {
            switch change {
            case 0: session.lock()
            case 1: session.endSession()
            case 2: approval.cancel()
            default: handler.cancel()
            }
        }

        // When
        _ = await handler.submit(pin: "1234")
        handler.cancel()

        // Then
        #expect(await approval.value == nil)
        #expect(session.managerApprovalPINs == ["1234"])
        #expect(session.signInPINs.isEmpty)
        #expect(storage.values == before)
    }

    @Test(arguments: [POSLocalRole.admin, .cashier])
    func test_replacement_when_write_fails_then_keeps_old_pin_and_retry_requires_confirmation(role: POSLocalRole) async throws {
        // Given
        let (controller, _, store) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))
        let setup: POSPINSetupFlow
        if role == .admin {
            let (handler, approval) = await changeRequest(for: controller)
            #expect(await handler.submit(pin: "1234"))
            setup = try #require(await approval.value)
        } else {
            setup = controller.makePINSetupFlow(for: .cashier)
        }
        let before = try store.credentials()
        #expect(await setup.submit("2468") == true)
        storage.shouldFailWrites = true

        // When
        #expect(await setup.submit("2468") == false)

        // Then
        #expect(try store.credentials() == before)
        #expect(controller.error == .storageFailure)
        storage.shouldFailWrites = false
        #expect(await setup.submit("2468") == true)
        #expect(await setup.submit("2468") == true)
    }

    @Test(arguments: [0, 1, 2])
    func test_cashier_editor_when_scope_changes_before_confirmation_then_keeps_existing_pin(change: Int) async throws {
        // Given
        let (controller, session, store) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        #expect(await save("5678", for: .cashier, using: controller))
        let setup = controller.makePINSetupController(for: .cashier)
        #expect(await setup.submit("2468") == .confirmationRequired)
        let before = try store.credentials()

        // When
        switch change {
        case 0:
            session.lock()
            try await session.signIn(withPIN: "1234")
        case 1: controller.endPINEditing()
        default: _ = controller.makePINSetupController(for: .cashier)
        }

        // Then
        #expect(await setup.submit("2468") == .rejected)
        #expect(try store.credentials() == before)
    }

    @Test(arguments: [POSLocalRole.admin, .cashier], [0, 1, 2, 3, 4])
    func test_replacement_when_preparation_becomes_stale_then_does_not_commit(role: POSLocalRole, change: Int) async throws {
        // Given
        let (original, session, store) = makeSUT()
        original.load()
        #expect(await save("1234", for: .admin, using: original))
        #expect(await save("5678", for: .cashier, using: original))
        let blocking = MockBlockingPOSPINStore(store: store)
        let controller = POSSecuritySettingsController(store: blocking, session: session,
                                                       lockSettings: makeLockSettings(), flowSleep: { _ in })
        controller.load()
        let setup: POSPINSetupFlow
        if role == .admin {
            let (handler, approval) = await changeRequest(for: controller)
            #expect(await handler.submit(pin: "1234"))
            setup = try #require(await approval.value)
        } else {
            setup = controller.makePINSetupFlow(for: .cashier)
        }
        #expect(await setup.submit("2468") == true)
        let before = try store.credentials()
        let save = Task { await setup.submit("2468") }
        defer { blocking.releaseMutation() }
        try await blocking.waitUntilEntered()

        // When
        switch change {
        case 0:
            session.lock()
            try await session.signIn(withPIN: "1234")
        case 1: session.endSession()
        case 2: setup.discard()
        case 3: controller.endPINEditing()
        default: save.cancel()
        }
        blocking.releaseMutation()

        // Then
        #expect(await save.value == false)
        #expect(try store.credentials() == before)
    }

    @Test(arguments: [(.admin, .initialAdmin), (.cashier, .cashier)] as [(POSLocalRole, POSPINSetupFlow.Configuration)])
    func test_direct_setup_when_created_then_uses_role_preset(role: POSLocalRole, configuration: POSPINSetupFlow.Configuration) async throws {
        // Given
        let (controller, _, store) = makeSUT()
        controller.load()
        if role == .cashier { #expect(await save("1234", for: .admin, using: controller)) }
        let flow = controller.makePINSetupFlow(for: role)

        // When
        #expect(await flow.submit("5678"))
        #expect(await flow.submit("5678"))

        // Then
        #expect(flow.configuration == configuration)
        #expect(try store.credentials().first { $0.staff == role.staff }?.pinHash.matches("5678") == true)
        #expect(flow.continueFromSuccess() == (role == .cashier))
    }

    @Test func test_admin_handoff_when_settings_closes_before_dismissal_then_revokes_editor_and_keeps_pins() async throws {
        // Given
        let (controller, _, store) = makeSUT()
        controller.load()
        #expect(await save("1234", for: .admin, using: controller))
        let (handler, approval) = await changeRequest(for: controller)
        #expect(await handler.submit(pin: "1234"))
        let flow = try #require(await approval.value)
        let presentation = POSSecurityPINPresentation()
        let destination = POSSecurityPINPresentation.Destination.approval(
            POSManagerOverrideRequest(capability: .manageStoreSettings, reason: "Change Admin PIN"))
        presentation.present(destination)
        presentation.finishApproval(editor: flow)
        let before = try store.credentials()

        // When
        presentation.cancel()
        controller.endPINEditing()
        presentation.dismissalCompleted(for: destination)

        // Then
        #expect(presentation.destination == nil)
        #expect(await flow.submit("2468") == false)
        #expect(try store.credentials() == before)
    }

    private enum WorkerStage: CaseIterable {
        case validation
        case preparation
    }

    @Test(arguments: WorkerStage.allCases)
    private func test_editor_when_failing_worker_finishes_after_editing_ends_then_does_not_publish_error(stage: WorkerStage) async throws {
        // Given
        let (original, session, store) = makeSUT()
        original.load()
        #expect(await save("1234", for: .admin, using: original))
        #expect(await save("5678", for: .cashier, using: original))
        let blocking = MockBlockingPOSPINStore(store: store, fails: true, blocksValidation: stage == .validation)
        let controller = POSSecuritySettingsController(store: blocking, session: session,
                                                       lockSettings: makeLockSettings(), flowSleep: { _ in })
        controller.load()
        let setup = controller.makePINSetupController(for: .cashier)
        if stage == .preparation {
            #expect(await setup.submit("2468") == .confirmationRequired)
        }
        let before = try store.credentials()
        let submission = Task { await setup.submit("2468") }
        defer { blocking.releaseMutation() }
        try await blocking.waitUntilEntered()

        // When
        controller.endPINEditing()
        blocking.releaseMutation()

        // Then
        #expect(await submission.value == .rejected)
        #expect(controller.error == nil)
        #expect(setup.error == nil)
        #expect(try store.credentials() == before)
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
        while !condition() {
            await withCheckedContinuation { continuation in
                withObservationTracking { _ = condition() } onChange: {
                    Task { @MainActor in continuation.resume() }
                }
            }
        }
    }

    private func changeRequest(for controller: POSSecuritySettingsController) async
        -> (POSManagerOverrideHandler, Task<POSPINSetupFlow?, Never>) {
        let handler = POSManagerOverrideHandler()
        let (ready, input) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        withObservationTracking { _ = handler.request } onChange: { input.yield(()) }
        let approval = Task { await controller.requestAdminPINChange(using: handler, reason: "Change Admin PIN") }
        var readiness = ready.makeAsyncIterator()
        _ = await readiness.next()
        input.finish()
        return (handler, approval)
    }

    private func removalRequest(for controller: POSSecuritySettingsController,
                                using suppliedHandler: POSManagerOverrideHandler? = nil) async
        -> (POSManagerOverrideHandler, Task<POSManagerOverrideHandler.ApprovalResult, Never>) {
        let handler = suppliedHandler ?? POSManagerOverrideHandler()
        let (ready, input) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        withObservationTracking { _ = handler.request } onChange: { input.yield(()) }
        let approval = Task {
            let result = await controller.requestProtectionRemoval(using: handler, reason: "Remove both PINs")
            input.yield(())
            return result
        }
        var readiness = ready.makeAsyncIterator()
        _ = await readiness.next()
        input.finish()
        return (handler, approval)
    }

    private func removeProtection(using controller: POSSecuritySettingsController) async -> Bool {
        let (handler, approval) = await removalRequest(for: controller)
        if handler.request != nil {
            _ = await handler.submit(pin: "1234")
            if handler.request != nil { handler.cancel() }
        }
        return await approval.value == .completed
    }

    private func save(_ pin: String, for role: POSLocalRole, using controller: POSSecuritySettingsController) async -> Bool {
        let setup = controller.makePINSetupController(for: role)
        guard await setup.submit(pin) == .confirmationRequired else { return false }
        return await setup.submit(pin) == .saved
    }

    private func makeSUT(lockSettings: POSLockSettings? = nil,
                         analytics: POSAnalyticsProviding = EmptyPOSAnalytics()) -> (POSSecuritySettingsController, DefaultPOSAccessSession, POSLocalPINStore) {
        let store = POSLocalPINStore(siteID: 123, storage: storage, iterations: 1)
        let defaults = defaultsScope.defaults
        let session = DefaultPOSAccessSession(siteID: 123,
                                             authenticator: DefaultPOSPINAuthenticator(credentialProvider: store),
                                             rateLimiter: POSLocalRateLimiter(siteID: 123, storage: InMemoryPOSSecureStorage(), clock: MockPOSPINClock()),
                                             credentialProvider: store,
                                             userDefaults: defaults,
                                             analytics: analytics)
        let controller = POSSecuritySettingsController(store: store, session: session,
                                                       lockSettings: lockSettings ?? makeLockSettings(), flowSleep: { _ in })
        return (controller, session, store)
    }

    private func makeLockSettings() -> POSLockSettings {
        POSLockSettings(siteID: 123, userDefaults: defaultsScope.defaults)
    }
}

private final class POSSecurityTestDefaults {
    let defaults: UserDefaults
    private let name = "POSSecurityTests.\(UUID().uuidString)"
    init() { defaults = UserDefaults(suiteName: name)! }
    deinit { defaults.removePersistentDomain(forName: name) }
}
