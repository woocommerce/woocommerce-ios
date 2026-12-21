import Combine
import Foundation
import Testing
@testable import PointOfSale

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct DefaultPOSAccessSessionTests {
    @Test func test_lock_when_already_locked_then_does_not_restart_the_transition() async throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator())
        try await sut.session.signIn(withPIN: "1234")
        var locks: [POSLockReason] = []
        let subscription = sut.session.lockEvents.sink { reason in
            #expect(sut.session.isLocked)
            #expect(sut.session.currentStaff == nil)
            locks.append(reason)
        }
        defer { subscription.cancel() }

        // When
        sut.session.lock(reason: .inactivity)
        sut.session.lock()

        // Then
        #expect(locks == [.inactivity])
    }

    @Test func test_lock_when_presentation_repeats_then_tracks_each_lock_once() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(), analytics: analytics)

        // When
        #expect(analytics.events.isEmpty)
        sut.session.lockScreenPresented()
        sut.session.lockScreenPresented()
        try await sut.session.signIn(withPIN: "1234")
        sut.session.lock(reason: .background)
        sut.session.lock(reason: .manual)
        sut.session.lockScreenPresented()

        // Then
        let locks = analytics.events.filter { $0.eventName == "pos_locked" }
        #expect(locks.compactMap { $0.properties["reason"] as? String } == ["entry", "background"])
    }

    @Test func test_requestManagerApproval_when_cashier_gets_admin_approval_then_tracks_cashier_capabilities() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let authenticator = MockPOSPINAuthenticator(authenticateResult: .success(POSLocalRole.cashier.staff))
        let sut = makeSUT(authenticator: authenticator, analytics: analytics)
        try await sut.session.signIn(withPIN: "1234")
        authenticator.authenticateResult = .success(POSLocalRole.admin.staff)
        let handler = POSManagerOverrideHandler(session: sut.session)

        // When
        handler.gate(.issueRefunds, reason: "Refund") { _ in }
        let request = try #require(handler.request)
        handler.requestPresented(request.id)
        handler.requestPresented(request.id)
        #expect(await handler.submit(pin: "2345"))

        // Then
        #expect(analytics.events.map(\.eventName) == ["pos_unlock_success", "pos_approval_requested", "pos_approval_granted"])
        let unlock = try #require(analytics.events.first)
        let approval = try #require(analytics.events.last)
        let requested = try #require(analytics.events.dropFirst().first)
        #expect(requested.properties.count == 3)
        #expect(requested.properties["required_capability"] as? String == "woocommerce_pos_issue_refunds")
        #expect(requested.properties["access_control_mode"] as? String == "local")
        #expect(requested.properties["operator_pos_capabilities"] as? String == approval.properties["operator_pos_capabilities"] as? String)
        let encoded = try #require(approval.properties["operator_pos_capabilities"] as? String)
        let capabilities = try JSONDecoder().decode([String].self, from: Data(encoded.utf8))
        #expect(capabilities == ["woocommerce_pos_apply_coupons", "woocommerce_pos_process_sales", "woocommerce_pos_view_orders"])
        #expect(unlock.properties["operator_pos_capabilities"] as? String == encoded)
        #expect(approval.properties["required_capability"] as? String == "woocommerce_pos_issue_refunds")
        #expect(approval.properties["access_control_mode"] as? String == "local")
        #expect(sut.session.currentStaff == POSLocalRole.cashier.staff)
        #expect(!POSExternalViewContext(session: sut.session).canOpenAuthenticatedStorePage)
    }

    @Test func test_requestPresented_when_request_is_replaced_then_tracks_only_current_request() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(POSLocalRole.cashier.staff)), analytics: analytics)
        try await sut.session.signIn(withPIN: "1234")
        let handler = POSManagerOverrideHandler(session: sut.session)
        defer { handler.cancel() }
        handler.gate(.issueRefunds, reason: "Refund") { _ in }
        let replaced = try #require(handler.request)

        // When
        handler.gate(.createCoupons, reason: "Coupon") { _ in }
        handler.requestPresented(replaced.id)
        let current = try #require(handler.request)
        handler.requestPresented(current.id)

        // Then
        let requests = analytics.events.filter { $0.eventName == "pos_approval_requested" }
        #expect(requests.compactMap { $0.properties["required_capability"] as? String } == ["woocommerce_pos_create_coupons"])
    }

    @Test func test_signIn_when_pin_is_valid_then_sets_currentStaff_and_unlocks_and_resets_limiter() async throws {
        // Given
        let staff = makeStaff()
        let analytics = MockPOSAnalytics()
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(staff)), analytics: analytics)
        await seedFailures(1, sut: sut)

        // When
        try await sut.session.signIn(withPIN: "1234")

        // Then
        #expect(sut.session.currentStaff == staff)
        #expect(sut.session.isLocked == false)
        let event = try #require(analytics.events.first)
        #expect(event.eventName == "pos_unlock_success")
        #expect(event.properties["access_control_mode"] as? String == "local")
        #expect(event.properties["lock_on_background"] as? Bool == true)
        #expect(event.properties["lock_after_sale"] as? Bool == false)
        #expect(event.properties["inactivity_timeout"] as? String == "5")
        try await sut.limiter.checkAllowed(token: sut.limiter.sessionTokens.current())
    }

    @Test func test_signIn_when_pin_is_invalid_then_throws_invalidPIN_and_records_failure() async {
        // Given
        let authenticator = MockPOSPINAuthenticator(authenticateResult: .failure(.invalidPIN))
        let sut = makeSUT(authenticator: authenticator)

        // When / Then
        await #expect(throws: POSAuthError.invalidPIN) {
            try await sut.session.signIn(withPIN: "0000")
        }
        #expect(authenticator.authenticatedPINs == ["0000"])
        #expect(sut.session.currentStaff == nil)
    }

    @Test func test_signIn_when_failure_crosses_30_second_threshold_then_throws_rateLimited() async {
        // Given
        let authenticator = MockPOSPINAuthenticator(authenticateResult: .failure(.invalidPIN))
        let sut = makeSUT(authenticator: authenticator)
        for _ in 0..<4 {
            await seedFailures(1, sut: sut)
        }

        // When
        var thrown: POSAuthError?
        do {
            try await sut.session.signIn(withPIN: "0000")
        } catch {
            thrown = error
        }

        // Then
        #expect(thrown == .rateLimited(remainingSeconds: 30))
    }

    @Test func test_signIn_when_already_rate_limited_then_throws_without_calling_authenticator() async throws {
        // Given
        let authenticator = MockPOSPINAuthenticator(authenticateResult: .failure(.invalidPIN))
        let analytics = MockPOSAnalytics()
        let sut = makeSUT(authenticator: authenticator, analytics: analytics)
        for _ in 0..<5 {
            await seedFailures(1, sut: sut)
        }

        // When
        _ = try? await sut.session.checkLockoutState()
        var thrown: POSAuthError?
        do {
            try await sut.session.signIn(withPIN: "0000")
        } catch {
            thrown = error
        }

        // Then
        #expect(thrown == .rateLimited(remainingSeconds: 30))
        #expect(authenticator.authenticatedPINs.isEmpty)
        #expect(analytics.events.count == 1)
        let event = try #require(analytics.events.first)
        #expect(event.eventName == "pos_unlock_failed")
        #expect(event.properties["reason"] as? String == "rate_limited")
        #expect(event.properties["wait_seconds_remaining"] as? Int == 30)
    }

    @Test func test_signIn_when_authenticator_throws_unknown_then_rethrows_without_recording_failure() async throws {
        // Given
        let authenticator = MockPOSPINAuthenticator(authenticateResult: .failure(.unknown))
        let sut = makeSUT(authenticator: authenticator)

        // When / Then
        await #expect(throws: POSAuthError.unknown) {
            try await sut.session.signIn(withPIN: "0000")
        }

        try await sut.limiter.checkAllowed(token: sut.limiter.sessionTokens.current())
    }

    @Test func test_accessScope_when_protection_reloads_unchanged_then_stays_until_lock_or_sign_in() async throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(makeStaff())))
        try await sut.session.signIn(withPIN: "1234")
        let signedInScope = sut.session.accessScope

        // When
        try sut.session.refreshPINProtection()
        let reloadedScope = sut.session.accessScope
        sut.session.lock()
        let lockedScope = sut.session.accessScope
        try await sut.session.signIn(withPIN: "1234")

        // Then
        #expect(reloadedScope == signedInScope)
        #expect(lockedScope != signedInScope)
        #expect(sut.session.accessScope != lockedScope)
    }

    @Test func test_accessScope_when_protection_changes_on_reload_then_changes() async throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(makeStaff())))
        try await sut.session.signIn(withPIN: "1234")
        let signedInScope = sut.session.accessScope
        sut.credentialProvider.credentialsResult = .success([])

        // When
        try sut.session.refreshPINProtection()

        // Then
        #expect(sut.session.isPINProtectionEnabled == false)
        #expect(sut.session.accessScope != signedInScope)
    }

    @Test func test_accessScope_when_credentials_fail_to_load_on_reload_then_changes() async throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(makeStaff())))
        try await sut.session.signIn(withPIN: "1234")
        let signedInScope = sut.session.accessScope
        sut.credentialProvider.credentialsResult = .failure(.storageFailure)

        // When
        #expect(throws: POSPINStoreError.storageFailure) {
            try sut.session.refreshPINProtection()
        }

        // Then
        #expect(sut.session.isLocked == true)
        #expect(sut.session.accessScope != signedInScope)
    }

    @Test func test_accessScope_when_session_ends_then_changes() async throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(makeStaff())))
        try await sut.session.signIn(withPIN: "1234")
        let signedInScope = sut.session.accessScope

        // When
        sut.session.endSession()

        // Then
        #expect(sut.session.accessScope != signedInScope)
    }

    @Test func test_lock_when_called_then_removes_currentStaff_and_denies_access() async throws {
        // Given
        let staff = makeStaff()
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(staff)))
        try await sut.session.signIn(withPIN: "1234")

        // When
        sut.session.lock()

        // Then
        #expect(sut.session.isLocked == true)
        #expect(sut.session.currentStaff == nil)
        #expect(sut.session.allows(.processSales) == false)
    }

    @Test func test_requestManagerApproval_when_authenticator_fails_then_throws_unknown() async {
        // Given
        let authenticator = MockPOSPINAuthenticator(authenticateResult: .failure(.unknown))
        let sut = makeSUT(authenticator: authenticator)

        // When / Then
        await #expect(throws: POSAuthError.unknown) {
            try await sut.session.requestManagerApproval(withPIN: "1234", for: .issueRefunds)
        }
    }

    @Test func test_allows_when_currentStaff_has_capability_then_returns_true() async throws {
        // Given
        let staff = makeStaff(capabilities: [.issueRefunds])
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(staff)))
        try await sut.session.signIn(withPIN: "1234")

        // When / Then
        #expect(sut.session.allows(.issueRefunds) == true)
    }

    @Test func test_allows_when_currentStaff_lacks_capability_then_returns_false() async throws {
        // Given
        let staff = makeStaff(capabilities: POSLocalRole.cashier.capabilities)
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(staff)))
        try await sut.session.signIn(withPIN: "1234")

        // When / Then
        #expect(sut.session.allows(.issueRefunds) == false)
    }

    @Test func test_allows_when_gated_but_not_signed_in_then_returns_false() {
        // Given a session with an Admin PIN (gating active) but nobody signed in
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator())

        // When / Then — gating is active and there's no current staff, so access is denied
        #expect(sut.session.isPINProtectionEnabled == true)
        #expect(sut.session.allows(.issueRefunds) == false)
    }

    @Test func test_allows_when_no_admin_pin_is_set_then_returns_true() {
        // Given a roles-enabled session without an Admin PIN (gating inactive)
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(), credentials: .success([]))

        // When / Then — nobody can sign in and no PIN could approve an override, so gating is off
        #expect(sut.session.isPINProtectionEnabled == false)
        #expect(sut.session.allows(.issueRefunds) == true)
        #expect(sut.session.allows(.exitPOS) == true)
    }

    @Test func test_lock_when_called_then_persists_true_to_per_site_lock_key() {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator())

        // When
        sut.session.lock()

        // Then
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)) == true)
    }

    @Test func test_signIn_when_pin_is_valid_then_keeps_the_reopen_requirement_for_a_killed_app() async throws {
        // Given
        let staff = makeStaff()
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(staff)))
        sut.session.lock()

        // When
        try await sut.session.signIn(withPIN: "1234")

        // Then
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)) == true)
    }

    @Test func test_signIn_when_first_credentials_read_failed_then_records_the_reopen_requirement() async throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(makeStaff())),
                          credentials: .failure(.storageFailure))
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)) == false)

        // When
        try await sut.session.signIn(withPIN: "1234")

        // Then
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)))
    }

    @Test func test_endSession_when_protected_POS_closes_then_clears_the_reopen_requirement() async throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(makeStaff())))
        try await sut.session.signIn(withPIN: "1234")

        // When
        sut.session.endSession()

        // Then
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)) == false)
    }

    @Test func test_lock_when_called_then_does_not_pollute_other_site_lock_keys() {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator())

        // When
        sut.session.lock()

        // Then
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 999)) == false)
    }

    @Test func test_init_when_no_pins_are_set_then_protection_is_off_and_unlocked() {
        // Given / When
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(), credentials: .success([]))

        // Then
        #expect(sut.session.isPINProtectionEnabled == false)
        #expect(sut.session.isLocked == false)
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)) == false)
    }

    @Test func test_init_when_admin_pin_is_set_then_protection_is_on_and_locked() {
        // Given / When
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator())

        // Then
        #expect(sut.session.isPINProtectionEnabled == true)
        #expect(sut.session.isLocked == true)
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)) == true)
    }

    @Test func test_init_when_pins_are_unreadable_then_stays_locked_and_denies_actions() {
        // Given / When
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(), credentials: .failure(.storageFailure))

        // Then
        #expect(sut.session.isPINProtectionEnabled == true)
        #expect(sut.session.isLocked == true)
        #expect(sut.session.allows(.processSales) == false)
        #expect(sut.session.allows(.exitPOS) == false)
    }

    @Test func test_init_when_pins_are_unreadable_then_does_not_persist_the_lock_for_cold_launch() {
        // Given / When
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(), credentials: .failure(.storageFailure))

        // Then
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)) == false)
    }

    @Test func test_lock_when_protection_is_off_then_stays_unlocked() {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(), credentials: .success([]))

        // When
        sut.session.lock()

        // Then
        #expect(sut.session.isLocked == false)
    }

    @Test func test_allows_when_cashier_is_signed_in_then_allows_only_cashier_capabilities() async throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(POSLocalRole.cashier.staff)))

        // When
        try await sut.session.signIn(withPIN: "5678")

        // Then
        #expect(sut.session.allows(.processSales))
        #expect(sut.session.allows(.issueRefunds) == false)
        #expect(sut.session.allows(.manageStoreSettings) == false)
    }
    @Test func test_lock_when_comparison_is_pending_then_late_admin_result_cannot_unlock_or_reset_budget() async {
        // Given
        let authenticator = MockPOSPINAuthenticator()
        let sut = makeSUT(authenticator: authenticator)
        authenticator.onAuthenticate = { sut.session.lock() }

        // When / Then
        await #expect(throws: POSAuthError.unknown) { try await sut.session.signIn(withPIN: "1234") }
        #expect(sut.session.isLocked)
        #expect(sut.session.currentStaff == nil)
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)))
    }

    @Test func test_endSession_when_comparison_is_pending_then_POS_close_clears_the_reopen_marker_and_late_result_is_ignored() async {
        // Given
        let authenticator = MockPOSPINAuthenticator()
        let sut = makeSUT(authenticator: authenticator)
        authenticator.onAuthenticate = { sut.session.endSession() }

        // When / Then
        await #expect(throws: POSAuthError.unknown) { try await sut.session.signIn(withPIN: "1234") }
        #expect(sut.session.currentStaff == nil)
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)) == false)
    }

    @Test func test_replacement_session_when_old_comparison_completes_then_only_current_session_can_write_authority() async {
        // Given
        let authenticator = MockPOSPINAuthenticator()
        let sut = makeSUT(authenticator: authenticator)
        var replacement: DefaultPOSAccessSession?
        authenticator.onAuthenticate = {
            replacement = DefaultPOSAccessSession(siteID: 123, authenticator: authenticator, rateLimiter: sut.limiter,
                                                  credentialProvider: MockPOSPINCredentialProvider(credentialsResult: .success([makeAdminCredential()])),
                                                  userDefaults: sut.scope.defaults)
        }

        // When / Then
        await #expect(throws: POSAuthError.unknown) { try await sut.session.signIn(withPIN: "1234") }
        #expect(replacement?.isLocked == true)
        #expect(replacement?.currentStaff == nil)
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)))
    }

    @Test(arguments: OldSessionCallback.allCases, [false, true])
    func test_old_session_when_callbacks_arrive_after_replacement_then_cannot_invalidate_new_owner(callback: OldSessionCallback,
                                                                                                   unlockFirst: Bool) async throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator())
        try await sut.session.signIn(withPIN: "1234")
        let replacement = DefaultPOSAccessSession(siteID: 123, authenticator: MockPOSPINAuthenticator(), rateLimiter: sut.limiter,
                                                  credentialProvider: MockPOSPINCredentialProvider(credentialsResult: .success([makeAdminCredential()])),
                                                  userDefaults: sut.scope.defaults)
        if unlockFirst { try await replacement.signIn(withPIN: "1234") }
        let token = sut.limiter.sessionTokens.current()
        #expect(sut.session.allows(.manageStoreSettings) == false)

        // When
        switch callback {
        case .end:
            sut.session.endSession()
            sut.session.endSession()
        case .lock:
            sut.session.lock()
        case .refresh:
            #expect(throws: POSPINStoreError.storageFailure) { try sut.session.refreshPINProtection() }
        case .endThenRefresh:
            sut.session.endSession()
            #expect(throws: POSPINStoreError.storageFailure) { try sut.session.refreshPINProtection() }
        }

        // Then
        #expect(sut.limiter.sessionTokens.isCurrent(token))
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)))
        try await replacement.checkLockoutState()
        try await replacement.signIn(withPIN: "1234")
        #expect(replacement.isLocked == false)
    }

    @Test func test_refresh_when_unprotected_session_is_replaced_then_fails_closed_locally_without_changing_new_owner() async throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(), credentials: .success([]))
        #expect(sut.session.allows(.processSales))
        let replacement = DefaultPOSAccessSession(siteID: 123, authenticator: MockPOSPINAuthenticator(), rateLimiter: sut.limiter,
                                                  credentialProvider: MockPOSPINCredentialProvider(credentialsResult: .success([makeAdminCredential()])),
                                                  userDefaults: sut.scope.defaults)
        try await replacement.signIn(withPIN: "1234")
        let token = sut.limiter.sessionTokens.current()

        // When / Then
        #expect(sut.session.allows(.processSales) == false)
        #expect(throws: POSPINStoreError.storageFailure) { try sut.session.refreshPINProtection() }
        #expect(sut.session.isLocked)
        #expect(sut.session.isPINProtectionEnabled)
        #expect(sut.limiter.sessionTokens.isCurrent(token))
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)))
        #expect(replacement.allows(.manageStoreSettings))
    }

    @Test func test_logout_when_visible_session_is_invalidated_then_late_callbacks_deny_local_access_without_recreating_marker() async throws {
        // Given
        let storage = InMemoryPOSSecureStorage()
        let limiter = POSLocalRateLimiter(siteID: 123, storage: storage, clock: MockPOSPINClock())
        let scope = UserDefaultsTestScope()
        let session = DefaultPOSAccessSession(siteID: 123, authenticator: MockPOSPINAuthenticator(), rateLimiter: limiter,
                                              credentialProvider: MockPOSPINCredentialProvider(credentialsResult: .success([makeAdminCredential()])),
                                              userDefaults: scope.defaults)
        try await session.signIn(withPIN: "1234")
        try storage.removeAll()
        scope.defaults.removeObject(forKey: POSLockStateKey.key(for: 123))

        // When / Then
        #expect(session.allows(.manageStoreSettings) == false)
        session.lock()
        #expect(session.isLocked)
        #expect(session.currentStaff == nil)
        #expect(throws: POSPINStoreError.storageFailure) { try session.refreshPINProtection() }
        session.endSession()
        session.lock()
        #expect(limiter.isRetired)
        #expect(scope.defaults.object(forKey: POSLockStateKey.key(for: 123)) == nil)
    }

    @Test func test_init_when_previous_launch_left_POS_unlocked_then_requires_PIN() {
        // Given
        let scope = UserDefaultsTestScope()
        scope.defaults.set(false, forKey: POSLockStateKey.key(for: 123))

        // When
        let session = DefaultPOSAccessSession(siteID: 123, authenticator: MockPOSPINAuthenticator(),
                                              rateLimiter: POSLocalRateLimiter(siteID: 123, storage: InMemoryPOSSecureStorage(), clock: MockPOSPINClock()),
                                              credentialProvider: MockPOSPINCredentialProvider(credentialsResult: .success([makeAdminCredential()])),
                                              userDefaults: scope.defaults)

        // Then
        #expect(session.isLocked)
        #expect(session.currentStaff == nil)
        #expect(scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)))
    }

    @Test func test_init_when_known_locked_marker_exists_and_credentials_fail_then_preserves_marker() {
        // Given
        let scope = UserDefaultsTestScope()
        scope.defaults.set(true, forKey: POSLockStateKey.key(for: 123))

        // When
        let session = DefaultPOSAccessSession(siteID: 123, authenticator: MockPOSPINAuthenticator(),
                                              rateLimiter: POSLocalRateLimiter(siteID: 123, storage: InMemoryPOSSecureStorage(), clock: MockPOSPINClock()),
                                              credentialProvider: MockPOSPINCredentialProvider(credentialsResult: .failure(.storageFailure)),
                                              userDefaults: scope.defaults)

        // Then
        #expect(session.isLocked)
        #expect(scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)))
    }

    @Test(arguments: [false, true])
    func test_refresh_when_unlocked_credentials_fail_then_tracks_one_lock_and_preserves_known_marker(wasProtected: Bool) async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(),
                          credentials: .success(wasProtected ? [makeAdminCredential()] : []), analytics: analytics)
        if wasProtected {
            sut.session.lockScreenPresented()
            try await sut.session.signIn(withPIN: "1234")
        }
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)) == wasProtected)
        sut.credentialProvider.credentialsResult = .failure(.storageFailure)

        // When
        #expect(throws: POSPINStoreError.storageFailure) { try sut.session.refreshPINProtection() }
        sut.session.lockScreenPresented()
        #expect(throws: POSPINStoreError.storageFailure) { try sut.session.refreshPINProtection() }

        // Then
        #expect(sut.session.isLocked)
        #expect(sut.session.currentStaff == nil)
        #expect(sut.session.accessControlMode == nil)
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)) == wasProtected)
        let locks = analytics.events.filter { $0.eventName == "pos_locked" }
        #expect(locks.compactMap { $0.properties["reason"] as? String } == (wasProtected ? ["entry", "fail_closed"] : ["fail_closed"]))
    }

    @Test func test_refresh_when_initial_read_was_unknown_then_further_read_failure_does_not_invent_restart_marker() {
        // Given
        let analytics = MockPOSAnalytics()
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(), credentials: .failure(.storageFailure), analytics: analytics)

        // When / Then
        #expect(throws: POSPINStoreError.storageFailure) { try sut.session.refreshPINProtection() }
        sut.session.lockScreenPresented()
        #expect(sut.session.isLocked)
        #expect(sut.scope.defaults.bool(forKey: POSLockStateKey.key(for: 123)) == false)
        let locks = analytics.events.filter { $0.eventName == "pos_locked" }
        #expect(locks.compactMap { $0.properties["reason"] as? String } == ["entry"])
    }

    @Test func test_refresh_when_session_has_ended_then_omits_lock_event() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(), analytics: analytics)
        try await sut.session.signIn(withPIN: "1234")
        sut.session.endSession()

        // When
        #expect(throws: POSPINStoreError.storageFailure) { try sut.session.refreshPINProtection() }

        // Then
        #expect(analytics.events.allSatisfy { $0.eventName != "pos_locked" })
    }

    @Test func test_signIn_when_PIN_check_cannot_complete_then_tracks_verification_error() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .failure(.unknown)), analytics: analytics)

        // When
        _ = try? await sut.session.signIn(withPIN: "0000")

        // Then
        let failure = try #require(analytics.events.first { $0.eventName == "pos_unlock_failed" })
        #expect(failure.properties.count == 1)
        #expect(failure.properties["reason"] as? String == "verification_error")
        #expect(analytics.events.allSatisfy { $0.eventName != "pos_approval_failed" })
    }

    @Test(arguments: [
        (CredentialFixture.noPINs, false, "none"),
        (.adminOnly, false, "local"),
        (.adminAndCashier, true, "local"),
    ])
    func test_loadedAnalyticsProperties_when_credentials_are_read_then_reports_typed_Cashier_slot_and_device_security(
        credentials: CredentialFixture, isCashierPINConfigured: Bool, mode: String
    ) throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(), credentials: .success(credentials.credentials(admin: makeAdminCredential())))

        // When
        let active = sut.session.loadedAnalyticsProperties(isDeviceSecurityActive: true)
        let inactive = sut.session.loadedAnalyticsProperties(isDeviceSecurityActive: false)

        // Then
        #expect(Set(active.keys) == ["access_control_mode", "cashier_pin_configured", "device_security_active"])
        #expect(active["access_control_mode"] as? String == mode)
        #expect(active["cashier_pin_configured"] as? Bool == isCashierPINConfigured)
        #expect(active["device_security_active"] as? Bool == true)
        #expect(inactive["device_security_active"] as? Bool == false)
    }

    @Test func test_loadedAnalyticsProperties_when_values_are_unknown_then_omits_them() throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(), credentials: .failure(.storageFailure))

        // When
        let properties = sut.session.loadedAnalyticsProperties(isDeviceSecurityActive: nil)

        // Then
        #expect(properties.isEmpty)
    }

    @Test func test_loadedAnalyticsProperties_when_Roles_flag_is_off_then_omits_the_new_values() {
        // Given
        let session = UnrestrictedPOSAccessSession()

        // When
        let properties = session.loadedAnalyticsProperties(isDeviceSecurityActive: nil)

        // Then
        #expect(Set(properties.keys) == ["access_control_mode"])
        #expect(properties["access_control_mode"] as? String == "none")
    }

    @Test func test_loadedAnalyticsProperties_when_signed_in_after_unknown_read_then_keeps_Cashier_slot_unknown() async throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator(authenticateResult: .success(POSLocalRole.cashier.staff)),
                          credentials: .failure(.storageFailure))

        // When
        try await sut.session.signIn(withPIN: "1234")
        let properties = sut.session.loadedAnalyticsProperties(isDeviceSecurityActive: false)

        // Then
        #expect(properties["access_control_mode"] as? String == "local")
        #expect(properties["cashier_pin_configured"] == nil)
    }

    @Test func test_isCashierPINConfigured_when_credentials_reload_then_follows_the_last_successful_read() throws {
        // Given
        let sut = makeSUT(authenticator: MockPOSPINAuthenticator())
        #expect(sut.session.isCashierPINConfigured == false)

        // When
        sut.credentialProvider.credentialsResult = .success(CredentialFixture.adminAndCashier.credentials(admin: makeAdminCredential()))
        try sut.session.refreshPINProtection()
        let afterCashierSetup = sut.session.isCashierPINConfigured
        sut.credentialProvider.credentialsResult = .failure(.storageFailure)
        _ = try? sut.session.refreshPINProtection()

        // Then
        #expect(afterCashierSetup == true)
        #expect(sut.session.isCashierPINConfigured == nil)
        #expect(sut.session.accessControlMode == nil)
    }

    @Test(arguments: [ApprovalFailureFixture.wrongPIN, .pinWithoutCapability, .verificationError])
    func test_approval_when_complete_PIN_is_rejected_then_tracks_one_failure_per_submission(fixture: ApprovalFailureFixture) async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let authenticator = MockPOSPINAuthenticator(authenticateResult: .success(POSLocalRole.cashier.staff))
        let sut = makeSUT(authenticator: authenticator, analytics: analytics)
        try await sut.session.signIn(withPIN: "2222")
        authenticator.authenticateResult = fixture.result
        let handler = POSManagerOverrideHandler(session: sut.session)
        defer { handler.cancel() }
        handler.gate(.issueRefunds, reason: "Refund") { _ in }
        let request = try #require(handler.request)
        handler.requestPresented(request.id)

        // When
        #expect(await handler.submit(pin: "0000") == false)
        #expect(await handler.submit(pin: "0000") == false)

        // Then
        let failures = analytics.events.filter { $0.eventName == "pos_approval_failed" }
        #expect(failures.count == 2)
        for failure in failures {
            #expect(failure.properties.count == 2)
            #expect(failure.properties["required_capability"] as? String == "woocommerce_pos_issue_refunds")
            #expect(failure.properties["reason"] as? String == fixture.reason)
        }
        #expect(analytics.events.allSatisfy { $0.eventName != "pos_unlock_failed" && $0.eventName != "pos_approval_granted" })
    }

    @Test func test_approval_when_failure_starts_a_wait_then_tracks_rate_limited_once_without_polling_events() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let authenticator = MockPOSPINAuthenticator(authenticateResult: .success(POSLocalRole.cashier.staff))
        let sut = makeSUT(authenticator: authenticator, analytics: analytics)
        try await sut.session.signIn(withPIN: "2222")
        await seedFailures(4, sut: sut)
        authenticator.authenticateResult = .failure(.invalidPIN)
        let handler = POSManagerOverrideHandler(session: sut.session)
        defer { handler.cancel() }
        handler.gate(.issueRefunds, reason: "Refund") { _ in }

        // When
        #expect(await handler.submit(pin: "0000") == false)
        await handler.refreshWait()
        await handler.refreshWait()

        // Then
        #expect(handler.pinEntryState == .waiting(remainingSeconds: 30))
        let failures = analytics.events.filter { $0.eventName == "pos_approval_failed" }
        #expect(failures.count == 1)
        let failure = try #require(failures.first)
        #expect(failure.properties["reason"] as? String == "rate_limited")
        #expect(failure.properties["wait_seconds_remaining"] as? Int == 30)
        #expect(failure.properties["required_capability"] as? String == "woocommerce_pos_issue_refunds")
    }

    @Test func test_approval_when_PIN_session_retires_during_PIN_check_then_omits_approval_failure() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let authenticator = MockPOSPINAuthenticator(authenticateResult: .success(POSLocalRole.cashier.staff))
        let sut = makeSUT(authenticator: authenticator, analytics: analytics)
        try await sut.session.signIn(withPIN: "2222")
        authenticator.authenticateResult = .failure(.invalidPIN)
        authenticator.onAuthenticate = { _ = sut.limiter.sessionTokens.invalidate() }
        let handler = POSManagerOverrideHandler(session: sut.session)
        defer { handler.cancel() }
        handler.gate(.issueRefunds, reason: "Refund") { _ in }
        let scope = sut.session.accessScope

        // When
        _ = await handler.submit(pin: "0000")

        // Then
        #expect(sut.session.accessScope == scope)
        #expect(!sut.session.isCurrentPINSession)
        #expect(analytics.events.map(\.eventName) == ["pos_unlock_success"])
    }

    @Test func test_approval_when_session_locks_during_PIN_check_then_omits_approval_failure() async throws {
        // Given
        let analytics = MockPOSAnalytics()
        let authenticator = MockPOSPINAuthenticator(authenticateResult: .success(POSLocalRole.cashier.staff))
        let sut = makeSUT(authenticator: authenticator, analytics: analytics)
        try await sut.session.signIn(withPIN: "2222")
        authenticator.authenticateResult = .failure(.invalidPIN)
        authenticator.onAuthenticate = { sut.session.lock(reason: .manual) }
        let handler = POSManagerOverrideHandler(session: sut.session)
        defer { handler.cancel() }
        handler.gate(.issueRefunds, reason: "Refund") { _ in }

        // When
        _ = await handler.submit(pin: "0000")

        // Then
        #expect(analytics.events.map(\.eventName) == ["pos_unlock_success", "pos_locked"])
    }
}

extension DefaultPOSAccessSessionTests {
    enum OldSessionCallback: CaseIterable {
        case end
        case lock
        case refresh
        case endThenRefresh
    }

    enum CredentialFixture {
        case noPINs
        case adminOnly
        case adminAndCashier

        func credentials(admin: POSPINCredential) -> [POSPINCredential] {
            switch self {
            case .noPINs: []
            case .adminOnly: [admin]
            case .adminAndCashier: [admin, POSPINCredential(staff: POSLocalRole.cashier.staff, pinHash: admin.pinHash)]
            }
        }
    }

    enum ApprovalFailureFixture {
        case wrongPIN
        case pinWithoutCapability
        case verificationError

        var result: Result<POSStaff, POSAuthError> {
            switch self {
            case .wrongPIN: .failure(.invalidPIN)
            case .pinWithoutCapability: .success(POSLocalRole.cashier.staff)
            case .verificationError: .failure(.unknown)
            }
        }

        var reason: String {
            self == .verificationError ? "verification_error" : "incorrect_pin"
        }
    }
}

private extension DefaultPOSAccessSessionTests {
    struct SUT {
        let session: DefaultPOSAccessSession
        let limiter: POSLocalRateLimiter
        let scope: UserDefaultsTestScope
        let credentialProvider: MockPOSPINCredentialProvider
    }

    func makeSUT(authenticator: POSPINAuthenticating,
                 credentials: Result<[POSPINCredential], POSPINStoreError>? = nil,
                 analytics: POSAnalyticsProviding = EmptyPOSAnalytics()) -> SUT {
        let scope = UserDefaultsTestScope()
        let credentialProvider = MockPOSPINCredentialProvider(credentialsResult: credentials ?? .success([makeAdminCredential()]))
        let limiter = POSLocalRateLimiter(siteID: 123, storage: InMemoryPOSSecureStorage(), clock: MockPOSPINClock())
        let session = DefaultPOSAccessSession(
            siteID: 123,
            authenticator: authenticator,
            rateLimiter: limiter,
            credentialProvider: credentialProvider,
            userDefaults: scope.defaults,
            analytics: analytics
        )
        return SUT(session: session, limiter: limiter, scope: scope, credentialProvider: credentialProvider)
    }

    func seedFailures(_ count: Int, sut: SUT) async {
        let token = sut.limiter.sessionTokens.current()
        let wrong = MockPOSPINAuthenticator(authenticateResult: .failure(.invalidPIN))
        for _ in 0..<count { _ = try? await sut.limiter.authenticate(pin: "0000", using: wrong, token: token) }
        try? sut.session.refreshPINProtection()
    }

    func makeAdminCredential() -> POSPINCredential {
        POSPINCredential(staff: POSLocalRole.admin.staff,
                         pinHash: POSPINHash(algorithm: "pbkdf2-sha256", iterations: 1, salt: Data([1]), hash: Data([2])))
    }

    func makeStaff(capabilities: Set<POSCapability> = Set(POSCapability.allCases)) -> POSStaff {
        POSStaff(displayName: "Staff", capabilities: capabilities)
    }
}

private final class UserDefaultsTestScope {
    let defaults: UserDefaults
    private let suiteName: String

    init() {
        suiteName = "test.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }
}
